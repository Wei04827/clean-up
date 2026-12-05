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

// MARK: - 移除 App 的確認視窗、趨勢圖

struct JobSheet: View {
    @State var job: Job
    @ObservedObject var m = Model.shared

    var body: some View {
        let chosen = job.files.filter { $0.on }
        let sum: Int64 = chosen.reduce(0) { $0 + $1.size }
        return VStack(alignment: .leading, spacing: 10) {
            Text((job.reset ? "重置 " : "完整移除 ") + job.name).font(.title3.bold())
            Text(job.reset ? "保留 App 本體，只移除設定與資料。下次開啟會像剛安裝一樣。" : "App 本體和它在 Library 的資料一起移到垃圾桶。")
                .font(.caption)
                .foregroundColor(.secondary)
            if job.running {
                Text("這個 App 正在執行。先結束它再移除，不然資料可能被寫回來。")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
            if job.files.isEmpty { Text("找不到相關檔案").foregroundColor(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(job.files.indices, id: \.self) { i in
                        fileRow(i)
                        Divider()
                    }
                }
            }
            HStack {
                Text("已選 \(chosen.count) 項　\(bytes(sum))").font(.callout.monospacedDigit())
                Spacer()
                Button("取消") { m.job = nil }.keyboardShortcut(.cancelAction)
                Button("移到垃圾桶") {
                    m.job = nil
                    m.remove(chosen)
                }
                .disabled(chosen.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 600, height: 480)
    }

    func fileRow(_ i: Int) -> some View {
        let it = job.files[i]
        return HStack(spacing: 10) {
            Toggle("", isOn: $job.files[i].on).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: it.url.path))
                .resizable()
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.name).lineLimit(1).truncationMode(.middle)
                Text(it.note).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(bytes(it.size)).font(.callout.monospacedDigit())
        }
        .padding(.vertical, 5)
    }
}

/// 可用空間的變化曲線
struct Trend: View {
    let pts: [[Double]]

    var body: some View {
        let v = pts.map { $0.count > 1 ? $0[1] : 0 }
        let lo = v.min() ?? 0
        let hi = v.max() ?? 1
        let span = max(hi - lo, 1)
        let first = Date(timeIntervalSince1970: pts.first?.first ?? 0)
        let last = Date(timeIntervalSince1970: pts.last?.first ?? 0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("可用空間趨勢").font(.headline)
                Spacer()
                Text("最低 \(bytes(Int64(lo)))　最高 \(bytes(Int64(hi)))").font(.caption).foregroundColor(.secondary)
            }
            if v.count < 2 {
                Text("每天記一筆，明天開始有曲線。").font(.caption).foregroundColor(.secondary)
            } else {
                GeometryReader { g in
                    Path { p in
                        for (i, y) in v.enumerated() {
                            let x = g.size.width * CGFloat(i) / CGFloat(v.count - 1)
                            let yy = g.size.height * (1 - CGFloat((y - lo) / span))
                            if i == 0 {
                                p.move(to: CGPoint(x: x, y: yy))
                            } else {
                                p.addLine(to: CGPoint(x: x, y: yy))
                            }
                        }
                    }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .frame(height: 80)
                HStack {
                    Text(dayFormat.string(from: first))
                    Spacer()
                    Text(dayFormat.string(from: last))
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }
        }
    }
}
