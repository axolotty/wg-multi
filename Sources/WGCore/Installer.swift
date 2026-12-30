/// Builds the AppleScript that runs install.sh through an administrator prompt.
public enum Installer {
    /// `appVersion`, when known, is recorded by install.sh in the installed tree
    /// (see InstalledFiles).
    public static func installCommand(
        user: String, helperSource: String, toolsSource: String, installScript: String,
        appVersion: SemVer? = nil
    ) -> String {
        let args = [installScript, user, helperSource, toolsSource] + (appVersion.map { [$0.description] } ?? [])
        let command = "/bin/bash -p " + args.map(shellQuoted).joined(separator: " ")
        return "do shell script \"\(appleScriptEscaped(command))\" with administrator privileges"
    }

    /// Single-quoted shell word: only ' needs care, closed, escaped, reopened.
    static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Contents of an AppleScript string literal.
    static func appleScriptEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
