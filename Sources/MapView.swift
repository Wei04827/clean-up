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

// MARK: - 空間地圖

struct MapRow: Identifiable {
    let url: URL
    let name: String
    let dir: Bool
    var size: Int64          // -1 代表還在算
    var id: URL { url }
}

final class MapModel: ObservableObject {
    static let shared = MapModel()

    @Published var path = home
    @Published var rows: [MapRow] = []
    @Published var cursor: URL? = nil
    var cache: [String: Int64] = [:]
    let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .utility
        return q
    }()

    var sorted: [MapRow] { rows.sorted { $0.size > $1.size } }

    func load(_ u: URL) {
        queue.cancelAllOperations()
        let from = path
        path = u
        rows = kids(u).map { MapRow(url: $0, name: $0.lastPathComponent, dir: isDir($0), size: cache[$0.path] ?? -1) }
        // 往上一層時，游標停在剛剛離開的資料夾
        cursor = rows.contains { $0.url == from } ? from : nil
        for r in rows where r.size < 0 {
            let k = r.url
            queue.addOperation {
                let s = sizeOf(k)
                DispatchQueue.main.async {
                    self.cache[k.path] = s
                    if let i = self.rows.firstIndex(where: { $0.url == k }) { self.rows[i].size = s }
                }
            }
        }
    }

    func up() {
        if path.path != "/" { load(path.deletingLastPathComponent()) }
    }

    func open(_ r: MapRow) {
        cursor = r.url
        if r.dir {
            Model.shared.preview = nil
            load(r.url)
        } else if isLocal(r.url) {
            Model.shared.preview = Item(r.url, r.name, tilde(path.path), max(0, r.size), modDate(r.url), safe: false)
        }
    }

    func trash(_ r: MapRow) {
        let size = max(0, r.size)
        let list = sorted
        let i = list.firstIndex { $0.url == r.url }
        let next: URL? = i.flatMap { $0 + 1 < list.count ? list[$0 + 1].url : ($0 > 0 ? list[$0 - 1].url : nil) }
        NSWorkspace.shared.recycle([r.url]) { _, err in
            DispatchQueue.main.async {
                if err == nil {
                    Model.shared.record(1, size, auto: false)
                    self.cache[r.url.path] = nil
                    self.cache[self.path.path] = nil
                }
                Model.shared.preview = nil
                self.load(self.path)
                self.cursor = next
            }
        }
    }

    /// ↑↓ 換列、→ 或 Return 進資料夾、← 回上一層、空白鍵預覽、⌘Return 在 Finder 顯示、⌘⌫ 移到垃圾桶
    func key(_ e: NSEvent, cmd: Bool) -> Bool {
        let list = sorted
        let i = list.firstIndex { $0.url == cursor }
        if cmd {
            guard let i = i else { return false }
            if e.keyCode == 36 {
                NSWorkspace.shared.activateFileViewerSelecting([list[i].url])
                return true
            }
            if e.keyCode == 51 {
                trash(list[i])
                return true
            }
            return false
        }
        switch e.keyCode {
        case 125, 126:
            if list.isEmpty { return false }
            var n = 0
            if let i = i { n = e.keyCode == 125 ? min(i + 1, list.count - 1) : max(i - 1, 0) }
            cursor = list[n].url
            if Model.shared.preview != nil {
                Model.shared.preview = nil
                if !list[n].dir { open(list[n]) }
            }
            return true
        case 123:
            Model.shared.preview = nil
            up()
            return true
        case 124, 36:
            guard let i = i, list[i].dir else { return false }
            open(list[i])
            return true
        case 49:
            if Model.shared.preview != nil {
                Model.shared.preview = nil
            } else if let i = i, !list[i].dir {
                open(list[i])
            }
            return true
        default:
            return false
        }
    }
}

struct MapView: View {
    @ObservedObject var map = MapModel.shared

    var body: some View {
        let list = map.sorted
        let top = max(1, list.first?.size ?? 1)
        let total = list.reduce(Int64(0)) { $0 + max(0, $1.size) }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("空間地圖").font(.title3.bold())
                            Text("點資料夾往下看，點檔案在右邊預覽。右鍵可移到垃圾桶。")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("↑↓ 換列　→ 或 Return 進入　← 上一層　空白鍵預覽　⌘Return 在 Finder 顯示　⌘⌫ 移到垃圾桶")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            HStack {
                                Button { map.up() } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .disabled(map.path.path == "/")
                                Button("家目錄") { map.load(home) }
                                Text(tilde(map.path.path)).lineLimit(1).truncationMode(.head)
                                Spacer()
                                Text(bytes(total)).font(.callout.monospacedDigit())
                            }
                        }
                    }
                    Card {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if list.isEmpty { Text("空的，或沒有讀取權限").foregroundColor(.secondary) }
                            ForEach(list) { r in
                                row(r, top)
                                Divider()
                            }
                        }
                    }
                }
                .padding(16)
            }
            .onReceive(map.$cursor) { u in
                if let u = u { proxy.scrollTo(u) }
            }
        }
        .onAppear { if map.rows.isEmpty { map.load(home) } }
    }

    func row(_ r: MapRow, _ top: Int64) -> some View {
        let frac = CGFloat(max(0, r.size)) / CGFloat(top)
        let on = map.cursor == r.url
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: r.url.path))
                .resizable()
                .frame(width: 24, height: 24)
            Text(r.name).lineLimit(1).frame(width: 220, alignment: .leading)
            GeometryReader { g in
                Capsule()
                    .fill(r.dir ? Color.accentColor : Color.secondary)
                    .frame(width: max(2, g.size.width * frac))
            }
            .frame(height: 8)
            if r.size < 0 {
                ProgressView().controlSize(.small).frame(width: 90, alignment: .trailing)
            } else {
                Text(bytes(r.size)).font(.callout.monospacedDigit()).frame(width: 90, alignment: .trailing)
            }
            Image(systemName: "chevron.right").foregroundColor(.secondary).opacity(r.dir ? 1 : 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.15) : Color.clear))
        .contentShape(Rectangle())
        .id(r.url)
        .onTapGesture {
            NSApp.keyWindow?.makeFirstResponder(nil)
            map.open(r)
        }
        .contextMenu {
            if !r.dir { Button("預覽") { map.open(r) } }
            Button("在 Finder 顯示") { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }
            Button("移到垃圾桶") { map.trash(r) }
        }
    }
}
