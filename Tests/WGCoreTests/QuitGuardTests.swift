import Testing
@testable import WGCore

private func row(_ name: String, active: Bool) -> TunnelRow {
    TunnelRow(name: name, address: nil, active: active, rx: 0, tx: 0)
}

private func status(_ name: String) -> TunnelStatus {
    TunnelStatus(name: name, interface: "utun9", rx: 0, tx: 0)
}

// MARK: Active tunnels

@Test func activeNamesComeFromFreshStatus() {
    // "b" dropped since the last refresh; "c" came up.
    let rows = [row("a", active: true), row("b", active: true), row("c", active: false)]
    #expect(QuitGuard.activeNames(rows: rows, status: [status("c"), status("a")]) == ["a", "c"])
}

@Test func activeNamesKeepUnlistedTunnelsLast() {
    let rows = [row("a", active: false)]
    #expect(QuitGuard.activeNames(rows: rows, status: [status("z"), status("a")]) == ["a", "z"])
}

@Test func activeNamesFallBackToRowsWhenStatusFails() {
    let rows = [row("a", active: true), row("b", active: false), row("c", active: true)]
    #expect(QuitGuard.activeNames(rows: rows, status: nil) == ["a", "c"])
}

@Test func noActiveTunnel() {
    #expect(QuitGuard.activeNames(rows: [row("a", active: false)], status: []) == [])
}

// MARK: Decision

@Test func quitsAtOnceWithoutActiveTunnels() {
    #expect(QuitGuard.decide(active: []) == .quitNow)
}

@Test(.fr) func asksWhenTunnelsAreActive() {
    guard case .ask(let p) = QuitGuard.decide(active: ["home", "work"]) else {
        Issue.record("expected a prompt")
        return
    }
    #expect(p.names == ["home", "work"])
    #expect(p.title == "2 tunnels sont actifs")
    #expect(p.text.contains("restent connectés"))
    #expect(p.buttons == ["Désactiver et quitter", "Laisser actifs et quitter", "Annuler"])
}

@Test(.fr) func singularTitle() {
    guard case .ask(let p) = QuitGuard.decide(active: ["home"]) else {
        Issue.record("expected a prompt")
        return
    }
    #expect(p.title == "1 tunnel est actif")
    #expect(p.text == "Le désactiver avant de quitter ? Sinon il reste connecté après la fermeture de WG-Multi.")
}

@Test(.en) func englishPrompt() {
    guard case .ask(let p) = QuitGuard.decide(active: ["a", "b", "c"]) else {
        Issue.record("expected a prompt")
        return
    }
    #expect(p.title == "3 tunnels are active")
    #expect(p.text.contains("stay connected"))
    #expect(p.buttons == ["Turn Off and Quit", "Leave On and Quit", "Cancel"])
    guard case .ask(let one) = QuitGuard.decide(active: ["a"]) else { return }
    #expect(one.title == "1 tunnel is active")
}

@Test func buttonsMapToChoicesInOrder() {
    #expect(QuitGuard.choice(button: 0) == .turnOffAndQuit)
    #expect(QuitGuard.choice(button: 1) == .leaveOnAndQuit)
    #expect(QuitGuard.choice(button: 2) == .cancel)
    // Escape or anything unexpected never quits.
    #expect(QuitGuard.choice(button: -1) == .cancel)
    #expect(QuitGuard.choice(button: 7) == .cancel)
}

// MARK: After the downs

private func report(_ outcome: QuitOutcome) -> (title: String, message: String, menu: String)? {
    guard case .stayOpen(let t, let m, let mm) = outcome else {
        Issue.record("expected stayOpen, got \(outcome)")
        return nil
    }
    return (t, m, mm)
}

@Test func quitsWhenEveryTunnelIsDown() {
    #expect(QuitGuard.afterDown([.down("a"), .down("b")], stillActive: []) == .quit)
    #expect(QuitGuard.afterDown([], stillActive: []) == .quit)
}

@Test func ignoresAFailedDownOfATunnelNoLongerActive() {
    // "b" dropped during the alert: its down failed, but it is off.
    #expect(QuitGuard.afterDown([.down("a"), .failed("b", reason: "boom")], stillActive: []) == .quit)
}

@Test(.fr) func staysOpenAndReportsFailures() {
    let outcome = QuitGuard.afterDown([.down("a"), .failed("b", reason: "boom"), .failed("c", reason: "bang")],
                                      stillActive: ["b", "c"])
    guard let r = report(outcome) else { return }
    #expect(r.title == "Désactivation incomplète")
    #expect(r.message == "WG-Multi reste ouvert.\nÉchecs :\nb : boom\nc : bang")
    #expect(r.menu == "2 tunnels non désactivés (détails dans l'alerte)")
}

@Test(.fr) func aTunnelStillActiveIsAFailure() {
    // "a" went down but is up again; "n" came up after the alert.
    guard let r = report(QuitGuard.afterDown([.down("a")], stillActive: ["a", "n"])) else { return }
    #expect(r.message == "WG-Multi reste ouvert.\nÉchecs :\na : toujours actif\nn : toujours actif")
    #expect(r.menu == "2 tunnels non désactivés (détails dans l'alerte)")
}

@Test(.fr) func unknownStateAfterTheDownsUsesTheirResults() {
    #expect(QuitGuard.afterDown([.down("a")], stillActive: nil) == .quit)
    guard let r = report(QuitGuard.afterDown([.down("a"), .failed("b", reason: "boom")], stillActive: nil)) else { return }
    #expect(r.message == "WG-Multi reste ouvert.\nÉchecs :\nb : boom")
}

@Test(.fr) func aTimedOutDownIsAFailure() {
    #expect(DownResult.timedOut("x") == .failed("x", reason: "pas de réponse"))
    guard let r = report(QuitGuard.afterDown([.timedOut("x")], stillActive: ["x"])) else { return }
    #expect(r.message == "WG-Multi reste ouvert.\nÉchecs :\nx : pas de réponse")
}

@Test(.en) func englishFailureReport() {
    guard let r = report(QuitGuard.afterDown([.failed("b", reason: "boom"), .down("c")],
                                             stillActive: ["b", "c"])) else { return }
    #expect(r.title == "Could not turn off every tunnel")
    #expect(r.message == "WG-Multi is still open.\nFailures:\nb: boom\nc: still active")
    #expect(r.menu == "2 tunnels not turned off (details in the alert)")
    #expect(DownResult.timedOut("x") == .failed("x", reason: "no response"))
}

@Test func failureListIsCapped() {
    let names = (1...20).map { "t\($0)" }
    guard let r = report(QuitGuard.afterDown(names.map { .failed($0, reason: "x") }, stillActive: names)) else { return }
    #expect(r.message.split(separator: "\n").count == 2 + 15 + 1)
}

// MARK: Ups and downs still running at Quit (or at the update's relaunch)

@Test func quitWaitsForEveryTunnelInFlight() {
    var f = InFlight()
    #expect(QuitGuard.pending(f).isEmpty)
    _ = f.begin("work")
    _ = f.begin("home")
    #expect(QuitGuard.pending(f) == ["home", "work"])
    #expect(QuitGuard.settleLimit >= 45 && QuitGuard.settleLimit <= 90)
}

@Test(.fr) func waitingAndTimeoutTextsNameTheTunnels() throws {
    var f = InFlight()
    #expect(QuitGuard.afterWait(f) == nil)
    _ = f.begin("home")
    #expect(QuitGuard.waitingText(QuitGuard.pending(f)).contains("home"))
    let p = try #require(QuitGuard.afterWait(f))
    #expect(p.names == ["home"])
    #expect(p.text.contains("home"))
    #expect(p.buttons == ["Quitter quand même", "Annuler"])
    #expect(QuitGuard.quitsAnyway(button: 0))
    #expect(!QuitGuard.quitsAnyway(button: 1))
    #expect(!QuitGuard.quitsAnyway(button: -1))
}

// The update's relaunch also waits for an admin action still running.
@Test(.fr) func relaunchWaitsForABusyActionToo() throws {
    let idle = InFlight()
    #expect(QuitGuard.afterWait(idle, busy: false) == nil)
    let p = try #require(QuitGuard.afterWait(idle, busy: true))
    #expect(p.names.isEmpty)
    #expect(p.text.contains("action en cours"))
    #expect(p.buttons == ["Quitter quand même", "Annuler"])
    #expect(QuitGuard.waitingText([], busy: true).contains("action en cours"))
    var f = InFlight()
    _ = f.begin("home")
    #expect(try #require(QuitGuard.afterWait(f, busy: true)).text.contains("home"))
}

@Test func menuBarIconShowsTheWaitBeforeQuitting() {
    let on = TunnelRow(name: "a", address: nil, active: true, rx: 0, tx: 0)
    #expect(MenuModel.iconName(rows: [on], waiting: true) == "hourglass")
    #expect(MenuModel.iconName(rows: [on], waiting: false) == "checkmark.shield.fill")
}
