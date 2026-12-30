import CryptoKit
import Foundation
import Testing
@testable import WGCore

/// Software P-256 key standing in for the Secure Enclave one.
private final class SoftSigner: TouchIDSigner, @unchecked Sendable {
    let key = P256.Signing.PrivateKey()
    var signed: [Data] = []
    /// Throws this error at the given call (0-based).
    var failAt: (Int, TouchIDError)?

    func sign(_ message: Data) throws -> Data {
        if let (n, e) = failAt, n == signed.count { throw e }
        signed.append(message)
        return try key.signature(for: message).derRepresentation
    }
}

/// Behaves like the helper: several pending nonces, each single use and
/// named by the caller, checked with the enrolled public key over the
/// canonical message rebuilt independently.
private final class FakeHelper: SignedHelper, @unchecked Sendable {
    let enrolled: P256.Signing.PublicKey?
    var pending: Set<String> = []
    var log: [String] = []
    var executed: [(SignedCommand, Data)] = []
    /// Helper message for a command on this tunnel name.
    var refuse: [String: String] = [:]
    var challengeError: SignedError?
    /// Our nonce is dropped (flood of challenges, expiry) before our signed call.
    var interfere = 0
    private var counter = 0

    init(enrolled: P256.Signing.PublicKey?) { self.enrolled = enrolled }

    func challenge() throws -> String {
        log.append("challenge")
        if let challengeError { throw challengeError }
        guard enrolled != nil else { throw SignedError.notEnrolled }
        counter += 1
        let nonce = String(format: "%064x", counter * 7919)
        pending.insert(nonce)
        return nonce
    }

    func signed(_ command: SignedCommand, nonce: String, signature: Data) throws -> String {
        log.append("signed " + command.verb.rawValue)
        if interfere > 0 {
            interfere -= 1
            pending.remove(nonce)
        }
        guard pending.remove(nonce) != nil else { throw SignedError.challengeUnknown }
        guard let enrolled else { throw SignedError.notEnrolled }
        let sha = SHA256.hash(data: command.content).map { String(format: "%02x", $0) }.joined()
        let text = "wgm1\n\(nonce)\n\(command.verb.rawValue)\n" + command.args.map { $0 + "\n" }.joined() + sha + "\n"
        guard let sig = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              enrolled.isValidSignature(sig, for: Data(text.utf8))
        else { throw SignedError.signatureRefused }
        if let msg = refuse[command.args[0]] { throw SignedError.failed(msg) }
        executed.append((command, signature))
        return command.verb == .export ? "[Interface]\n" : ""
    }

    var keyIDAnswer: Result<String?, SignedError> = .success(nil)
    func keyID() throws -> String? {
        log.append("keyid")
        return try keyIDAnswer.get()
    }
}

private func imports(_ names: [String]) throws -> [SignedCommand] {
    try names.map { try SignedCommand.import($0, content: Data("[Interface]\nPrivateKey = \($0)\n".utf8)) }
}

@Test func batchRunsChallengeSignSignedPerItem() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    let ops = try imports(["a", "b", "c"])
    let run = SignedRunner.run(ops, client: helper, signer: signer)
    #expect(run.results == [.ok(""), .ok(""), .ok("")])
    #expect(run.stop == nil)
    #expect(helper.log == ["challenge", "signed import", "challenge", "signed import", "challenge", "signed import"])
    #expect(helper.executed.map(\.0) == ops)
    // A fresh nonce for each item, so three distinct messages.
    #expect(Set(signer.signed).count == 3)
}

@Test func exportOutputIsReturned() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    let run = SignedRunner.run([try .export("wg0")], client: helper, signer: signer)
    #expect(run.results == [.ok("[Interface]\n")])
}

@Test func itemFailureDoesNotStopABatch() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    helper.refuse["b"] = "le tunnel « b » existe déjà"
    let run = SignedRunner.run(try imports(["a", "b", "c"]), client: helper, signer: signer)
    #expect(run.results == [.ok(""), .failed("le tunnel « b » existe déjà"), .ok("")])
    #expect(run.stop == nil)
}

@Test func itemFailureStopsWhenAsked() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    helper.refuse["old"] = "le tunnel « new » existe déjà"
    let ops = [try SignedCommand.rename(from: "old", to: "new"), try .replace("new", content: Data("x".utf8))]
    let run = SignedRunner.run(ops, client: helper, signer: signer, stopOnFailure: true)
    #expect(run.results == [.failed("le tunnel « new » existe déjà")])
    #expect(run.stop == nil)
    #expect(helper.log == ["challenge", "signed rename"])
}

@Test func touchIDCancelStopsBeforeTheNextCommand() throws {
    let signer = SoftSigner()
    signer.failAt = (1, .cancelled)
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    let run = SignedRunner.run(try imports(["a", "b", "c"]), client: helper, signer: signer)
    #expect(run.results == [.ok("")])
    #expect(run.stop == .touchID(.cancelled))
    #expect(helper.executed.count == 1)
    #expect(helper.log.filter { $0.hasPrefix("signed") }.count == 1)
}

@Test func invalidatedKeyStopsAtOnce() throws {
    let signer = SoftSigner()
    signer.failAt = (0, .invalidated)
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    let run = SignedRunner.run([try .delete("wg0")], client: helper, signer: signer)
    #expect(run.results.isEmpty)
    #expect(run.stop == .touchID(.invalidated))
    #expect(helper.executed.isEmpty)
}

@Test func notEnrolledStopsTheRun() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: nil)
    let run = SignedRunner.run(try imports(["a", "b"]), client: helper, signer: signer)
    #expect(run.results.isEmpty)
    #expect(run.stop == .helper(.notEnrolled))
    #expect(signer.signed.isEmpty)
}

@Test func outdatedHelperStopsTheRun() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    helper.challengeError = .helperOutdated
    let run = SignedRunner.run([try .export("a")], client: helper, signer: signer)
    #expect(run.stop == .helper(.helperOutdated))
}

@Test func anotherKeyIsRefusedAndStopsTheRun() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: P256.Signing.PrivateKey().publicKey)
    let run = SignedRunner.run(try imports(["a", "b"]), client: helper, signer: signer)
    #expect(run.results.isEmpty)
    #expect(run.stop == .helper(.signatureRefused))
    #expect(helper.executed.isEmpty)
    // A refused signature is not retried: only an unknown nonce is.
    #expect(helper.log == ["challenge", "signed import"])
    #expect(signer.signed.count == 1)
}

@Test func aDroppedNonceIsRetriedOnce() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    helper.interfere = 1
    let run = SignedRunner.run(try imports(["a", "b"]), client: helper, signer: signer)
    #expect(run.results == [.ok(""), .ok("")])
    #expect(run.stop == nil)
    #expect(helper.log == ["challenge", "signed import", "challenge", "signed import", "challenge", "signed import"])
}

@Test func twoUnknownNoncesInARowStop() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    helper.interfere = 2
    let run = SignedRunner.run([try .delete("a"), try .delete("b")], client: helper, signer: signer)
    #expect(run.results.isEmpty)
    #expect(run.stop == .helper(.challengeUnknown))
    #expect(helper.log == ["challenge", "signed delete", "challenge", "signed delete"])
}

/// The signature covers the nonce the runner names; another pending nonce
/// (a concurrent challenge) neither breaks it nor can stand in for it.
@Test func theNamedNonceIsTheSignedOne() throws {
    let signer = SoftSigner()
    let helper = FakeHelper(enrolled: signer.key.publicKey)
    let op = try SignedCommand.delete("a")
    let first = try helper.challenge()
    let sig = try signer.sign(try op.message(nonce: first))
    let second = try helper.challenge()
    #expect(throws: SignedError.signatureRefused) { try helper.signed(op, nonce: second, signature: sig) }
    #expect(try helper.signed(op, nonce: first, signature: sig) == "")
    #expect(throws: SignedError.challengeUnknown) { try helper.signed(op, nonce: first, signature: sig) }
}

@Test func remainingListsTheCommandsNotRun() throws {
    let ops = try imports(["a", "b", "c"])
    let run = SignedRun(results: [.ok("")], stop: .touchID(.cancelled))
    #expect(run.remaining(of: ops) == Array(ops.dropFirst()))
}

@Test(.fr) func touchIDErrorMessagesAreFrench() {
    #expect(TouchIDError.invalidated.message.contains("empreintes"))
    #expect(TouchIDError.unavailable("Touch ID est verrouillé.").message == "Touch ID est verrouillé.")
}
