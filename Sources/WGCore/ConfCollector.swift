import Foundation

/// A .conf file found in a folder or an archive. `path` is relative to its root.
public struct CollectedConf: Equatable, Sendable {
    public let path: String
    public let content: Data
    public var fileName: String { (path as NSString).lastPathComponent }

    public init(path: String, content: Data) {
        self.path = path
        self.content = content
    }
}

/// A .conf file that was not read, with the reason (French, for the user).
public struct SkippedFile: Equatable, Sendable {
    public let path: String
    public let reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// Finds the configurations in a folder or a ZIP (the official app exports a ZIP
/// of NAME.conf files). Runs with user rights only.
public enum ConfCollector {
    public enum ZipError: Error, Equatable {
        case tempDirFailed, extractionFailed

        public var message: String {
            switch self {
            case .tempDirFailed: return L10n.tr("import.zip.temp_failed")
            case .extractionFailed: return L10n.tr("import.zip.unreadable")
            }
        }
    }

    /// Regular files ending in .conf (any case) at any depth, sorted by path.
    /// Symlinks are never followed; dot-files, dot-folders and __MACOSX are ignored;
    /// files over `Importer.maxBytes` are skipped.
    public static func collect(in root: URL) -> (confs: [CollectedConf], skipped: [SkippedFile]) {
        let fm = FileManager.default
        var confs: [CollectedConf] = []
        var skipped: [SkippedFile] = []
        guard let walker = fm.enumerator(atPath: root.path) else { return ([], []) }
        while let rel = walker.nextObject() as? String {
            let last = (rel as NSString).lastPathComponent
            let type = walker.fileAttributes?[.type] as? FileAttributeType
            if last.hasPrefix(".") || last == "__MACOSX" {
                if type == .typeDirectory { walker.skipDescendants() }
                continue
            }
            guard last.lowercased().hasSuffix(".conf"), type != .typeDirectory else { continue }
            switch type {
            case .typeRegular?:
                let size = (walker.fileAttributes?[.size] as? NSNumber)?.intValue ?? 0
                guard size <= Importer.maxBytes else {
                    skipped.append(SkippedFile(path: rel, reason: ImportError.tooLarge.message))
                    continue
                }
                guard let data = fm.contents(atPath: root.appendingPathComponent(rel).path),
                      data.count <= Importer.maxBytes
                else {
                    skipped.append(SkippedFile(path: rel, reason: L10n.tr("import.skip.unreadable")))
                    continue
                }
                confs.append(CollectedConf(path: rel, content: data))
            case .typeSymbolicLink?:
                skipped.append(SkippedFile(path: rel, reason: L10n.tr("import.skip.symlink")))
            default:
                skipped.append(SkippedFile(path: rel, reason: L10n.tr("import.skip.special")))
            }
        }
        confs.sort { $0.path < $1.path }
        skipped.sort { $0.path < $1.path }
        return (confs, skipped)
    }

    /// Extracts `zip` with ditto into a fresh mode 700 temp folder, collects its
    /// configurations, then deletes the folder whatever happens.
    /// `onTempDir` sees the folder before extraction (tests).
    public static func readZip(
        _ zip: URL, runner: CommandRunner = ProcessRunner(), onTempDir: ((URL) -> Void)? = nil
    ) throws -> (confs: [CollectedConf], skipped: [SkippedFile]) {
        let template = FileManager.default.temporaryDirectory
            .appendingPathComponent("wg-multi-zip.XXXXXX").path
        var buffer = Array(template.utf8CString)
        guard mkdtemp(&buffer) != nil else { throw ZipError.tempDirFailed }
        let dir = URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        defer { removeTree(dir) }
        guard chmod(dir.path, 0o700) == 0 else { throw ZipError.tempDirFailed }
        onTempDir?(dir)
        let r = runner.run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path], stdin: nil)
        guard r.status == 0 else { throw ZipError.extractionFailed }
        return collect(in: dir)
    }

    /// Deletes a folder even when the archive made some of its folders read-only.
    static func removeTree(_ dir: URL) {
        let fm = FileManager.default
        chmod(dir.path, 0o700)
        if let walker = fm.enumerator(atPath: dir.path) {
            while let rel = walker.nextObject() as? String {
                // chmod would follow a link: only real folders are touched.
                if walker.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                    chmod(dir.appendingPathComponent(rel).path, 0o700)
                }
            }
        }
        try? fm.removeItem(at: dir)
    }
}
