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
        Task {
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
