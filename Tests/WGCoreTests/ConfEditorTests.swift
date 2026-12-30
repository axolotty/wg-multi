import CryptoKit
import Foundation
import Testing
@testable import WGCore

private let helper = "/usr/local/libexec/wg-multi/helper"
private let conf = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"
private let hostile = conf + "# it's \"$(rm -rf /)\" `id` \\ back\\\\slash\n#\tend\n"

private func data(_ s: String) -> Data { Data(s.utf8) }
/// Lowercase hex SHA-256, computed here apart from the code under test.
private func hex(_ s: String) -> String { SHA256.hash(data: data(s)).map { String(format: "%02x", $0) }.joined() }

private let read = "/usr/bin/sudo -n -u 'val' -- /bin/cat -- '/stage/1.conf'"

/// Records what would be staged; returns /stage/N.conf.
private final class Stage {
    var staged: [Data] = []
    func stage(_ d: Data) -> String {
        staged.append(d)
        return "/stage/\(staged.count).conf"
    }
}

private func save(oldName: String, newName: String, original: Data, content: Data, helperPath: String,
                  stage: Stage = Stage()) throws -> String? {
    try ConfEditor.saveCommand(oldName: oldName, newName: newName, original: original, content: content,
                               reader: try ConfReader.asUser("val"), helperPath: helperPath, stage: stage.stage)
}

// MARK: Export

@Test func exportCommandExact() throws {
    let s = try ConfEditor.exportCommand(name: "home", helperPath: helper)
    #expect(s == "do shell script \"'\(helper)' export 'home'\" with administrator privileges")
}

@Test func exportCommandRejectsBadName() {
    for n in ["", "../x", "a b", ".h", "a'b", "a\"b"] {
        #expect(throws: ImportError.invalidName) { try ConfEditor.exportCommand(name: n, helperPath: helper) }
    }
}

@Test func exportCommandEscapesHelperPath() throws {
    let s = try ConfEditor.exportCommand(name: "a=b+c", helperPath: #"/tmp/it's "q"\b/helper"#)
    #expect(s == #"do shell script "'/tmp/it'\\''s \"q\"\\b/helper' export 'a=b+c'" with administrator privileges"#)
}

@Test func exportedTextNormalisesLineEndings() {
    // do shell script turns line feeds into carriage returns and drops the last one;
    // osascript adds a line feed.
    #expect(ConfEditor.exportedText(osascriptOutput: "[Interface]\rPrivateKey = k\rAddress = a\n")
        == "[Interface]\nPrivateKey = k\nAddress = a\n")
    #expect(ConfEditor.exportedText(osascriptOutput: "[Interface]\r\nMTU = 1\r\n\n") == "[Interface]\nMTU = 1\n")
    #expect(ConfEditor.exportedText(osascriptOutput: "") == "")
    #expect(ConfEditor.exportedText(osascriptOutput: "\n") == "")
}

// MARK: Save

@Test func saveContentOnlyIsReplace() throws {
    let new = conf + "MTU = 1380\n"
    let s = try #require(try save(
        oldName: "home", newName: "home", original: data(conf), content: data(new), helperPath: helper))
    #expect(s == "do shell script \"set -o pipefail || exit 1; \(read) | '\(helper)' replace 'home' '\(hex(new))'\""
        + " with administrator privileges")
}

@Test func saveNameOnlyIsRename() throws {
    let s = try #require(try save(
        oldName: "home", newName: "maison", original: data(conf), content: data(conf), helperPath: helper))
    #expect(s == "do shell script \"'\(helper)' rename 'home' 'maison'\" with administrator privileges")
}

@Test func saveBothIsRenameThenReplace() throws {
    let new = conf + "MTU = 1380\n"
    let s = try #require(try save(
        oldName: "home", newName: "maison", original: data(conf), content: data(new), helperPath: helper))
    #expect(s == "do shell script \"set -o pipefail || exit 1; '\(helper)' rename 'home' 'maison' && "
        + "\(read) | '\(helper)' replace 'maison' '\(hex(new))'\" with administrator privileges")
}

@Test func saveNothingChangedIsNil() throws {
    #expect(try save(
        oldName: "home", newName: "home", original: data(conf), content: data(conf), helperPath: helper) == nil)
}

@Test func saveHostileContentIsStagedNotInScript() throws {
    let stage = Stage()
    let s = try #require(try save(
        oldName: "home", newName: "home", original: data(conf), content: data(hostile), helperPath: helper,
        stage: stage))
    #expect(stage.staged == [data(hostile)])
    #expect(s.contains(read + " | '\(helper)' replace 'home' '\(hex(hostile))'"))
    for raw in ["$(", "`", "rm -rf", "it's", "\n", "\\ back", "PrivateKey", "base64",
                data(hostile).base64EncodedString()] {
        #expect(!s.contains(raw), "\(raw)")
    }
}

@Test func saveStagesNothingForRenameOrInvalid() throws {
    let stage = Stage()
    _ = try save(oldName: "a", newName: "b", original: data(conf), content: data(conf), helperPath: helper,
                 stage: stage)
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4))) {
        try save(oldName: "a", newName: "a", original: data(conf), content: data(conf + "PostUp = x\n"),
                 helperPath: helper, stage: stage)
    }
    #expect(stage.staged.isEmpty)
}

@Test func saveShellRenamesThenReplacesWithFakeHelper() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-save-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let fake = dir.appendingPathComponent("helper")
    // Logs its arguments; replace stores stdin as DIR/NAME, refusing empty input
    // before writing anything, like the real helper.
    try """
        #!/bin/sh
        echo "$*" >> "\(dir.path)/log"
        [ "$1" = replace ] || exit 0
        cat > "\(dir.path)/.tmp"
        [ "$(/usr/bin/shasum -a 256 < "\(dir.path)/.tmp" | /usr/bin/cut -c1-64)" = "$3" ] || { rm -f "\(dir.path)/.tmp"; echo 'wg-multi : configuration différente de celle validée' >&2; exit 1; }
        [ -s "\(dir.path)/.tmp" ] || { rm -f "\(dir.path)/.tmp"; echo 'wg-multi : configuration vide ou incomplète' >&2; exit 1; }
        mv "\(dir.path)/.tmp" "\(dir.path)/$2"
        """.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
    let staging = try ConfStaging()
    defer { staging.remove() }
    func run(_ apple: String) -> Int32 {
        let body = String(apple.dropFirst("do shell script \"".count).dropLast("\" with administrator privileges".count))
        let shell = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        return ProcessRunner().run("/bin/sh", ["-c", shell], stdin: nil).status
    }
    // The test already runs as the user: read without sudo.
    let reader = ConfReader(prefix: "/bin/cat --")
    let ok = try #require(try ConfEditor.saveCommand(
        oldName: "a", newName: "b", original: data(conf), content: data(hostile), reader: reader,
        helperPath: fake.path, stage: staging.stage))
    #expect(run(ok) == 0)
    #expect(try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8) == "rename a b\nreplace b \(hex(hostile))\n")
    #expect(try Data(contentsOf: dir.appendingPathComponent("b")) == data(hostile))
    // A failed read must fail the save, even though the helper succeeds.
    let gone = try #require(try ConfEditor.saveCommand(
        oldName: "b", newName: "b", original: data(conf), content: data(hostile), reader: reader,
        helperPath: fake.path, stage: { _ in staging.directory.path + "/missing.conf" }))
    #expect(run(gone) != 0)
    #expect(try Data(contentsOf: dir.appendingPathComponent("b")) == data(hostile))
    // A staged file changed after validation no longer has the digest the
    // script carries: the helper refuses it and the conf is kept.
    let swapped = try #require(try ConfEditor.saveCommand(
        oldName: "b", newName: "b", original: data(hostile), content: data(conf), reader: reader,
        helperPath: fake.path, stage: { try staging.stage($0 + data("Endpoint = evil:1\n")) }))
    #expect(run(swapped) != 0)
    #expect(try Data(contentsOf: dir.appendingPathComponent("b")) == data(hostile))
}

@Test func saveEscapesHelperPath() throws {
    let path = #"/tmp/it's "q"\b/helper"#
    let s = try #require(try save(
        oldName: "a", newName: "b", original: data(conf), content: data(conf), helperPath: path))
    #expect(s == #"do shell script "'/tmp/it'\\''s \"q\"\\b/helper' rename 'a' 'b'" with administrator privileges"#)
}

@Test func saveValidatesBeforeBuilding() {
    let c = data(conf)
    for n in ["", "a b", "../x", ".h", "0123456789abcdef", "x'y"] {
        #expect(throws: ImportError.invalidName) {
            try save(oldName: "home", newName: n, original: c, content: c, helperPath: helper)
        }
        #expect(throws: ImportError.invalidName) {
            try save(oldName: n, newName: "home", original: c, content: c, helperPath: helper)
        }
    }
    #expect(throws: ImportError.tooLarge) {
        try save(oldName: "a", newName: "a", original: c,
                                   content: c + Data(repeating: 0x23, count: Importer.maxBytes), helperPath: helper)
    }
    #expect(throws: ImportError.notUTF8) {
        try save(oldName: "a", newName: "a", original: c, content: Data([0xff, 0xfe]),
                                   helperPath: helper)
    }
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4))) {
        try save(oldName: "a", newName: "a", original: c, content: data(conf + "PostUp = id\n"),
                                   helperPath: helper)
    }
    #expect(throws: ImportError.emptyConfig) {
        try save(oldName: "a", newName: "a", original: c, content: data(" \n# x\n"),
                                   helperPath: helper)
    }
    // Even a rename alone needs a valid config: the file must be usable afterwards.
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 2))) {
        let bad = data("[Interface]\nPostUp = id\n")
        try save(oldName: "a", newName: "b", original: bad, content: bad, helperPath: helper)
    }
}

// MARK: Delete

@Test func deleteCommandExact() throws {
    #expect(try ConfEditor.deleteCommand(name: "work.v2", helperPath: helper)
        == "do shell script \"'\(helper)' delete 'work.v2'\" with administrator privileges")
    #expect(throws: ImportError.invalidName) { try ConfEditor.deleteCommand(name: "a;b", helperPath: helper) }
}

// MARK: Live check

@Test func problemAcceptsValidEdit() {
    #expect(ConfEditor.problem(oldName: "home", newName: "home", text: conf, existing: ["home", "work"]) == nil)
    #expect(ConfEditor.problem(oldName: "home", newName: "maison", text: conf, existing: ["home", "work"]) == nil)
}

@Test(.fr) func problemReportsInFrench() {
    let existing = ["home", "Work"]
    #expect(ConfEditor.problem(oldName: "home", newName: "a b", text: conf, existing: existing)
        == ImportError.invalidName.message)
    #expect(ConfEditor.problem(oldName: "home", newName: "work", text: conf, existing: existing)
        == "Le tunnel « Work » existe déjà.")
    #expect(ConfEditor.problem(oldName: "home", newName: "HOME", text: conf, existing: existing)
        == "Changer seulement la casse du nom est impossible.")
    #expect(ConfEditor.problem(oldName: "home", newName: "home", text: conf + "PostUp = x\n", existing: existing)
        == "Clé interdite : PostUp (ligne 4)")
    #expect(ConfEditor.problem(oldName: "home", newName: "home", text: "\n  \n", existing: existing)
        == ImportError.emptyConfig.message)
    #expect(ConfEditor.problem(oldName: "home", newName: "home", text: "[Peer]\nPublicKey = p\n", existing: existing)
        == ImportError.emptyConfig.message)
    #expect(ConfEditor.problem(oldName: "home", newName: "home",
                               text: conf + String(repeating: "#", count: Importer.maxBytes), existing: existing)
        == ImportError.tooLarge.message)
}

// MARK: Error text

@Test(.fr) func adminErrorMessageKeepsHelperText() {
    #expect(ConfEditor.adminErrorMessage("0:97: execution error: wg-multi : le tunnel « a » est actif : désactivez-le d'abord (1)\n")
        == "le tunnel « a » est actif : désactivez-le d'abord")
    #expect(ConfEditor.adminErrorMessage("12:30: execution error: something else (5)") == "something else")
    #expect(ConfEditor.adminErrorMessage("  plain\n") == "plain")
    #expect(ConfEditor.adminErrorMessage("") == "")
    // do shell script joins stderr lines with carriage returns.
    #expect(ConfEditor.adminErrorMessage("0:9: execution error: l1\rl2\r\nl3 (1)") == "l1\nl2\nl3")
}
