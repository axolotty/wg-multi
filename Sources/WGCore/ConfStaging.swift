import CryptoKit
import Darwin
import Foundation

/// The digest the administrator commands pass with a staged config, so that the
/// helper refuses a file changed between validation and root's read.
public enum ConfDigest {
    /// Lowercase hex SHA-256 of `data`, the helper's expected form.
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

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

    /// Name prefix of the staging folders (mkdtemp adds six characters).
    public static let prefix = "wg-multi."

    public init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(Self.prefix + "XXXXXX").path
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

    /// Removes staging folders left by a crash: in `base` only, named like ours,
    /// real directories (a link is left alone, never followed) owned by this user.
    /// Call at launch, before any staging.
    public static func sweep(in base: URL = FileManager.default.temporaryDirectory) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return }
        for name in names where name.hasPrefix(prefix) && name.count == prefix.count + 6 {
            let path = base.appendingPathComponent(name).path
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else { continue }
            // removeItem deletes links inside the folder, not what they point to.
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
