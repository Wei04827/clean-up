import SwiftUI
import AppKit
import CoreServices
import Security
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers
import CryptoKit
import ServiceManagement
import UserNotifications
import Vision

// MARK: - 狀態

final class Model: ObservableObject {
    static let shared = Model()

    @Published var items: [Cat: [Item]] = [:]
    @Published var busy: Set<Cat> = []
    @Published var page: Page = .overview
    @Published var preview: Item? = nil
    @Published var sort: SortKey = .size
    @Published var asc = false
    @Published var msg = ""
    @Published var deepMsg = ""
    @Published var disk = diskInfo()
    @Published var fullDisk = hasFullDisk()
    @Published var low = false
    @Published var ignored: [String] = []
    @Published var history: [Rec] = []
    @Published var query = ""
    @Published var cursor: UUID? = nil       // 鍵盤上下鍵所在的那一列
    @Published var job: Job? = nil           // 完整移除或重置 App 的確認視窗
    @Published var trend: [[Double]] = []    // 每天一筆 [時間, 可用位元組]

    var autoRun = false
    let store = UserDefaults.standard

    init() {
        store.register(defaults: ["showBar": true, "barText": true, "barTemplate": true,
                                  "barSymbol": "internaldrive", "lowGB": 20.0, "simLoose": 0.5, "dupSkipDev": true])
        ignored = store.stringArray(forKey: "ignored") ?? []
        // 清理紀錄與趨勢存成獨立檔案，舊版放在偏好設定裡的資料搬過去
        if let h = loadJSON("history.json", [Rec].self) {
            history = h
        } else if let d = store.data(forKey: "history"), let h = try? JSONDecoder().decode([Rec].self, from: d) {
            history = h
            saveJSON("history.json", h)
        }
        if let t = loadJSON("trend.json", [[Double]].self) {
            trend = t
        } else if let t = store.array(forKey: "trend") as? [[Double]] {
            trend = t
            saveJSON("trend.json", t)
        }
        store.removeObject(forKey: "history")
        store.removeObject(forKey: "trend")
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Model.shared.tick()
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            Model.shared.key(e) ? nil : e
        }
    }

    /// 上下鍵換列、空白鍵開關預覽、Return 勾選
    func key(_ e: NSEvent) -> Bool {
        guard job == nil else { return false }
        let cmd = e.modifierFlags.contains(.command)
        if e.modifierFlags.contains(.control) || e.modifierFlags.contains(.option) { return false }
        guard let w = NSApp.keyWindow, w.sheetParent == nil, w.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        // 游標在搜尋列時，只接手上下鍵，其他按鍵留給打字
        let typing = w.firstResponder is NSTextView
        if typing && e.keyCode != 125 && e.keyCode != 126 { return false }
        if let v = w.firstResponder as? NSView, String(describing: type(of: v)).contains("QL") { return false }
        if page == .map { return MapModel.shared.key(e, cmd: cmd) }
        guard case .cat(let c) = page else { return false }
        if cmd && e.keyCode != 36 && e.keyCode != 34 { return false }
        let list = shown(c)
        if list.isEmpty { return false }
        let i = list.firstIndex { $0.id == cursor }
        if cmd {
            guard let i = i, list[i].kind != .snapshot else { return false }
            let it = list[i]
            if e.keyCode == 36 {
                NSWorkspace.shared.activateFileViewerSelecting([it.url])
            } else {
                let next: UUID? = i + 1 < list.count ? list[i + 1].id : (i > 0 ? list[i - 1].id : nil)
                ignore(it, c)
                cursor = next
            }
            return true
        }
        switch e.keyCode {
        case 125, 126:
            var n = 0
            if let i = i { n = e.keyCode == 125 ? min(i + 1, list.count - 1) : max(i - 1, 0) }
            cursor = list[n].id
            if preview != nil && list[n].kind != .snapshot { preview = list[n] }
            return true
        case 49:
            if preview != nil {
                preview = nil
            } else if let i = i, list[i].kind != .snapshot {
                preview = list[i]
            }
            return true
        case 36:
            guard let i = i, list[i].kind != .info else { return false }
            set(c, list[i].id, !list[i].on)
            return true
        default:
            return false
        }
    }

    /// 深度清理的分組，可省空間多的排前面
    func grouped(_ list: [Item]) -> [[Item]] {
        let dict = Dictionary(grouping: list, by: { $0.group })
        let waste: ([Item]) -> Int64 = { a in
            let sum: Int64 = a.reduce(0) { $0 + $1.size }
            return sum - (a.map { $0.size }.max() ?? 0)
        }
        let all = dict.values.filter { $0.count > 1 }.sorted { waste($0) > waste($1) }
        return Array(all.prefix(200))
    }

    /// 畫面上實際的顯示順序：套用搜尋與排序，綠色區在前
    func shown(_ c: Cat) -> [Item] {
        var l = items[c] ?? []
        if !query.isEmpty {
            l = l.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.note.localizedCaseInsensitiveContains(query) }
        }
        if c.deep { return grouped(l).flatMap { $0 } }
        let s = sorted(l)
        return s.filter { $0.safe } + s.filter { !$0.safe }
    }

    var picked: [Item] { Cat.allCases.flatMap { items[$0] ?? [] }.filter { $0.on } }
    var pickedSize: Int64 { picked.reduce(0) { $0 + $1.size } }

    func total(_ c: Cat) -> Int64 {
        (items[c] ?? []).reduce(0) { $0 + $1.size }
    }

    func tierTotal(safe: Bool) -> Int64 {
        var n: Int64 = 0
        for c in Cat.allCases where c.counted {
            for it in items[c] ?? [] where it.safe == safe { n += it.size }
        }
        return n
    }

    func sorted(_ a: [Item]) -> [Item] {
        switch sort {
        case .size:
            return a.sorted { asc ? $0.size < $1.size : $0.size > $1.size }
        case .name:
            let r = a.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return asc ? r : r.reversed()
        case .date:
            // 沒有日期的永遠排最後
            let has = a.filter { $0.date != nil }.sorted { asc ? $0.date! < $1.date! : $0.date! > $1.date! }
            return has + a.filter { $0.date == nil }
        }
    }

    // 每 10 分鐘：更新磁碟、低空間提醒、每週自動清理
    func tick() {
        disk = diskInfo()
        let lim = store.double(forKey: "lowGB")
        let isLow = lim > 0 && disk.free < Int64(lim * 1_000_000_000)
        if isLow && !low { notify("磁碟空間不足", "只剩 \(bytes(disk.free))") }
        low = isLow
        let now = Date().timeIntervalSince1970
        if now - (trend.last?.first ?? 0) > 20 * 3600 {
            trend.append([now, Double(disk.free)])
            if trend.count > 365 { trend = Array(trend.suffix(365)) }
            saveJSON("trend.json", trend)
        }
        if store.bool(forKey: "auto"), busy.isEmpty, now - store.double(forKey: "lastAuto") > 7 * 86400 {
            store.set(now, forKey: "lastAuto")
            autoRun = true
            scan()
        }
    }

    func run(_ cats: [Cat], _ work: @escaping () -> [Cat: [Item]]) {
        for c in cats {
            busy.insert(c)
            items[c] = []
        }
        DispatchQueue.global(qos: .utility).async {
            let r = work()
            DispatchQueue.main.async {
                for c in cats {
                    self.items[c] = (r[c] ?? []).filter { $0.kind == .snapshot || !self.ignored.contains($0.url.path) }
                    self.busy.remove(c)
                }
                if self.busy.isEmpty && self.autoRun { self.autoClean() }
            }
        }
    }

    func scan() {
        guard busy.isEmpty else { return }
        msg = ""
        preview = nil
        disk = diskInfo()
        fullDisk = hasFullDisk()
        for (cats, work) in Scan.groups { run(cats, work) }
    }

    /// 深度清理，按了才跑
    func deep(_ c: Cat) {
        guard !busy.contains(c) else { return }
        preview = nil
        deepMsg = "準備中"
        let say: (String) -> Void = { s in
            DispatchQueue.main.async { self.deepMsg = s }
        }
        run([c]) {
            let found = c == .dup ? Scan.dups(say) : Scan.similar(say)
            return [c: found]
        }
    }

    /// 每組留最舊的一份，其餘勾選
    func keepOldest(_ c: Cat) {
        guard var a = items[c] else { return }
        let groups = Dictionary(grouping: Array(a.indices), by: { a[$0].group })
        for (_, idx) in groups {
            let keep = idx.min { (a[$0].date ?? .distantFuture) < (a[$1].date ?? .distantFuture) }
            for i in idx { a[i].on = i != keep }
        }
        items[c] = a
    }

    /// 相似照片：每組保留畫素最多的一張，畫素一樣比檔案大小，其餘勾選
    func keepBest(_ c: Cat) {
        guard var a = items[c] else { return }
        let groups = Dictionary(grouping: Array(a.indices), by: { a[$0].group })
        for (_, idx) in groups {
            let keep = idx.max { x, y in
                let px = pixels(a[x].url)
                let py = pixels(a[y].url)
                return px != py ? px < py : a[x].size < a[y].size
            }
            for i in idx { a[i].on = i != keep }
        }
        items[c] = a
    }

    /// 深度清理裡整組都勾選的組數
    func wholeGroups() -> Int {
        var n = 0
        for c in Cat.allCases where c.deep {
            let groups = Dictionary(grouping: items[c] ?? [], by: { $0.group })
            n += groups.values.filter { $0.count > 1 && $0.allSatisfy { $0.on } }.count
        }
        return n
    }

    func set(_ c: Cat, _ id: UUID, _ v: Bool) {
        guard let i = items[c]?.firstIndex(where: { $0.id == id }) else { return }
        items[c]?[i].on = v
    }

    func setAll(_ c: Cat, safe: Bool, _ v: Bool) {
        guard var a = items[c] else { return }
        for i in a.indices where a[i].safe == safe && a[i].kind != .info {
            a[i].on = v
        }
        items[c] = a
    }

    func ignore(_ it: Item, _ c: Cat) {
        if !ignored.contains(it.url.path) { ignored.append(it.url.path) }
        store.set(ignored, forKey: "ignored")
        items[c]?.removeAll { $0.id == it.id }
        if preview?.id == it.id { preview = nil }
    }

    func unignore(_ path: String) {
        ignored.removeAll { $0 == path }
        store.set(ignored, forKey: "ignored")
    }

    func record(_ count: Int, _ size: Int64, auto: Bool) {
        history.insert(Rec(date: Date(), count: count, bytes: size, auto: auto), at: 0)
        if history.count > 500 { history = Array(history.prefix(500)) }
        saveJSON("history.json", history)
    }

    /// 已勾選、而且跟執行中 App 有關的項目，對應到 App 名稱
    func conflicts() -> [UUID: String] {
        let me = Bundle.main.bundleIdentifier ?? ""
        let stop: Set<String> = ["music", "photos", "notes", "system", "finder", "preview", "safari"]
        var apps: [(name: String, keys: [String], words: [String])] = []
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular {
            let id = (a.bundleIdentifier ?? "").lowercased()
            if id.isEmpty || id == me.lowercased() { continue }
            let name = a.localizedName ?? id
            var keys = [id]
            var words: [String] = []
            let parts = id.split(separator: ".")
            if !id.hasPrefix("com.apple."), parts.count >= 2, parts[1].count >= 4 { words.append(String(parts[1])) }
            if let w = name.lowercased().split(separator: " ").first, w.count >= 4, !stop.contains(String(w)) { words.append(String(w)) }
            if id.contains("finalcut") { keys.append(".fcpbundle") }
            apps.append((name, keys, words))
        }
        var out: [UUID: String] = [:]
        for it in picked where it.kind == .file {
            let lp = it.url.path.lowercased()
            let comps = it.url.pathComponents.map { $0.lowercased() }
            for a in apps {
                let byKey = a.keys.contains { lp.contains($0) }
                let byWord = a.words.contains { w in comps.contains { $0.hasPrefix(w) } }
                if byKey || byWord {
                    out[it.id] = a.name
                    break
                }
            }
        }
        return out
    }

    func skip(_ ids: Set<UUID>) {
        for c in Cat.allCases {
            guard var a = items[c] else { continue }
            for i in a.indices where ids.contains(a[i].id) { a[i].on = false }
            items[c] = a
        }
    }

    /// 自動清理只動「可放心刪」而且會進垃圾桶的項目，跳過執行中 App 的資料
    func autoClean() {
        for c in Cat.allCases {
            guard var a = items[c] else { continue }
            for i in a.indices {
                a[i].on = c.counted && a[i].safe && a[i].kind == .file
            }
            items[c] = a
        }
        skip(Set(conflicts().keys))
        if picked.isEmpty {
            autoRun = false
            return
        }
        clean()
    }

    /// permanent 為 true 時，這次勾選的項目跳過垃圾桶直接刪除。垃圾桶原有的東西不動
    func clean(permanent: Bool = false) {
        let p = picked
        if p.isEmpty { return }
        let files = Array(Set(p.filter { $0.kind == .file }.map { $0.url }))
        let hard = p.filter { $0.kind == .trashed }.map { $0.url } + (permanent ? files : [])
        let soft = permanent ? [] : files
        let snaps = p.filter { $0.kind == .snapshot }.map { $0.name }
        msg = "處理中"
        preview = nil
        DispatchQueue.global(qos: .userInitiated).async {
            for u in hard { hardDelete(u) }
            if !snaps.isEmpty {
                let cmd = snaps.map { "/usr/bin/tmutil deletelocalsnapshots " + $0 }.joined(separator: "; ")
                _ = shell("/usr/bin/osascript", ["-e", "do shell script \"\(cmd)\" with administrator privileges"])
            }
            let finish = {
                DispatchQueue.main.async { self.finish(snaps.count) }
            }
            if soft.isEmpty {
                finish()
            } else {
                NSWorkspace.shared.recycle(soft) { _, _ in finish() }
            }
        }
    }

    /// 把已經不存在的項目從所有清單拿掉。回傳 (消失的路徑與大小, 還勾著沒刪掉的數量)
    func prune() -> ([String: Int64], Int) {
        var gone: [String: Int64] = [:]
        var left = 0
        for c in Cat.allCases {
            let before = items[c] ?? []
            var after: [Item] = []
            for it in before {
                if it.kind == .snapshot || it.kind == .info || fm.fileExists(atPath: it.url.path) {
                    after.append(it)
                    if it.on && it.kind != .snapshot { left += 1 }
                } else {
                    gone[it.url.path] = it.size
                }
            }
            items[c] = after
        }
        return (gone, left)
    }

    /// 完整移除或重置 App：整理出它的相關檔案，交給確認視窗
    func startJob(_ app: URL, reset: Bool) {
        guard app.pathExtension == "app", !app.path.hasPrefix("/System/"), app.path != Bundle.main.bundlePath else { return }
        msg = "整理相關檔案"
        DispatchQueue.global(qos: .userInitiated).async {
            var files = Scan.related(app, Scan.libIndex()).map { u in
                Item(u, u.lastPathComponent, tilde(u.deletingLastPathComponent().path), sizeOf(u), modDate(u), safe: true)
            }
            let have = Set(files.map { $0.url.path })
            for u in Scan.shared(app, have) {
                files.append(Item(u, u.lastPathComponent, "同一家廠商共用的資料，其他 App 可能也在用", sizeOf(u), modDate(u), safe: false))
            }
            files.sort { $0.size > $1.size }
            if !reset {
                files.insert(Item(app, app.lastPathComponent, "App 本體", sizeOf(app), modDate(app), safe: true), at: 0)
            }
            let id = Bundle(url: app)?.bundleIdentifier ?? ""
            let running = !id.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
            let name = app.deletingPathExtension().lastPathComponent
            DispatchQueue.main.async {
                self.msg = ""
                self.job = Job(name: name, reset: reset, running: running, files: files)
            }
        }
    }

    /// 把指定的檔案移到垃圾桶（完整移除與重置用）
    func remove(_ files: [Item]) {
        let urls = files.map { $0.url }
        if urls.isEmpty { return }
        msg = "處理中"
        preview = nil
        NSWorkspace.shared.recycle(urls) { _, _ in
            DispatchQueue.main.async {
                let done = files.filter { !fm.fileExists(atPath: $0.url.path) }
                let freed: Int64 = done.reduce(0) { $0 + $1.size }
                _ = self.prune()
                self.disk = diskInfo()
                if !done.isEmpty { self.record(done.count, freed, auto: false) }
                let miss = files.count - done.count
                self.msg = miss == 0 ? "完成 \(done.count) 項" : "完成 \(done.count) 項，\(miss) 項沒刪掉"
            }
        }
    }

    func finish(_ snaps: Int) {
        let (gone, left) = prune()
        let freed = gone.values.reduce(0, +)
        disk = diskInfo()
        if !gone.isEmpty || snaps > 0 { record(gone.count + snaps, freed, auto: autoRun) }
        msg = left == 0 ? "完成 \(gone.count + snaps) 項" : "完成 \(gone.count + snaps) 項，\(left) 項沒刪掉"
        if autoRun {
            autoRun = false
            if !gone.isEmpty { notify("自動清理完成", "\(gone.count) 項移到垃圾桶，共 \(bytes(freed))") }
        }
        if snaps > 0 {
            run([.snapshots]) { return [Cat.snapshots: Scan.snapshots()] }
        }
    }
}
