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

// MARK: - 選單列

struct BarLabel: View {
    @ObservedObject var m = Model.shared
    @AppStorage("barSymbol") var sym = "internaldrive"
    @AppStorage("barImage") var img = ""
    @AppStorage("barTemplate") var tmpl = true
    @AppStorage("barText") var text = true

    var body: some View {
        HStack(spacing: 4) {
            if m.low {
                Image(systemName: "exclamationmark.triangle.fill")
            } else if let i = barIcon(img, tmpl) {
                Image(nsImage: i)
            } else {
                Image(systemName: sym)
            }
            if text { Text(bytes(m.disk.free)) }
        }
    }
}

struct BarMenu: View {
    @ObservedObject var m = Model.shared
    @Environment(\.openWindow) var openWindow

    var body: some View {
        Text("可用 \(bytes(m.disk.free))　共 \(bytes(m.disk.total))")
        Text("可放心刪 \(bytes(m.tierTotal(safe: true)))")
        Divider()
        Button("開啟 Clean UP") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("重新掃描") { m.scan() }
        Divider()
        Button("結束 Clean UP") { NSApp.terminate(nil) }
    }
}
