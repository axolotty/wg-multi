import CryptoKit
import Foundation
import Testing
@testable import WGCore

private final class KeyIDHelper: SignedHelper, @unchecked Sendable {
    var answer: Result<String?, SignedError>
    var calls = 0
    init(_ answer: Result<String?, SignedError>) { self.answer = answer }
    func challenge() throws -> String { Issue.record("no challenge expected"); throw SignedError.notEnrolled }
    func signed(_ command: SignedCommand, nonce: String, signature: Data) throws -> String {
        Issue.record("no signed call expected")
        throw SignedError.notEnrolled
    }
    func keyID() throws -> String? {
        calls += 1
        return try answer.get()
    }
}

private func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }

@Test func keyIDIsTheSHA256OfTheDER() {
    let key = P256.Signing.PrivateKey().publicKey
    let id = TouchIDKeyID.of(key)
    #expect(id == hex(SHA256.hash(data: key.derRepresentation)))
    #expect(TouchIDKeyID.isValid(id))
    #expect(id != TouchIDKeyID.of(P256.Signing.PrivateKey().publicKey))
}

/// The helper hashes `openssl pkey -pubin -outform DER` of the PEM it stored;
/// the app hashes CryptoKit's DER. Both must be the same SubjectPublicKeyInfo.
@Test func appAndOpenSSLHashTheSameDER() throws {
    for _ in 0..<5 {
        let key = P256.Signing.PrivateKey().publicKey
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-keyid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pem = dir.appendingPathComponent("k.pem")
        try Data((key.pemRepresentation + "\n").utf8).write(to: pem)
        // The helper's enroll keeps openssl's canonical PEM; keyid hashes its DER.
        let r = ProcessRunner().run("/bin/sh", ["-c",
            "/usr/bin/openssl pkey -pubin -in \"$1\" -pubout | /usr/bin/openssl pkey -pubin -outform DER | /usr/bin/shasum -a 256",
            "-", pem.path], stdin: nil)
        #expect(r.status == 0)
        #expect(String(r.out.prefix(64)) == TouchIDKeyID.of(key))
    }
}

@Test func checkComparesTheEnrolledKeyWithTheApps() {
    let mine = String(repeating: "ab", count: 32), other = String(repeating: "cd", count: 32)
    #expect(TouchIDKeyCheck.check(KeyIDHelper(.success(mine)), expected: mine) == .match)
    #expect(TouchIDKeyCheck.check(KeyIDHelper(.success(other)), expected: mine) == .mismatch)
    #expect(TouchIDKeyCheck.check(KeyIDHelper(.success(nil)), expected: mine) == .notEnrolled)
    #expect(TouchIDKeyCheck.check(KeyIDHelper(.failure(.helperOutdated)), expected: mine) == .failed(.helperOutdated))
    // An expected id the app could not compute never matches.
    #expect(TouchIDKeyCheck.check(KeyIDHelper(.success("")), expected: "") == .failed(.failed("")))
}

@Test func beforeSigningOnlyAMatchGoesOn() {
    #expect(TouchIDKeyCheck.beforeSigning(.match) == nil)
    #expect(TouchIDKeyCheck.beforeSigning(.mismatch) == .helper(.keyMismatch))
    #expect(TouchIDKeyCheck.beforeSigning(.notEnrolled) == .helper(.notEnrolled))
    #expect(TouchIDKeyCheck.beforeSigning(.failed(.helperOutdated)) == .helper(.helperOutdated))
}

@Test func aRefusedSignatureIsLookedInto() {
    // Changed fingerprints: as before, the key is invalidated.
    for c in [KeyCheck.match, .mismatch, .notEnrolled, .failed(.untrustedInstall)] {
        #expect(TouchIDKeyCheck.afterRefusal(c, fingerprintsChanged: true) == .touchID(.invalidated))
    }
    #expect(TouchIDKeyCheck.afterRefusal(.match, fingerprintsChanged: false) == .helper(.signatureRefusedKeyMatches))
    #expect(TouchIDKeyCheck.afterRefusal(.mismatch, fingerprintsChanged: false) == .helper(.keyMismatch))
    #expect(TouchIDKeyCheck.afterRefusal(.notEnrolled, fingerprintsChanged: false) == .helper(.notEnrolled))
    #expect(TouchIDKeyCheck.afterRefusal(.failed(.helperOutdated), fingerprintsChanged: false) == .helper(.signatureRefused))
}

@Test func onlyAGoneKeyIsForgotten() {
    #expect(TouchIDKeyCheck.forgetsKey(.touchID(.invalidated)))
    #expect(TouchIDKeyCheck.forgetsKey(.helper(.notEnrolled)))
    let kept: [SignedStop] = [
        .helper(.signatureRefused), .helper(.signatureRefusedKeyMatches), .helper(.keyMismatch),
        .helper(.challengeUnknown), .helper(.helperOutdated), .helper(.untrustedInstall), .helper(.notInstalled),
        .helper(.failed("x")), .touchID(.cancelled), .touchID(.fallback), .touchID(.failed("x")),
        .touchID(.unavailable("x")),
    ]
    for stop in kept { #expect(!TouchIDKeyCheck.forgetsKey(stop), "\(stop)") }
}

@Test(.fr) func afterEnrollAMismatchIsReported() {
    #expect(TouchIDKeyCheck.afterEnroll(.match) == nil)
    let warning = "La clé Touch ID enregistrée dans l'assistant n'est pas celle de WG-Multi. Désactive puis réactive Touch ID."
    #expect(TouchIDKeyCheck.afterEnroll(.mismatch) == warning)
    // No key at all right after an enrollment is not someone else's key.
    let missing = "L'assistant ne détient aucune clé Touch ID après l'activation. Touch ID reste désactivé ; réessaie « Activer Touch ID… »."
    #expect(TouchIDKeyCheck.afterEnroll(.notEnrolled) == missing)
    #expect(TouchIDKeyCheck.afterEnroll(.notEnrolled) != warning)
    #expect(TouchIDKeyCheck.afterEnroll(.failed(.helperOutdated)) == SignedError.helperOutdated.message)
}

@Test(.fr) func theWarningsAreTheAgreedTexts() {
    #expect(SignedError.keyMismatch.message
        == "La clé Touch ID enregistrée dans l'assistant n'est pas celle de WG-Multi. Désactive puis réactive Touch ID.")
    #expect(SignedError.signatureRefusedKeyMatches.message.contains("conservée"))
    #expect(SignedError.challengeUnknown.message.contains("expiré"))
}

/// After an enrollment the key is kept (so that turning Touch ID off can
/// unenroll a foreign key) unless the helper holds no key at all.
@Test func afterEnrollTheKeyIsKeptUnlessNoneIsEnrolled() {
    #expect(TouchIDKeyCheck.keepsKeyAfterEnroll(.match))
    #expect(TouchIDKeyCheck.keepsKeyAfterEnroll(.mismatch))
    #expect(TouchIDKeyCheck.keepsKeyAfterEnroll(.failed(.helperOutdated)))
    #expect(!TouchIDKeyCheck.keepsKeyAfterEnroll(.notEnrolled))
}
