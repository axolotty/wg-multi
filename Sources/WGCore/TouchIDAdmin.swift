import Foundation

/// Administrator commands (password prompt) that enroll or forget the app's
/// Touch ID public key in the helper, and the texts around them.
public enum TouchIDAdmin {
    public enum Error: Swift.Error, Equatable {
        case badKey
    }

    /// The helper's own cap on the PEM it reads.
    public static let maxPEMBytes = 4096

    /// `helper enroll` with the PEM on stdin. The key is public, but it travels
    /// like a config: staged by `stage`, read by root through `reader` (as the user).
    public static func enrollCommand(publicKeyPEM pem: Data, reader: ConfReader,
                                     helperPath: String = ConfEditor.defaultHelper,
                                     stage: (Data) throws -> String) throws -> String {
        guard pem.count <= maxPEMBytes, let text = String(data: pem, encoding: .utf8),
              text.hasPrefix("-----BEGIN PUBLIC KEY-----")
        else { throw Error.badKey }
        let file = try stage(pem)
        // pipefail: a failed read must fail the enrollment.
        return script("set -o pipefail || exit 1; \(reader.command(file)) | \(Installer.shellQuoted(helperPath)) enroll")
    }

    public static func unenrollCommand(helperPath: String = ConfEditor.defaultHelper) -> String {
        script(Installer.shellQuoted(helperPath) + " unenroll")
    }

    /// Why Touch ID cannot be turned on yet, in French; nil when it can. The
    /// signed commands need a helper and sudoers rule from this app's version.
    public static func enrollBlocker(setup: SetupState, helperOutdated: Bool) -> String? {
        switch setup {
        case .helperMissing: return "Installe d'abord l'assistant avec « Installer l'assistant… »."
        case .untrusted: return "Installation non fiable : réinstalle d'abord l'assistant."
        case .toolsMissing: return "Outils absents : utilise l'app téléchargée (WG-Multi.app)."
        case .ok:
            return helperOutdated
                ? "L'assistant installé est d'une autre version : mets-le d'abord à jour avec « Mettre à jour l'assistant… »."
                : nil
        }
    }

    /// Touch ID prompt text for a batch import (« importer 4 tunnels »).
    public static func importReason(count: Int) -> String {
        count == 1 ? "importer 1 tunnel" : "importer \(count) tunnels"
    }

    private static func script(_ shell: String) -> String {
        "do shell script \"\(Installer.appleScriptEscaped(shell))\" with administrator privileges"
    }
}
