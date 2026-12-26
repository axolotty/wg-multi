import Foundation

/// The alert shown when the menu's Quit finds active tunnels.
public struct QuitPrompt: Equatable, Sendable {
    /// The active tunnels, which « Turn Off and Quit » brings down.
    public let names: [String]
    public let title: String
    public let text: String
    /// In order: turn off and quit (default), leave on and quit, cancel.
    public let buttons: [String]
}

public enum QuitDecision: Equatable, Sendable {
    case quitNow
    case ask(QuitPrompt)
}

public enum QuitChoice: Equatable, Sendable {
    case turnOffAndQuit, leaveOnAndQuit, cancel
}

/// Result of bringing one tunnel down before quitting.
public enum DownResult: Equatable, Sendable {
    case down(String)
    case failed(String, reason: String)
}

public enum QuitOutcome: Equatable, Sendable {
    case quit
    /// Some tunnels are still up: the app stays open and reports them.
    case stayOpen(title: String, message: String, menuMessage: String)
}

/// The menu's Quit only (never logout, shutdown or the updater's relaunch):
/// active tunnels are root processes that outlive the app, so ask first.
public enum QuitGuard {
    /// Active tunnels, in menu order, from a fresh `helper status`. When status
    /// failed (nil), the rows of the last refresh are used instead.
    public static func activeNames(rows: [TunnelRow], status: [TunnelStatus]?) -> [String] {
        guard let status else { return rows.filter(\.active).map(\.name) }
        let up = Set(status.map(\.name))
        let listed = rows.map(\.name).filter { up.contains($0) }
        let known = Set(listed)
        var unlisted: [String] = []
        for s in status where !known.contains(s.name) && !unlisted.contains(s.name) {
            unlisted.append(s.name)
        }
        return listed + unlisted
    }

    public static func decide(active: [String]) -> QuitDecision {
        guard !active.isEmpty else { return .quitNow }
        return .ask(QuitPrompt(
            names: active,
            title: L10n.tr("quit.active.title", active.count),
            text: L10n.tr("quit.active.text", active.count),
            buttons: [L10n.tr("quit.turn_off"), L10n.tr("quit.leave_on"), L10n.tr("common.cancel")]))
    }

    /// `button` is the index of the alert button chosen; anything else cancels.
    public static func choice(button: Int) -> QuitChoice {
        switch button {
        case 0: return .turnOffAndQuit
        case 1: return .leaveOnAndQuit
        default: return .cancel
        }
    }

    public static func afterDown(_ results: [DownResult]) -> QuitOutcome {
        let failures: [String] = results.compactMap {
            if case .failed(let name, let reason) = $0 { return L10n.tr("common.item_reason", name, reason) }
            return nil
        }
        guard !failures.isEmpty else { return .quit }
        let message = ([L10n.tr("quit.failed.text"), L10n.tr("common.failures")] + Importer.capped(failures))
            .joined(separator: "\n")
        return .stayOpen(title: L10n.tr("quit.failed.title"), message: message,
                         menuMessage: L10n.tr("quit.failure_summary", failures.count))
    }
}
