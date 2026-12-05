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

// MARK: - 進入點

@main
struct CleanUPApp: App {
    @AppStorage("showBar") var showBar = true

    var body: some Scene {
        Window("Clean UP", id: "main") {
            Main().frame(minWidth: 1060, minHeight: 660)
        }
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra(isInserted: $showBar) {
            BarMenu()
        } label: {
            BarLabel()
        }
    }
}
