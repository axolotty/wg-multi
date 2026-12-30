import Foundation

/// Administrator commands (password prompt) that enroll or forget the app's
/// Touch ID public key in the helper, and the texts around them.
public enum TouchIDAdmin {
    public enum Error: Swift.Error, Equatable {
        case badKey
    }

    /// The helper's own cap on the PEM it reads.
    public static let maxPEMBytes = 4096

    /// `helper enroll` with the PEM on stdin, through the administrator prompt.
    /// The key is public, so it goes inline in the script: no file is staged
    /// for root to read while the prompt is open, which a process of the same
    /// user could swap for its own key. Only a strict PEM is accepted, so that
    /// nothing but armor and base64 ever reaches the shell.
    public static func enrollCommand(publicKeyPEM pem: String,
                                     helperPath: String = ConfEditor.defaultHelper) throws -> String {
        script(try enrollShell(publicKeyPEM: pem, helperPath: helperPath))
    }

    /// The shell part of `enrollCommand`: printf repeats its format for each
    /// argument, one per PEM line, so the script holds no newline.
    static func enrollShell(publicKeyPEM pem: String, helperPath: String) throws -> String {
        guard isStrictPEM(pem) else { throw Error.badKey }
        let lines = pem.split(separator: "\n").map { Installer.shellQuoted(String($0)) }
        return "printf '%s\\n' " + lines.joined(separator: " ") + " | " + Installer.shellQuoted(helperPath) + " enroll"
    }

    /// "-----BEGIN PUBLIC KEY-----", lines of base64 (64 characters, the last
    /// one 1 to 64 with its padding), "-----END PUBLIC KEY-----", one optional
    /// final "\n"; at most `maxPEMBytes`, and the body must decode.
    public static func isStrictPEM(_ pem: String) -> Bool {
        guard pem.utf8.count <= maxPEMBytes else { return false }
        var text = Substring(pem)
        if text.hasSuffix("\n") { text = text.dropLast() }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 3, lines.first == "-----BEGIN PUBLIC KEY-----", lines.last == "-----END PUBLIC KEY-----"
        else { return false }
        let body = lines.dropFirst().dropLast()
        for (i, line) in body.enumerated() {
            let last = i == body.count - 1
            guard line.utf8.count <= 64, last || line.utf8.count == 64 else { return false }
            var chars = line.utf8[...]
            if last { while chars.last == UInt8(ascii: "=") { chars = chars.dropLast() } }
            guard line.utf8.count - chars.count <= 2, !chars.isEmpty,
                  chars.allSatisfy({ b in
                      (0x41...0x5a).contains(b) || (0x61...0x7a).contains(b) || (0x30...0x39).contains(b)
                          || b == UInt8(ascii: "+") || b == UInt8(ascii: "/")
                  })
            else { return false }
        }
        return Data(base64Encoded: body.joined()) != nil
    }

    public static func unenrollCommand(helperPath: String = ConfEditor.defaultHelper) -> String {
        script(Installer.shellQuoted(helperPath) + " unenroll")
    }

    /// Why Touch ID cannot be turned on yet, translated; nil when it can. The
    /// signed commands need a helper and sudoers rule from this app's version.
    public static func enrollBlocker(setup: SetupState, helperOutdated: Bool) -> String? {
        switch setup {
        case .helperMissing: return L10n.tr("touchid.blocker.missing")
        case .untrusted: return L10n.tr("touchid.blocker.untrusted")
        case .toolsMissing: return L10n.tr("setup.tools_missing")
        case .ok:
            return helperOutdated
                ? L10n.tr("touchid.blocker.outdated")
                : nil
        }
    }

    /// Touch ID prompt text for a batch import (« importer 4 tunnels »).
    public static func importReason(count: Int) -> String {
        L10n.tr("import.touchid", count)
    }

    private static func script(_ shell: String) -> String {
        "do shell script \"\(Installer.appleScriptEscaped(shell))\" with administrator privileges"
    }
}
