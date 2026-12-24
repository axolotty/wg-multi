import Foundation

/// Builds the AppleScripts that export, save (rename and/or replace) and delete a
/// tunnel through an administrator prompt. Names are checked and shell-quoted; the
/// content only travels as a private staged file (see ConfStaging).
public enum ConfEditor {
    public static let defaultHelper = "/usr/local/libexec/wg-multi/helper"

    /// The helper prints the whole config, private key included, on stdout.
    public static func exportCommand(name: String, helperPath: String = defaultHelper) throws -> String {
        guard isValidTunnelName(name) else { throw ImportError.invalidName }
        return script(Installer.shellQuoted(helperPath) + " export " + Installer.shellQuoted(name))
    }

    /// The config as read from osascript's output: do shell script turns line feeds
    /// into carriage returns and drops the last one, osascript adds a line feed.
    public static func exportedText(osascriptOutput out: String) -> String {
        var text = out.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        while text.hasSuffix("\n") { text.removeLast() }
        return text.isEmpty ? "" : text + "\n"
    }

    /// One prompt for the whole save. A new name is a rename; changed content is a
    /// replace under the new name, only if the rename succeeded. Nil when nothing changed.
    /// The content is validated first, then `stage` writes it to a private file whose
    /// path root reads through `reader` (as the user): it never is on a command line.
    public static func saveCommand(
        oldName: String, newName: String, original: Data, content: Data, reader: ConfReader,
        helperPath: String = defaultHelper, stage: (Data) throws -> String
    ) throws -> String? {
        guard isValidTunnelName(oldName) else { throw ImportError.invalidName }
        try Importer.validate(name: newName, content: content)
        // Importer.validate has checked UTF-8.
        if isBlank(String(decoding: content, as: UTF8.self)) { throw ImportError.emptyConfig }
        let helper = Installer.shellQuoted(helperPath)
        var steps: [String] = []
        if newName != oldName {
            steps.append("\(helper) rename \(Installer.shellQuoted(oldName)) \(Installer.shellQuoted(newName))")
        }
        guard content != original else { return steps.isEmpty ? nil : script(steps[0]) }
        let file = try stage(content)
        steps.append("\(reader.command(file)) | \(helper) replace \(Installer.shellQuoted(newName))")
        // pipefail: a failed read must not replace the config with an empty one.
        return script("set -o pipefail || exit 1; " + steps.joined(separator: " && "))
    }

    public static func deleteCommand(name: String, helperPath: String = defaultHelper) throws -> String {
        guard isValidTunnelName(name) else { throw ImportError.invalidName }
        return script(Installer.shellQuoted(helperPath) + " delete " + Installer.shellQuoted(name))
    }

    /// What prevents saving, in French, or nil. `existing` lists the current tunnels;
    /// names are compared without case (the configs folder is case-insensitive).
    public static func problem(oldName: String, newName: String, text: String, existing: [String]) -> String? {
        guard isValidTunnelName(newName) else { return ImportError.invalidName.message }
        if newName != oldName {
            if newName.lowercased() == oldName.lowercased() {
                return "Changer seulement la casse du nom est impossible."
            }
            if let clash = existing.first(where: { $0 != oldName && $0.lowercased() == newName.lowercased() }) {
                return "Le tunnel « \(clash) » existe déjà."
            }
        }
        guard text.utf8.count <= Importer.maxBytes else { return ImportError.tooLarge.message }
        if isBlank(text) { return ImportError.emptyConfig.message }
        do { _ = try WGConfig.parse(text) } catch let e as ConfigError {
            return ImportError.invalidConfig(e).message
        } catch { return "Configuration illisible." }
        return nil
    }

    /// The helper's message from an osascript error ("N:M: execution error: wg-multi : … (1)").
    public static func adminErrorMessage(_ err: String) -> String {
        var msg = err.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = msg.range(of: "execution error: ") { msg = String(msg[r.upperBound...]) }
        if let r = msg.range(of: #" \(-?[0-9]+\)$"#, options: .regularExpression) { msg.removeSubrange(r) }
        if msg.hasPrefix("wg-multi : ") { msg = String(msg.dropFirst(11)) }
        return msg
    }

    /// No section or key: only blank lines and comments.
    static func isBlank(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).allSatisfy { line in
            line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private static func script(_ shell: String) -> String {
        "do shell script \"\(Installer.appleScriptEscaped(shell))\" with administrator privileges"
    }
}
