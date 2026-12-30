import Foundation
import Testing
@testable import WGCore

private final class FakeRunner: CommandRunner, @unchecked Sendable {
    var calls: [(exe: String, args: [String], stdin: Data?)] = []
    var result: (status: Int32, out: String, err: String) = (0, "", "")
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        calls.append((executable, args, stdin))
        return result
    }
}

private let helper = "/usr/local/libexec/wg-multi/helper"

private func make(_ r: FakeRunner, installed: Bool = true) -> HelperClient {
    HelperClient(runner: r, helperPath: helper, fileExists: { _ in installed })
}

@Test func listParsesLinesAndUsesSudo() throws {
    let r = FakeRunner()
    r.result = (0, "home\nwork\n", "")
    #expect(try make(r).list() == ["home", "work"])
    #expect(r.calls[0].exe == "/usr/bin/sudo")
    #expect(r.calls[0].args == ["-n", helper, "list"])
}

@Test func listEmptyOutput() throws {
    let r = FakeRunner()
    #expect(try make(r).list() == [])
}

@Test func missingHelperIsNotInstalled() {
    let r = FakeRunner()
    #expect(throws: HelperError.notInstalled) { try make(r, installed: false).list() }
    #expect(r.calls.isEmpty)
}

@Test func passwordRequiredIsNotInstalled() {
    let r = FakeRunner()
    r.result = (1, "", "sudo: a password is required\n")
    #expect(throws: HelperError.notInstalled) { try make(r).list() }
}

@Test func exit3IsUntrusted() {
    let r = FakeRunner()
    r.result = (3, "", "untrusted")
    #expect(throws: HelperError.untrustedInstall) { try make(r).list() }
}

@Test func exit1And2AreFailedWithTrimmedStderr() {
    let r = FakeRunner()
    r.result = (1, "", "  Échec\n")
    #expect(throws: HelperError.failed("Échec")) { try make(r).up("home") }
    r.result = (2, "", "nom invalide\n")
    #expect(throws: HelperError.failed("nom invalide")) { try make(r).down("home") }
}

@Test func upAndDownArguments() throws {
    let r = FakeRunner()
    try make(r).up("home")
    try make(r).down("home")
    #expect(r.calls[0].args == ["-n", helper, "up", "home"])
    #expect(r.calls[1].args == ["-n", helper, "down", "home"])
}

@Test(.fr) func invalidNameRunsNothing() {
    let r = FakeRunner()
    let c = make(r)
    #expect(throws: HelperError.failed("Nom de tunnel invalide : ../x")) { try c.up("../x") }
    #expect(throws: HelperError.failed("Nom de tunnel invalide : a b")) { try c.down("a b") }
    #expect(throws: HelperError.failed("Nom de tunnel invalide : .x")) { _ = try c.config(".x") }
    #expect(r.calls.isEmpty)
}

@Test func configParsesShowOutput() throws {
    let r = FakeRunner()
    r.result = (0, "[Interface]\nAddress = 10.0.0.2/32\nDNS = 1.1.1.1\n\n[Peer]\nAllowedIPs = 0.0.0.0/0\n", "")
    let cfg = try make(r).config("home")
    #expect(r.calls[0].args == ["-n", helper, "show", "home"])
    #expect(cfg.addresses == ["10.0.0.2/32"])
    #expect(cfg.allAllowedIPs == ["0.0.0.0/0"])
}

@Test func configBadOutputIsFailed() {
    let r = FakeRunner()
    r.result = (0, "[Bogus]\n", "")
    #expect(throws: HelperError.self) { _ = try make(r).config("home") }
}

@Test func statusParsing() throws {
    let r = FakeRunner()
    r.result = (0, "home\tutun4\t100\t200\nwork\tutun5\t0\t1\n", "")
    #expect(try make(r).status() == [
        TunnelStatus(name: "home", interface: "utun4", rx: 100, tx: 200),
        TunnelStatus(name: "work", interface: "utun5", rx: 0, tx: 1),
    ])
    #expect(r.calls[0].args == ["-n", helper, "status"])
}

@Test func statusMalformedLineIsFailed() {
    let r = FakeRunner()
    r.result = (0, "home\tutun4\tx\t2\n", "")
    #expect(throws: HelperError.self) { _ = try make(r).status() }
}

@Test func versionParsing() throws {
    let r = FakeRunner()
    r.result = (0, "1\tabcdef\n", "")
    let v = try make(r).version()
    #expect(v.version == "1" && v.sha256 == "abcdef")
}

@Test func versionMalformedIsFailed() {
    let r = FakeRunner()
    r.result = (0, "oops\n", "")
    #expect(throws: HelperError.self) { _ = try make(r).version() }
}

// MARK: Touch ID

private let goodNonce = String(repeating: "0f", count: 32)

@Test func challengeReturnsTheNonce() throws {
    let r = FakeRunner()
    r.result = (0, goodNonce + "\n", "")
    #expect(try make(r).challenge() == goodNonce)
    #expect(r.calls[0].exe == "/usr/bin/sudo")
    #expect(r.calls[0].args == ["-n", helper, "challenge"])
}

@Test(.fr) func challengeRefusesAMalformedNonce() {
    let r = FakeRunner()
    r.result = (0, "ABC\n", "")
    #expect(throws: SignedError.failed("Réponse du helper illisible")) { try make(r).challenge() }
}

@Test func signedSendsSignatureAndContentOnStdinOnly() throws {
    let r = FakeRunner()
    r.result = (0, "done\n", "")
    let content = Data("[Interface]\nPrivateKey = k\n".utf8)
    let sig = Data([1, 2, 3, 250])
    let cmd = try SignedCommand.replace("wg0", content: content)
    #expect(try make(r).signed(cmd, nonce: goodNonce, signature: sig) == "done\n")
    #expect(r.calls[0].exe == "/usr/bin/sudo")
    #expect(r.calls[0].args == ["-n", helper, "signed", "replace", "wg0"])
    #expect(r.calls[0].stdin == Data((goodNonce + "\n" + sig.base64EncodedString() + "\n").utf8) + content)
    #expect(!r.calls[0].args.contains(sig.base64EncodedString()))
    #expect(!r.calls[0].args.contains(goodNonce))
}

@Test func keyIDReadsTheHelpersAnswer() throws {
    let r = FakeRunner()
    let id = String(repeating: "3c", count: 32)
    r.result = (0, id + "\n", "")
    #expect(try make(r).keyID() == id)
    #expect(r.calls[0].args == ["-n", helper, "keyid"])
    #expect(r.calls[0].stdin == nil)
    r.result = (0, "none\n", "")
    #expect(try make(r).keyID() == nil)
}

@Test(.fr) func keyIDRefusesAnythingElse() {
    let r = FakeRunner()
    for bad in ["", "NONE\n", String(repeating: "3C", count: 32) + "\n", "abc\n", String(repeating: "3c", count: 32) + "\nnone\n"] {
        r.result = (0, bad, "")
        #expect(throws: SignedError.failed("Réponse du helper illisible")) { try make(r).keyID() }
    }
    // A helper whose sudoers rule predates keyid.
    r.result = (1, "", "sudo: a password is required\n")
    #expect(throws: SignedError.helperOutdated) { try make(r).keyID() }
}

@Test(.fr) func signedErrorsAreMapped() throws {
    let r = FakeRunner()
    let cmd = try SignedCommand.delete("wg0")
    #expect(throws: SignedError.notInstalled) { try make(r, installed: false).signed(cmd, nonce: goodNonce, signature: Data([1])) }
    #expect(throws: SignedError.notInstalled) { try make(r, installed: false).challenge() }
    #expect(r.calls.isEmpty)
    // A helper installed before Touch ID: sudoers lacks challenge and signed.
    r.result = (1, "", "sudo: a password is required\n")
    #expect(throws: SignedError.helperOutdated) { try make(r).challenge() }
    #expect(throws: SignedError.helperOutdated) { try make(r).signed(cmd, nonce: goodNonce, signature: Data([1])) }
    r.result = (3, "", "wg-multi : installation non fiable : x\n")
    #expect(throws: SignedError.untrustedInstall) { try make(r).challenge() }
    r.result = (1, "", "wg-multi : Touch ID n'est pas activé\n")
    #expect(throws: SignedError.notEnrolled) { try make(r).challenge() }
    r.result = (1, "", "wg-multi : signature refusée\n")
    #expect(throws: SignedError.signatureRefused) { try make(r).signed(cmd, nonce: goodNonce, signature: Data([1])) }
    // An unknown or expired nonce is not a refused signature.
    r.result = (1, "", "wg-multi : défi inconnu ou expiré\n")
    #expect(throws: SignedError.challengeUnknown) { try make(r).signed(cmd, nonce: goodNonce, signature: Data([1])) }
    r.result = (1, "", "wg-multi : le tunnel « wg0 » est actif : désactivez-le d'abord\n")
    #expect(throws: SignedError.failed("le tunnel « wg0 » est actif : désactivez-le d'abord")) {
        try make(r).signed(cmd, nonce: goodNonce, signature: Data([1]))
    }
}

@Test(.fr) func signedErrorMessagesAreFrench() {
    for e in [SignedError.notInstalled, .helperOutdated, .untrustedInstall, .notEnrolled, .signatureRefused,
              .challengeUnknown, .keyMismatch] {
        #expect(!e.message.isEmpty)
    }
    #expect(SignedError.failed("x").message == "x")
    #expect(SignedError.failed("").message == "Action impossible.")
}
