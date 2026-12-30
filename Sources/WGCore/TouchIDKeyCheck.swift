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
