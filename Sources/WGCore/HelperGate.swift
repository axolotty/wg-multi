import Foundation

/// Actions that need the helper of this app's version. An older helper (v1)
/// refuses `import NAME SHA256` and `replace NAME SHA256` with a usage error,
/// and its sudoers rule has no `keyid`: import (files, official app), saving
/// in the editor (rename, replace), delete, export (and so edit), Touch ID on
/// and off are blocked until the helper is updated. Turning tunnels on and
/// off is not: list, status, show, up and down are unchanged.
public enum HelperGate {
    /// The prompt shown instead of a blocked action, nil when the installed
    /// files are this app's. Its first button starts the helper update (the
    /// one of the menu: the warning of `.modified` included).
    public static func blocker(_ files: InstalledFiles) -> InstalledFiles.Prompt? {
        guard files != .current else { return nil }
        // Modified files are not an older helper: say what was found.
        let text = files == .modified ? L10n.tr("gate.text.modified") : L10n.tr("gate.text")
        return InstalledFiles.Prompt(title: L10n.tr("gate.title"), text: text,
                                     buttons: [L10n.tr("gate.update"), L10n.tr("common.cancel")])
    }

    /// `button` is the index of the alert button chosen: only the first updates.
    public static func confirmsUpdate(button: Int) -> Bool { button == 0 }

    /// The alert of the first launch check: only for a working helper of an
    /// older version. Modified files keep their own warning (never a one-click
    /// update), and a missing or untrusted helper has the install item.
    public static func launchPrompt(setup: SetupState, files: InstalledFiles) -> InstalledFiles.Prompt? {
        guard setup == .ok, files == .outdated else { return nil }
        return InstalledFiles.Prompt(title: L10n.tr("helper_update.launch.title"),
                                     text: L10n.tr("helper_update.launch.text"),
                                     buttons: [L10n.tr("gate.update"), L10n.tr("helper_update.later")])
    }

    /// An older helper's answer to a command it does not know: exit 2 and its
    /// usage line.
    public static func isOutdatedUsage(status: Int32, text: String) -> Bool {
        status == 2 && text.contains("usage")
    }

    /// The helper's usage line (with or without its « wg-multi : » prefix).
    static func isUsageLine(_ text: String) -> Bool {
        text.hasPrefix("usage : helper ")
    }

    /// What the user sees for an older helper's usage error.
    public static var outdatedText: String { L10n.tr("helper.outdated") }
}

/// The launch alert of `HelperGate`, decided once: when the first load
/// (setup) and the first comparison of the installed files have both come in.
public struct LaunchOffer: Equatable, Sendable {
    private var setup: SetupState?
    private var files: InstalledFiles?
    private var decided = false

    public init() {}

    /// The prompt to show now, at most once.
    public mutating func record(setup: SetupState) -> InstalledFiles.Prompt? {
        if self.setup == nil { self.setup = setup }
        return decide()
    }

    public mutating func record(files: InstalledFiles) -> InstalledFiles.Prompt? {
        if self.files == nil { self.files = files }
        return decide()
    }

    private mutating func decide() -> InstalledFiles.Prompt? {
        guard !decided, let setup, let files else { return nil }
        decided = true
        return HelperGate.launchPrompt(setup: setup, files: files)
    }
}
