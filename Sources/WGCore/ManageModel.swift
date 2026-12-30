import Foundation

extension TunnelRow {
    /// State column of the « Gérer les tunnels » window.
    public var stateText: String { L10n.tr(active ? "manage.state.active" : "manage.state.inactive") }

    /// Traffic column: "↓ x ↑ y" for an active tunnel, empty otherwise.
    public var trafficText: String {
        active ? "↓ \(MenuModel.formatBytes(rx)) ↑ \(MenuModel.formatBytes(tx))" : ""
    }
}

/// Which buttons of the « Gérer les tunnels » window apply to the selection.
public struct ManageActions: Equatable, Sendable {
    public let canEdit: Bool
    public let canExport: Bool
    public let canDelete: Bool
    /// Why Modifier/Supprimer are greyed out, when an active tunnel is selected.
    public let help: String?

    public static var activeHelp: String { L10n.tr("manage.active_help") }
    /// Tooltip of the rows: what a double-click does.
    public static var toggleHint: String { L10n.tr("manage.toggle_hint") }

    public init(canEdit: Bool, canExport: Bool, canDelete: Bool, help: String?) {
        self.canEdit = canEdit
        self.canExport = canExport
        self.canDelete = canDelete
        self.help = help
    }

    /// Names that are not (or no longer) in `rows` are ignored.
    public init(rows: [TunnelRow], selection: Set<String>) {
        let chosen = rows.filter { selection.contains($0.name) }
        let anyActive = chosen.contains { $0.active }
        self.init(canEdit: chosen.count == 1 && !anyActive,
                  canExport: chosen.count == 1,
                  canDelete: !chosen.isEmpty && !anyActive,
                  help: anyActive ? Self.activeHelp : nil)
    }

    /// The selected names still in `rows`, in the rows' order.
    public static func selected(rows: [TunnelRow], selection: Set<String>) -> [String] {
        rows.map(\.name).filter { selection.contains($0) }
    }

    /// The tunnel a double-click (or Return) turns on or off: the only selected
    /// name still in `rows`; nil when none or several are concerned.
    public static func toggleTarget(rows: [TunnelRow], selection: Set<String>) -> String? {
        let chosen = selected(rows: rows, selection: selection)
        return chosen.count == 1 ? chosen[0] : nil
    }

    /// The selection without names gone from `rows`, or nil when nothing is gone
    /// (so that a traffic update does not write the selection).
    public static func pruned(selection: Set<String>, rows: [TunnelRow]) -> Set<String>? {
        let kept = selection.intersection(rows.map(\.name))
        return kept == selection ? nil : kept
    }
}

extension MenuModel {
    /// The rows with fresh traffic from `status`, or nil when the set of active
    /// tunnels changed (a full load is then needed for addresses and configs).
    public static func updatingTraffic(rows: [TunnelRow], status: [TunnelStatus]) -> [TunnelRow]? {
        let byName = Dictionary(status.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        guard Set(byName.keys) == Set(rows.filter(\.active).map(\.name)) else { return nil }
        return rows.map { r in
            guard let s = byName[r.name] else { return r }
            return TunnelRow(name: r.name, address: r.address, active: true, rx: s.rx, tx: s.tx)
        }
    }
}

public enum TrafficDecision: Equatable, Sendable {
    /// New rows (traffic only); unchanged rows are returned as they are.
    case update([TunnelRow])
    /// Reload everything (list, show, status).
    case fullRefresh
    /// Keep the rows as they are.
    case nothing
}

/// Decides what each 2 s tick of the manager window does. A full refresh runs when
/// the set of active tunnels changed since the previous tick; when status and the
/// rows keep disagreeing (or status keeps failing), at most every `minInterval`.
public struct TrafficTicker: Sendable {
    public static let minInterval: TimeInterval = 30
    private var lastActive: Set<String>?
    private var lastFull: Date?

    public init() {}

    public mutating func decide(rows: [TunnelRow], status: [TunnelStatus]?, now: Date) -> TrafficDecision {
        let due = lastFull.map { now.timeIntervalSince($0) >= Self.minInterval } ?? true
        guard let status else {
            lastActive = nil
            return full(now, due: due) ?? .nothing
        }
        let active = Set(status.map(\.name))
        let changed = active != lastActive
        lastActive = active
        if let updated = MenuModel.updatingTraffic(rows: rows, status: status) { return .update(updated) }
        if let f = full(now, due: changed || due) { return f }
        // Mismatch already seen: refresh the traffic of the rows that match.
        let byName = Dictionary(status.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return .update(rows.map { r in
            guard r.active, let s = byName[r.name] else { return r }
            return TunnelRow(name: r.name, address: r.address, active: true, rx: s.rx, tx: s.tx)
        })
    }

    private mutating func full(_ now: Date, due: Bool) -> TrafficDecision? {
        guard due else { return nil }
        lastFull = now
        return .fullRefresh
    }
}
