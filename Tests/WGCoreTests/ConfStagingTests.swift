import Foundation
import Testing
@testable import WGCore

@Test func readerReadsAsTheUser() throws {
    let r = try ConfReader.asUser("val")
    #expect(r.command("/tmp/it's/0.conf") == #"/usr/bin/sudo -n -u 'val' -- /bin/cat -- '/tmp/it'\''s/0.conf'"#)
    #expect(try ConfReader.asUser("_a.b-c9").command("/f") == "/usr/bin/sudo -n -u '_a.b-c9' -- /bin/cat -- '/f'")
}

@Test(.fr) func readerRefusesInvalidUser() {
    for u in ["", "root", "Val", "9a", "a b", "a'b", "a;b", "$(id)", String(repeating: "a", count: 33)] {
        #expect(throws: ImportError.invalidUser(u)) { try ConfReader.asUser(u) }
    }
    #expect(ImportError.invalidUser("A").message == "Nom d'utilisateur invalide : « A ».")
}

@Test func stagingIsPrivateAndRemoved() throws {
    let staging = try ConfStaging()
    let dir = staging.directory
    let mode = (try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue
    #expect(mode == 0o700)
    #expect(dir.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path)
        || dir.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    let a = try staging.stage(Data("one".utf8))
    let b = try staging.stage(Data("two".utf8))
    #expect(a != b)
    #expect(try Data(contentsOf: URL(fileURLWithPath: a)) == Data("one".utf8))
    let fileMode = (try FileManager.default.attributesOfItem(atPath: b)[.posixPermissions] as? NSNumber)?.intValue
    #expect(fileMode == 0o600)
    staging.remove()
    #expect(!FileManager.default.fileExists(atPath: dir.path))
}

@Test func sweepRemovesOnlyOwnLeftoverFolders() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)")
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let stale = base.appendingPathComponent("wg-multi.abc123")
    try fm.createDirectory(at: stale, withIntermediateDirectories: false)
    try Data("k".utf8).write(to: stale.appendingPathComponent("1.conf"))
    let target = base.appendingPathComponent("keep")
    try fm.createDirectory(at: target, withIntermediateDirectories: false)
    try Data("k".utf8).write(to: target.appendingPathComponent("x"))
    try fm.createSymbolicLink(at: base.appendingPathComponent("wg-multi.link00"), withDestinationURL: target)
    try Data("f".utf8).write(to: base.appendingPathComponent("wg-multi.file00"))
    try fm.createDirectory(at: base.appendingPathComponent("other.abc123"), withIntermediateDirectories: false)

    ConfStaging.sweep(in: base)

    #expect(try fm.contentsOfDirectory(atPath: base.path).sorted()
        == ["keep", "other.abc123", "wg-multi.file00", "wg-multi.link00"])
    #expect(fm.fileExists(atPath: target.appendingPathComponent("x").path))
}

@Test func stagingFolderMatchesSweepPrefix() throws {
    let staging = try ConfStaging()
    defer { staging.remove() }
    #expect(staging.directory.lastPathComponent.hasPrefix(ConfStaging.prefix))
}

@Test func confDigestIsLowercaseHexSHA256() {
    #expect(ConfDigest.sha256Hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(ConfDigest.sha256Hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(ConfDigest.sha256Hex(Data("x".utf8)) == "2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881")
}
