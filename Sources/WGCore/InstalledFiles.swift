import Foundation

/// The installed helper and tools compared with this app's copies.
///
/// install.sh records the version of the app that installed them (app-version,
/// root-owned). Files that differ while that version is this app's own were
/// not changed by an update: the app's files were modified after the install,
/// possibly by malware running as the user that wants its own helper run as
/// root. The usual one-click update is then not offered; only an explicit
/// confirmation that repeats the warning installs these files.
public enum InstalledFiles: Equatable, Sendable {
    /// Same files: nothing to do.
    case current
    /// A genuine update (another version, or no recorded version): offer the update.
    case outdated
    /// Same version, other files: the app was modified since the install.
    case modified

    public static let stampName = "app-version"

    public static func state(differing: [String], installedVersion: SemVer?, appVersion: SemVer?) -> InstalledFiles {
        guard !differing.isEmpty else { return .current }
        if let installedVersion, let appVersion, installedVersion == appVersion { return .modified }
        return .outdated
    }

    /// The version in an app-version stamp: one MAJOR.MINOR.PATCH line, nothing else.
    public static func stampVersion(_ data: Data?) -> SemVer? {
        guard let data, data.count <= 64, var text = String(data: data, encoding: .utf8) else { return nil }
        if text.hasSuffix("\n") { text.removeLast() }
        guard !text.contains("\n") else { return nil }
        return SemVer(text).flatMap { $0.description == text ? $0 : nil }
    }

    /// The version recorded in `installDir`, nil when there is none (an install
    /// by an older version) or it cannot be read.
    public static func installedVersion(installDir: String) -> SemVer? {
        let url = URL(fileURLWithPath: installDir).appendingPathComponent(stampName)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return stampVersion(try? handle.read(upToCount: 65))
    }

    /// The menu item for this state, nil when there is nothing to update.
    public static func menuItem(_ state: InstalledFiles) -> String? {
        switch state {
        case .current: return nil
        case .outdated: return L10n.tr("menu.update_helper")
        case .modified: return L10n.tr("menu.files_modified")
        }
    }

    public struct Prompt: Equatable, Sendable {
        public let title: String
        public let text: String
        /// In order: cancel (the default, also on Escape), update anyway.
        public let buttons: [String]
    }

    /// The alert of the `.modified` state: the warning, Cancel by default.
    public static var modifiedPrompt: Prompt {
        Prompt(title: L10n.tr("files_modified.title"), text: L10n.tr("files_modified.text"),
               buttons: [L10n.tr("common.cancel"), L10n.tr("files_modified.update_anyway")])
    }

    /// `button` is the index of the alert button chosen: only « update anyway » updates.
    public static func confirmsUpdate(button: Int) -> Bool { button == 1 }
}
