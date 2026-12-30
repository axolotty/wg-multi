import CryptoKit
import Foundation

/// The identity of a Touch ID public key, as `helper keyid` prints it: the
/// lowercase hex SHA-256 of its DER SubjectPublicKeyInfo.
public enum TouchIDKeyID {
    /// 64 lowercase hex digits.
    public static func isValid(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
}

extension TouchIDKeyID {
    /// The id of `key`, from CryptoKit's DER (SubjectPublicKeyInfo, the same
    /// bytes `openssl pkey -pubin -outform DER` gives for its PEM).
    public static func of(_ key: P256.Signing.PublicKey) -> String {
        SHA256.hash(data: key.derRepresentation).map { String(format: "%02x", $0) }.joined()
    }
}

/// What `helper keyid` says of the app's key.
public enum KeyCheck: Equatable, Sendable {
    case match
    /// Another key is enrolled.
    case mismatch
    case notEnrolled
    /// The helper could not answer (outdated sudoers rule, untrusted install…).
    case failed(SignedError)
}

/// The keyid checks around a Touch ID action. Before the Touch ID prompt, the
/// enrolled key must be the app's: otherwise nothing is signed. After a
/// refused signature, the check tells a real anomaly from a swapped key, and
/// only a key that cannot work any more is forgotten. Nothing here enrolls.
public enum TouchIDKeyCheck {
    /// Blocking: one `helper keyid` call. `expected` is `TouchIDKeyID.of` the app's key.
    public static func check(_ helper: SignedHelper, expected: String) -> KeyCheck {
        guard TouchIDKeyID.isValid(expected) else { return .failed(.failed("")) }
        do {
            guard let id = try helper.keyID() else { return .notEnrolled }
            return id == expected ? .match : .mismatch
        } catch let e as SignedError {
            return .failed(e)
        } catch {
            return .failed(.failed(error.localizedDescription))
        }
    }

    /// Why the action must stop before the Touch ID prompt; nil on a match.
    public static func beforeSigning(_ check: KeyCheck) -> SignedStop? {
        switch check {
        case .match: return nil
        case .mismatch: return .helper(.keyMismatch)
        case .notEnrolled: return .helper(.notEnrolled)
        case .failed(let e): return .helper(e)
        }
    }

    /// What a refused signature means, once keyid has been asked. Changed
    /// fingerprints come first, as for any key error.
    public static func afterRefusal(_ check: KeyCheck, fingerprintsChanged: Bool) -> SignedStop {
        if fingerprintsChanged { return .touchID(.invalidated) }
        switch check {
        case .match: return .helper(.signatureRefusedKeyMatches)
        case .mismatch: return .helper(.keyMismatch)
        case .notEnrolled: return .helper(.notEnrolled)
        case .failed: return .helper(.signatureRefused)
        }
    }

    /// The warning to show right after an enrollment; nil when the helper
    /// holds the app's key.
    public static func afterEnroll(_ check: KeyCheck) -> String? {
        switch check {
        case .match: return nil
        case .mismatch: return SignedError.keyMismatch.message
        case .notEnrolled: return L10n.tr("touchid.enroll_missing")
        case .failed(let e): return e.message
        }
    }

    /// Whether the new key is saved after an enrollment. On a mismatch it is,
    /// so that « Désactiver Touch ID » can unenroll the foreign key; with no
    /// key in the helper there is nothing to undo, and Touch ID stays off.
    public static func keepsKeyAfterEnroll(_ check: KeyCheck) -> Bool {
        check != .notEnrolled
    }

    /// Whether the app forgets its key: only when the key cannot work any more
    /// (fingerprints changed) or the helper holds none. A refused signature, an
    /// unknown nonce or another key in the helper keep it: forgetting it would
    /// send the user back to enrollment, which is what an attacker would want.
    public static func forgetsKey(_ stop: SignedStop) -> Bool {
        stop == .touchID(.invalidated) || stop == .helper(.notEnrolled)
    }
}
