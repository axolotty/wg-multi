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
        /// Too many entries or too many bytes once extracted (see the limits below).
        case tooLarge
        /// Not a regular file (a FIFO or a device would block zipinfo and ditto).
        case notRegular

        public var message: String {
            switch self {
            case .tempDirFailed: return L10n.tr("import.zip.temp_failed")
            case .extractionFailed: return L10n.tr("import.zip.unreadable")
            case .tooLarge: return L10n.tr("import.zip.too_large")
            case .notRegular: return L10n.tr("import.skip.not_regular")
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

    /// Most entries (files, folders, links) an archive may hold.
    public static let zipMaxEntries = 256
    /// Most bytes an archive may hold once extracted, all files together; also
    /// the most an archive file itself may weigh.
    public static let zipMaxBytes = 1_048_576

    /// Extracts `zip` with ditto into a fresh mode 700 temp folder, collects its
    /// configurations, then deletes the folder whatever happens.
    /// `onTempDir` sees the folder before extraction (tests).
    ///
    /// An archive declares its sizes and its entry count, but ditto trusts
    /// neither: it writes whatever the entries inflate to, and extracts every
    /// local entry even when the central directory lists fewer (both measured).
    /// So the declared figures (zipinfo) only refuse an honest archive early,
    /// and the extraction itself is bounded: each file ditto writes is capped by
    /// `ulimit -f`, and a watcher kills ditto as soon as the folder holds more
    /// than `zipMaxEntries` entries or `zipMaxBytes` bytes. What is written
    /// before the kill stays within a few polls of the limit.
    public static func readZip(
        _ zip: URL, runner: CommandRunner = ProcessRunner(), onTempDir: ((URL) -> Void)? = nil
    ) throws -> (confs: [CollectedConf], skipped: [SkippedFile]) {
        // A FIFO or a device would block zipinfo and ditto for ever; an unknown
        // size is refused too (fail closed).
        let values = try? zip.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, let size = values?.fileSize else { throw ZipError.notRegular }
        guard size <= zipMaxBytes else { throw ZipError.tooLarge }
        let template = FileManager.default.temporaryDirectory
            .appendingPathComponent("wg-multi-zip.XXXXXX").path
        var buffer = Array(template.utf8CString)
        guard mkdtemp(&buffer) != nil else { throw ZipError.tempDirFailed }
        let dir = URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        defer { removeTree(dir) }
        guard chmod(dir.path, 0o700) == 0 else { throw ZipError.tempDirFailed }
        onTempDir?(dir)
        if let declared = declaredTotals(zipinfoOutput: runner.run("/usr/bin/zipinfo", ["-t", zip.path], stdin: nil)),
           declared.entries > zipMaxEntries || declared.bytes > zipMaxBytes {
            throw ZipError.tooLarge
        }
        switch boundedExtract(zip, into: dir) {
        case .done: break
        case .exceeded: throw ZipError.tooLarge
        case .failed: throw ZipError.extractionFailed
        }
        guard within(dir) else { throw ZipError.tooLarge }
        return collect(in: dir)
    }

    /// Entry count and uncompressed bytes from the last line of `zipinfo -t`
    /// ("3 files, 1234 bytes uncompressed, 567 bytes compressed: 54.0%"); nil
    /// when zipinfo failed or printed something else. Declared, not measured.
    static func declaredTotals(zipinfoOutput r: (status: Int32, out: String, err: String))
        -> (entries: Int, bytes: Int)? {
        guard r.status == 0,
              let line = r.out.split(separator: "\n").last(where: { $0.contains("bytes uncompressed") })
        else { return nil }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "," })
        guard words.count >= 4, words[1].hasPrefix("file"), words[3] == "bytes",
              let entries = Int(words[0]), let bytes = Int(words[2])
        else { return nil }
        return (entries, bytes)
    }

    enum Extraction { case done, exceeded, failed }

    /// ditto, with each file it writes capped by `ulimit -f` (512-byte blocks;
    /// SIGXFSZ stops it beyond) and a watcher that kills it when `dir` exceeds
    /// the limits. Dedicated threads, not GCD (see ProcessRunner).
    static func boundedExtract(_ zip: URL, into dir: URL) -> Extraction {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "ulimit -f \(zipMaxBytes / 512) && exec /usr/bin/ditto -x -k \"$1\" \"$2\"",
                             "sh", zip.path, dir.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let exceeded = Flag()
        let finished = Flag()
        do { try process.run() } catch { return .failed }
        let pid = process.processIdentifier
        Thread.detachNewThread {
            while !finished.isSet {
                if !within(dir) {
                    // Read again after the walk: once ditto is reaped its pid
                    // may be reused (a tiny window, not closed entirely).
                    guard !finished.isSet, process.isRunning else { return }
                    exceeded.set()
                    kill(pid, SIGKILL)
                    return
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        process.waitUntilExit()
        finished.set()
        if exceeded.isSet { return .exceeded }
        if process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGXFSZ {
            return .exceeded
        }
        return process.terminationStatus == 0 ? .done : .failed
    }

    /// At most `zipMaxEntries` entries and `zipMaxBytes` bytes of files in `dir`,
    /// at any depth (hidden entries and ditto's own temp files included).
    static func within(_ dir: URL) -> Bool {
        guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return true }
        var entries = 0, bytes = 0
        while walker.nextObject() != nil {
            entries += 1
            if walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular {
                bytes += (walker.fileAttributes?[.size] as? NSNumber)?.intValue ?? 0
            }
            if entries > zipMaxEntries || bytes > zipMaxBytes { return false }
        }
        return true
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

/// A flag set once, read from another thread.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
