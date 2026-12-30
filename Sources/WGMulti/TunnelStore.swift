import AppKit
import CryptoKit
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
    /// Tunnels whose up or down has not returned yet, even past its deadline.
    @Published private(set) var inFlight = InFlight()
    /// Installed helper and tools compared with this app's (sha256 and the
    /// version recorded at install, see InstalledFiles).
    @Published private(set) var installedFiles: InstalledFiles = .current
    /// Installed helper or tools differ from the ones in this app.
    var helperOutdated: Bool { installedFiles != .current }
    /// Admin actions are authorized by Touch ID (the key blob exists).
    @Published private(set) var touchIDEnabled = TouchIDKey.isEnabled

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
    /// Configs of every tunnel at the last load, reused by light refreshes.
    private var configCache: ConfigCache?

    /// Refresh now, then every 30 s (keeps the menu-bar icon current). The
    /// ticks are light: `list` and `status`, configs only when the list changed.
    func startPolling() {
        guard polling == nil else { return }
        // Before any staging: folders left by a crash during an admin prompt.
        ConfStaging.sweep()
        checkInstalledFiles()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(full: false)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    /// `full` reads every config again (after an action that may change them, or
    /// when the manager opens); otherwise the configs of the last load are reused
    /// while the list of names stays the same. A load that does not answer in
    /// `MenuModel.refreshLimit` is dropped: the rows stay, with a note.
    func refresh(full: Bool = true) async {
        // A light refresh waits for a load still running (maybe hung past its
        // deadline) instead of piling up threads and helper processes.
        guard loads.start(full: full) else { return }
        generation += 1
        let mine = generation
        let client = client
        // Dropped now, so that a light refresh started meanwhile reads them too.
        if full { configCache = nil }
        let cache = configCache
        let snapshot = await Deadline.run(seconds: MenuModel.refreshLimit) { [self] in
            defer { Task { @MainActor in self.loads.finished() } }
            return MenuModel.load(client: client, reusing: cache)
        }
        guard mine == generation else { return }  // a newer refresh supersedes this one
        guard let snapshot else {
            loadError = MenuModel.refreshTimedOutText
            lastError = actionError ?? loadError
            return
        }
        apply(snapshot)
    }

    private var trafficTicker = TrafficTicker()
    /// Loads whose work has not returned yet (see LoadGate).
    private var loads = LoadGate()

    /// Traffic only (`helper status`, no password), for the manager window; a full
    /// refresh when the set of active tunnels changed, or every 30 s at most while
    /// status and the list disagree or status fails (see TrafficTicker).
    func refreshTraffic() async {
        let mine = generation
        let client = client
        let status = await Task.detached { try? client.status() }.value
        guard mine == generation else { return }  // a full refresh came meanwhile
        switch trafficTicker.decide(rows: tunnels, status: status, now: Date()) {
        case .update(let rows): if rows != tunnels { tunnels = rows }
        case .fullRefresh: await refresh(full: false)
        case .nothing: break
        }
    }

    private func apply(_ s: MenuSnapshot) {
        // Without bundled resources the installer cannot work.
        let resources = MenuModel.installResources(resourceURL: Bundle.main.resourceURL)
        let needsInstall = s.setup == .helperMissing || s.setup == .untrusted
        tunnels = s.rows
        activeConfigs = s.activeConfigs
        configCache = s.configCache
        setup = (needsInstall && !Self.resourcesExist(resources)) ? .toolsMissing : s.setup
        loadError = s.error
        lastError = actionError ?? s.error
        offerHelperUpdate(launchOffer.record(setup: setup))
    }

    // MARK: Action outcomes

    /// A user action starts: the previous action's error goes away.
    func beginAction() {
        actionError = nil
        lastError = loadError
    }

    /// A user action failed: kept in the menu and shown at once in an alert.
    /// `menuMessage` replaces a long message in the menu (the alert keeps it all).
    func fail(_ message: String, title: String = L10n.tr("alert.action_failed"), menuMessage: String? = nil) {
        actionError = menuMessage ?? message
        lastError = menuMessage ?? message
        present(title: title, lines: [message], buttons: [L10n.tr("common.ok")])
    }

    /// An informational outcome: an alert only, nothing in the error line.
    func inform(_ message: String, title: String) {
        present(title: title, lines: [message], buttons: [L10n.tr("common.ok")])
    }

    nonisolated static let installDir = "/usr/local/libexec/wg-multi"
    static let toolNames = ["bash", "wg", "wg-quick", "wireguard-go"]

    /// Compares the installed helper and tools with this app's copies.
    func checkInstalledFiles() {
        guard let r = MenuModel.installResources(resourceURL: Bundle.main.resourceURL),
              Self.resourcesExist(r)
        else {
            installedFiles = .current
            offerHelperUpdate(launchOffer.record(files: .current))
            return
        }
        let (i, b) = InstalledFiles.comparedFiles(installDir: Self.installDir, helper: r.helper,
                                                  installScript: r.installScript, tools: r.tools,
                                                  toolNames: Self.toolNames)
        let appVersion = Self.appVersion
        Task {
            installedFiles = await Task.detached {
                InstalledFiles.state(differing: FileDigest.differing(installed: i, bundled: b),
                                     installedVersion: InstalledFiles.installedVersion(installDir: Self.installDir),
                                     appVersion: appVersion)
            }.value
            offerHelperUpdate(launchOffer.record(files: installedFiles))
        }
    }

    /// The launch alert (once, see LaunchOffer): an older helper, with security
    /// fixes in its update.
    private var launchOffer = LaunchOffer()

    private func offerHelperUpdate(_ prompt: InstalledFiles.Prompt?) {
        guard let prompt else { return }
        // Not inside the refresh that found it: the alert is modal.
        Task {
            let button = choose(title: prompt.title, lines: [prompt.text], buttons: prompt.buttons,
                                escapeCancels: true)
            if HelperGate.confirmsUpdate(button: button) { updateHelper() }
        }
    }

    /// The helper update of the menu: the warning first when the app's files
    /// were modified since the install.
    func updateHelper() {
        if installedFiles == .modified { installModified() } else { install() }
    }

    /// Actions that need this app's helper (see HelperGate) ask for the helper
    /// update instead while an older or different one is installed. True when
    /// the action may go on.
    private func helperReady() -> Bool {
        guard let prompt = HelperGate.blocker(installedFiles) else { return true }
        let button = choose(title: prompt.title, lines: [prompt.text], buttons: prompt.buttons,
                            escapeCancels: true)
        if HelperGate.confirmsUpdate(button: button) { updateHelper() }
        return false
    }

    /// Version of the running app; nil outside a packaged app.
    nonisolated static var appVersion: SemVer? {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(SemVer.init)
    }

    /// The installed files differ but this app has the version that installed
    /// them: warn, and install only on an explicit confirmation.
    func installModified() {
        guard !busy, installedFiles == .modified else { return }
        let prompt = InstalledFiles.modifiedPrompt
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = prompt.title
        alert.informativeText = prompt.text
        prompt.buttons.forEach { alert.addButton(withTitle: $0) }
        // Return picks Cancel; this replaces NSAlert's own Escape binding, so
        // Escape does nothing. The destructive button has no key at all.
        alert.buttons.first?.keyEquivalent = "\r"
        alert.buttons.last?.keyEquivalent = ""
        alert.buttons.last?.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        let button = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if InstalledFiles.confirmsUpdate(button: button) { install() }
    }

    private static func resourcesExist(_ r: InstallResources?) -> Bool {
        guard let r else { return false }
        return [r.helper, r.installScript, r.tools].allSatisfy { FileManager.default.fileExists(atPath: $0) }
    }

    func toggle(_ name: String) {
        guard !busy, !quitting, inFlight.canToggle(name),
              let row = tunnels.first(where: { $0.name == name }) else { return }
        busy = true
        beginAction()
        let client = client
        let wasActive = row.active
        Task {
            if !wasActive {
                let proceed = await confirmUp(name, client: client)
                if !proceed {
                    busy = false
                    return
                }
            }
            // A hung wg-quick (an Endpoint whose name does not resolve) must not
            // keep the menu busy: past the limit, its late result is dropped.
            // The tunnel stays in flight until the real call returns.
            // A Quit may have started during the conflict check: it waits only
            // for what is already in flight.
            guard !quitting, inFlight.begin(name) else {
                busy = false
                return
            }
            let outcome: String?? = await Deadline.run(seconds: MenuModel.upDownLimit) { [self] in
                defer { Task { @MainActor in self.inFlight.end(name) } }
                do {
                    if wasActive { try client.down(name) } else { try client.up(name) }
                    return nil
                } catch {
                    return MenuModel.errorText(for: error) ?? L10n.tr("common.action_failed")
                }
            }
            let failure = outcome ?? MenuModel.upDownTimedOutText(name)
            // up and down change neither the list nor the configs.
            await refresh(full: false)
            busy = false
            if let failure { fail(failure, title: L10n.tr("alert.action_failed_named", name)) }
        }
    }

    /// Checks conflicts before up. Returns false when the tunnel must not go up.
    /// The active tunnels come from a fresh status (the last refresh may be 30 s
    /// old), their configs from the cache or `show`.
    private func confirmUp(_ name: String, client: HelperClient) async -> Bool {
        let (cache, lastLoad) = (configCache, activeConfigs)
        let checked: Result<ConflictReport, Error>? = await Deadline.run(seconds: MenuModel.refreshLimit) {
            do {
                let candidate = try client.config(name)
                let active = ConflictChecker.activeConfigs(
                    status: try? client.status(), cache: cache, lastLoad: lastLoad, excluding: name,
                    read: { try client.config($0) })
                let scutil = ProcessRunner().run(OfficialVPN.scutilPath, ["--nc", "list"], stdin: nil)
                let official: [String]? = scutil.status == 0 ? OfficialVPN.connectedNames(scutilOutput: scutil.out) : nil
                if scutil.status != 0 {
                    // Reported to the user as a warning (see ConflictChecker).
                    conflictLog.error("scutil --nc list failed with status \(scutil.status, privacy: .public)")
                }
                return .success(ConflictChecker.check(candidate: candidate, candidateName: name,
                                                      active: active, officialConnected: official))
            } catch { return .failure(error) }
        }
        let report: ConflictReport
        switch checked {
        case nil:
            fail(MenuModel.refreshTimedOutText, title: L10n.tr("alert.up_failed", name))
            return false
        case .success(let r)?: report = r
        case .failure(let error)?:
            fail(MenuModel.errorText(for: error) ?? L10n.tr("common.action_failed"), title: L10n.tr("alert.up_failed", name))
            return false
        }
        if !report.blocking.isEmpty {
            present(title: L10n.tr("alert.up_failed", name), lines: report.blocking, buttons: [L10n.tr("common.ok")])
            return false
        }
        if !report.warnings.isEmpty {
            return present(title: L10n.tr("alert.conflicts", name), lines: report.warnings,
                           buttons: [L10n.tr("alert.up_anyway"), L10n.tr("common.cancel")])
        }
        return true
    }

    /// Modal alert; true when the first button was chosen.
    @discardableResult
    private func present(title: String, lines: [String], buttons: [String]) -> Bool {
        choose(title: title, lines: lines, buttons: buttons) == 0
    }

    /// Modal alert; the index of the button chosen. With `escapeCancels`, Escape
    /// picks the last button.
    private func choose(title: String, lines: [String], buttons: [String], escapeCancels: Bool = false) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = lines.joined(separator: "\n")
        buttons.forEach { alert.addButton(withTitle: $0) }
        if escapeCancels, buttons.count > 1 { alert.buttons.last?.keyEquivalent = "\u{1b}" }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        bringWindowsToFront()
        return response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    // MARK: Quit

    /// A Quit is running (alert or downs): tunnels cannot be toggled meanwhile.
    @Published private(set) var quitting = false
    /// Quit or an update's relaunch waits for operations still running.
    @Published private(set) var settling = false

    private static let statusLimit = 15.0
    private static let downLimit = 30.0

    /// The menu's Quit. Active tunnels (fresh status) outlive the app, so ask
    /// first. Logout, shutdown and the updater's relaunch never come here.
    func quit() {
        guard !quitting else { return }
        quitting = true
        Task {
            await runQuit()
            quitting = false  // the app stayed open
        }
    }

    /// `helper status`, nil when it fails or does not answer in time.
    private func freshStatus() async -> [TunnelStatus]? {
        let client = client
        return await Deadline.run(seconds: Self.statusLimit) { try? client.status() } ?? nil
    }

    private enum Settled { case settled, forced, cancelled }

    /// Waits, at most `QuitGuard.settleLimit`, for the ups and downs in flight
    /// (`quitting` keeps new ones from starting); past it, the user chooses.
    /// The app must not terminate under a wg-quick it started.
    /// With `andActions`, an administrator action still running (`busy`) is
    /// waited for too (the update's relaunch; Quit sets `busy` itself).
    private func settle(andActions: Bool = false) async -> Settled {
        func waiting() -> Bool { !QuitGuard.pending(inFlight).isEmpty || (andActions && busy) }
        guard waiting() else { return .settled }
        // The menu is usually closed: the menu-bar icon shows the wait.
        settling = true
        lastError = QuitGuard.waitingText(QuitGuard.pending(inFlight), busy: andActions && busy)
        let deadline = Date().addingTimeInterval(QuitGuard.settleLimit)
        while waiting() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        settling = false
        lastError = actionError ?? loadError
        guard let prompt = QuitGuard.afterWait(inFlight, busy: andActions && busy) else { return .settled }
        let button = choose(title: prompt.title, lines: [prompt.text], buttons: prompt.buttons,
                            escapeCancels: true)
        return QuitGuard.quitsAnyway(button: button) ? .forced : .cancelled
    }

    /// Before an update relaunches the app: no new up or down, and those in
    /// flight finish first. False when the user chose to stay.
    func settleForRelaunch() async -> Bool {
        guard !quitting else { return false }
        quitting = true
        if await settle(andActions: true) == .cancelled {
            quitting = false
            return false
        }
        return true
    }

    /// The relaunch did not happen: tunnels can be toggled again.
    func relaunchAborted() { quitting = false }

    private func runQuit() async {
        // Every path below terminates: an up or down started before Quit ends
        // first (its tunnel then shows in the fresh status).
        let first = await settle()
        if first == .cancelled { return }
        let active = QuitGuard.activeNames(rows: tunnels, status: await freshStatus())
        guard case .ask(let prompt) = QuitGuard.decide(active: active) else {
            return NSApplication.shared.terminate(nil)
        }
        let button = choose(title: prompt.title, lines: [prompt.text], buttons: prompt.buttons,
                            escapeCancels: true)
        switch QuitGuard.choice(button: button) {
        case .cancel:
            return
        case .leaveOnAndQuit:
            // Nothing new started meanwhile (quitting): no second wait.
            return NSApplication.shared.terminate(nil)
        case .turnOffAndQuit:
            break
        }
        let wasBusy = busy
        busy = true
        beginAction()
        // The state may have changed during the alert.
        let names = await freshStatus().map { QuitGuard.activeNames(rows: tunnels, status: $0) } ?? prompt.names
        let client = client
        // A tunnel whose up or down is still running is not touched again.
        let plan = inFlight.quitPlan(names)
        var results = plan.skipped
        for name in plan.down where inFlight.begin(name) {
            let result = await Deadline.run(seconds: Self.downLimit) { [self] () -> DownResult in
                defer { Task { @MainActor in self.inFlight.end(name) } }
                do {
                    try client.down(name)
                    return .down(name)
                } catch {
                    return .failed(name, reason: MenuModel.errorText(for: error) ?? L10n.tr("common.action_failed"))
                }
            }
            results.append(result ?? .timedOut(name))
        }
        let after = await freshStatus()
        if !wasBusy { busy = false }
        let stillActive = after.map { QuitGuard.activeNames(rows: tunnels, status: $0) }
        switch QuitGuard.afterDown(results, stillActive: stillActive) {
        case .quit:
            // A down past its deadline may still run, its tunnel already gone.
            let last = first == .forced ? Settled.forced : await settle()
            if last != .cancelled { return NSApplication.shared.terminate(nil) }
            Task { await refresh() }
        case .stayOpen(let title, let message, let menuMessage):
            // Not awaited: a hung load must not keep Quit dead. The error stays
            // (actionError) when the refresh lands.
            Task { await refresh() }
            fail(message, title: title, menuMessage: menuMessage)
        }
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
            installScript: r.installScript, appVersion: Self.appVersion)
        Task {
            let result = await runAdmin(script)
            await refresh()
            checkInstalledFiles()
            busy = false
            if case .failed(let msg) = result {
                fail(msg.isEmpty ? L10n.tr("install.failed") : msg, title: L10n.tr("install.title"))
            }
        }
    }

    // MARK: Edit, export, delete

    private var manager: ManageWindowController?

    /// Opens the « Gérer les tunnels » window, or brings the open one forward.
    func manageTunnels() {
        let controller = manager ?? ManageWindowController(store: self)
        manager = controller
        controller.show()
    }

    private var editor: EditorWindowController?

    /// Runs an administrator AppleScript (on osascript's stdin). The output (an
    /// exported config) is never logged.
    private func runAdmin(_ script: String) async -> AdminOutcome {
        let outcome = await Task.detached { AdminScript.run(script, runner: ProcessRunner()) }.value
        bringWindowsToFront()
        return outcome
    }

    /// The system's Touch ID / password UI deactivates the app and buries its
    /// windows: bring them back, whatever the outcome, before any alert.
    private func bringWindowsToFront() {
        manager?.bringToFrontIfOpen()
        editor?.bringToFrontIfOpen()
    }

    /// Reads a tunnel's full config through Touch ID or the administrator prompt;
    /// nil on cancel or error. `reason` completes the Touch ID prompt.
    private func exportText(_ name: String, title: String, reason: String) async -> String? {
        if let op = try? SignedCommand.export(name) {
            switch await runSigned([op], reason: reason, title: title) {
            case .disabled, .password: break
            case .cancelled, .abandoned: return nil
            case .done(let results):
                switch results.first {
                case .ok(let out)?: return ConfEditor.exportedText(osascriptOutput: out)
                case .failed(let msg)?:
                    fail(msg.isEmpty ? L10n.tr("export.read_failed") : msg, title: title)
                    return nil
                case nil: return nil
                }
            }
        }
        let script: String
        do { script = try ConfEditor.exportCommand(name: name) } catch {
            fail(ImportError.invalidName.message, title: title)
            return nil
        }
        switch await runAdmin(script) {
        case .ok(let out): return ConfEditor.exportedText(osascriptOutput: out)
        case .cancelled: return nil
        case .failed(let msg):
            fail(msg.isEmpty ? L10n.tr("export.read_failed") : msg, title: title)
            return nil
        }
    }

    /// An inactive tunnel with no up or down running (one in flight may be
    /// coming up right now).
    private func inactiveRow(_ name: String) -> TunnelRow? {
        tunnels.first { $0.name == name && !$0.active && inFlight.canToggle(name) }
    }

    func edit(_ name: String) {
        if let editor {
            // One editor at a time: say why another tunnel's editor comes up.
            if editor.model.oldName != name {
                inform(L10n.tr("edit.busy.text", editor.model.oldName),
                       title: L10n.tr("edit.busy.title"))
            }
            editor.show()
            return
        }
        guard !busy, setup == .ok, inactiveRow(name) != nil else { return }
        beginAction()
        guard helperReady() else { return }
        busy = true
        Task {
            let text = await exportText(name, title: L10n.tr("edit.failed.title", name),
                                        reason: L10n.tr("edit.touchid", name))
            busy = false
            guard let text else { return }
            let model = EditorModel(name: name, text: text, existing: tunnels.map(\.name))
            let controller = EditorWindowController(model: model)
            // Closing mid-save would hide the outcome (e.g. renamed, not replaced).
            model.onCancel = { [weak controller, weak model] in
                guard model?.saving != true else { return }
                controller?.close()
            }
            // The store lives as long as the app.
            model.onSave = { [weak controller] m in
                guard let controller else { return }
                self.save(m, controller: controller)
            }
            controller.onClose = { self.editor = nil }
            editor = controller
            controller.show()
        }
    }

    private func save(_ model: EditorModel, controller: EditorWindowController) {
        guard !busy, !model.saving else { return }
        model.existing = tunnels.map(\.name)
        guard model.problem == nil else { return }
        guard helperReady() else { return }
        if touchIDEnabled {
            saveSigned(model, controller: controller)
        } else {
            savePassword(model, controller: controller)
        }
    }

    /// Rename then replace, each signed, after one Touch ID prompt. Falls back
    /// to `savePassword` for what is left when the user asks for it.
    private func saveSigned(_ model: EditorModel, controller: EditorWindowController) {
        let (oldName, newName) = (model.oldName, model.name)
        let content = Data(model.text.utf8)
        var ops: [SignedCommand] = []
        do {
            try Importer.validate(name: newName, content: content)
            if newName != oldName { ops.append(try .rename(from: oldName, to: newName)) }
            if content != model.original { ops.append(try .replace(newName, content: content)) }
        } catch {
            model.saveError = Self.stagingMessage(error) ?? L10n.tr("edit.save_failed")
            return
        }
        guard !ops.isEmpty else {
            controller.close()
            return
        }
        beginAction()
        busy = true
        model.saving = true
        Task {
            let flow = await runSigned(ops, reason: L10n.tr("edit.touchid_save", oldName),
                                       title: L10n.tr("edit.save_failed.title", oldName), stopOnFailure: true)
            var done: [SignedOpResult] = [], password = false
            switch flow {
            case .disabled: password = true
            case .cancelled: break
            case .done(let r), .abandoned(let r): done = r
            case .password(let r): done = r; password = true
            }
            if !done.isEmpty { await refresh() }
            busy = false
            model.saving = false
            if ops[0].verb == .rename, case .ok? = done.first { controller.renamed(to: newName) }
            model.existing = tunnels.map(\.name)
            if case .failed(let msg)? = done.last {
                model.saveError = msg.isEmpty ? L10n.tr("edit.save_failed") : msg
            } else if done.count == ops.count {
                controller.close()
            } else if password {
                savePassword(model, controller: controller)
            }
        }
    }

    private func savePassword(_ model: EditorModel, controller: EditorWindowController) {
        // The new content goes to root as a private file read with the user's
        // rights, never on a command line; the folder is removed once done.
        let staging: ConfStaging
        let script: String?
        do {
            staging = try ConfStaging()
            do {
                script = try ConfEditor.saveCommand(
                    oldName: model.oldName, newName: model.name, original: model.original,
                    content: Data(model.text.utf8), reader: try ConfReader.asUser(NSUserName()),
                    stage: staging.stage)
            } catch {
                staging.remove()
                throw error
            }
        } catch {
            model.saveError = Self.stagingMessage(error) ?? L10n.tr("edit.save_failed")
            return
        }
        guard let script else {
            staging.remove()
            controller.close()
            return
        }
        beginAction()
        busy = true
        model.saving = true
        let (oldName, newName) = (model.oldName, model.name)
        Task {
            let result = await runAdmin(script)
            staging.remove()
            await refresh()
            busy = false
            model.saving = false
            switch result {
            case .ok:
                controller.close()
            case .cancelled:
                break
            case .failed(let msg):
                // The rename may have succeeded before the replace failed.
                let names = Set(tunnels.map(\.name))
                if oldName != newName && names.contains(newName) && !names.contains(oldName) {
                    controller.renamed(to: newName)
                }
                model.existing = tunnels.map(\.name)
                model.saveError = msg.isEmpty ? L10n.tr("edit.save_failed") : msg
            }
        }
    }

    /// Writes the full config to a file of the user's choice, mode 600.
    func export(_ name: String) {
        guard !busy, setup == .ok, tunnels.contains(where: { $0.name == name }) else { return }
        beginAction()
        guard helperReady() else { return }
        busy = true
        Task {
            let title = L10n.tr("export.failed.title", name)
            let text = await exportText(name, title: title, reason: L10n.tr("export.touchid", name))
            busy = false
            guard let text else { return }
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSSavePanel()
            // No allowedContentTypes: "conf" is only a dynamic UTType, with which the panel
            // appends the extension again (NAME.conf.conf). The name is normalised below.
            panel.nameFieldStringValue = exportFileName(name)
            panel.isExtensionHidden = false
            panel.message = L10n.tr("export.panel")
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            let url = chosen.deletingLastPathComponent()
                .appendingPathComponent(exportFileName(chosen.lastPathComponent))
            // The panel only confirmed overwriting the name it saw.
            if url != chosen, FileManager.default.fileExists(atPath: url.path),
               !confirmReplace(url.lastPathComponent) { return }
            do { try PrivateFile.write(Data(text.utf8), to: url) } catch {
                let reason = (error as? PrivateFileError)?.message ?? error.localizedDescription
                fail(L10n.tr("export.write_failed", url.lastPathComponent, reason), title: title)
                return
            }
            inform(L10n.tr("export.done.text", url.lastPathComponent),
                   title: L10n.tr("export.done.title"))
        }
    }

    private func confirmReplace(_ file: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("export.replace.title", file)
        alert.addButton(withTitle: L10n.tr("export.replace")).hasDestructiveAction = true
        alert.addButton(withTitle: L10n.tr("common.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Deletes inactive tunnels after one confirmation, through one Touch ID
    /// prompt or one administrator password for the whole batch.
    func delete(_ names: [String]) {
        guard !busy, setup == .ok, !names.isEmpty, names.allSatisfy({ inactiveRow($0) != nil }) else { return }
        beginAction()
        guard helperReady() else { return }
        let title = names.count == 1 ? L10n.tr("delete.failed.title.one", names[0]) : L10n.tr("delete.failed.title")
        let ops: [SignedCommand]
        do {
            try BatchDelete.check(names: names)
            ops = try names.map { try SignedCommand.delete($0) }
        } catch {
            fail((error as? DeleteError)?.message ?? ImportError.invalidName.message, title: title)
            return
        }
        let confirm = BatchDelete.confirmation(names: names)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = confirm.title
        alert.informativeText = confirm.lines.joined(separator: "\n")
        alert.addButton(withTitle: L10n.tr("delete.button")).hasDestructiveAction = true
        alert.addButton(withTitle: L10n.tr("common.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        Task {
            var outcomes: [DeleteOutcome] = []
            var rest = names
            switch await runSigned(ops, reason: BatchDelete.touchIDReason(names: names), title: title) {
            case .disabled: break
            case .cancelled:
                busy = false
                return
            case .done(let r), .abandoned(let r):
                outcomes = BatchDelete.outcomes(names: names, results: r)
                rest = []
            case .password(let r):
                outcomes = BatchDelete.outcomes(names: names, results: r)
                rest = Array(names.dropFirst(outcomes.count))
            }
            // Deleted with Touch ID before the switch to the password, if any.
            let signed = Array(names.prefix(outcomes.count))
            guard !rest.isEmpty else {
                if !outcomes.isEmpty { await refresh() }
                busy = false
                if !outcomes.isEmpty { reportDelete(signed, outcomes: outcomes) }
                return
            }
            let script: String
            do { script = try BatchDelete.command(names: rest) } catch {
                if !outcomes.isEmpty { await refresh() }
                busy = false
                fail((error as? DeleteError)?.message ?? L10n.tr("delete.failed"), title: title)
                return
            }
            let result = await runAdmin(script)
            await refresh()
            busy = false
            switch result {
            case .cancelled:
                if !outcomes.isEmpty { reportDelete(signed, outcomes: outcomes) }
            case .failed(let msg):
                var text = msg.isEmpty ? L10n.tr("delete.failed_run") : msg
                let already = outcomes.compactMap { o -> String? in
                    if case .deleted(let n) = o { return n } else { return nil }
                }
                if !already.isEmpty { text += "\n" + L10n.tr("delete.already_touchid", already.joined(separator: ", ")) }
                fail(text, title: title)
            case .ok(let out):
                reportDelete(names, outcomes: outcomes + BatchDelete.parseOutput(out))
            }
        }
    }

    private func reportDelete(_ names: [String], outcomes: [DeleteOutcome]) {
        let r = BatchDelete.report(names: names, outcomes: outcomes)
        if r.failures.isEmpty {
            inform(r.summary, title: L10n.tr("delete.done.title"))
        } else {
            let n = r.failures.count
            fail(([r.summary, L10n.tr("common.failures")] + Importer.capped(r.failures)).joined(separator: "\n"),
                 title: L10n.tr("delete.incomplete.title"),
                 menuMessage: L10n.tr("delete.failure_summary", n))
        }
    }

    // MARK: Touch ID

    /// Outcome of the Touch ID path of an action.
    private enum SignedFlow {
        /// Touch ID is off: take the password path.
        case disabled
        /// The user dismissed Touch ID: stop quietly.
        case cancelled
        /// Every command was tried (or the run stopped at a refusal, if asked).
        case done([SignedOpResult])
        /// The commands after these results go through the password path.
        case password([SignedOpResult])
        /// The user gave up after a problem; these commands did run.
        case abandoned([SignedOpResult])
    }

    /// One Touch ID prompt (`reason`), then each command signed in turn.
    /// Problems are explained here, with the password offered.
    private func runSigned(_ ops: [SignedCommand], reason: String, title: String,
                           stopOnFailure: Bool = false) async -> SignedFlow {
        guard touchIDEnabled, !ops.isEmpty else { return .disabled }
        let expected: String
        do { expected = try TouchIDKey.keyID() } catch {
            return touchIDProblem(.touchID(.failed(L10n.tr("touchid.key_read_failed", error.localizedDescription))),
                                  done: [], title: title)
        }
        let client = client
        // Before the prompt, and cheaply: the helper must hold this app's key,
        // or nothing is signed (see TouchIDKeyCheck).
        let check = await Task.detached { TouchIDKeyCheck.check(client, expected: expected) }.value
        if let stop = TouchIDKeyCheck.beforeSigning(check) { return touchIDProblem(stop, done: [], title: title) }
        let signer: SecureEnclaveSigner
        let auth = await TouchIDKey.authorize(reason: reason)
        bringWindowsToFront()
        switch auth {
        case .success(let s): signer = s
        case .failure(let e): return touchIDProblem(.touchID(e), done: [], title: title)
        }
        let run = await Task.detached {
            SignedRunner.run(ops, client: client, signer: signer, stopOnFailure: stopOnFailure)
        }.value
        guard var stop = run.stop else { return .done(run.results) }
        if stop == .helper(.signatureRefused) {
            // Never forget the key on a refusal alone: ask keyid what it means.
            let changed = TouchIDKey.fingerprintsChanged()
            let after = await Task.detached { TouchIDKeyCheck.check(client, expected: expected) }.value
            stop = TouchIDKeyCheck.afterRefusal(after, fingerprintsChanged: changed)
        }
        return touchIDProblem(stop, done: run.results, title: title)
    }

    private func touchIDProblem(_ stop: SignedStop, done: [SignedOpResult], title: String) -> SignedFlow {
        var lines: [String]
        switch stop {
        case .touchID(.cancelled): return done.isEmpty ? .cancelled : .abandoned(done)
        case .touchID(.fallback): return .password(done)
        case .touchID(.invalidated):
            forgetTouchIDKey()
            lines = [TouchIDError.invalidated.message]
        case .touchID(let e):
            lines = [e.message]
        case .helper(let e) where TouchIDKeyCheck.forgetsKey(stop):
            // The helper holds no key: this one can never work again.
            forgetTouchIDKey()
            lines = [e.message, L10n.tr("touchid.turned_off")]
        case .helper(let e):
            lines = [e.message]
        }
        if !done.isEmpty { lines.append(L10n.tr("touchid.done_before", done.count)) }
        lines.append(L10n.tr("touchid.continue_password"))
        let usePassword = present(title: title, lines: lines, buttons: [L10n.tr("touchid.use_password"), L10n.tr("common.cancel")])
        return usePassword ? .password(done) : .abandoned(done)
    }

    private func forgetTouchIDKey() {
        TouchIDKey.remove()
        touchIDEnabled = false
    }

    static var touchIDTitle: String { L10n.tr("touchid.enable_failed.title") }

    /// Makes a Secure Enclave key and enrolls its public key in the helper
    /// (administrator password); the key is kept only once the helper has it.
    func enableTouchID() {
        guard !busy, !touchIDEnabled else { return }
        beginAction()
        if setup == .ok && !helperReady() { return }
        if let why = TouchIDAdmin.enrollBlocker(setup: setup, helperOutdated: helperOutdated)
            ?? TouchIDKey.unavailableReason() {
            inform(why, title: L10n.tr("touchid.unavailable.title"))
            return
        }
        let key: SecureEnclave.P256.Signing.PrivateKey
        // Recorded with the key: a later change means the fingerprints changed.
        let state = TouchIDKey.currentDomainState()
        let script: String
        do {
            key = try TouchIDKey.create()
            // The public key goes inline in the admin script: no staged file.
            script = try TouchIDAdmin.enrollCommand(publicKeyPEM: key.publicKey.pemRepresentation)
        } catch {
            fail(L10n.tr("touchid.key_create_failed", error.localizedDescription), title: Self.touchIDTitle)
            return
        }
        busy = true
        Task {
            let result = await runAdmin(script)
            switch result {
            case .cancelled:
                busy = false
                return
            case .failed(let msg):
                busy = false
                fail(msg.isEmpty ? L10n.tr("touchid.enable_failed") : msg, title: Self.touchIDTitle)
            case .ok:
                // The helper must now hold this very key.
                let client = client, expected = TouchIDKeyID.of(key.publicKey)
                let check = await Task.detached { TouchIDKeyCheck.check(client, expected: expected) }.value
                busy = false
                guard TouchIDKeyCheck.keepsKeyAfterEnroll(check) else {
                    fail(TouchIDKeyCheck.afterEnroll(check) ?? L10n.tr("touchid.enable_failed"), title: Self.touchIDTitle)
                    return
                }
                do { try TouchIDKey.save(key, state: state) } catch {
                    let reason = (error as? PrivateFileError)?.message ?? error.localizedDescription
                    fail(L10n.tr("touchid.key_save_failed", reason),
                         title: Self.touchIDTitle)
                    return
                }
                // Kept even on a mismatch, so that « Désactiver Touch ID »
                // (unenroll) is offered; every action checks keyid first.
                touchIDEnabled = true
                if let warning = TouchIDKeyCheck.afterEnroll(check) {
                    fail(warning, title: Self.touchIDTitle)
                    return
                }
                inform(L10n.tr("touchid.enabled.text"), title: L10n.tr("touchid.enabled.title"))
            }
        }
    }

    /// Forgets the key in the helper (administrator password), then the app's copy.
    func disableTouchID() {
        guard !busy, touchIDEnabled else { return }
        beginAction()
        // No helper: nothing holds the public key any more.
        guard setup != .helperMissing else {
            forgetTouchIDKey()
            return
        }
        guard helperReady() else { return }
        busy = true
        Task {
            let result = await runAdmin(TouchIDAdmin.unenrollCommand())
            busy = false
            switch result {
            case .cancelled: return
            case .failed(let msg):
                fail(msg.isEmpty ? L10n.tr("touchid.disable_failed") : msg, title: L10n.tr("touchid.disable_failed.title"))
            case .ok: forgetTouchIDKey()
            }
        }
    }

    // MARK: Import, folder, login item

    /// Choose .conf files or ZIP archives, validate them with user rights, then
    /// import the whole batch through one admin prompt.
    func importConfigs() {
        guard !busy, setup == .ok else { return }
        beginAction()
        guard helperReady() else { return }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = L10n.tr("import.panel")
        panel.allowedContentTypes = [UTType(filenameExtension: "conf"), .zip].compactMap { $0 }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        let existing = Set(tunnels.map(\.name))
        busy = true
        Task {
            let (found, unread) = await Task.detached { Self.gatherConfs(urls) }.value
            let plan = Importer.plan(found.map(ImportCandidate.init(file:)), existing: existing)
            await runImport(plan, unread: unread, skippedTitle: L10n.tr("import.skipped_files"),
                            nothingFound: L10n.tr("import.none_found"))
        }
    }

    static var officialTitle: String { L10n.tr("official.title") }

    /// Lists the official app's tunnels (keychain attributes only), lets the user
    /// tick some, reads them (macOS asks for each), then imports them like files.
    func importFromOfficialApp() {
        guard !busy, setup == .ok else { return }
        beginAction()
        guard helperReady() else { return }
        busy = true
        let existing = Set(tunnels.map(\.name))
        Task {
            let listed: Result<[OfficialTunnels.Entry], Error> = await Task.detached {
                Result { try OfficialTunnels.list(reader: OfficialKeychain()) }
            }.value
            let entries: [OfficialTunnels.Entry]
            switch listed {
            case .success(let e): entries = e
            case .failure(let error):
                busy = false
                let msg = (error as? KeychainReadError)?.message ?? L10n.tr("official.keychain_failed")
                fail(L10n.tr("official.list_failed", msg), title: Self.officialTitle)
                return
            }
            guard !entries.isEmpty else {
                busy = false
                inform(L10n.tr("official.none"), title: Self.officialTitle)
                return
            }
            let chosen = chooseOfficial(entries)
            guard !chosen.isEmpty else {
                busy = false
                return
            }
            let planned: Result<ImportPlan, Error> = await Task.detached {
                Result { try OfficialTunnels.plan(accounts: chosen, reader: OfficialKeychain(), existing: existing) }
            }.value
            let plan: ImportPlan
            switch planned {
            case .success(let p): plan = p
            case .failure(let error):
                busy = false
                fail((error as? ImportError)?.message ?? L10n.tr("import.failed"), title: L10n.tr("import.failed.title"))
                return
            }
            await runImport(plan, unread: [], skippedTitle: L10n.tr("official.skipped"),
                            nothingFound: L10n.tr("official.nothing"),
                            note: L10n.tr("official.note"))
        }
    }

    /// Checkbox list (all ticked); returns the ticked accounts, or none on cancel.
    private func chooseOfficial(_ entries: [OfficialTunnels.Entry]) -> [String] {
        let boxes = entries.map { e -> NSButton in
            let b = NSButton(checkboxWithTitle: e.name, target: nil, action: nil)
            b.state = .on
            return b
        }
        let stack = NSStackView(views: boxes)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        let fitting = stack.fittingSize
        let height = min(fitting.height, 300)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: max(fitting.width, 260), height: height))
        scroll.hasVerticalScroller = fitting.height > height
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: scroll.frame.width, height: fitting.height))
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
        ])
        scroll.documentView = doc

        let alert = NSAlert()
        alert.messageText = L10n.tr("official.pick.title")
        alert.informativeText = L10n.tr("official.pick.text")
        alert.accessoryView = scroll
        alert.addButton(withTitle: L10n.tr("import.button"))
        alert.addButton(withTitle: L10n.tr("common.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return [] }
        return zip(entries, boxes).filter { $0.1.state == .on }.map(\.0.account)
    }

    /// Confirms renames and skipped items, then imports the plan through one admin
    /// prompt and reports. `note` is added to the summary. Clears `busy`.
    private func runImport(_ plan: ImportPlan, unread: [SkippedFile], skippedTitle: String,
                           nothingFound: String, note: String? = nil) async {
        let skipped = unread + plan.skipped
        guard !plan.items.isEmpty else {
            busy = false
            let lines = skipped.isEmpty ? [nothingFound]
                : Importer.capped(skipped.map { L10n.tr("common.item_reason", $0.path, $0.reason) })
            present(title: L10n.tr("import.failed.title"), lines: lines, buttons: [L10n.tr("common.ok")])
            return
        }
        if !plan.renamed.isEmpty || !skipped.isEmpty {
            var lines: [String] = []
            if !plan.renamed.isEmpty {
                lines.append(L10n.tr("import.renamed"))
                lines += plan.renamed.map { "  \($0.from) → \($0.to)" }
            }
            if !skipped.isEmpty {
                if !lines.isEmpty { lines.append("") }
                lines.append(skippedTitle)
                lines += skipped.map { "  " + L10n.tr("common.item_reason", $0.path, $0.reason) }
            }
            let go = present(title: L10n.tr("import.confirm.title", plan.items.count),
                             lines: Importer.capped(lines), buttons: [L10n.tr("import.button"), L10n.tr("common.cancel")])
            guard go else {
                busy = false
                return
            }
        }
        var items = plan.items
        var outcomes: [ImportOutcome] = []
        if touchIDEnabled {
            // Same checks as the password path, before any prompt.
            let ops: [SignedCommand]
            do {
                try Importer.check(items: items)
                ops = try items.map { try SignedCommand.import($0.name, content: $0.content) }
            } catch {
                busy = false
                fail(Self.stagingMessage(error) ?? L10n.tr("import.failed"), title: L10n.tr("import.failed.title"))
                return
            }
            let flow = await runSigned(ops, reason: TouchIDAdmin.importReason(count: ops.count),
                                       title: L10n.tr("import.failed.title"))
            var password = false
            switch flow {
            case .disabled: password = true
            case .cancelled: break
            case .done(let r), .abandoned(let r): outcomes = Importer.outcomes(items: items, results: r)
            case .password(let r):
                outcomes = Importer.outcomes(items: items, results: r)
                password = true
            }
            let tried = Array(items.prefix(outcomes.count))
            items = password ? Array(items.dropFirst(outcomes.count)) : []
            if items.isEmpty {
                if !outcomes.isEmpty { await refresh() }
                busy = false
                if !outcomes.isEmpty { reportBatch(tried, outcomes: outcomes, note: note) }
                return
            }
        }
        // The configs go to root as private files read with the user's rights,
        // never on a command line.
        let staging: ConfStaging
        let script: String
        do {
            staging = try ConfStaging()
            do {
                script = try Importer.batchCommand(items: items, reader: try ConfReader.asUser(NSUserName()),
                                                   stage: staging.stage)
            } catch {
                staging.remove()
                throw error
            }
        } catch {
            if !outcomes.isEmpty { await refresh() }
            busy = false
            fail(Self.stagingMessage(error) ?? L10n.tr("import.failed"), title: L10n.tr("import.failed.title"))
            return
        }
        defer { staging.remove() }
        let result = await runAdmin(script)
        await refresh()
        busy = false
        // Items imported with Touch ID before the switch to the password.
        let signed = Array(plan.items.prefix(outcomes.count))
        switch result {
        case .cancelled:
            if !outcomes.isEmpty { reportBatch(signed, outcomes: outcomes, note: note) }
        case .failed(let msg):
            var text = msg.isEmpty ? L10n.tr("import.failed_run") : msg
            let already = outcomes.compactMap { o -> String? in
                if case .imported(let n) = o { return n } else { return nil }
            }
            if !already.isEmpty { text += "\n" + L10n.tr("import.already_touchid", already.joined(separator: ", ")) }
            fail(text, title: L10n.tr("import.failed.title"))
        case .ok(let out):
            reportBatch(signed + items, outcomes: outcomes + Importer.parseBatchOutput(out), note: note)
        }
    }

    /// French text for a failure while staging or building an admin command.
    private nonisolated static func stagingMessage(_ error: Error) -> String? {
        if let e = error as? ImportError { return e.message }
        if let e = error as? PrivateFileError { return L10n.tr("import.temp_failed", e.message) }
        return nil
    }

    private func reportBatch(_ items: [ImportItem], outcomes: [ImportOutcome], note: String? = nil) {
        var imported = Set<String>(), reasons: [String: String] = [:]
        for o in outcomes {
            switch o {
            case .imported(let n): imported.insert(n)
            case .failed(let n, let reason): reasons[n] = reason
            }
        }
        let done = items.filter { imported.contains($0.name) }.count
        let failures = items.filter { !imported.contains($0.name) }.map { it in
            let reason = reasons[it.name].flatMap { $0.isEmpty ? nil : $0 } ?? L10n.tr("common.no_message")
            return L10n.tr("common.item_reason", it.name, reason)
        }
        var summary = L10n.tr("import.done", done)
        if let note, done > 0 { summary += "\n" + note }
        if failures.isEmpty {
            inform(summary, title: L10n.tr("import.done.title"))
        } else {
            fail(([summary, L10n.tr("common.failures")] + Importer.capped(failures)).joined(separator: "\n"), title: L10n.tr("import.incomplete.title"),
                 menuMessage: Importer.failureSummary(count: failures.count))
        }
    }


    /// Reads the chosen files (user rights): .conf as is, ZIPs extracted to a temp folder.
    private nonisolated static func gatherConfs(_ urls: [URL]) -> ([CollectedConf], [SkippedFile]) {
        var confs: [CollectedConf] = [], skipped: [SkippedFile] = []
        for url in urls {
            let file = url.lastPathComponent
            switch url.pathExtension.lowercased() {
            case "zip":
                do {
                    let r = try ConfCollector.readZip(url)
                    confs += r.confs.map { CollectedConf(path: file + "/" + $0.path, content: $0.content) }
                    skipped += r.skipped.map { SkippedFile(path: file + "/" + $0.path, reason: $0.reason) }
                    if r.confs.isEmpty && r.skipped.isEmpty {
                        skipped.append(SkippedFile(path: file, reason: L10n.tr("import.skip.no_conf_in_zip")))
                    }
                } catch {
                    let msg = (error as? ConfCollector.ZipError)?.message ?? L10n.tr("import.zip.unreadable")
                    skipped.append(SkippedFile(path: file, reason: msg))
                }
            case "conf":
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values?.isRegularFile == true else {
                    skipped.append(SkippedFile(path: file, reason: L10n.tr("import.skip.not_regular")))
                    continue
                }
                guard (values?.fileSize ?? 0) <= Importer.maxBytes else {
                    skipped.append(SkippedFile(path: file, reason: ImportError.tooLarge.message))
                    continue
                }
                guard let data = try? Data(contentsOf: url), data.count <= Importer.maxBytes else {
                    skipped.append(SkippedFile(path: file, reason: L10n.tr("import.skip.unreadable")))
                    continue
                }
                confs.append(CollectedConf(path: file, content: data))
            default:
                skipped.append(SkippedFile(path: file, reason: L10n.tr("import.skip.wrong_type")))
            }
        }
        return (confs, skipped)
    }

    /// The configs folder is root 700: the Finder cannot list it, so explain instead.
    func showConfigFolderInfo() {
        let open = present(
            title: L10n.tr("folder.title"),
            lines: [L10n.tr("folder.where"), L10n.tr("folder.finder")],
            buttons: [L10n.tr("folder.open_etc"), L10n.tr("common.ok")])
        if open { NSWorkspace.shared.open(URL(fileURLWithPath: "/etc")) }
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleLaunchAtLogin() {
        beginAction()
        do {
            if launchAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            fail(L10n.tr("login.failed", error.localizedDescription))
        }
        objectWillChange.send()
    }
}

/// Top-down layout for the checkbox list.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
