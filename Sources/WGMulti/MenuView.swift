import AppKit
import SwiftUI
import WGCore

struct MenuView: View {
    @ObservedObject var store: TunnelStore
    @ObservedObject var updater: Updater

    var body: some View {
        Group {
            if let error = store.lastError {
                Text(error).disabled(true)
                Divider()
            }
            ForEach(store.tunnels) { row in
                Button(row.label) { store.toggle(row.name) }
                    .disabled(store.busy || store.quitting || !store.inFlight.canToggle(row.name))
            }
            if store.setup == .ok {
                Button(L10n.tr("menu.manage")) { store.manageTunnels() }
            }
            switch store.setup {
            case .ok:
                if let item = InstalledFiles.menuItem(store.installedFiles) {
                    Divider()
                    Button(item) { store.updateHelper() }
                    .disabled(store.busy || !store.inFlight.names.isEmpty)
                }
            case .helperMissing, .untrusted:
                Divider()
                Button(L10n.tr("menu.install_helper")) { store.install() }
                    .disabled(store.busy)
            case .toolsMissing:
                Divider()
                Text(L10n.tr("menu.tools_missing")).disabled(true)
            }
            Divider()
            Button(L10n.tr("menu.import")) { store.importConfigs() }
                .disabled(store.busy || store.setup != .ok)
            Button(L10n.tr("menu.import_official")) { store.importFromOfficialApp() }
                .disabled(store.busy || store.setup != .ok)
            Divider()
            if store.touchIDEnabled {
                Text(L10n.tr("menu.touchid_on")).disabled(true)
                Button(L10n.tr("menu.touchid_disable")) { store.disableTouchID() }
                    .disabled(store.busy)
            } else {
                Button(L10n.tr("menu.touchid_enable")) { store.enableTouchID() }
                    .disabled(store.busy || store.setup != .ok)
            }
            Divider()
            Button(L10n.tr("menu.config_folder")) { store.showConfigFolderInfo() }
            Toggle(L10n.tr("menu.launch_at_login"), isOn: Binding(
                get: { store.launchAtLogin }, set: { _ in store.toggleLaunchAtLogin() }))
            Divider()
            if let update = updater.available {
                // Not while an action or an up or down runs: the update relaunches the app.
                Button(L10n.tr("menu.update_available", update.version.description)) { updater.install() }
                    .disabled(updater.working || store.busy || !store.inFlight.names.isEmpty)
            } else {
                Button(L10n.tr("menu.check_updates")) { Task { await updater.check(userInitiated: true) } }
                    .disabled(updater.working)
            }
            Divider()
            Button(L10n.tr("menu.quit")) { store.quit() }
        }
        // Opening the menu: list and status, configs only if the list changed.
        .onAppear { Task { await store.refresh(full: false) } }
    }
}
