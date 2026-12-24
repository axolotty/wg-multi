import AppKit
import SwiftUI
import WGCore

@main
struct WGMultiApp: App {
    @StateObject private var store = TunnelStore()
    @StateObject private var updater = Updater()

    init() {
        // No Dock icon; the packaged app will also set LSUIElement.
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: store, updater: updater)
        } label: {
            Image(systemName: MenuModel.iconName(rows: store.tunnels))
                .task {
                    store.startPolling()
                    let store = store
                    updater.report = { store.showActionError($0) }
                    updater.start()
                }
        }
        .menuBarExtraStyle(.menu)
    }
}
