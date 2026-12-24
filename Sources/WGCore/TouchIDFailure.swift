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
                return .unavailable("Touch ID est verrouillé après trop d'essais. Déverrouille-le en saisissant "
                    + "ton mot de passe de session (par exemple en verrouillant puis déverrouillant le Mac).")
            case -7:
                return .unavailable("Aucune empreinte n'est enregistrée : ajoute-en une dans Réglages Système "
                    + "› Touch ID et mot de passe.")
            case -5:
                return .unavailable("Aucun mot de passe de session n'est défini : Touch ID est impossible.")
            case -6, -12, -13:
                return .unavailable("Touch ID n'est pas disponible en ce moment (capteur absent, désactivé "
                    + "ou Mac fermé).")
            case -1:
                return .failed("Empreinte non reconnue.")
            default: break
            }
        }
        // notInteractive / errSecInteractionNotAllowed: a second prompt was needed.
        if (la && code == -1004) || (os && code == -25308) {
            return .failed("Touch ID aurait demandé une seconde empreinte pour la même action : opération arrêtée.")
        }
        return .failed(message.isEmpty ? "Signature Touch ID impossible." : message)
    }

    /// True only when both states are known and differ.
    public static func stateChanged(stored: Data?, current: Data?) -> Bool {
        guard let stored, let current, !stored.isEmpty, !current.isEmpty else { return false }
        return stored != current
    }
}
