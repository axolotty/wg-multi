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

@Test func quitsWhenEveryDownSucceeded() {
    #expect(QuitGuard.afterDown([.down("a"), .down("b")]) == .quit)
    #expect(QuitGuard.afterDown([]) == .quit)
}

@Test(.fr) func staysOpenAndReportsFailures() {
    let outcome = QuitGuard.afterDown([.down("a"), .failed("b", reason: "boom"), .failed("c", reason: "bang")])
    guard case .stayOpen(let title, let message, let menuMessage) = outcome else {
        Issue.record("expected stayOpen")
        return
    }
    #expect(title == "Désactivation incomplète")
    #expect(message == "WG-Multi reste ouvert.\nÉchecs :\nb : boom\nc : bang")
    #expect(menuMessage == "2 tunnels non désactivés (détails dans l'alerte)")
}

@Test(.en) func englishFailureReport() {
    let outcome = QuitGuard.afterDown([.failed("b", reason: "boom")])
    guard case .stayOpen(let title, let message, let menuMessage) = outcome else {
        Issue.record("expected stayOpen")
        return
    }
    #expect(title == "Could not turn off every tunnel")
    #expect(message == "WG-Multi is still open.\nFailures:\nb: boom")
    #expect(menuMessage == "1 tunnel not turned off (details in the alert)")
}

@Test func failureListIsCapped() {
    let many = (1...20).map { DownResult.failed("t\($0)", reason: "x") }
    guard case .stayOpen(_, let message, _) = QuitGuard.afterDown(many) else {
        Issue.record("expected stayOpen")
        return
    }
    #expect(message.split(separator: "\n").count == 2 + 15 + 1)
}
