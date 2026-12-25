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
                    .disabled(store.busy)
            }
            if store.setup == .ok && !store.tunnels.isEmpty {
                Menu("Gérer les tunnels") {
                    ForEach(store.tunnels) { row in
                        Menu(row.active ? row.name + " (actif)" : row.name) {
                            Button("Modifier…") { store.edit(row.name) }
                                .disabled(store.busy || row.active)
                            Button("Exporter…") { store.export(row.name) }
                                .disabled(store.busy)
                            Button("Supprimer…") { store.delete([row.name]) }
                                .disabled(store.busy || row.active)
                            if row.active {
                                Divider()
                                Text("Désactive le tunnel pour le modifier").disabled(true)
                            }
                        }
                    }
                }
            }
            switch store.setup {
            case .ok:
                if store.helperOutdated {
                    Divider()
                    Button("Mettre à jour l'assistant… (mot de passe administrateur)") { store.install() }
                        .disabled(store.busy)
                }
            case .helperMissing, .untrusted:
                Divider()
                Button("Installer l'assistant…") { store.install() }
                    .disabled(store.busy)
            case .toolsMissing:
                Divider()
                Text("Outils absents : utilise l'app téléchargée (WG-Multi.app)").disabled(true)
            }
            Divider()
            Button("Importer des configurations…") { store.importConfigs() }
                .disabled(store.busy || store.setup != .ok)
            Button("Importer depuis l'app WireGuard…") { store.importFromOfficialApp() }
                .disabled(store.busy || store.setup != .ok)
            Divider()
            if store.touchIDEnabled {
                Text("Touch ID : activé").disabled(true)
                Button("Désactiver Touch ID") { store.disableTouchID() }
                    .disabled(store.busy)
            } else {
                Button("Activer Touch ID…") { store.enableTouchID() }
                    .disabled(store.busy || store.setup != .ok)
            }
            Divider()
            Button("Ouvrir le dossier des configs") { store.showConfigFolderInfo() }
            Toggle("Lancer au démarrage", isOn: Binding(
                get: { store.launchAtLogin }, set: { _ in store.toggleLaunchAtLogin() }))
            Divider()
            if let update = updater.available {
                Button("Mise à jour " + update.version.description + " disponible…") { updater.install() }
                    .disabled(updater.working)
            } else {
                Button("Rechercher les mises à jour") { Task { await updater.check(userInitiated: true) } }
                    .disabled(updater.working)
            }
            Divider()
            Button("Quitter") { NSApplication.shared.terminate(nil) }
        }
        .onAppear { Task { await store.refresh() } }
    }
}
