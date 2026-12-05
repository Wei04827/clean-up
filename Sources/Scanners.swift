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

// MARK: - 掃描

enum Scan {
    /// 每一組用一次掃描產出多個分類。深度清理不在這裡，按了才跑
    static let groups: [([Cat], () -> [Cat: [Item]])] = [
        ([.appCache, .browser, .logs], { return Scan.caches() }),
        ([.trash], { return [Cat.trash: Scan.trash()] }),
        ([.downloads], { return [Cat.downloads: Scan.downloads()] }),
        ([.video, .photo, .big, .shots, .installers, .vms], { return Scan.media() }),
        ([.creative], { return [Cat.creative: Scan.creative()] }),
        ([.music], { return [Cat.music: Scan.music()] }),
        ([.chat], { return [Cat.chat: Scan.chat()] }),
        ([.ios], { return [Cat.ios: Scan.ios()] }),
        ([.mail], { return [Cat.mail: Scan.mail()] }),
        ([.installed, .idle, .orphan], { return Scan.apps() }),
        ([.xcode, .brew, .node, .python, .devOther, .containers], { return Scan.dev() }),
        ([.agents], { return [Cat.agents: Scan.agents()] }),
        ([.login], { return [Cat.login: Scan.loginItems()] }),
        ([.snapshots], { return [Cat.snapshots: Scan.snapshots()] }),
    ]

    static func caches() -> [Cat: [Item]] {
        let browsers = ["chrome", "firefox", "mozilla", "edgemac", "brave", "thebrowser", "opera", "vivaldi"]
        let devOwned = ["homebrew", "yarn", "pip", "pypoetry"]
        var out: [Cat: [Item]] = [.appCache: [], .browser: [], .logs: []]
        for u in kids(home.appendingPathComponent("Library/Caches")) {
            let n = u.lastPathComponent
            let low = n.lowercased()
            if low.hasPrefix("com.apple.") || n.hasPrefix(".") || devOwned.contains(low) { continue }
            let s = sizeOf(u)
            if s < 1_000_000 { continue }
            let isBrowser = low == "google" || browsers.contains { low.contains($0) }
            out[isBrowser ? .browser : .appCache]?.append(Item(u, n, "~/Library/Caches", s, modDate(u), safe: true))
        }
        for u in kids(home.appendingPathComponent("Library/Logs")) {
            let n = u.lastPathComponent
            if n.hasPrefix("com.apple.") || n.hasPrefix(".") { continue }
            let s = sizeOf(u)
            if s < 100_000 { continue }
            out[.logs]?.append(Item(u, n, "~/Library/Logs", s, modDate(u), safe: true))
        }
        return out
    }

    static func trash() -> [Item] {
        var out: [Item] = []
        for u in kids(home.appendingPathComponent(".Trash")) {
            if u.lastPathComponent == ".DS_Store" { continue }
            out.append(Item(u, u.lastPathComponent, "永久刪除", sizeOf(u), modDate(u), safe: false, kind: .trashed))
        }
        // 外接硬碟各自有垃圾桶：/Volumes/<名稱>/.Trashes/<使用者編號>
        // exFAT、FAT 硬碟會留下「._檔名」影子檔，原檔刪了影子檔還在，Finder 清垃圾桶就會說「正在使用中」
        for vol in volumes() {
            let dir = vol.appendingPathComponent(".Trashes/\(getuid())")
            for u in kids(dir) {
                let n = u.lastPathComponent
                if n == ".DS_Store" || n.hasPrefix("._") { continue }
                out.append(Item(u, n, "外接硬碟「\(vol.lastPathComponent)」垃圾桶，永久刪除", sizeOf(u), modDate(u), safe: false, kind: .trashed))
            }
            // 原檔已經不在、只剩影子檔的孤兒
            for u in kids(dir) where u.lastPathComponent.hasPrefix("._") {
                let real = dir.appendingPathComponent(String(u.lastPathComponent.dropFirst(2)))
                if fm.fileExists(atPath: real.path) { continue }
                out.append(Item(u, u.lastPathComponent, "外接硬碟「\(vol.lastPathComponent)」垃圾桶的殘留影子檔", sizeOf(u), modDate(u), safe: false, kind: .trashed))
            }
        }
        return out
    }

    static func downloads() -> [Item] {
        var out: [Item] = []
        let keys: Set<URLResourceKey> = [.contentAccessDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        for u in kids(home.appendingPathComponent("Downloads"), hidden: false) {
            let r = try? u.resourceValues(forKeys: keys)
            let dates = [r?.contentAccessDate, r?.contentModificationDate, r?.addedToDirectoryDate].compactMap { $0 }
            guard let latest = dates.max() else { continue }
            let days = daysSince(latest)
            if days < 90 { continue }
            out.append(Item(u, u.lastPathComponent, "\(days) 天沒動", sizeOf(u), latest, safe: false))
        }
        return out
    }

    static func media() -> [Cat: [Item]] {
        var out: [Cat: [Item]] = [.video: [], .photo: [], .big: [], .shots: [], .installers: [], .vms: []]
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .totalFileAllocatedSizeKey,
                                      .fileAllocatedSizeKey, .contentModificationDateKey, .contentTypeKey]
        guard let e = fm.enumerator(at: home, includingPropertiesForKeys: keys,
                                    options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return out }
        let skip = [home.appendingPathComponent("Library").path, home.appendingPathComponent(".Trash").path]
        let bundles = ["photoslibrary", "fcpbundle", "imovielibrary", "logicx", "tvlibrary", "musiclibrary"]
        let vmExt = ["pvm", "utm", "vmwarevm", "vbox"]
        let packExt = ["dmg", "pkg", "iso", "ipa", "xip", "zip", "rar", "7z", "tgz", "gz", "bz2", "xz"]
        let shotNames = ["screenshot", "screen shot", "screen recording", "螢幕截圖", "截圖", "螢幕錄製", "螢幕錄影", "cleanshot", "xnip"]
        for case let f as URL in e {
            if skip.contains(f.path) { e.skipDescendants(); continue }
            guard let r = try? f.resourceValues(forKeys: Set(keys)) else { continue }
            let folder = tilde(f.deletingLastPathComponent().path)
            let ext = f.pathExtension.lowercased()
            if r.isPackage == true {
                if vmExt.contains(ext) {
                    out[.vms]?.append(Item(f, f.lastPathComponent, folder, sizeOf(f), r.contentModificationDate, safe: false))
                } else if bundles.contains(ext) {
                    let s = sizeOf(f)
                    if s >= 300_000_000 {
                        out[.big]?.append(Item(f, f.lastPathComponent, folder, s, r.contentModificationDate, safe: false))
                    }
                }
                continue
            }
            guard r.isRegularFile == true else { continue }
            let s = Int64(r.totalFileAllocatedSize ?? r.fileAllocatedSize ?? 0)
            if s == 0 { continue }
            let item = Item(f, f.lastPathComponent, folder, s, r.contentModificationDate, safe: false)
            let isMovie = r.contentType?.conforms(to: .movie) == true
            let isImage = r.contentType?.conforms(to: .image) == true
            let low = f.lastPathComponent.lowercased()
            if (isMovie || isImage) && shotNames.contains(where: { low.hasPrefix($0) }) {
                out[.shots]?.append(item)
            } else if packExt.contains(ext) {
                if s >= 5_000_000 { out[.installers]?.append(item) }
            } else if isMovie {
                if s >= 100_000_000 { out[.video]?.append(item) }
            } else if isImage {
                if s >= 10_000_000 { out[.photo]?.append(item) }
            } else if s >= 300_000_000 {
                out[.big]?.append(item)
            }
        }
        // 家目錄以外常見的虛擬機位置
        for dir in ["/Applications", "/Users/Shared/Parallels"] {
            for u in kids(URL(fileURLWithPath: dir), hidden: false) where vmExt.contains(u.pathExtension.lowercased()) {
                out[.vms]?.append(Item(u, u.lastPathComponent, dir, sizeOf(u), modDate(u), safe: false))
            }
        }
        for c in [Cat.video, .photo, .big, .shots, .installers] {
            out[c] = Array((out[c] ?? []).sorted { $0.size > $1.size }.prefix(500))
        }
        return out
    }

    static func findApps(_ dir: URL, _ depth: Int, _ out: inout [URL]) {
        for u in kids(dir, hidden: false) {
            if u.pathExtension == "app" {
                out.append(u)
            } else if depth > 0 && isDir(u) {
                let pkg = (try? u.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                if !pkg { findApps(u, depth - 1, &out) }
            }
        }
    }

    static func vendor(_ id: String) -> String {
        id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
    }

    static func apps() -> [Cat: [Item]] {
        var found: [URL] = []
        findApps(URL(fileURLWithPath: "/Applications"), 3, &found)
        findApps(home.appendingPathComponent("Applications"), 3, &found)
        let me = Bundle.main.bundlePath
        var installed: [Item] = []
        var idle: [Item] = []
        var ids: [String] = []
        let index = libIndex()
        var sizes: [String: Int64] = [:]
        for u in found where u.path != me {
            if let b = Bundle(url: u)?.bundleIdentifier { ids.append(b) }
            let used = lastUsed(u)
            let name = u.deletingPathExtension().lastPathComponent
            let body = sizeOf(u)
            var data: Int64 = 0
            for r in related(u, index) {
                if sizes[r.path] == nil { sizes[r.path] = sizeOf(r) }
                data += sizes[r.path] ?? 0
            }
            let size = body + data
            let usage = "本體 \(bytes(body))　資料 \(bytes(data))　"
            let days = used.map { daysSince($0) }
            let note = days.map { "\($0) 天前開過" } ?? "沒有使用紀錄"
            installed.append(Item(u, name, usage + note, size, used, safe: false))
            if days == nil || days! >= 180 {
                idle.append(Item(u, name, usage + (days.map { "\($0) 天沒開" } ?? "沒有使用紀錄"), size, used, safe: false))
            }
        }
        ids += NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }
        // 裝在「應用程式」以外的 App 也算還在用，避免把它們的資料當成殘留
        for u in spot("*.app") where !u.path.hasPrefix("/System/") {
            if let b = Bundle(url: u)?.bundleIdentifier { ids.append(b) }
        }
        return [.installed: installed, .idle: idle, .orphan: orphans(ids)]
    }

    /// 名稱像 bundle id、但整個廠商都沒有對應 App 的 Library 項目
    static func orphans(_ ids: [String]) -> [Item] {
        let vendors = Set(ids.map { vendor($0) })
        let spots = ["Library/Application Support", "Library/Preferences", "Library/Saved Application State",
                     "Library/HTTPStorages", "Library/WebKit", "Library/Containers", "Library/Application Scripts"]
        let strip = ["plist", "savedstate", "binarycookies"]
        var out: [Item] = []
        for spot in spots {
            for u in kids(home.appendingPathComponent(spot)) {
                var n = u.lastPathComponent
                if strip.contains(u.pathExtension.lowercased()) { n = u.deletingPathExtension().lastPathComponent }
                let low = n.lowercased()
                let parts = low.split(separator: ".")
                guard parts.count >= 3, (2...4).contains(parts[0].count),
                      parts[0].allSatisfy({ $0.isLetter }) else { continue }
                if low.hasPrefix("com.apple.") || vendors.contains(vendor(low)) { continue }
                let s = sizeOf(u)
                if s < 100_000 { continue }
                out.append(Item(u, n, "~/" + spot, s, modDate(u), safe: false))
            }
        }
        return out
    }

    static func dev() -> [Cat: [Item]] {
        let list: [(Cat, String, String, Bool)] = [
            (.xcode, "Library/Developer/Xcode/DerivedData", "編譯暫存", true),
            (.xcode, "Library/Developer/Xcode/iOS DeviceSupport", "裝置支援檔", true),
            (.xcode, "Library/Developer/CoreSimulator/Caches", "模擬器快取", true),
            (.xcode, "Library/Developer/Xcode/Archives", "封存檔", false),
            (.xcode, "Library/Developer/CoreSimulator/Devices", "模擬器裝置", false),
            (.brew, "Library/Caches/Homebrew", "Homebrew 下載快取", true),
            (.node, ".npm/_cacache", "npm 快取", true),
            (.node, "Library/Caches/Yarn", "Yarn 快取", true),
            (.node, ".bun/install/cache", "Bun 快取", true),
            (.node, "Library/pnpm/store", "pnpm 套件庫", false),
            (.devOther, ".gradle/caches", "Gradle 快取", true),
            (.devOther, ".android/cache", "Android 工具快取", true),
            (.devOther, ".cargo/registry/cache", "Cargo 快取", true),
            (.devOther, ".m2/repository", "Maven 套件庫", false),
            (.python, "Library/Caches/pip", "pip 快取", true),
            (.python, ".cache/uv", "uv 快取", true),
            (.python, "Library/Caches/pypoetry", "Poetry 快取", true),
            (.python, ".conda/pkgs", "conda 套件快取", false),
            (.python, "miniconda3/pkgs", "Miniconda 套件快取", false),
            (.python, "anaconda3/pkgs", "Anaconda 套件快取", false),
            (.python, "miniforge3/pkgs", "Miniforge 套件快取", false),
            (.containers, "Library/Containers/com.docker.docker/Data/vms", "Docker 虛擬磁碟，含所有容器與映像", false),
            (.containers, ".orbstack", "OrbStack 資料，含所有容器與機器", false),
            (.containers, ".ollama/models", "Ollama 模型", false),
            (.containers, ".cache/huggingface", "HuggingFace 模型與資料集", false),
            (.containers, ".cache/lm-studio", "LM Studio 模型", false),
            (.containers, ".lmstudio/models", "LM Studio 模型", false),
        ]
        var out: [Cat: [Item]] = [.xcode: [], .brew: [], .node: [], .python: [], .devOther: [], .containers: []]
        for (c, p, label, safe) in list {
            let u = home.appendingPathComponent(p)
            if !fm.fileExists(atPath: u.path) { continue }
            let s = sizeOf(u)
            if s < 1_000_000 { continue }
            out[c]?.append(Item(u, label, "~/" + p, s, modDate(u), safe: safe))
        }
        // ~/.cache 裡其他工具的快取，逐個列出，已經歸類的跳過
        let claimed = ["uv", "huggingface", "lm-studio"]
        for u in kids(home.appendingPathComponent(".cache")) where !claimed.contains(u.lastPathComponent) {
            let s = sizeOf(u)
            if s < 1_000_000 { continue }
            out[.devOther]?.append(Item(u, "~/.cache/" + u.lastPathComponent, "通用快取資料夾，用途看名稱判斷", s, modDate(u), safe: false))
        }
        return out
    }

    static func agents() -> [Item] {
        let dirs = [
            home.appendingPathComponent("Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchDaemons"),
        ]
        var out: [Item] = []
        for dir in dirs {
            for u in kids(dir) where u.pathExtension == "plist" {
                let d = NSDictionary(contentsOf: u)
                let prog = (d?["Program"] as? String) ?? (d?["ProgramArguments"] as? [String])?.first
                var status = "無法判讀"
                var flag = true
                if let p = prog {
                    if !fm.fileExists(atPath: p) {
                        status = "執行檔不存在，殘留項目"
                    } else {
                        (status, flag) = signer(p)
                        if p.hasPrefix("/tmp/") || p.hasPrefix("/private/tmp/") || p.contains("/.") {
                            status += "，位置異常"
                            flag = true
                        }
                    }
                }
                let note = status + "　" + (prog ?? u.path)
                out.append(Item(u, u.deletingPathExtension().lastPathComponent, note, fileSize(u), modDate(u), safe: false, flag: flag))
            }
        }
        return out
    }

    // MARK: App 相關檔案

    /// Library 裡會放 App 資料的位置。0 只比對 bundle id、1 也比對 App 名稱、2 名稱含 bundle id 就算
    static let libSpots: [(String, Int)] = [
        ("Library/Application Support", 1), ("Library/Caches", 1), ("Library/Logs", 1),
        ("Library/Preferences", 0), ("Library/Saved Application State", 0), ("Library/HTTPStorages", 0),
        ("Library/WebKit", 0), ("Library/Containers", 0), ("Library/Application Scripts", 0),
        ("Library/Cookies", 0), ("Library/Group Containers", 2), ("Library/LaunchAgents", 2),
    ]

    static func libIndex() -> [(URL, String, Int)] {
        let strip = ["plist", "savedstate", "binarycookies"]
        var out: [(URL, String, Int)] = []
        for (spot, mode) in libSpots {
            for u in kids(home.appendingPathComponent(spot)) {
                var n = u.lastPathComponent
                if strip.contains(u.pathExtension.lowercased()) { n = u.deletingPathExtension().lastPathComponent }
                out.append((u, n.lowercased(), mode))
            }
        }
        return out
    }

    /// 這個 App 在 Library 留下的檔案與資料夾
    static func related(_ app: URL, _ index: [(URL, String, Int)]) -> [URL] {
        let id = (Bundle(url: app)?.bundleIdentifier ?? "").lowercased()
        let name = app.deletingPathExtension().lastPathComponent.lowercased()
        let okID = id.contains(".") && id.count > 5
        var out: [URL] = []
        for e in index {
            var hit = false
            if okID && (e.1 == id || e.1.hasPrefix(id + ".")) { hit = true }
            if okID && e.2 == 2 && e.1.contains(id) { hit = true }
            if e.2 == 1 && name.count >= 3 && e.1 == name { hit = true }
            if hit { out.append(e.0) }
        }
        return out
    }

    /// App 的開發者團隊 ID，沒有簽署就回傳空字串
    static func team(_ app: URL) -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let c = code else { return "" }
        var info: CFDictionary?
        _ = SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        return ((info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String) ?? ""
    }

    /// 以團隊 ID 開頭的共用資料夾，同一家廠商的其他 App 可能也在用
    static func shared(_ app: URL, _ have: Set<String>) -> [URL] {
        let t = team(app)
        guard t.count >= 6 else { return [] }
        return kids(home.appendingPathComponent("Library/Group Containers")).filter {
            $0.lastPathComponent.hasPrefix(t + ".") && !have.contains($0.path)
        }
    }

    // MARK: 軟體資料

    /// 用 Spotlight 找檔名符合的項目，沒有索引的磁碟找不到
    static func spot(_ pattern: String) -> [URL] {
        shell("/usr/bin/mdfind", ["kMDItemFSName == '\(pattern)'"])
            .split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
            .filter { !$0.path.contains("/.Trash/") }
    }

    static func creative() -> [Item] {
        var out: [Item] = []
        var seen = Set<String>()
        func add(_ u: URL, _ label: String, _ safe: Bool) {
            let path = u.standardizedFileURL.path
            guard !seen.contains(path), fm.fileExists(atPath: path) else { return }
            seen.insert(path)
            let s = sizeOf(u)
            if s < 1_000_000 { return }
            out.append(Item(u, label, tilde(u.path), s, modDate(u), safe: safe))
        }
        let adobe = home.appendingPathComponent("Library/Application Support/Adobe/Common")
        add(adobe.appendingPathComponent("Media Cache Files"), "Adobe 媒體快取檔", true)
        add(adobe.appendingPathComponent("Media Cache"), "Adobe 媒體快取資料庫", true)
        add(adobe.appendingPathComponent("Peak Files"), "Adobe 音訊波形檔", true)
        // 改到外接硬碟或其他位置的快取：Adobe 的三個資料夾會放在一起，DaVinci 的 CacheClip 名稱固定
        for u in spot("Media Cache Files") {
            let dir = u.deletingLastPathComponent()
            add(u, "Adobe 媒體快取檔", true)
            if fm.fileExists(atPath: dir.appendingPathComponent("Media Cache").path) {
                add(dir.appendingPathComponent("Media Cache"), "Adobe 媒體快取資料庫", true)
            }
            if fm.fileExists(atPath: dir.appendingPathComponent("Peak Files").path) {
                add(dir.appendingPathComponent("Peak Files"), "Adobe 音訊波形檔", true)
            }
        }
        for u in spot("CacheClip") where isDir(u) {
            add(u, "DaVinci 算圖快取", true)
        }
        for root in ["Movies", "Movies/DaVinci Resolve", "DaVinci Resolve Media"] {
            let r = home.appendingPathComponent(root)
            add(r.appendingPathComponent("CacheClip"), "DaVinci 算圖快取", true)
            add(r.appendingPathComponent("ProxyMedia"), "DaVinci 代理媒體", false)
            add(r.appendingPathComponent("OptimizedMedia"), "DaVinci 最佳化媒體", false)
        }
        // CapCut 與剪映：一般版和 App Store 沙盒版位置不同
        let capRoots = [
            home.appendingPathComponent("Movies/CapCut/User Data"),
            home.appendingPathComponent("Library/Containers/com.lemon.lvoverseas/Data/Movies/CapCut/User Data"),
            home.appendingPathComponent("Movies/JianyingPro/User Data"),
            home.appendingPathComponent("Library/Containers/com.lemon.lvpro/Data/Movies/JianyingPro/User Data"),
        ]
        for r in capRoots {
            let app = r.path.contains("Jianying") ? "剪映" : "CapCut"
            add(r.appendingPathComponent("Cache"), app + " 快取", true)
            add(r.appendingPathComponent("Proxy"), app + " 代理檔", false)
        }
        // Final Cut 資料庫：預設的影片資料夾加上 Spotlight 找到的所有位置
        var libs: [URL] = []
        for u in kids(home.appendingPathComponent("Movies"), hidden: false) {
            if u.pathExtension == "fcpbundle" {
                libs.append(u)
            } else if isDir(u) && u.pathExtension.isEmpty {
                libs += kids(u, hidden: false).filter { $0.pathExtension == "fcpbundle" }
            }
        }
        libs += spot("*.fcpbundle")
        for lib in libs {
            let libName = lib.deletingPathExtension().lastPathComponent
            for ev in kids(lib, hidden: false) where isDir(ev) {
                let tag = libName + "／" + ev.lastPathComponent
                add(ev.appendingPathComponent("Render Files"), "Final Cut 算圖檔：" + tag, true)
                add(ev.appendingPathComponent("Transcoded Media"), "Final Cut 轉碼媒體：" + tag, false)
            }
        }
        // Lightroom：從編目檔找旁邊的預覽，再補掃圖片資料夾
        func lrdata(_ u: URL) {
            let smart = u.lastPathComponent.contains("Smart")
            add(u, "Lightroom " + (smart ? "智慧型預覽" : "預覽快取") + "：" + u.lastPathComponent, !smart)
        }
        for cat in spot("*.lrcat") {
            let dir = cat.deletingLastPathComponent()
            let base = cat.deletingPathExtension().lastPathComponent
            lrdata(dir.appendingPathComponent(base + " Previews.lrdata"))
            lrdata(dir.appendingPathComponent(base + " Smart Previews.lrdata"))
        }
        func lightroom(_ dir: URL, _ depth: Int) {
            for u in kids(dir, hidden: false) {
                if u.pathExtension == "lrdata" {
                    if u.lastPathComponent.contains("Previews") { lrdata(u) }
                } else if depth > 0 && isDir(u) && u.pathExtension.isEmpty {
                    lightroom(u, depth - 1)
                }
            }
        }
        lightroom(home.appendingPathComponent("Pictures"), 2)
        return out
    }

    static func music() -> [Item] {
        var out: [Item] = []
        let list: [(URL, String)] = [
            (URL(fileURLWithPath: "/Library/Application Support/GarageBand"), "GarageBand 音色庫"),
            (URL(fileURLWithPath: "/Library/Application Support/Logic"), "Logic 音色庫"),
            (URL(fileURLWithPath: "/Library/Audio/Apple Loops"), "Apple Loops 循環樂段"),
            (home.appendingPathComponent("Music/Audio Music Apps"), "Logic／GarageBand 使用者資料"),
            (home.appendingPathComponent("Documents/Native Instruments"), "Native Instruments 使用者內容"),
        ]
        for (u, label) in list where fm.fileExists(atPath: u.path) {
            let s = sizeOf(u)
            if s < 50_000_000 { continue }
            out.append(Item(u, label, tilde(u.path), s, modDate(u), safe: false))
        }
        // 廠商音色庫常裝在共用資料夾
        for u in kids(URL(fileURLWithPath: "/Users/Shared"), hidden: false) where isDir(u) && u.lastPathComponent != "Parallels" {
            let s = sizeOf(u)
            if s < 500_000_000 { continue }
            out.append(Item(u, "共用資料夾：" + u.lastPathComponent, "/Users/Shared，多半是音色庫或取樣，自己確認", s, modDate(u), safe: false))
        }
        return out
    }

    static func chat() -> [Item] {
        var out: [Item] = []
        let support = home.appendingPathComponent("Library/Application Support")
        // Discord、Notion、Teams 這類 App 把快取放在 Application Support 底下
        for app in kids(support, hidden: false) where isDir(app) {
            for sub in ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage"] {
                let u = app.appendingPathComponent(sub)
                if !fm.fileExists(atPath: u.path) { continue }
                let s = sizeOf(u)
                if s < 5_000_000 { continue }
                out.append(Item(u, app.lastPathComponent + " " + sub, tilde(u.path), s, modDate(u), safe: true))
            }
        }
        // LINE、OneDrive 這類沙盒 App 的快取在各自的容器裡
        for box in kids(home.appendingPathComponent("Library/Containers"), hidden: false) {
            let n = box.lastPathComponent
            if n.lowercased().hasPrefix("com.apple.") { continue }
            let u = box.appendingPathComponent("Data/Library/Caches")
            if !fm.fileExists(atPath: u.path) { continue }
            let s = sizeOf(u)
            if s < 20_000_000 { continue }
            out.append(Item(u, n + " 快取", tilde(u.path), s, modDate(u), safe: true))
        }
        let cloud: [(URL, String, Bool)] = [
            (home.appendingPathComponent("Dropbox/.dropbox.cache"), "Dropbox 本機快取", true),
            (support.appendingPathComponent("Google/DriveFS"), "Google Drive 本機快取與離線檔，刪了要重新登入同步", false),
        ]
        for (u, label, safe) in cloud where fm.fileExists(atPath: u.path) {
            let s = sizeOf(u)
            if s < 5_000_000 { continue }
            out.append(Item(u, label, tilde(u.path), s, modDate(u), safe: safe))
        }
        return out
    }

    static func ios() -> [Item] {
        var out: [Item] = []
        let backups = home.appendingPathComponent("Library/Application Support/MobileSync/Backup")
        for u in kids(backups, hidden: false) where isDir(u) {
            let info = NSDictionary(contentsOf: u.appendingPathComponent("Info.plist"))
            let device = (info?["Device Name"] as? String) ?? u.lastPathComponent
            let model = (info?["Product Name"] as? String) ?? "裝置備份"
            let date = (info?["Last Backup Date"] as? Date) ?? modDate(u)
            out.append(Item(u, "備份：" + device, model, sizeOf(u), date, safe: false))
        }
        for dir in ["Library/iTunes/iPhone Software Updates", "Library/iTunes/iPad Software Updates"] {
            for u in kids(home.appendingPathComponent(dir), hidden: false) {
                out.append(Item(u, u.lastPathComponent, "韌體更新檔，需要時會重新下載", sizeOf(u), modDate(u), safe: true))
            }
        }
        return out
    }

    static func mail() -> [Item] {
        let dir = home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        var out: [Item] = []
        for u in kids(dir, hidden: false) {
            let s = sizeOf(u)
            if s == 0 { continue }
            let inner = kids(u, hidden: false).first
            let name = inner?.lastPathComponent ?? u.lastPathComponent
            out.append(Item(inner ?? u, name, "附件的本機副本", s, modDate(u), safe: true))
        }
        return out
    }

    static func loginItems() -> [Item] {
        let out = shell("/usr/bin/osascript", ["-e", "tell application \"System Events\" to get the path of every login item"])
        let paths = out.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ", ").filter { $0.hasPrefix("/") }
        return paths.map { p -> Item in
            let u = URL(fileURLWithPath: p)
            return Item(u, u.deletingPathExtension().lastPathComponent, tilde(p), 0, nil, safe: false, kind: .info)
        }
    }

    static func snapshots() -> [Item] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let lines = shell("/usr/bin/tmutil", ["listlocalsnapshots", "/"]).split(separator: "\n")
        return lines.compactMap { line -> Item? in
            let s = String(line).trimmingCharacters(in: .whitespaces)
            guard s.hasPrefix("com.apple.TimeMachine."), s.hasSuffix(".local") else { return nil }
            let d = String(s.dropFirst(22).dropLast(6))
            guard !d.isEmpty, d.allSatisfy({ $0.isNumber || $0 == "-" }) else { return nil }
            return Item(URL(fileURLWithPath: "/"), d, "Time Machine 本機快照，大小無法單獨計算", 0, f.date(from: d), safe: false, kind: .snapshot)
        }
    }

    // MARK: 深度清理

    /// 走過家目錄的一般檔案，跳過 Library、垃圾桶、各種整包的套件
    /// 開發專案的結構資料夾，裡面的相同檔案通常是各專案各自需要的
    static let devDirs: Set<String> = [".git", "node_modules", "Pods", "venv", ".venv", "DerivedData",
                                       ".build", "build", "dist", "target", "vendor", "Carthage", "__pycache__"]

    static func walkHome(_ keys: [URLResourceKey], skipDev: Bool = false, _ visit: (URL, URLResourceValues) -> Void) {
        let all = keys + [.isRegularFileKey, .isPackageKey]
        guard let e = fm.enumerator(at: home, includingPropertiesForKeys: all,
                                    options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return }
        let skip = [home.appendingPathComponent("Library").path, home.appendingPathComponent(".Trash").path]
        for case let f as URL in e {
            if skip.contains(f.path) { e.skipDescendants(); continue }
            if skipDev && devDirs.contains(f.lastPathComponent) { e.skipDescendants(); continue }
            guard let r = try? f.resourceValues(forKeys: Set(all)), r.isRegularFile == true else { continue }
            visit(f, r)
        }
    }

    /// full 讀整個檔案；否則只讀頭、中、尾各 1 MB
    static func digest(_ u: URL, _ size: Int, full: Bool) -> String? {
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        let chunk = 1 << 20
        if full {
            var more = true
            while more {
                autoreleasepool {
                    if let d = try? h.read(upToCount: chunk), !d.isEmpty {
                        sha.update(data: d)
                    } else {
                        more = false
                    }
                }
            }
        } else {
            for off in [0, max(0, size / 2 - chunk / 2), max(0, size - chunk)] {
                try? h.seek(toOffset: UInt64(off))
                if let d = try? h.read(upToCount: chunk) { sha.update(data: d) }
            }
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func dups(_ say: (String) -> Void) -> [Item] {
        typealias F = (URL, Date?)
        var bySize: [Int: [F]] = [:]
        say("列出檔案")
        let skipDev = UserDefaults.standard.bool(forKey: "dupSkipDev")
        // 配置大小為 0 的是 iCloud 佔位檔，不讀，讀了會觸發下載
        walkHome([.fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey], skipDev: skipDev) { f, r in
            guard let s = r.fileSize, s >= 1_000_000, (r.totalFileAllocatedSize ?? 0) > 0 else { return }
            bySize[s, default: []].append((f, r.contentModificationDate))
        }
        // 硬連結指向同一個實體檔案，刪掉其中一個不會釋放空間，同一個 inode 只留一筆
        for (s, files) in bySize where files.count > 1 {
            var seen = Set<String>()
            bySize[s] = files.filter { f in
                guard let k = inode(f.0) else { return true }
                return seen.insert(k).inserted
            }
        }
        let cands = bySize.filter { $0.value.count > 1 }
        let total = cands.reduce(0) { $0 + $1.value.count }
        var out: [Item] = []
        var gid = 0
        var done = 0
        // 第一關：頭、中、尾抽樣，快速淘汰
        var stage: [(Int, [F])] = []
        for (size, files) in cands {
            var quick: [String: [F]] = [:]
            for f in files {
                done += 1
                if done % 50 == 0 { say("快速比對 \(done)／\(total)") }
                if let h = digest(f.0, size, full: false) { quick[h, default: []].append(f) }
            }
            for (_, same) in quick where same.count > 1 { stage.append((size, same)) }
        }
        // 第二關：剩下的候選讀完整個檔案，不管多大
        let verify = stage.reduce(Int64(0)) { $0 + Int64($1.0) * Int64($1.1.count) }
        var read: Int64 = 0
        for (size, same) in stage {
            var exact: [String: [F]] = [:]
            for f in same {
                say("完整驗證 \(bytes(read))／\(bytes(verify))")
                if let h = digest(f.0, size, full: true) { exact[h, default: []].append(f) }
                read += Int64(size)
            }
            for (_, g) in exact where g.count > 1 {
                gid += 1
                // APFS 複製檔跟原檔共用磁碟區塊，大小改成刪掉後真正能釋放的量
                var rows: [Item] = []
                for f in g {
                    var real = Int64(size)
                    var note = tilde(f.0.deletingLastPathComponent().path)
                    if let p = privateSize(f.0), p < real {
                        real = p
                        note += "　APFS 複製檔，刪了只釋放 \(bytes(p))"
                    }
                    rows.append(Item(f.0, f.0.lastPathComponent, note, real, f.1, safe: false, group: gid))
                }
                // 整組幾乎都是共用區塊，刪了也省不到空間，不列
                let gain = rows.reduce(Int64(0)) { $0 + $1.size } - (rows.map { $0.size }.max() ?? 0)
                if gain >= 1_000_000 { out += rows }
            }
        }
        return out
    }

    /// 9x8 灰階縮圖的差異雜湊
    static func dhash(_ u: URL) -> UInt64? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        let opt: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opt as CFDictionary) else { return nil }
        var px = [UInt8](repeating: 0, count: 72)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard ok else { return nil }
        var h: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                h <<= 1
                if px[y * 9 + x] > px[y * 9 + x + 1] { h |= 1 }
            }
        }
        return h
    }

    /// Vision 的影像特徵，用縮圖算，不解碼原始大圖
    static func feature(_ u: URL) -> VNFeaturePrintObservation? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        let opt: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opt as CFDictionary) else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        if #available(macOS 14.0, *) { req.revision = VNGenerateImageFeaturePrintRequestRevision2 }
        do {
            try VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        } catch {
            return nil
        }
        return req.results?.first
    }

    /// 特徵距離門檻。設定裡的寬鬆度 0 到 1，新舊兩版特徵的距離尺度不同
    static func limit() -> Float {
        let x = UserDefaults.standard.double(forKey: "simLoose")
        if #available(macOS 14.0, *) { return Float(0.25 + 0.4 * x) }
        return Float(6 + 14 * x)
    }

    static func similar(_ say: (String) -> Void) -> [Item] {
        var files: [(URL, Int64, Date?)] = []
        say("列出圖片")
        walkHome([.totalFileAllocatedSizeKey, .contentModificationDateKey, .contentTypeKey]) { f, r in
            guard let t = r.contentType, t.conforms(to: .image),
                  let s = r.totalFileAllocatedSize, s >= 200_000 else { return }
            files.append((f, Int64(s), r.contentModificationDate))
        }
        if files.count > 15000 {
            files = Array(files.sorted { $0.1 > $1.1 }.prefix(15000))
        }
        let n = files.count
        if n < 2 { return [] }
        say("分析 \(n) 張圖片")
        let urls = files.map { $0.0 }
        var hashes = [UInt64](repeating: 0, count: n)
        hashes.withUnsafeMutableBufferPointer { p in
            let base = p
            DispatchQueue.concurrentPerform(iterations: n) { i in
                base[i] = dhash(urls[i]) ?? 0
            }
        }
        say("篩選候選")
        var pairs: [(Int, Int)] = []
        var i = 0
        while i < n && pairs.count < 200_000 {
            let a = hashes[i]
            if a != 0 && a != UInt64.max {
                var j = i + 1
                while j < n {
                    let b = hashes[j]
                    if b != 0 && b != UInt64.max && (a ^ b).nonzeroBitCount <= 12 { pairs.append((i, j)) }
                    j += 1
                }
            }
            i += 1
        }
        if pairs.isEmpty { return [] }
        let need = Array(Set(pairs.flatMap { [$0.0, $0.1] }))
        say("確認 \(need.count) 張候選圖片")
        var prints = [VNFeaturePrintObservation?](repeating: nil, count: n)
        prints.withUnsafeMutableBufferPointer { p in
            let base = p
            DispatchQueue.concurrentPerform(iterations: need.count) { k in
                autoreleasepool { base[need[k]] = feature(urls[need[k]]) }
            }
        }
        let lim = limit()
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r {
                parent[r] = parent[parent[r]]
                r = parent[r]
            }
            return r
        }
        var linked = Set<Int>()
        for (a, b) in pairs {
            guard let fa = prints[a], let fb = prints[b] else { continue }
            var d: Float = 0
            guard (try? fa.computeDistance(&d, to: fb)) != nil, d <= lim else { continue }
            linked.insert(a)
            linked.insert(b)
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }
        var groups: [Int: [Int]] = [:]
        for k in linked {
            groups[find(k), default: []].append(k)
        }
        var out: [Item] = []
        var gid = 0
        for (_, idx) in groups where idx.count > 1 {
            gid += 1
            for k in idx {
                let f = files[k]
                out.append(Item(f.0, f.0.lastPathComponent, tilde(f.0.deletingLastPathComponent().path), f.1, f.2, safe: false, group: gid))
            }
        }
        return out
    }
}
