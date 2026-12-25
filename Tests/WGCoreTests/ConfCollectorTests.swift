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
