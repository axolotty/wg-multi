import Foundation
import Testing
@testable import WGCore

private func row(_ name: String, active: Bool = false, rx: UInt64 = 0, tx: UInt64 = 0) -> TunnelRow {
    TunnelRow(name: name, address: "10.0.0.2/32", active: active, rx: rx, tx: tx)
}

private let rows = [row("a"), row("b"), row("on", active: true, rx: 1, tx: 2)]

// MARK: Columns

@Test(.fr) func manageColumnsTexts() {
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

@Test(.fr) func manageOneActive() {
    let a = ManageActions(rows: rows, selection: ["on"])
    #expect(a == ManageActions(canEdit: false, canExport: true, canDelete: false,
                               help: "Désactive le tunnel pour le modifier"))
}

@Test func manageSeveralInactive() {
    let a = ManageActions(rows: rows, selection: ["a", "b"])
    #expect(a == ManageActions(canEdit: false, canExport: false, canDelete: true, help: nil))
}

@Test(.fr) func manageSeveralWithAnActiveOne() {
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

// MARK: Traffic ticker

private func st(_ name: String, rx: UInt64 = 1, tx: UInt64 = 2) -> TunnelStatus {
    TunnelStatus(name: name, interface: "utun4", rx: rx, tx: tx)
}

@Test func tickerUpdatesWhenStatusMatches() {
    var t = TrafficTicker()
    let d = t.decide(rows: rows, status: [st("on", rx: 7, tx: 8)], now: Date(timeIntervalSince1970: 0))
    #expect(d == .update([row("a"), row("b"), row("on", active: true, rx: 7, tx: 8)]))
}

@Test func tickerReloadsOnceWhenActivityChanges() {
    var t = TrafficTicker()
    let t0 = Date(timeIntervalSince1970: 1000)
    #expect(t.decide(rows: rows, status: [st("on")], now: t0) != .fullRefresh)
    // "a" goes up: reload at once.
    let up = [st("on"), st("a")]
    #expect(t.decide(rows: rows, status: up, now: t0 + 2) == .fullRefresh)
    // Still mismatched (e.g. the reload did not see it): no reload on every tick.
    let next = t.decide(rows: rows, status: up, now: t0 + 4)
    #expect(next == .update([row("a"), row("b"), row("on", active: true, rx: 1, tx: 2)]))
    #expect(t.decide(rows: rows, status: up, now: t0 + 31) == .update(rows.map {
        $0.name == "on" ? row("on", active: true, rx: 1, tx: 2) : $0 }))
    // ...but at most every 30 s.
    #expect(t.decide(rows: rows, status: up, now: t0 + 33) == .fullRefresh)
    #expect(t.decide(rows: rows, status: up, now: t0 + 35) != .fullRefresh)
}

@Test func tickerFirstMismatchReloads() {
    var t = TrafficTicker()
    #expect(t.decide(rows: rows, status: [], now: Date(timeIntervalSince1970: 0)) == .fullRefresh)
}

@Test func tickerStatusFailureIsRateLimited() {
    var t = TrafficTicker()
    let t0 = Date(timeIntervalSince1970: 1000)
    #expect(t.decide(rows: rows, status: nil, now: t0) == .fullRefresh)
    #expect(t.decide(rows: rows, status: nil, now: t0 + 2) == .nothing)
    #expect(t.decide(rows: rows, status: nil, now: t0 + 29) == .nothing)
    #expect(t.decide(rows: rows, status: nil, now: t0 + 30) == .fullRefresh)
}

@Test func prunedSelectionOnlyWhenChanged() {
    #expect(ManageActions.pruned(selection: ["a", "on"], rows: rows) == nil)
    #expect(ManageActions.pruned(selection: [], rows: rows) == nil)
    #expect(ManageActions.pruned(selection: ["a", "gone"], rows: rows) == ["a"])
}

// MARK: Double-click

@Test func toggleTargetIsTheOnlyRow() {
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["a"]) == "a")
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["on"]) == "on")
}

@Test func toggleTargetNoneForSeveralRows() {
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["a", "b"]) == nil)
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["a", "on"]) == nil)
}

@Test func toggleTargetNoneForEmptyOrVanished() {
    #expect(ManageActions.toggleTarget(rows: rows, selection: []) == nil)
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["gone"]) == nil)
    // A vanished name next to a real one: only the real one is concerned.
    #expect(ManageActions.toggleTarget(rows: rows, selection: ["gone", "b"]) == "b")
}

@Test(.fr) func toggleHintFrench() {
    #expect(ManageActions.toggleHint == "Double-clic pour activer ou désactiver un tunnel")
}

@Test(.en) func toggleHintEnglish() {
    #expect(ManageActions.toggleHint == "Double-click to turn a tunnel on or off")
}
