import CryptoKit
import Foundation
import Testing
@testable import WGCore

private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// A throwaway install of the real helper, run in its test mode as this user:
/// what the app sends goes through the same bytes and checks as in production.
private final class LiveHelper: CommandRunner, @unchecked Sendable {
    let root: URL, base: URL, conf: URL, run: URL
    var helper: String { base.appendingPathComponent("helper").path }

    init() throws {
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        root = tmp.appendingPathComponent("wgm-live-\(UUID().uuidString)")
        base = root.appendingPathComponent("base")
        conf = root.appendingPathComponent("conf")
        run = root.appendingPathComponent("run")
        for d in [base.appendingPathComponent("bin"), conf, run] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: conf.path)
        try fm.copyItem(at: repo.appendingPathComponent("Resources/helper"), to: URL(fileURLWithPath: helper))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private var env: [String] {
        ["WGM_TEST=1", "WGM_BASE=\(base.path)", "WGM_CONF_DIR=\(conf.path)", "WGM_RUN_DIR=\(run.path)",
         "WGM_TRUSTED_UID=\(getuid())"]
    }

    /// `/usr/bin/sudo -n HELPER ARGS…` runs the helper as a sudo caller would.
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        precondition(executable == "/usr/bin/sudo" && args.first == "-n" && args.dropFirst().first == helper)
        return ProcessRunner().run("/usr/bin/env", env + ["SUDO_USER=x", helper] + args.dropFirst(2), stdin: stdin)
    }

    /// The shell of the admin script, run as `do shell script` would (no sudo).
    func admin(_ shell: String) -> (status: Int32, out: String, err: String) {
        ProcessRunner().run("/usr/bin/env", ["-u", "SUDO_USER"] + env + ["/bin/sh", "-c", shell], stdin: nil)
    }
}

private final class SoftSigner: TouchIDSigner, @unchecked Sendable {
    let key = P256.Signing.PrivateKey()
    func sign(_ message: Data) throws -> Data { try key.signature(for: message).derRepresentation }
}

@Test func inlineEnrollThenKeyIDThenSignedExportAgainstTheRealHelper() throws {
    let live = try LiveHelper()
    let client = HelperClient(runner: live, helperPath: live.helper)
    let signer = SoftSigner()
    #expect(try client.keyID() == nil)

    let shell = try TouchIDAdmin.enrollShell(publicKeyPEM: signer.key.publicKey.pemRepresentation, helperPath: live.helper)
    let r = live.admin(shell)
    #expect(r.status == 0, "\(r.err)")

    // Both sides hash the same DER.
    let expected = TouchIDKeyID.of(signer.key.publicKey)
    #expect(try client.keyID() == expected)
    #expect(TouchIDKeyCheck.check(client, expected: expected) == .match)
    #expect(TouchIDKeyCheck.check(client, expected: TouchIDKeyID.of(P256.Signing.PrivateKey().publicKey)) == .mismatch)

    let conf = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"
    let file = live.conf.appendingPathComponent("wg0.conf")
    try Data(conf.utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    // Other challenges in between do not break ours.
    _ = try client.challenge()
    let run = SignedRunner.run([try .export("wg0")], client: client, signer: signer)
    #expect(run.stop == nil)
    #expect(run.results == [.ok(conf)])

    // Another key: refused as a signature, not as a nonce.
    let other = SoftSigner()
    let refused = SignedRunner.run([try .delete("wg0")], client: client, signer: other)
    #expect(refused.stop == .helper(.signatureRefused))
    #expect(FileManager.default.fileExists(atPath: file.path))
    // A nonce used twice: unknown, not a refused signature.
    let op = try SignedCommand.delete("wg0")
    let nonce = try client.challenge()
    let sig = try signer.sign(try op.message(nonce: nonce))
    _ = try? client.signed(try .export("wg0"), nonce: nonce, signature: sig)
    #expect(throws: SignedError.challengeUnknown) { try client.signed(op, nonce: nonce, signature: sig) }
}

@Test func aMalformedPEMNeverReachesTheHelper() throws {
    let live = try LiveHelper()
    let pem = "-----BEGIN PUBLIC KEY-----\n'$(touch /tmp/x)'\n-----END PUBLIC KEY-----\n"
    #expect(throws: TouchIDAdmin.Error.badKey) { try TouchIDAdmin.enrollShell(publicKeyPEM: pem, helperPath: live.helper) }
}
