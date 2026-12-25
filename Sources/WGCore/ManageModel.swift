import Foundation

extension TunnelRow {
    /// State column of the « Gérer les tunnels » window.
    public var stateText: String { active ? "● actif" : "○ inactif" }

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

    public static let activeHelp = "Désactive le tunnel pour le modifier"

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
