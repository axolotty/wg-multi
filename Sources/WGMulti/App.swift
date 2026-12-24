import AppKit
import SwiftUI
import WGCore

@main
struct WGMultiApp: App {
    @StateObject private var store = TunnelStore()

    init() {
        // No Dock icon; the packaged app will also set LSUIElement.
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: store)
        } label: {
            Image(systemName: MenuModel.iconName(rows: store.tunnels))
                .task { store.startPolling() }
        }
        .menuBarExtraStyle(.menu)
    }
}
