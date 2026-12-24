import AppKit
import Foundation
import os
import ServiceManagement
import UniformTypeIdentifiers
import WGCore

private let conflictLog = Logger(subsystem: "io.github.axolotty.wg-multi", category: "conflicts")

@MainActor
final class TunnelStore: ObservableObject {
    @Published private(set) var tunnels: [TunnelRow] = []
    @Published private(set) var lastError: String?
    @Published private(set) var setup: SetupState = .ok
    @Published private(set) var busy = false
    /// Installed helper or tools differ from the ones in this app (sha256).
    @Published private(set) var helperOutdated = false

    private let client = HelperClient(runner: ProcessRunner())
    private var polling: Task<Void, Never>?
    private var generation = 0
    /// Error from a user action; kept until the next user action starts
    /// (opening the menu or polling never clears it).
    private var actionError: String?
    /// Error from the last load (e.g. an unreadable config).
    private var loadError: String?
    /// Configs of the tunnels active at the last load.
    private var activeConfigs: [String: WGConfig] = [:]

    /// Refresh now, then every 30 s (keeps the menu-bar icon current).
    func startPolling() {
        guard polling == nil else { return }
        checkInstalledFiles()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    func refresh() async {
        generation += 1
        let mine = generation
        let client = client
        let snapshot = await Task.detached { MenuModel.load(client: client) }.value
        guard mine == generation else { return }  // a newer refresh supersedes this one
        apply(snapshot)
    }

    private func apply(_ s: MenuSnapshot) {
        // Without bundled resources the installer cannot work.
        let resources = MenuModel.installResources(resourceURL: Bundle.main.resourceURL)
        let needsInstall = s.setup == .helperMissing || s.setup == .untrusted
        tunnels = s.rows
        activeConfigs = s.activeConfigs
        setup = (needsInstall && !Self.resourcesExist(resources)) ? .toolsMissing : s.setup
        loadError = s.error
        lastError = actionError ?? s.error
    }

    // MARK: Action outcomes

    /// A user action starts: the previous action's error goes away.
    func beginAction() {
        actionError = nil
        lastError = loadError
    }

    /// A user action failed: kept in the menu and shown at once in an alert.
    func fail(_ message: String, title: String = "Action impossible") {
        actionError = message
        lastError = message
        present(title: title, lines: [message], buttons: ["OK"])
    }

    /// An informational outcome: an alert only, nothing in the error line.
    func inform(_ message: String, title: String) {
        present(title: title, lines: [message], buttons: ["OK"])
    }

    static let installDir = "/usr/local/libexec/wg-multi"
    static let toolNames = ["bash", "wg", "wg-quick", "wireguard-go"]

    /// Compares the installed helper and tools with this app's copies.
    func checkInstalledFiles() {
        guard let r = MenuModel.installResources(resourceURL: Bundle.main.resourceURL),
              Self.resourcesExist(r)
        else {
            helperOutdated = false
            return
        }
        var installed = ["helper": Self.installDir + "/helper"]
        var bundled = ["helper": r.helper]
        for t in Self.toolNames {
            installed[t] = Self.installDir + "/bin/" + t
            bundled[t] = r.tools + "/" + t
        }
        let (i, b) = (installed, bundled)
        Task {
            let differing = await Task.detached { FileDigest.differing(installed: i, bundled: b) }.value
            helperOutdated = !differing.isEmpty
        }
    }

    private static func resourcesExist(_ r: InstallResources?) -> Bool {
        guard let r else { return false }
        return [r.helper, r.installScript, r.tools].allSatisfy { FileManager.default.fileExists(atPath: $0) }
    }

    func toggle(_ name: String) {
        guard !busy, let row = tunnels.first(where: { $0.name == name }) else { return }
        busy = true
        beginAction()
        let client = client
        let wasActive = row.active
        let active = activeConfigs
        Task {
            if !wasActive {
                conflictLog.notice("toggle: confirmUp enter")
                let proceed = await confirmUp(name, client: client, active: active)
                conflictLog.notice("toggle: confirmUp returned \(proceed, privacy: .public)")
                if !proceed {
                    busy = false
                    return
                }
            }
            let failure: String? = await Task.detached {
                do {
                    if wasActive { try client.down(name) } else { try client.up(name) }
                    return nil
                } catch {
                    return MenuModel.errorText(for: error) ?? "Action impossible."
                }
            }.value
            await refresh()
            busy = false
            if let failure { fail(failure, title: "Action impossible « \(name) »") }
        }
    }

    /// Checks conflicts before up. Returns false when the tunnel must not go up.
    private func confirmUp(_ name: String, client: HelperClient, active: [String: WGConfig]) async -> Bool {
        let result: Result<ConflictReport, Error> = await Task.detached {
            do {
                let candidate = try client.config(name)
                let scutil = ProcessRunner().run(OfficialVPN.scutilPath, ["--nc", "list"], stdin: nil)
                let official: [String]? = scutil.status == 0 ? OfficialVPN.connectedNames(scutilOutput: scutil.out) : nil
                conflictLog.notice("scutil status=\(scutil.status, privacy: .public) outLen=\(scutil.out.count, privacy: .public) official=\(official?.count ?? -1, privacy: .public) names=\((official ?? []).joined(separator: ","), privacy: .public)")
                if scutil.status != 0 {
                    conflictLog.error("scutil failed stderr=\(scutil.err, privacy: .public)")
                }
                return .success(ConflictChecker.check(candidate: candidate, candidateName: name,
                                                      active: active, officialConnected: official))
            } catch { return .failure(error) }
        }.value
        let report: ConflictReport
        switch result {
        case .success(let r): report = r
        case .failure(let error):
            fail(MenuModel.errorText(for: error) ?? "Action impossible.", title: "Activation impossible « \(name) »")
            return false
        }
        conflictLog.notice("report blocking=\(report.blocking.count, privacy: .public) warnings=\(report.warnings.count, privacy: .public)")
        if !report.blocking.isEmpty {
            present(title: "Activation impossible « \(name) »", lines: report.blocking, buttons: ["OK"])
            return false
        }
        if !report.warnings.isEmpty {
            return present(title: "Conflits possibles pour « \(name) »", lines: report.warnings,
                           buttons: ["Activer quand même", "Annuler"])
        }
        return true
    }

    /// Modal alert; true when the first button was chosen.
    @discardableResult
    private func present(title: String, lines: [String], buttons: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = lines.joined(separator: "\n")
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        let mode = RunLoop.current.currentMode?.rawValue ?? "nil"
        conflictLog.notice("present before runModal title=\(title, privacy: .public) isActive=\(NSApp.isActive, privacy: .public) windows=\(NSApp.windows.count, privacy: .public) mode=\(mode, privacy: .public)")
        let start = Date()
        let response = alert.runModal()
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        conflictLog.notice("present after runModal response=\(response.rawValue, privacy: .public) ms=\(ms, privacy: .public)")
        return response == .alertFirstButtonReturn
    }

    func install() {
        guard !busy else { return }
        guard let r = MenuModel.installResources(resourceURL: Bundle.main.resourceURL) else {
            setup = .toolsMissing
            return
        }
        busy = true
        beginAction()
        let script = Installer.installCommand(
            user: NSUserName(), helperSource: r.helper, toolsSource: r.tools,
            installScript: r.installScript)
        Task {
            let result = await Task.detached {
                ProcessRunner().run("/usr/bin/osascript", ["-e", script], stdin: nil)
            }.value
            await refresh()
            checkInstalledFiles()
            busy = false
            // -128: the user cancelled the password prompt, not an error.
            if result.status != 0 && !result.err.contains("(-128)") {
                let msg = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
                fail(msg.isEmpty ? "Installation échouée." : msg, title: "Installation impossible")
            }
        }
    }

    // MARK: Import, folder, login item

    /// Choose a .conf, validate it with user rights, then import it through an admin prompt.
    func importConfig() {
        guard !busy, setup == .ok else { return }
        beginAction()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choisis une configuration WireGuard (.conf)"
        if let type = UTType(filenameExtension: "conf") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard url.pathExtension.lowercased() == "conf" else {
            present(title: "Import impossible", lines: ["Le fichier doit se terminer par .conf."], buttons: ["OK"])
            return
        }
        let name = Importer.tunnelName(fromFileName: url.lastPathComponent)
        guard isValidTunnelName(name) else {
            present(title: "Import impossible", lines: [ImportError.invalidName.message], buttons: ["OK"])
            return
        }
        let data: Data
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            guard size <= Importer.maxBytes else { throw ImportError.tooLarge }
            data = try Data(contentsOf: url)
        } catch let e as ImportError {
            present(title: "Import impossible", lines: [e.message], buttons: ["OK"])
            return
        } catch {
            present(title: "Import impossible", lines: ["Lecture du fichier impossible."], buttons: ["OK"])
            return
        }
        let script: String
        do {
            try Importer.checkNotExisting(name: name, existing: tunnels.map(\.name))
            script = try Importer.importCommand(name: name, content: data)
        } catch let e as ImportError {
            present(title: "Import impossible", lines: [e.message], buttons: ["OK"])
            return
        } catch { return }
        busy = true
        Task {
            let result = await Task.detached {
                ProcessRunner().run("/usr/bin/osascript", ["-e", script], stdin: nil)
            }.value
            await refresh()
            busy = false
            if result.status != 0 && !result.err.contains("(-128)") {
                let msg = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
                fail(msg.isEmpty ? "Import échoué." : msg, title: "Import impossible")
            }
        }
    }

    /// The configs folder is root 700: the Finder cannot list it, so explain instead.
    func showConfigFolderInfo() {
        let open = present(
            title: "Dossier des configurations",
            lines: ["Les configurations sont dans /etc/wireguard, lisible uniquement par l'administrateur.",
                    "Le Finder ne peut pas l'afficher : utilise « Importer une configuration… » pour en ajouter."],
            buttons: ["Ouvrir /etc dans le Finder", "OK"])
        if open { NSWorkspace.shared.open(URL(fileURLWithPath: "/etc")) }
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleLaunchAtLogin() {
        beginAction()
        do {
            if launchAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            fail("Lancement au démarrage impossible : \(error.localizedDescription)")
        }
        objectWillChange.send()
    }
}
