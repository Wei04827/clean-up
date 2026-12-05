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

// MARK: - 資料

enum Kind { case file, trashed, snapshot, info }

struct Item: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let note: String
    let size: Int64
    let date: Date?
    let safe: Bool
    let kind: Kind
    let flag: Bool
    let group: Int
    var on: Bool

    init(_ url: URL, _ name: String, _ note: String, _ size: Int64, _ date: Date?,
         safe: Bool, kind: Kind = .file, flag: Bool = false, group: Int = 0) {
        self.url = url
        self.name = name
        self.note = note
        self.size = size
        self.date = date
        self.safe = safe
        self.kind = kind
        self.flag = flag
        self.group = group
        self.on = safe
    }
}

struct Rec: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let count: Int
    let bytes: Int64
    let auto: Bool
}

/// 完整移除或重置一個 App 的待確認內容
struct Job: Identifiable {
    let id = UUID()
    let name: String
    let reset: Bool
    let running: Bool
    var files: [Item]
}

enum Cat: Int, CaseIterable, Identifiable {
    case appCache, browser, logs, trash, downloads
    case video, photo, big
    case dup, similar
    case installed, idle, orphan
    case xcode, brew, node, devOther
    case agents, login, snapshots
    case chat, mail, creative, music, shots, installers, vms, ios
    case python, containers

    var id: Cat { self }

    static let sections: [(String, [Cat])] = [
        ("清理", [.appCache, .browser, .chat, .logs, .mail, .trash, .downloads]),
        ("創作軟體", [.creative, .music]),
        ("媒體與大檔案", [.video, .photo, .shots, .installers, .vms, .big]),
        ("深度清理", [.dup, .similar]),
        ("軟體", [.installed, .idle, .orphan]),
        ("開發", [.xcode, .brew, .node, .python, .devOther, .containers]),
        ("系統與裝置", [.ios, .agents, .login, .snapshots]),
    ]

    var title: String {
        switch self {
        case .chat: return "通訊與雲端快取"
        case .mail: return "郵件附件"
        case .creative: return "影音創作快取"
        case .music: return "音樂製作資源"
        case .shots: return "截圖與螢幕錄影"
        case .installers: return "安裝檔與壓縮檔"
        case .vms: return "虛擬機"
        case .ios: return "iPhone 備份與韌體"
        case .python: return "Python 快取"
        case .containers: return "容器與 AI 模型"
        case .appCache: return "應用程式快取"
        case .browser: return "瀏覽器快取"
        case .logs: return "記錄檔"
        case .trash: return "垃圾桶"
        case .downloads: return "下載舊檔"
        case .video: return "影片"
        case .photo: return "照片與圖片"
        case .big: return "其他大檔案"
        case .dup: return "重複檔案"
        case .similar: return "相似照片"
        case .installed: return "已安裝軟體"
        case .idle: return "閒置軟體"
        case .orphan: return "殘留檔案"
        case .xcode: return "Xcode 垃圾"
        case .brew: return "Homebrew 快取"
        case .node: return "Node 快取"
        case .devOther: return "其他開發快取"
        case .agents: return "背景啟動項"
        case .login: return "登入項目"
        case .snapshots: return "本機快照"
        }
    }

    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right"
        case .mail: return "envelope"
        case .creative: return "paintpalette"
        case .music: return "music.note"
        case .shots: return "camera.viewfinder"
        case .installers: return "archivebox"
        case .vms: return "desktopcomputer"
        case .ios: return "iphone"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .containers: return "cube.box"
        case .appCache: return "internaldrive"
        case .browser: return "globe"
        case .logs: return "doc.text"
        case .trash: return "trash"
        case .downloads: return "arrow.down.circle"
        case .video: return "film"
        case .photo: return "photo"
        case .big: return "doc"
        case .dup: return "doc.on.doc"
        case .similar: return "photo.on.rectangle"
        case .installed: return "square.grid.2x2"
        case .idle: return "moon.zzz"
        case .orphan: return "questionmark.folder"
        case .xcode: return "hammer"
        case .brew: return "cup.and.saucer"
        case .node: return "shippingbox"
        case .devOther: return "wrench.and.screwdriver"
        case .agents: return "shield"
        case .login: return "power"
        case .snapshots: return "clock.arrow.circlepath"
        }
    }

    var color: Color {
        switch self {
        case .chat: return .green
        case .mail: return .blue
        case .creative: return .purple
        case .music: return .pink
        case .shots: return .teal
        case .installers: return .brown
        case .vms: return .indigo
        case .ios: return .gray
        case .python: return .yellow
        case .containers: return .cyan
        case .appCache: return .blue
        case .browser: return .cyan
        case .logs: return .brown
        case .trash: return .red
        case .downloads: return .teal
        case .video: return .pink
        case .photo: return .yellow
        case .big: return .orange
        case .dup: return .indigo
        case .similar: return .pink
        case .installed: return .purple
        case .idle: return .indigo
        case .orphan: return .gray
        case .xcode: return .blue
        case .brew: return .mint
        case .node: return .green
        case .devOther: return .purple
        case .agents: return .red
        case .login: return .orange
        case .snapshots: return .teal
        }
    }

    var hint: String {
        switch self {
        case .chat: return "LINE、Discord、Teams 這類 App 放在快取資料夾以外的暫存，還有 Dropbox、Google Drive 的本機快取。不含聊天紀錄。"
        case .mail: return "郵件 App 打開附件時存在本機的副本。原信和附件還在信箱裡。"
        case .creative: return "Adobe 媒體快取、DaVinci 算圖快取、CapCut 與剪映快取、Final Cut 算圖檔、Lightroom 預覽。Final Cut 圖庫和 Lightroom 編目檔用 Spotlight 找，有建索引的外接硬碟也找得到。綠色區刪掉後軟體會重算，開專案會慢一次。橘色區是代理檔與轉碼檔，重做要時間。"
        case .music: return "Logic、GarageBand、Native Instruments 的音色庫與取樣。很大，但刪了要重新下載安裝，專案可能缺音色。"
        case .shots: return "檔名看起來是螢幕截圖或螢幕錄影的檔案。"
        case .installers: return "家目錄裡 5 MB 以上的 dmg、pkg、iso、ipa 和壓縮檔。裝完或解壓縮後通常就沒用了。"
        case .vms: return "Parallels、UTM 等虛擬機。刪掉等於整台虛擬電腦消失，裡面的檔案一起沒有。"
        case .python: return "pip、uv、Poetry 的下載快取，以及 conda 的套件快取。conda 環境可能共用套件檔，刪了不一定能釋放全部空間。"
        case .containers: return "Docker、OrbStack 的虛擬磁碟，Ollama、HuggingFace、LM Studio 下載的模型。刪了容器、映像或模型都要重新下載建立。"
        case .ios: return "iPhone 和 iPad 在這台 Mac 上的備份，以及下載過的韌體更新檔。備份刪了就沒有，先確認 iCloud 有備份。"
        case .appCache: return "App 自己產生的快取，刪掉後會重建。Apple 系統快取不列入。"
        case .browser: return "Chrome、Firefox、Edge 等瀏覽器的快取。不含書籤、密碼、登入狀態。"
        case .logs: return "App 留下的記錄檔。"
        case .trash: return "垃圾桶內容會永久刪除，救不回來。預設不勾選，要清自己勾。也會列出插著的外接硬碟垃圾桶；exFAT 硬碟留下的「._」影子檔會一起清掉，Finder 說「正在使用中」清不掉的就是這種。"
        case .downloads: return "下載資料夾裡 90 天沒動過的項目。"
        case .video: return "家目錄裡 100 MB 以上的影片。點一下可在右邊預覽。"
        case .photo: return "家目錄裡 10 MB 以上的圖片。點一下可在右邊預覽。照片圖庫內部的檔案不列入。"
        case .big: return "家目錄裡 300 MB 以上、非影片也非圖片的檔案，包含虛擬機與圖庫整包。"
        case .dup: return "內容完全相同的檔案，1 MB 以上才比對。先抽樣頭、中、尾快速淘汰，剩下的候選讀完整個檔案驗證，不會誤判。大檔案多的話驗證要比較久。"
        case .similar: return "畫面幾乎一樣的圖片，例如連拍或重複匯入。先用縮圖雜湊找候選，再用系統內建的 Vision 影像特徵確認。右上角滑桿調寬嚴，調完重新掃描。刪之前點開預覽確認。"
        case .installed: return "所有已安裝的 App。大小是本體加上它在 Library 的資料，日期是最後開啟日。勾選清理只移除本體；要連資料一起刪按「移除」，只清資料按右鍵選「重置」。也可以把 App 從 Finder 拖進視窗。"
        case .idle: return "180 天以上沒開過，或沒有使用紀錄的 App。"
        case .orphan: return "Library 裡找不到對應 App 的設定與資料。用名稱比對，可能誤判，刪之前自己確認。"
        case .xcode: return "Xcode 編譯暫存、裝置支援檔、模擬器資料。"
        case .brew: return "Homebrew 下載的安裝檔快取。"
        case .node: return "npm、Yarn、pnpm、Bun 的套件快取。"
        case .devOther: return "Gradle、Maven、Android、Cargo 等工具的快取，以及 ~/.cache 裡其他工具的資料夾。"
        case .agents: return "開機自動執行的背景項目。不是防毒掃描，只檢查簽章。橘字代表未簽署、簽章異常或執行檔不見。"
        case .login: return "登入時自動開啟的 App。只列得出「登入時打開」那一區，背景執行的項目系統不開放讀取。要移除請到系統設定。"
        case .snapshots: return "Time Machine 留在這台 Mac 上的快照。系統空間不足時會自己刪。手動刪除要輸入管理員密碼，刪了就沒有。"
        }
    }

    /// 清單顯示實際縮圖
    var thumbs: Bool {
        switch self {
        case .video, .photo, .big, .downloads, .trash, .dup, .similar, .shots, .mail: return true
        default: return false
        }
    }
    /// 深度清理：不自動掃，按了才跑，結果分組顯示
    var deep: Bool { self == .dup || self == .similar }
    /// 側欄只顯示數量
    var countOnly: Bool {
        switch self {
        case .agents, .installed, .login, .snapshots: return true
        default: return false
        }
    }
    /// 計入總覽的可清理總數（排除會重複計算或不佔空間的分類）
    var counted: Bool { !countOnly && !deep }
}

enum Page: Hashable {
    case overview, cat(Cat), map, history, settings
}

enum SortKey: String, CaseIterable, Identifiable {
    case size, date, name
    var id: SortKey { self }
    var title: String {
        switch self {
        case .size: return "依大小"
        case .date: return "依日期"
        case .name: return "依名稱"
        }
    }
}
