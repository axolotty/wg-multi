import Foundation
import Testing
@testable import WGCore

private func row(_ name: String, active: Bool = false, rx: UInt64 = 0, tx: UInt64 = 0) -> TunnelRow {
    TunnelRow(name: name, address: "10.0.0.2/32", active: active, rx: rx, tx: tx)
}

private let rows = [row("a"), row("b"), row("on", active: true, rx: 1, tx: 2)]

// MARK: Columns

@Test func manageColumnsTexts() {
    #expect(row("a").stateText == "○ inactif")
    #expect(row("a", active: true).stateText == "● actif")
    #expect(row("a", active: true, rx: 1_500_000, tx: 999).trafficText == "↓ 1,5 Mo ↑ 999 o")
    #expect(row("a", rx: 5, tx: 5).trafficText == "")
}

// MARK: Buttons

@Test func manageNothingSelected() {
    let a = ManageActions(rows: rows, selection: [])
    #expect(a == ManageActions(canEdit: false, canExport: false, canDelete: false, help: nil))
}

@Test func manageOneInactive() {
    let a = ManageActions(rows: rows, selection: ["a"])
    #expect(a == ManageActions(canEdit: true, canExport: true, canDelete: true, help: nil))
}

@Test func manageOneActive() {
    let a = ManageActions(rows: rows, selection: ["on"])
    #expect(a == ManageActions(canEdit: false, canExport: true, canDelete: false,
                               help: "Désactive le tunnel pour le modifier"))
}

@Test func manageSeveralInactive() {
    let a = ManageActions(rows: rows, selection: ["a", "b"])
    #expect(a == ManageActions(canEdit: false, canExport: false, canDelete: true, help: nil))
}

@Test func manageSeveralWithAnActiveOne() {
    let a = ManageActions(rows: rows, selection: ["a", "on"])
    #expect(a == ManageActions(canEdit: false, canExport: false, canDelete: false,
                               help: "Désactive le tunnel pour le modifier"))
}

@Test func manageIgnoresVanishedNames() {
    // A deleted tunnel may stay selected until the table updates.
    #expect(ManageActions(rows: rows, selection: ["gone"]) == ManageActions(rows: rows, selection: []))
    #expect(ManageActions(rows: rows, selection: ["gone", "a"]) == ManageActions(rows: rows, selection: ["a"]))
    #expect(ManageActions.selected(rows: rows, selection: ["b", "gone", "a"]) == ["a", "b"])
}

// MARK: Traffic refresh

@Test func trafficUpdateKeepsRowsAndAddresses() {
    let status = [TunnelStatus(name: "on", interface: "utun4", rx: 100, tx: 200)]
    let updated = MenuModel.updatingTraffic(rows: rows, status: status)
    #expect(updated == [row("a"), row("b"), row("on", active: true, rx: 100, tx: 200)])
}

@Test func trafficUpdateNeedsFullLoadWhenActivityChanges() {
    let none: [TunnelStatus] = []
    #expect(MenuModel.updatingTraffic(rows: rows, status: none) == nil)
    let more = [TunnelStatus(name: "on", interface: "utun4", rx: 1, tx: 2),
                TunnelStatus(name: "a", interface: "utun5", rx: 0, tx: 0)]
    #expect(MenuModel.updatingTraffic(rows: rows, status: more) == nil)
    // An unknown tunnel (imported meanwhile) is up.
    let unknown = [TunnelStatus(name: "on", interface: "utun4", rx: 1, tx: 2),
                   TunnelStatus(name: "new", interface: "utun6", rx: 0, tx: 0)]
    #expect(MenuModel.updatingTraffic(rows: rows, status: unknown) == nil)
}
