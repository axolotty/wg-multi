import Foundation

/// Sorts the errors of a Touch ID evaluation, key load or signature. Only a
/// changed biometric database (the LocalAuthentication domain state recorded
/// at enrollment differs from the current one) counts as an invalidated key:
/// every other unknown error offers the password and keeps the key.
public enum TouchIDFailure {
    public static let laDomain = "com.apple.LocalAuthentication"

    public static func classify(domain: String, code: Int, message: String, stateChanged: Bool) -> TouchIDError {
        let la = domain == laDomain, os = domain == NSOSStatusErrorDomain
        // userCancel, systemCancel, appCancel; errSecUserCanceled.
        if (la && [-2, -4, -9].contains(code)) || (os && code == -128) { return .cancelled }
        if la && code == -3 { return .fallback }
        if stateChanged { return .invalidated }
        if la {
            switch code {
            case -8:
                return .unavailable(L10n.tr("touchid.locked"))
            case -7:
                return .unavailable(L10n.tr("touchid.no_fingerprint"))
            case -5:
                return .unavailable(L10n.tr("touchid.no_password"))
            case -6, -12, -13:
                return .unavailable(L10n.tr("touchid.unavailable"))
            case -1:
                return .failed(L10n.tr("touchid.not_recognized"))
            default: break
            }
        }
        // notInteractive / errSecInteractionNotAllowed: a second prompt was needed.
        if (la && code == -1004) || (os && code == -25308) {
            return .failed(L10n.tr("touchid.second_prompt"))
        }
        return .failed(message.isEmpty ? L10n.tr("touchid.sign_failed") : message)
    }

    /// True only when both states are known and differ.
    public static func stateChanged(stored: Data?, current: Data?) -> Bool {
        guard let stored, let current, !stored.isEmpty, !current.isEmpty else { return false }
        return stored != current
    }
}
