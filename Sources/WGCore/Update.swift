import CryptoKit
import Foundation

/// Release version `MAJOR.MINOR.PATCH`, optionally prefixed by `v`. Nothing else
/// is accepted: no pre-release or build suffix, no sign, no leading zero.
public struct SemVer: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ text: String) {
        let body = text.hasPrefix("v") ? text.dropFirst() : Substring(text)
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 9,
                  part.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                  part == "0" || !part.hasPrefix("0"),
                  let n = Int(part)
            else { return nil }
            numbers.append(n)
        }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: SemVer, b: SemVer) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

public enum BundleRejection: Error, Equatable {
    case wrongBundleID, versionMismatch, notNewer

    public var message: String {
        switch self {
        case .wrongBundleID: return L10n.tr("update.refused.bundle_id")
        case .versionMismatch: return L10n.tr("update.refused.version")
        case .notNewer: return L10n.tr("update.refused.not_newer")
        }
    }
}

public enum UpdatePolicy {
    public static let bundleID = "io.github.axolotty.wg-multi"

    /// An update is offered only for a strictly newer release.
    public static func isOffered(latest: SemVer, current: SemVer) -> Bool { latest > current }

    /// Checks the Info.plist values of a downloaded app: our bundle id, the
    /// release's exact version, and newer than the running app.
    public static func checkBundle(bundleID: String?, version: String?,
                                   releaseVersion: SemVer, current: SemVer) throws {
        guard bundleID == Self.bundleID else { throw BundleRejection.wrongBundleID }
        guard let text = version, let v = SemVer(text), v == releaseVersion else {
            throw BundleRejection.versionMismatch
        }
        guard isOffered(latest: v, current: current) else { throw BundleRejection.notNewer }
    }
}

/// Reopens the app once the running copy has quit.
public enum Relaunch {
    /// `$0` is the app path and `$1` the PID to wait for (at most 10 s). Both
    /// are arguments: nothing is ever put into the script text.
    public static let script =
        #"i=0; while /bin/kill -0 "$1" 2>/dev/null; do [ "$i" -ge 50 ] && exit 1; i=$((i+1)); sleep 0.2; done; /usr/bin/open "$0""#

    /// Arguments for /bin/sh.
    public static func shellArguments(appPath: String, pid: Int32) -> [String] {
        ["-c", script, appPath, String(pid)]
    }
}

public enum UpdateError: Error, Equatable {
    case invalidResponse, notPublished, invalidVersion, missingAsset, badURL
}

/// Reads GitHub's `releases/latest` response.
public enum ReleaseInfo {
    public static let downloadPrefix = "/axolotty/wg-multi/releases/download/"

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }

    /// The zip and its signature for the release's own version. Throws for a
    /// draft, a prerelease, a bad tag, a missing or doubled asset, or a download
    /// URL outside `https://github.com/axolotty/wg-multi/releases/download/<tag>/`.
    public static func parse(json: Data) throws -> (version: SemVer, zipURL: URL, sigURL: URL) {
        let release: Release
        do { release = try JSONDecoder().decode(Release.self, from: json) } catch {
            throw UpdateError.invalidResponse
        }
        guard !release.draft, !release.prerelease else { throw UpdateError.notPublished }
        guard let version = SemVer(release.tag_name) else { throw UpdateError.invalidVersion }
        let zipName = "WG-Multi-\(version).zip"
        let zip = try url(of: zipName, in: release)
        let sig = try url(of: zipName + ".sig", in: release)
        return (version, zip, sig)
    }

    private static func url(of name: String, in release: Release) throws -> URL {
        let matches = release.assets.filter { $0.name == name }
        guard matches.count == 1 else { throw UpdateError.missingAsset }
        let text = matches[0].browser_download_url
        guard let parts = URLComponents(string: text),
              parts.scheme == "https", parts.host == "github.com",
              parts.port == nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath == downloadPrefix + release.tag_name + "/" + name,
              let url = URL(string: text)
        else { throw UpdateError.badURL }
        return url
    }
}

public enum UpdateVerifier {
    /// Ed25519 check of `data` against a base64 signature (surrounding
    /// whitespace ignored) and a base64 raw 32-byte public key. False on any
    /// decoding problem.
    public static func verify(data: Data, signatureBase64: String, publicKeyBase64: String) -> Bool {
        let ws = CharacterSet.whitespacesAndNewlines
        guard let signature = Data(base64Encoded: signatureBase64.trimmingCharacters(in: ws)),
              let raw = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: ws)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
        else { return false }
        return key.isValidSignature(signature, for: data)
    }
}

public enum FileDigest {
    /// Hex sha256 of a regular file's contents, nil if it cannot be read.
    public static func sha256(path: String) -> String? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        else { return nil }
        return sha256(data: data)
    }

    /// Hex sha256 of `data`.
    public static func sha256(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The regular file at `path` holds exactly the bytes of digest `sha256`.
    public static func matches(path: String, sha256 expected: String) -> Bool {
        sha256(path: path) == expected
    }

    /// Sorted names whose files differ, or are missing or unreadable on either side.
    public static func differing(installed: [String: String], bundled: [String: String]) -> [String] {
        Set(installed.keys).union(bundled.keys).filter { name in
            guard let a = installed[name].flatMap(sha256(path:)),
                  let b = bundled[name].flatMap(sha256(path:))
            else { return true }
            return a != b
        }.sorted()
    }
}
