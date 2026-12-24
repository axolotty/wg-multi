import Foundation
import Testing
@testable import WGCore

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("pf-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: false)
    return d
}

private func mode(_ url: URL) throws -> Int {
    (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

@Test func privateFileWritesMode600() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let dest = dir.appendingPathComponent("home.conf")
    try PrivateFile.write(Data("secret\n".utf8), to: dest)
    #expect(try Data(contentsOf: dest) == Data("secret\n".utf8))
    #expect(try mode(dest) == 0o600)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["home.conf"])
}

@Test func privateFileReplacesExistingFile() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let dest = dir.appendingPathComponent("home.conf")
    try Data("old, longer content".utf8).write(to: dest)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dest.path)
    try PrivateFile.write(Data("new".utf8), to: dest)
    #expect(try Data(contentsOf: dest) == Data("new".utf8))
    #expect(try mode(dest) == 0o600)
}

@Test func privateFileDoesNotFollowSymlink() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("target")
    try Data("keep".utf8).write(to: target)
    let dest = dir.appendingPathComponent("link.conf")
    try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: target)
    try PrivateFile.write(Data("new".utf8), to: dest)
    #expect(try Data(contentsOf: target) == Data("keep".utf8))
    let type = try FileManager.default.attributesOfItem(atPath: dest.path)[.type] as? FileAttributeType
    #expect(type == .typeRegular)
    #expect(try Data(contentsOf: dest) == Data("new".utf8))
}

@Test func privateFileRefusesDirectoryAndCleansUp() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let dest = dir.appendingPathComponent("sub")
    try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try PrivateFile.write(Data("x".utf8), to: dest) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["sub"])
}
