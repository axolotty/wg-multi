import Foundation
import Testing
@testable import WGCore

@Test func readerReadsAsTheUser() throws {
    let r = try ConfReader.asUser("val")
    #expect(r.command("/tmp/it's/0.conf") == #"/usr/bin/sudo -n -u 'val' -- /bin/cat -- '/tmp/it'\''s/0.conf'"#)
    #expect(try ConfReader.asUser("_a.b-c9").command("/f") == "/usr/bin/sudo -n -u '_a.b-c9' -- /bin/cat -- '/f'")
}

@Test func readerRefusesInvalidUser() {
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
