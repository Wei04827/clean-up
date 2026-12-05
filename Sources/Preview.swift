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

// MARK: - 預覽與縮圖

/// 內嵌的快速查看，可直接播影片、看圖、翻文件
struct QuickLook: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        v.autostarts = false
        v.previewItem = url as NSURL
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) {
        v.close()
    }
}

/// 清單用的小縮圖，拿不到就顯示系統圖示
struct Thumb: View {
    let url: URL
    let real: Bool
    @State var img: NSImage?

    var body: some View {
        Image(nsImage: img ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 34, height: 34)
            .cornerRadius(4)
            .onAppear {
                if !real || img != nil { return }
                let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 68, height: 68),
                                                       scale: 2, representationTypes: .thumbnail)
                QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
                    if let i = rep?.nsImage {
                        DispatchQueue.main.async { img = i }
                    }
                }
            }
    }
}
