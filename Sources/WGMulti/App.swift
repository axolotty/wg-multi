import AppKit
import SwiftUI
import WGCore

@main
struct WGMultiApp: App {
    @StateObject private var store = TunnelStore()
    @StateObject private var updater = Updater()

    init() {
        // A helper or tool that exits before reading its stdin must give a
        // write error (EPIPE), never kill the app.
        signal(SIGPIPE, SIG_IGN)
        // No Dock icon; the packaged app will also set LSUIElement.
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: store, updater: updater)
        } label: {
            Image(systemName: MenuModel.iconName(rows: store.tunnels, waiting: store.settling))
                .task {
                    store.startPolling()
                    let store = store
                    updater.onBegin = { store.beginAction() }
                    updater.onFailure = { store.fail($0, title: L10n.tr("alert.update")) }
                    updater.onInfo = { store.inform($0, title: L10n.tr("alert.update")) }
                    updater.beforeRelaunch = { await store.settleForRelaunch() }
                    updater.relaunchAborted = { store.relaunchAborted() }
                    updater.start()
                }
        }
        .menuBarExtraStyle(.menu)
    }
}
