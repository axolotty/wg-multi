import Foundation
import Testing
@testable import WGCore

private let sample = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"

private func makeDir(_ label: String) throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func write(_ text: String, _ root: URL, _ rel: String) throws {
    let url = root.appendingPathComponent(rel)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

/// A real zip, made by ditto, like the official app's export plus traps.
private func makeZip() throws -> (zip: URL, work: URL) {
    let work = try makeDir("zip")
    let src = work.appendingPathComponent("src")
    let fm = FileManager.default
    try write(sample, src, "home.conf")
    try write(sample + "MTU = 1380\n", src, "sub/deep/work.conf")
    try write(sample, src, "UPPER.CONF")
    try write("notes", src, "notes.txt")
    try write(sample, src, ".hidden.conf")
    try write(sample, src, "__MACOSX/evil.conf")
    try write(sample, src, "__MACOSX/._home.conf")
    try write(String(repeating: "#", count: Importer.maxBytes + 1), src, "big.conf")
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("link.conf").path, withDestinationPath: "/etc/hosts")
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("linkdir").path, withDestinationPath: "sub")
    // A read-only folder must not keep the temp folder from being deleted.
    try write("x", src, "locked/inner.txt")
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: src.appendingPathComponent("locked").path)
    let zip = work.appendingPathComponent("export.zip")
    let r = ProcessRunner().run("/usr/bin/ditto", ["-c", "-k", src.path, zip.path], stdin: nil)
    #expect(r.status == 0)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.appendingPathComponent("locked").path)
    return (zip, work)
}

@Test(.fr) func zipKeepsOnlyRegularConfFiles() throws {
    let (zip, work) = try makeZip()
    defer { try? FileManager.default.removeItem(at: work) }
    let result = try ConfCollector.readZip(zip)
    #expect(result.confs.map(\.path) == ["UPPER.CONF", "home.conf", "sub/deep/work.conf"])
    #expect(result.confs.map(\.fileName) == ["UPPER.CONF", "home.conf", "work.conf"])
    #expect(result.confs[1].content == Data(sample.utf8))
    #expect(result.confs[2].content == Data((sample + "MTU = 1380\n").utf8))
    #expect(result.skipped == [
        SkippedFile(path: "big.conf", reason: ImportError.tooLarge.message),
        SkippedFile(path: "link.conf", reason: "Lien symbolique ignoré."),
    ])
}

@Test func zipTempDirIsRemoved() throws {
    let (zip, work) = try makeZip()
    defer { try? FileManager.default.removeItem(at: work) }
    var seen: URL?
    _ = try ConfCollector.readZip(zip, onTempDir: { seen = $0 })
    let dir = try #require(seen)
    #expect(!FileManager.default.fileExists(atPath: dir.path))
}

@Test func zipTempDirIsPrivate() throws {
    let (zip, work) = try makeZip()
    defer { try? FileManager.default.removeItem(at: work) }
    var mode: Int?
    _ = try ConfCollector.readZip(zip, onTempDir: {
        mode = (try? FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions]) as? Int
    })
    #expect(mode == 0o700)
}

@Test(.fr) func badZipFailsAndCleansUp() throws {
    let work = try makeDir("badzip")
    defer { try? FileManager.default.removeItem(at: work) }
    let zip = work.appendingPathComponent("bad.zip")
    try Data("not a zip".utf8).write(to: zip)
    var seen: URL?
    #expect(throws: ConfCollector.ZipError.self) { try ConfCollector.readZip(zip, onTempDir: { seen = $0 }) }
    let dir = try #require(seen)
    #expect(!FileManager.default.fileExists(atPath: dir.path))
    #expect(ConfCollector.ZipError.extractionFailed.message == "Archive ZIP illisible.")
}

@Test func collectInPlainFolder() throws {
    let dir = try makeDir("plain")
    defer { try? FileManager.default.removeItem(at: dir) }
    try write(sample, dir, "a.Conf")
    try write("x", dir, "b.confx")
    let r = ConfCollector.collect(in: dir)
    #expect(r.confs.map(\.path) == ["a.Conf"])
    #expect(r.skipped.isEmpty)
}

// MARK: Extraction caps

/// A zip made by ditto from `files` (relative path → content).
private func zipOf(_ files: [String: Data], label: String) throws -> (zip: URL, work: URL) {
    let work = try makeDir(label)
    let src = work.appendingPathComponent("src")
    for (rel, data) in files {
        let url = src.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    let zip = work.appendingPathComponent("a.zip")
    let r = ProcessRunner().run("/usr/bin/ditto", ["-c", "-k", src.path, zip.path], stdin: nil)
    #expect(r.status == 0)
    return (zip, work)
}

private func u16(_ d: Data, _ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
private func u32(_ d: Data, _ i: Int) -> Int { u16(d, i) | u16(d, i + 2) << 16 }
private func put16(_ d: inout Data, _ i: Int, _ v: Int) {
    d[i] = UInt8(v & 0xff); d[i + 1] = UInt8(v >> 8 & 0xff)
}
private func put32(_ d: inout Data, _ i: Int, _ v: Int) {
    put16(&d, i, v & 0xffff); put16(&d, i + 2, v >> 16 & 0xffff)
}
private func offsets(of sig: [UInt8], in d: Data) -> [Int] {
    var found: [Int] = []
    var i = d.startIndex
    while let r = d.range(of: Data(sig), in: i..<d.endIndex) {
        found.append(r.lowerBound)
        i = r.upperBound
    }
    return found
}
private let centralSig: [UInt8] = [0x50, 0x4b, 0x01, 0x02]
private let localSig: [UInt8] = [0x50, 0x4b, 0x03, 0x04]
private let endSig: [UInt8] = [0x50, 0x4b, 0x05, 0x06]

/// Every size the archive declares (central directory, local headers) set to 100 bytes.
private func lieAboutSizes(_ zip: URL) throws {
    var d = try Data(contentsOf: zip)
    for i in offsets(of: centralSig, in: d) { put32(&d, i + 24, 100) }
    for i in offsets(of: localSig, in: d) where u32(d, i + 22) != 0 { put32(&d, i + 22, 100) }
    try d.write(to: zip)
}

/// Keeps only the first entry of the central directory: the archive declares one
/// entry while all its local entries stay in place.
private func lieAboutCount(_ zip: URL) throws {
    let d = try Data(contentsOf: zip)
    let central = offsets(of: centralSig, in: d)
    let end = try #require(offsets(of: endSig, in: d).last)
    let first = d[central[0]..<central[1]]
    var eocd = Data(d[end..<(end + 22)])
    put16(&eocd, 8, 1); put16(&eocd, 10, 1)
    put32(&eocd, 12, first.count); put32(&eocd, 16, central[0])
    try (Data(d[..<central[0]]) + first + eocd).write(to: zip)
}

private func expectTooLarge(_ zip: URL) throws {
    var seen: URL?
    #expect(throws: ConfCollector.ZipError.tooLarge) { try ConfCollector.readZip(zip, onTempDir: { seen = $0 }) }
    let dir = try #require(seen)
    #expect(!FileManager.default.fileExists(atPath: dir.path))
}

@Test(.fr) func zipTooLargeMessage() {
    #expect(ConfCollector.ZipError.tooLarge.message
        == "Archive ZIP refusée : trop volumineuse une fois décompressée (au plus 256 éléments et 1 Mo).")
}

@Test func zipWithTooManyEntriesIsRefused() throws {
    var files: [String: Data] = [:]
    for k in 0..<300 { files["t\(k).conf"] = Data(sample.utf8) }
    let (zip, work) = try zipOf(files, label: "many")
    defer { try? FileManager.default.removeItem(at: work) }
    try expectTooLarge(zip)
}

@Test func zipTooLargeUncompressedIsRefused() throws {
    let (zip, work) = try zipOf(["a.conf": Data(sample.utf8), "pad.bin": Data(count: 2_000_000)], label: "big")
    defer { try? FileManager.default.removeItem(at: work) }
    try expectTooLarge(zip)
}

@Test func zipLyingAboutSizesIsStoppedDuringExtraction() throws {
    let (zip, work) = try zipOf(["a.conf": Data(sample.utf8), "pad.bin": Data(count: 20_000_000)], label: "liesize")
    defer { try? FileManager.default.removeItem(at: work) }
    try lieAboutSizes(zip)
    try expectTooLarge(zip)
}

@Test func zipLyingAboutCountIsStoppedDuringExtraction() throws {
    var files: [String: Data] = [:]
    for k in 0..<400 { files["t\(k).conf"] = Data(sample.utf8) }
    let (zip, work) = try zipOf(files, label: "liecount")
    defer { try? FileManager.default.removeItem(at: work) }
    try lieAboutCount(zip)
    try expectTooLarge(zip)
}

@Test func zipAtTheLimitsIsRead() throws {
    var files: [String: Data] = [:]
    for k in 0..<200 { files["t\(k).conf"] = Data(sample.utf8) }
    files["pad.bin"] = Data(count: 900_000)
    let (zip, work) = try zipOf(files, label: "limits")
    defer { try? FileManager.default.removeItem(at: work) }
    let r = try ConfCollector.readZip(zip)
    #expect(r.confs.count == 200)
}

@Test(.fr) func zipThatIsNotARegularFileIsRefused() throws {
    let work = try makeDir("fifo")
    defer { try? FileManager.default.removeItem(at: work) }
    let fifo = work.appendingPathComponent("trap.zip")
    #expect(mkfifo(fifo.path, 0o600) == 0)
    // zipinfo or ditto would block forever on a FIFO: refused before either runs.
    #expect(throws: ConfCollector.ZipError.notRegular) { try ConfCollector.readZip(fifo) }
    #expect(ConfCollector.ZipError.notRegular.message == "Fichier ordinaire attendu.")
    #expect(throws: ConfCollector.ZipError.notRegular) {
        try ConfCollector.readZip(work.appendingPathComponent("missing.zip"))
    }
}
