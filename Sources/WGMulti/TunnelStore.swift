import AppKit
import Foundation
import WGCore

@MainActor
final class TunnelStore: ObservableObject {
    @Published private(set) var tunnels: [TunnelRow] = []
    @Published private(set) var lastError: String?
    @Published private(set) var setup: SetupState = .ok
    @Published private(set) var busy = false

    private let client = HelperClient(runner: ProcessRunner())
    private var polling: Task<Void, Never>?
    private var generation = 0
    /// Error from a user action; kept until the next user action.
    private var actionError: String?
    /// Configs of the tunnels active at the last load.
    private var activeConfigs: [String: WGConfig] = [:]

    /// Refresh now, then every 30 s (keeps the menu-bar icon current).
    func startPolling() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    /// `userInitiated` (menu open) also clears a kept action error.
    func refresh(userInitiated: Bool = false) async {
        if userInitiated { actionError = nil }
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
        lastError = actionError ?? s.error
    }

    private static func resourcesExist(_ r: InstallResources?) -> Bool {
        guard let r else { return false }
        return [r.helper, r.installScript, r.tools].allSatisfy { FileManager.default.fileExists(atPath: $0) }
    }

    func toggle(_ name: String) {
        guard !busy, let row = tunnels.first(where: { $0.name == name }) else { return }
        busy = true
        actionError = nil
        let client = client
        let wasActive = row.active
        let active = activeConfigs
        Task {
            if !wasActive, !(await confirmUp(name, client: client, active: active)) {
                busy = false
                return
            }
            let failure: String? = await Task.detached {
                do {
                    if wasActive { try client.down(name) } else { try client.up(name) }
                    return nil
                } catch {
                    return MenuModel.errorText(for: error) ?? "Action impossible."
                }
            }.value
            actionError = failure
            await refresh()
            busy = false
        }
    }

    /// Checks conflicts before up. Returns false when the tunnel must not go up.
    private func confirmUp(_ name: String, client: HelperClient, active: [String: WGConfig]) async -> Bool {
        let result: Result<ConflictReport, Error> = await Task.detached {
            do {
                let candidate = try client.config(name)
                let scutil = ProcessRunner().run("/usr/bin/scutil", ["--nc", "list"], stdin: nil)
                let official = scutil.status == 0 ? OfficialVPN.connectedNames(scutilOutput: scutil.out) : []
                return .success(ConflictChecker.check(candidate: candidate, candidateName: name,
                                                      active: active, officialConnected: official))
            } catch { return .failure(error) }
        }.value
        let report: ConflictReport
        switch result {
        case .success(let r): report = r
        case .failure(let error):
            actionError = MenuModel.errorText(for: error) ?? "Action impossible."
            lastError = actionError
            return false
        }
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
        return alert.runModal() == .alertFirstButtonReturn
    }

    func install() {
        guard !busy else { return }
        guard let r = MenuModel.installResources(resourceURL: Bundle.main.resourceURL) else {
            setup = .toolsMissing
            return
        }
        busy = true
        actionError = nil
        let script = Installer.installCommand(
            user: NSUserName(), helperSource: r.helper, toolsSource: r.tools,
            installScript: r.installScript)
        Task {
            let result = await Task.detached {
                ProcessRunner().run("/usr/bin/osascript", ["-e", script], stdin: nil)
            }.value
            // -128: the user cancelled the password prompt, not an error.
            if result.status != 0 && !result.err.contains("(-128)") {
                let msg = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
                actionError = msg.isEmpty ? "Installation échouée." : msg
            }
            await refresh()
            busy = false
        }
    }
}
