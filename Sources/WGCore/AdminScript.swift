import Foundation

public enum AdminOutcome: Equatable, Sendable {
    case ok(String)
    /// The user cancelled the password prompt (-128): not an error.
    case cancelled
    /// The helper's message (see ConfEditor.adminErrorMessage).
    case failed(String)
}

/// Runs an administrator AppleScript. The script goes to osascript on stdin, never
/// as an argument: any local user can read other processes' arguments with ps.
public enum AdminScript {
    public static func run(_ script: String, runner: CommandRunner) -> AdminOutcome {
        let r = runner.run("/usr/bin/osascript", ["-"], stdin: Data(script.utf8))
        if r.status == 0 { return .ok(r.out) }
        if r.err.contains("(-128)") { return .cancelled }
        return .failed(ConfEditor.adminErrorMessage(r.err))
    }
}
