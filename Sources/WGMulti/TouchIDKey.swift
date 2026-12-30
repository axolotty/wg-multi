import CryptoKit
import Foundation
import LocalAuthentication
import Security
import WGCore
import os

private let touchLog = Logger(subsystem: "io.github.axolotty.wg-multi", category: "touchid")

/// The app's Touch ID key: a P-256 key in the Secure Enclave, usable only after
/// a Touch ID match with the fingerprints enrolled when it was made. Its
/// encrypted blob (useless off this Mac's Secure Enclave) is kept 600 in
/// Application Support; the helper holds the public key.
enum TouchIDKey {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WG-Multi", isDirectory: true).appendingPathComponent("touchid.key")
    }

    /// The biometric database state recorded at enrollment (not secret, 600).
    static var stateURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("touchid.state") }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    /// Current LocalAuthentication domain state for biometry; it changes when
    /// fingerprints are added or removed. Nil when biometry cannot be evaluated.
    static func currentDomainState() -> Data? {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return nil }
        return context.evaluatedPolicyDomainState
    }

    /// The fingerprints changed since enrollment, on evidence only.
    static func fingerprintsChanged() -> Bool {
        TouchIDFailure.stateChanged(stored: try? Data(contentsOf: stateURL), current: currentDomainState())
    }

    /// Why Touch ID cannot be used on this Mac now, translated; nil when it can.
    static func unavailableReason() -> String? {
        guard SecureEnclave.isAvailable else { return L10n.tr("touchid.no_secure_enclave") }
        var error: NSError?
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            if case .unavailable(let m) = classify(error ?? NSError(domain: LAError.errorDomain, code: LAError.biometryNotAvailable.rawValue), keyError: false) {
                return m
            }
            return L10n.tr("touchid.not_on_mac")
        }
        return nil
    }

    /// Touch ID only (no password fallback inside the key), current fingerprints only.
    private static func accessControl() throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard let ac = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw error!.takeRetainedValue() as Error }
        return ac
    }

    /// A new key in the Secure Enclave. Creating it does not ask for Touch ID.
    static func create() throws -> SecureEnclave.P256.Signing.PrivateKey {
        try SecureEnclave.P256.Signing.PrivateKey(accessControl: try accessControl())
    }

    /// Writes the blob and the domain state of `state` (read at enable time).
    static func save(_ key: SecureEnclave.P256.Signing.PrivateKey, state: Data?) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // A folder made earlier by something else keeps its mode otherwise.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try? FileManager.default.removeItem(at: stateURL)
        if let state { try PrivateFile.write(state, to: stateURL) }
        try PrivateFile.write(key.dataRepresentation, to: fileURL)
    }

    /// The saved key's id (TouchIDKeyID), for `helper keyid`. Reading the
    /// public key needs no fingerprint; the context is non-interactive, so a
    /// prompt could never show here (it would fail instead).
    static func keyID() throws -> String {
        let blob = try Data(contentsOf: fileURL)
        let context = LAContext()
        context.interactionNotAllowed = true
        defer { context.invalidate() }
        let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: context)
        return TouchIDKeyID.of(key.publicKey)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: stateURL)
    }

    /// One Touch ID prompt for a whole user action (`reason`, e.g. « importer 4
    /// tunnels »): the context is evaluated once for signing, then made
    /// non-interactive, so every signature of the action uses that match and
    /// none can show a second prompt (it fails instead). No reuse of an earlier
    /// unlock: each action needs its own fingerprint.
    static func authorize(reason: String) async -> Result<SecureEnclaveSigner, TouchIDError> {
        // Changed fingerprints: the key cannot sign any more; say so before asking.
        if fingerprintsChanged() { return .failure(.invalidated) }
        touchLog.notice("authorize: evaluate start")
        let started = Date()
        let context = LAContext()
        // No fallback button: the key is biometry-only, so the Mac password
        // could never unlock it. The administrator password stays offered by
        // the app's own alert when Touch ID fails.
        context.localizedFallbackTitle = ""
        context.localizedReason = reason
        do {
            try await context.evaluateAccessControl(try accessControl(), operation: .useKeySign,
                                                    localizedReason: reason)
        } catch {
            return .failure(classify(error, keyError: false))
        }
        touchLog.notice("authorize: evaluate ok after \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms")
        context.interactionNotAllowed = true
        let blob: Data
        do { blob = try Data(contentsOf: fileURL) } catch {
            return .failure(.failed(L10n.tr("touchid.key_read_failed", error.localizedDescription)))
        }
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: context)
            return .success(SecureEnclaveSigner(key: key, context: context))
        } catch {
            return .failure(classify(error, keyError: true))
        }
    }

    /// French classification. For key load and signature errors (`keyError`),
    /// the domain state decides whether the key was invalidated.
    static func classify(_ error: Error, keyError: Bool) -> TouchIDError {
        let ns = error as NSError
        return TouchIDFailure.classify(domain: ns.domain, code: ns.code, message: ns.localizedDescription,
                                       stateChanged: keyError && fingerprintsChanged())
    }
}

/// Signs with the Secure Enclave key through one evaluated LAContext.
final class SecureEnclaveSigner: TouchIDSigner, @unchecked Sendable {
    private let key: SecureEnclave.P256.Signing.PrivateKey
    /// Kept alive for the whole action: the evaluation lasts as long as the context.
    private let context: LAContext

    init(key: SecureEnclave.P256.Signing.PrivateKey, context: LAContext) {
        self.key = key
        self.context = context
    }

    func sign(_ message: Data) throws -> Data {
        let started = Date()
        do {
            let sig = try key.signature(for: message).derRepresentation
            touchLog.notice("sign ok after \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms")
            return sig
        } catch {
            let ns = error as NSError
            touchLog.notice("sign failed after \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms: \(ns.domain, privacy: .public) \(ns.code, privacy: .public)")
            throw TouchIDKey.classify(error, keyError: true)
        }
    }

    deinit { context.invalidate() }
}
