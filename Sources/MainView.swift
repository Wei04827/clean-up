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

// MARK: - 介面

/// 整個視窗的半透明底，會透出桌面，跟著淺色深色切換
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension View {
    /// 導覽層用的玻璃。macOS 26 用 Liquid Glass，舊系統退回毛玻璃材質
    @ViewBuilder func glass(_ r: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: r))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: r))
        }
        #else
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: r))
        #endif
    }
}

func applyLook(_ n: Int) {
    NSApp.appearance = n == 1 ? NSAppearance(named: .aqua) : n == 2 ? NSAppearance(named: .darkAqua) : nil
}

struct Card<V: View>: View {
    let content: V
    init(@ViewBuilder _ c: () -> V) { content = c() }
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct Main: View {
    @ObservedObject var m = Model.shared
    @State var ask = false
    @State var running: [UUID: String] = [:]
    @AppStorage("look") var look = 0     // 0 跟隨系統、1 淺色、2 深色
    @AppStorage("simLoose") var loose = 0.5
    @AppStorage("dupSkipDev") var skipDev = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let p = m.preview, m.page != .overview {
                    previewPane(p)
                }
            }
            bottom
        }
        .background(Backdrop().ignoresSafeArea())
        .onAppear {
            applyLook(look)
            if m.items.isEmpty { m.scan() }
            m.tick()
        }
        .alert(askTitle, isPresented: $ask) {
            if !running.isEmpty {
                Button("略過執行中 App 的項目") {
                    m.skip(Set(running.keys))
                    m.clean()
                }
            }
            Button("清理", role: .destructive) { m.clean() }
            Button("直接永久刪除", role: .destructive) { m.clean(permanent: true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(askBody)
        }
        .sheet(item: $m.job) { j in
            JobSheet(job: j)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            dropped(providers)
        }
    }

    /// 從 Finder 拖 App 進來，直接開完整移除
    func dropped(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
            var url: URL? = data as? URL
            if url == nil, let d = data as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
            guard let u = url else { return }
            DispatchQueue.main.async { Model.shared.startJob(u, reset: false) }
        }
        return true
    }

    @ViewBuilder var content: some View {
        switch m.page {
        case .overview: overview
        case .cat(let c): detail(c)
        case .map: MapView()
        case .history: HistoryView()
        case .settings: SettingsView()
        }
    }

    var askTitle: String {
        "清理 \(m.picked.count) 項，共 \(bytes(m.pickedSize))"
    }

    var askBody: String {
        let hard = m.picked.filter { $0.kind == .trashed }.count
        let snaps = m.picked.filter { $0.kind == .snapshot }.count
        var s = "項目會移到垃圾桶，清空垃圾桶後空間才會釋放。\n選「直接永久刪除」會跳過垃圾桶、立刻釋放空間，救不回來。垃圾桶裡原有的東西不受影響。"
        if !running.isEmpty {
            let names = Set(running.values).sorted().joined(separator: "、")
            s += "\n\n正在執行：\(names)。相關的 \(running.count) 項建議略過，或先結束 App 再清。直接刪可能讓 App 當掉或資料損毀。"
        }
        if hard > 0 { s += "\n其中 \(hard) 項原本就在垃圾桶，會永久刪除，救不回來。" }
        let whole = m.wholeGroups()
        if whole > 0 { s += "\n有 \(whole) 組重複或相似的檔案整組都勾了，一份都不會留。" }
        if snaps > 0 { s += "\n其中 \(snaps) 個本機快照會永久刪除，系統會要求管理員密碼。" }
        return s
    }

    // 左側選單
    var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sideHeader("總覽")
                    sideRow("儀表板", "chart.pie", .accentColor, .overview, "")
                    ForEach(Cat.sections, id: \.0) { sec in
                        sideHeader(sec.0)
                        ForEach(sec.1) { c in
                            sideRow(c.title, c.symbol, c.color, .cat(c), trailing(c))
                        }
                        if sec.0 == "深度清理" {
                            sideRow("空間地圖", "folder", .blue, .map, "")
                        }
                    }
                    sideHeader("其他")
                    sideRow("清理紀錄", "clock", .gray, .history, "")
                    sideRow("設定", "gearshape", .gray, .settings, "")
                }
                .padding(10)
            }
            Divider()
            HStack(spacing: 8) {
                Circle().fill(m.fullDisk ? Color.green : Color.orange).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.busy.isEmpty ? "掃描完成" : "掃描中：" + Cat.allCases.filter { m.busy.contains($0) }.map { $0.title }.joined(separator: "、"))
                        .font(.caption.bold())
                        .lineLimit(2)
                    Text(m.fullDisk ? "已有完整磁碟權限" : "沒有完整磁碟權限，結果不完整")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(10)
        }
        .frame(width: 240)
        .glass(16)
        .padding(8)
    }

    func sideHeader(_ t: String) -> some View {
        Text(t)
            .font(.caption2.weight(.semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    func trailing(_ c: Cat) -> String {
        if m.busy.contains(c) { return "…" }
        let n = m.items[c]?.count ?? 0
        if n == 0 { return "" }
        return c.countOnly ? "\(n)" : bytes(m.total(c))
    }

    func sideRow(_ title: String, _ symbol: String, _ color: Color, _ target: Page, _ tail: String) -> some View {
        Button {
            m.page = target
            m.preview = nil
            m.query = ""
            m.cursor = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(color))
                Text(title).lineLimit(1)
                Spacer()
                if !tail.isEmpty {
                    Text(tail)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(m.page == target ? Color.accentColor.opacity(0.22) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // 儀表板
    var overview: some View {
        let used = m.disk.total - m.disk.free
        let frac = m.disk.total > 0 ? CGFloat(used) / CGFloat(m.disk.total) : 0
        let top = Cat.allCases
            .filter { $0.counted && m.total($0) > 0 }
            .sorted { m.total($0) > m.total($1) }
            .prefix(6)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card {
                    HStack(spacing: 24) {
                        ZStack {
                            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 14)
                            Circle()
                                .trim(from: 0, to: frac)
                                .stroke(frac > 0.9 ? Color.red : Color.accentColor,
                                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            VStack(spacing: 2) {
                                Text("\(Int(frac * 100))%").font(.system(size: 32, weight: .bold).monospacedDigit())
                                Text("已用").font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .frame(width: 140, height: 140)
                        .padding(8)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("可用空間").font(.callout).foregroundColor(.secondary)
                            Text(bytes(m.disk.free)).font(.system(size: 30, weight: .semibold).monospacedDigit())
                            Text("共 \(bytes(m.disk.total))　已用 \(bytes(used))")
                                .font(.callout)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("重新掃描") { m.scan() }.disabled(!m.busy.isEmpty)
                    }
                }
                HStack(spacing: 14) {
                    Card { stat("可放心刪", bytes(m.tierTotal(safe: true)), .green) }
                    Card { stat("需自己檢查", bytes(m.tierTotal(safe: false)), .orange) }
                    Card { stat("已安裝軟體", "\(m.items[.installed]?.count ?? 0)", .purple) }
                    Card { stat("背景啟動項", "\(m.items[.agents]?.count ?? 0)", .red) }
                }
                Card { Trend(pts: m.trend) }
                Text("佔用最多").font(.headline).padding(.top, 4)
                ForEach(Array(top)) { c in
                    topRow(c)
                }
            }
            .padding(16)
        }
    }

    func topRow(_ c: Cat) -> some View {
        Button {
            m.page = .cat(c)
        } label: {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: c.symbol)
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 8).fill(c.color))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.headline)
                        Text("\(m.items[c]?.count ?? 0) 項").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(bytes(m.total(c))).font(.callout.monospacedDigit())
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.callout).foregroundColor(.secondary)
            }
            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    // 分類頁
    func detail(_ c: Cat) -> some View {
        let list = m.shown(c)
        let safe = list.filter { $0.safe }
        let review = list.filter { !$0.safe }
        let plain = c.countOnly && c != .installed
        let none = (m.items[c] ?? []).isEmpty
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header(c)
                    status(c, none)
                    if !none { search }
                    if c.deep {
                        groups(c, list)
                    } else {
                        if !safe.isEmpty { tier("可放心刪", .green, safe, c, true) }
                        if !review.isEmpty { tier(plain ? "項目" : "需自己檢查", .orange, review, c, false) }
                    }
                }
                .padding(16)
            }
            .onReceive(m.$cursor) { id in
                if let id = id { proxy.scrollTo(id) }
            }
        }
    }

    var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("搜尋名稱或路徑", text: $m.query).textFieldStyle(.plain)
            if !m.query.isEmpty {
                Button { m.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
            }
            Text("↑↓ 換列　空白鍵預覽　Return 勾選　⌘Return 在 Finder 顯示　⌘I 不再列出").font(.caption2).foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    func header(_ c: Cat) -> some View {
        let none = (m.items[c] ?? []).isEmpty
        return Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.title).font(.title3.bold())
                    Text(c.hint).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if c == .similar {
                    VStack(spacing: 2) {
                        Slider(value: $loose, in: 0...1).frame(width: 120)
                        HStack {
                            Text("嚴格")
                            Spacer()
                            Text("寬鬆")
                        }
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(width: 120)
                    }
                }
                if c == .snapshots {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("系統可回收約 \(bytes(m.disk.purge))").font(.callout.monospacedDigit())
                        Text("含本機快照與系統快取的估算").font(.caption2).foregroundColor(.secondary)
                    }
                }
                if c == .dup {
                    Toggle("排除開發專案資料夾", isOn: $skipDev)
                        .help(".git、node_modules、Pods、venv 這類資料夾裡的相同檔案通常是各專案各自需要的。改了要重新掃描")
                }
                if c == .similar {
                    Button("每組留最清晰一張") { m.keepBest(c) }.disabled(none)
                }
                if c == .dup {
                    Button("每組留最舊一份") { m.keepOldest(c) }.disabled(none)
                }
                if c.deep {
                    Button(none ? "開始掃描" : "重新掃描") { m.deep(c) }.disabled(m.busy.contains(c))
                } else {
                    if c == .login {
                        Button("開啟系統設定") { openLoginSettings() }
                    }
                    Picker("", selection: $m.sort) {
                        ForEach(SortKey.allCases) { k in Text(k.title).tag(k) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 110)
                    Button { m.asc.toggle() } label: {
                        Image(systemName: m.asc ? "arrow.up" : "arrow.down")
                    }
                    .help(m.asc ? "由小到大、由舊到新" : "由大到小、由新到舊")
                }
            }
        }
    }

    func openLoginSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    @ViewBuilder func status(_ c: Cat, _ empty: Bool) -> some View {
        if m.busy.contains(c) {
            Card {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(c.deep ? m.deepMsg : "掃描中")
                }
            }
        } else if empty {
            Card {
                Text(c.deep ? "深度清理要掃過整個家目錄，檔案多的話要幾分鐘。按右上角「開始掃描」。" : "沒有項目")
                    .foregroundColor(.secondary)
            }
        }
    }

    func tier(_ title: String, _ color: Color, _ list: [Item], _ c: Cat, _ safe: Bool) -> some View {
        let plain = c.countOnly && c != .installed
        let sum: Int64 = list.reduce(0) { $0 + $1.size }
        let label = plain ? "\(list.count) 項" : "\(list.count) 項　\(bytes(sum))"
        return Card {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(title).font(.headline)
                    Text(label).font(.caption).foregroundColor(.secondary)
                    Spacer()
                    if c != .login {
                        Button("全選") { m.setAll(c, safe: safe, true) }
                        Button("全不選") { m.setAll(c, safe: safe, false) }
                    }
                }
                .controlSize(.small)
                .padding(.bottom, 8)
                ForEach(list) { it in
                    Divider()
                    row(it, c)
                }
            }
        }
    }

    /// 深度清理的結果：一組一張卡片，可省空間多的排前面
    func groups(_ c: Cat, _ list: [Item]) -> some View {
        let sets = m.grouped(list)
        let word = c == .dup ? "相同" : "相似"
        return ForEach(sets.indices, id: \.self) { i in
            groupCard(sets[i], c, word)
        }
    }

    func groupCard(_ a: [Item], _ c: Cat, _ word: String) -> some View {
        let sum: Int64 = a.reduce(0) { $0 + $1.size }
        let waste = sum - (a.map { $0.size }.max() ?? 0)
        return Card {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("\(a.count) 個\(word)").font(.headline)
                    Text("留一份可省 \(bytes(waste))").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    if a.allSatisfy({ $0.on }) {
                        Label("整組都勾了，會全部刪除", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
                .padding(.bottom, 8)
                ForEach(a) { it in
                    Divider()
                    row(it, c)
                }
            }
        }
    }

    func row(_ it: Item, _ c: Cat) -> some View {
        let picked = m.cursor == it.id || m.preview?.id == it.id
        let isApp = (c == .installed || c == .idle) && it.url.pathExtension == "app"
        return HStack(spacing: 10) {
            if it.kind == .info {
                Color.clear.frame(width: 16, height: 16)
            } else {
                Toggle("", isOn: Binding(get: { it.on }, set: { m.set(c, it.id, $0) }))
                    .labelsHidden()
            }
            Thumb(url: it.url, real: c.thumbs)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.name).lineLimit(1)
                Text(it.note)
                    .font(.caption)
                    .foregroundColor(it.flag ? .orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(it.size > 0 ? bytes(it.size) : "").font(.callout.monospacedDigit())
                Text(it.date.map { dayFormat.string(from: $0) } ?? "")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if isApp {
                Button("移除") { m.startJob(it.url, reset: false) }.controlSize(.small)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(picked ? Color.accentColor.opacity(0.15) : Color.clear))
        .contentShape(Rectangle())
        .id(it.id)
        .onTapGesture {
            NSApp.keyWindow?.makeFirstResponder(nil)
            m.cursor = it.id
            if it.kind != .snapshot { m.preview = it }
        }
        .contextMenu {
            if isApp {
                Button("完整移除…") { m.startJob(it.url, reset: false) }
                Button("重置…") { m.startJob(it.url, reset: true) }
                Divider()
            }
            if it.kind != .snapshot {
                Button("預覽") { m.preview = it }
                Button("在 Finder 顯示") {
                    NSWorkspace.shared.activateFileViewerSelecting([it.url])
                }
                Button("不再列出") { m.ignore(it, c) }
            }
        }
    }

    // 右側預覽
    func previewPane(_ it: Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("預覽").font(.headline)
                Spacer()
                Button { m.preview = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
            }
            QuickLook(url: it.url)
                .id(it.url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .cornerRadius(8)
            Text(it.name).font(.callout.bold()).lineLimit(2)
            Text(tilde(it.url.deletingLastPathComponent().path))
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            HStack {
                Text(it.size > 0 ? bytes(it.size) : "").font(.callout.monospacedDigit())
                Text(it.date.map { dayFormat.string(from: $0) } ?? "").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("在 Finder 顯示") {
                    NSWorkspace.shared.activateFileViewerSelecting([it.url])
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 340)
        .glass(16)
        .padding(8)
    }

    // 底部列
    var bottom: some View {
        HStack {
            Button("重新掃描") { m.scan() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!m.busy.isEmpty)
            Button("磁碟取用權限") {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(u)
                }
            }
            Picker("", selection: Binding(get: { look }, set: { look = $0; applyLook($0) })) {
                Text("自動").tag(0)
                Text("淺色").tag(1)
                Text("深色").tag(2)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 150)
            Spacer()
            Text(m.msg).font(.caption).foregroundColor(.secondary)
            Text("已選 \(m.picked.count) 項　\(bytes(m.pickedSize))").font(.callout.monospacedDigit())
            Button("清理已選") {
                running = m.conflicts()
                ask = true
            }
                .disabled(m.picked.isEmpty)
        }
        .padding(10)
        .glass(14)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}
