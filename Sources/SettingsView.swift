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

// MARK: - 紀錄與設定

struct HistoryView: View {
    @ObservedObject var m = Model.shared

    var body: some View {
        let sum: Int64 = m.history.reduce(0) { $0 + $1.bytes }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("清理紀錄").font(.title3.bold())
                        Text("累計 \(m.history.count) 次，共 \(bytes(sum))")
                            .font(.callout)
                            .foregroundColor(.secondary)
                    }
                }
                Card {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if m.history.isEmpty { Text("還沒有紀錄").foregroundColor(.secondary) }
                        ForEach(m.history) { r in
                            HStack {
                                Text(timeFormat.string(from: r.date)).font(.callout.monospacedDigit())
                                Text(r.auto ? "自動" : "手動").font(.caption).foregroundColor(.secondary)
                                Spacer()
                                Text("\(r.count) 項").foregroundColor(.secondary)
                                Text(bytes(r.bytes)).font(.callout.monospacedDigit()).frame(width: 100, alignment: .trailing)
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

/// 選單列圖案：自訂圖片縮到 18 點高
func barIcon(_ path: String, _ template: Bool) -> NSImage? {
    guard !path.isEmpty, let src = NSImage(contentsOfFile: path), src.size.height > 0 else { return nil }
    let h: CGFloat = 18
    let w = max(1, src.size.width * h / src.size.height)
    let out = NSImage(size: NSSize(width: w, height: h))
    out.lockFocus()
    src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    out.unlockFocus()
    out.isTemplate = template
    return out
}

struct SettingsView: View {
    @ObservedObject var m = Model.shared
    @AppStorage("showBar") var showBar = true
    @AppStorage("barSymbol") var sym = "internaldrive"
    @AppStorage("barImage") var img = ""
    @AppStorage("barTemplate") var tmpl = true
    @AppStorage("barText") var text = true
    @AppStorage("lowGB") var lowGB = 20.0
    @AppStorage("auto") var auto = false
    @State var login = SMAppService.mainApp.status == .enabled
    @State var err = ""

    let symbols = ["internaldrive", "externaldrive", "opticaldiscdrive", "trash", "sparkles", "bolt",
                   "leaf", "drop", "flame", "star", "heart", "moon", "circle.hexagongrid", "chart.pie",
                   "gauge", "paintbrush", "wand.and.stars", "shippingbox"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card { barCard }
                Card { autoCard }
                Card { ignoreCard }
            }
            .padding(16)
        }
    }

    var barCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("選單列").font(.title3.bold())
            Toggle("在選單列顯示", isOn: $showBar)
            Toggle("顯示剩餘空間數字", isOn: $text)
            Text("圖案").font(.callout).foregroundColor(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 9), alignment: .leading, spacing: 6) {
                ForEach(symbols, id: \.self) { s in
                    symbolButton(s)
                }
            }
            HStack {
                Button("選自己的圖片…") { pickImage() }
                if !img.isEmpty {
                    if let i = barIcon(img, tmpl) { Image(nsImage: i) }
                    Button("改回內建圖案") { img = "" }
                }
            }
            Toggle("自訂圖片用單色顯示（跟著選單列深淺變色）", isOn: $tmpl)
            Text("單色模式只看圖片的透明度，適合去背的 PNG。關掉會顯示原本的顏色。")
                .font(.caption)
                .foregroundColor(.secondary)
            Divider()
            Stepper(lowGB > 0 ? "可用空間低於 \(Int(lowGB)) GB 時提醒" : "不提醒空間不足",
                    value: $lowGB, in: 0...500, step: 5)
        }
    }

    func symbolButton(_ s: String) -> some View {
        let picked = img.isEmpty && sym == s
        return Button {
            sym = s
            img = ""
        } label: {
            Image(systemName: s)
                .frame(width: 34, height: 30)
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(picked ? Color.accentColor.opacity(0.3) : Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    var autoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自動").font(.title3.bold())
            Toggle("登入時啟動 Clean UP", isOn: Binding(get: { login }, set: { v in setLogin(v) }))
            if !err.isEmpty { Text(err).font(.caption).foregroundColor(.orange) }
            Toggle("每週自動清理「可放心刪」的項目", isOn: Binding(get: { auto }, set: { v in
                auto = v
                if v { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastAuto") }
            }))
            Text("只在 Clean UP 開著的時候執行，所以要搭配登入時啟動。項目會移到垃圾桶，不會動垃圾桶裡原有的東西。第一次在開啟後一週執行。")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    func setLogin(_ v: Bool) {
        do {
            if v {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            login = v
            err = ""
        } catch {
            err = "設定失敗。把 Clean UP 移到「應用程式」資料夾後再試。"
        }
    }

    var ignoreCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("忽略清單").font(.title3.bold())
            Text("在任何清單上按右鍵選「不再列出」，項目就會出現在這裡。")
                .font(.caption)
                .foregroundColor(.secondary)
            if m.ignored.isEmpty { Text("目前沒有").foregroundColor(.secondary) }
            ForEach(m.ignored, id: \.self) { p in
                HStack {
                    Text(tilde(p)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("移除") { m.unignore(p) }.controlSize(.small)
                }
            }
        }
    }

    func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let src = panel.url else { return }
        let dst = supportDir.appendingPathComponent("bar-\(Int(Date().timeIntervalSince1970)).\(src.pathExtension)")
        do {
            try fm.copyItem(at: src, to: dst)
            img = dst.path
        } catch {
            err = "圖片複製失敗"
        }
    }
}
