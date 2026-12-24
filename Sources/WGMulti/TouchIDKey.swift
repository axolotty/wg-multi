import CryptoKit
import Foundation
import LocalAuthentication
import Security
import WGCore

/// The app's Touch ID key: a P-256 key in the Secure Enclave, usable only after
/// a Touch ID match with the fingerprints enrolled when it was made. Its
/// encrypted blob (useless off this Mac's Secure Enclave) is kept 600 in
/// Application Support; the helper holds the public key.
enum TouchIDKey {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WG-Multi", isDirectory: true).appendingPathComponent("touchid.key")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    /// Why Touch ID cannot be used on this Mac now, in French; nil when it can.
    static func unavailableReason() -> String? {
        guard SecureEnclave.isAvailable else { return "Ce Mac n'a pas de Secure Enclave : Touch ID est impossible." }
        var error: NSError?
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            if case .unavailable(let m) = classify(error ?? NSError(domain: LAError.errorDomain, code: LAError.biometryNotAvailable.rawValue)) {
                return m
            }
            return "Touch ID n'est pas disponible sur ce Mac."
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

    static func save(_ key: SecureEnclave.P256.Signing.PrivateKey) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try PrivateFile.write(key.dataRepresentation, to: fileURL)
    }

    static func remove() { try? FileManager.default.removeItem(at: fileURL) }

    /// One Touch ID prompt for a whole user action (`reason`, e.g. « importer 4
    /// tunnels »): the context is evaluated once for signing, then every signature
    /// of the action uses it without asking again.
    static func authorize(reason: String) async -> Result<SecureEnclaveSigner, TouchIDError> {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 60
        context.localizedFallbackTitle = "Utiliser le mot de passe"
        context.localizedReason = reason
        do {
            try await context.evaluateAccessControl(try accessControl(), operation: .useKeySign,
                                                    localizedReason: reason)
        } catch {
            return .failure(classify(error))
        }
        guard let blob = try? Data(contentsOf: fileURL) else { return .failure(.invalidated) }
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: context)
            return .success(SecureEnclaveSigner(key: key, context: context))
        } catch {
            return .failure(classifyKeyError(error))
        }
    }

    /// LocalAuthentication errors, in French.
    static func classify(_ error: Error) -> TouchIDError {
        let ns = error as NSError
        guard ns.domain == LAError.errorDomain, let code = LAError.Code(rawValue: ns.code) else {
            return .failed(error.localizedDescription)
        }
        switch code {
        case .userCancel, .appCancel, .systemCancel, .notInteractive: return .cancelled
        case .userFallback: return .fallback
        case .biometryLockout:
            return .unavailable("Touch ID est verrouillé après trop d'essais. Déverrouille-le en saisissant "
                + "ton mot de passe de session (par exemple en verrouillant puis déverrouillant le Mac).")
        case .biometryNotEnrolled:
            return .unavailable("Aucune empreinte n'est enregistrée : ajoute-en une dans Réglages Système "
                + "› Touch ID et mot de passe.")
        case .passcodeNotSet:
            return .unavailable("Aucun mot de passe de session n'est défini : Touch ID est impossible.")
        case .biometryNotAvailable, .biometryNotPaired, .biometryDisconnected:
            return .unavailable("Touch ID n'est pas disponible en ce moment (capteur absent, désactivé "
                + "ou Mac fermé).")
        case .authenticationFailed: return .failed("Empreinte non reconnue.")
        default: return .failed(error.localizedDescription)
        }
    }

    /// Key load or signature failures. Once Touch ID has matched, a failure that
    /// is not LocalAuthentication's means the key is gone or no longer accepts
    /// the fingerprints (.biometryCurrentSet): the enrolled set changed.
    static func classifyKeyError(_ error: Error) -> TouchIDError {
        if (error as NSError).domain == LAError.errorDomain { return classify(error) }
        return .invalidated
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
        do { return try key.signature(for: message).derRepresentation } catch {
            throw TouchIDKey.classifyKeyError(error)
        }
    }

    deinit { context.invalidate() }
}
