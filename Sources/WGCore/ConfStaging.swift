import Darwin
import Foundation

/// How root reads a staged config: as the user, never as root, so that a file
/// swapped for a link cannot make root read a file the user cannot. Same approach
/// as install.sh's copy_in.
public struct ConfReader: Equatable, Sendable {
    /// Command words before the file path, already shell-safe.
    let prefix: String

    /// install.sh's USER_RE; root is refused.
    public static func asUser(_ user: String) throws -> ConfReader {
        guard user != "root", user.range(of: "^[a-z_][a-z0-9_.-]{0,31}$", options: .regularExpression) != nil
        else { throw ImportError.invalidUser(user) }
        return ConfReader(prefix: "/usr/bin/sudo -n -u \(Installer.shellQuoted(user)) -- /bin/cat --")
    }

    /// The shell command that prints `path` on stdout.
    public func command(_ path: String) -> String { prefix + " " + Installer.shellQuoted(path) }
}

/// A private folder (700) under the user's temporary directory holding configs
/// (600) for the length of one administrator command, so that no config ever
/// travels on a command line. Call `remove()` when done.
public final class ConfStaging {
    public let directory: URL
    private var count = 0

    public init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("wg-multi.XXXXXX").path
        var template = Array(base.utf8CString)
        guard mkdtemp(&template) != nil else { throw PrivateFileError(errno: errno) }
        directory = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        guard chmod(directory.path, 0o700) == 0 else {
            let e = errno
            rmdir(directory.path)
            throw PrivateFileError(errno: e)
        }
    }

    /// Writes `data` to a new 600 file in the folder; returns its path.
    public func stage(_ data: Data) throws -> String {
        count += 1
        let url = directory.appendingPathComponent("\(count).conf")
        try PrivateFile.write(data, to: url)
        return url.path
    }

    public func remove() { try? FileManager.default.removeItem(at: directory) }
}
