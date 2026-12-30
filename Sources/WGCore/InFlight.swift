/// Tunnels whose up or down has not returned yet. A root wg-quick cannot be
/// stopped from the app, so an operation can outlive its deadline: the name
/// stays here until the real call returns, and no other toggle (menu, manager
/// window, Quit) starts on that tunnel meanwhile.
public struct InFlight: Equatable, Sendable {
    public private(set) var names: Set<String> = []

    public init() {}

    public func canToggle(_ name: String) -> Bool { !names.contains(name) }

    /// Records an operation on `name`; false when one is already running.
    public mutating func begin(_ name: String) -> Bool { names.insert(name).inserted }

    /// The operation on `name` returned (success, failure or late after a timeout).
    public mutating func end(_ name: String) { names.remove(name) }

    /// Quit: the active tunnels to bring down now, in order, and those skipped
    /// because an operation on them is still running (reported as failures).
    public func quitPlan(_ active: [String]) -> (down: [String], skipped: [DownResult]) {
        (active.filter(canToggle),
         active.filter { !canToggle($0) }.map { .failed($0, reason: L10n.tr("quit.in_progress")) })
    }
}
