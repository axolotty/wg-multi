import CryptoKit
import Foundation
import Testing
@testable import WGCore

private let helper = "/usr/local/libexec/wg-multi/helper"

/// A PEM split as CryptoKit writes it: armor, 64-character base64 lines.
private func pemLines(_ pem: String) -> [String] {
    pem.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
}

@Test func enrollPutsThePEMInlineAndPipesItToTheHelper() throws {
    let pem = P256.Signing.PrivateKey().publicKey.pemRepresentation
    let s = try TouchIDAdmin.enrollCommand(publicKeyPEM: pem, helperPath: helper)
    // One printf argument per PEM line, each single-quoted: no newline in the
    // script, and printf repeats its format for every argument.
    let args = pemLines(pem).map { "'\($0)'" }.joined(separator: " ")
    let shell = "printf '%s\\n' \(args) | '\(helper)' enroll"
    #expect(try TouchIDAdmin.enrollShell(publicKeyPEM: pem, helperPath: helper) == "printf '%s\\n' \(args) | '\(helper)' enroll")
    #expect(s == "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\"))\" with administrator privileges")
    #expect(s.contains("BEGIN PUBLIC KEY"))
    #expect(!s.contains("\n"))
}

@Test func enrollStagesNothing() throws {
    let pem = P256.Signing.PrivateKey().publicKey.pemRepresentation
    let s = try TouchIDAdmin.enrollCommand(publicKeyPEM: pem, helperPath: helper)
    // No file for root to read while the prompt is open: nothing a process of
    // the same user could swap for its own key.
    for staged in ["/bin/cat", "sudo", "TMPDIR", "/tmp", "/var/folders", "wg-multi.", ".conf", "<"] {
        #expect(!s.contains(staged), "\(staged)")
    }
}

@Test func strictPEMAcceptsCryptoKitKeys() {
    for _ in 0..<20 {
        let pem = P256.Signing.PrivateKey().publicKey.pemRepresentation
        #expect(TouchIDAdmin.isStrictPEM(pem))
        #expect(TouchIDAdmin.isStrictPEM(pem + "\n"))
    }
}

@Test func enrollRefusesSomethingElseThanAStrictPEMKey() {
    let good = P256.Signing.PrivateKey().publicKey.pemRepresentation
    let lines = pemLines(good)
    let body = Array(lines.dropFirst().dropLast())
    func pem(_ b: [String], begin: String = "-----BEGIN PUBLIC KEY-----", end: String = "-----END PUBLIC KEY-----") -> String {
        ([begin] + b + [end]).joined(separator: "\n")
    }
    let bad: [String] = [
        "", "hello", lines[0], pem([]),
        pem(body, begin: "-----BEGIN PRIVATE KEY-----"), pem(body, end: "-----END PRIVATE KEY-----"),
        good + "\nextra", "x" + good, good + "\n\n", good.replacingOccurrences(of: "\n", with: "\r\n"),
        pem(["Proc-Type: 4,ENCRYPTED"] + body), pem([body[0] + "'; touch /tmp/x; '"] + body.dropFirst()),
        pem(["$(touch /tmp/x)"] + body), pem([body[0] + " "] + body.dropFirst()), pem([body[0] + "A"] + body.dropFirst()),
        pem([String(body[0].dropLast(2)) + "=="] + body.dropFirst()), pem(["A"]), pem(["====", "AAAA"]),
        pem(body + [""]), pem(Array(repeating: String(repeating: "A", count: 64), count: 70)),
    ]
    for b in bad {
        #expect(!TouchIDAdmin.isStrictPEM(b), "\(b.prefix(80))")
        #expect(throws: TouchIDAdmin.Error.badKey) { try TouchIDAdmin.enrollCommand(publicKeyPEM: b, helperPath: helper) }
    }
}

@Test func unenrollCommandExact() {
    #expect(TouchIDAdmin.unenrollCommand(helperPath: helper)
        == "do shell script \"'\(helper)' unenroll\" with administrator privileges")
}

@Test(.fr) func enrollmentNeedsAnUpToDateHelper() {
    #expect(TouchIDAdmin.enrollBlocker(setup: .ok, helperOutdated: false) == nil)
    #expect(TouchIDAdmin.enrollBlocker(setup: .ok, helperOutdated: true)?.contains("Mettre à jour l'assistant") == true)
    #expect(TouchIDAdmin.enrollBlocker(setup: .helperMissing, helperOutdated: false)?.contains("Installer l'assistant") == true)
    #expect(TouchIDAdmin.enrollBlocker(setup: .untrusted, helperOutdated: false) != nil)
    #expect(TouchIDAdmin.enrollBlocker(setup: .toolsMissing, helperOutdated: false) != nil)
}

@Test(.fr) func reasonsNameTheAction() {
    #expect(TouchIDAdmin.importReason(count: 1) == "importer 1 tunnel")
    #expect(TouchIDAdmin.importReason(count: 4) == "importer 4 tunnels")
}
