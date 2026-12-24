import Foundation
import Testing
@testable import WGCore

private let helper = "/usr/local/libexec/wg-multi/helper"
private let conf = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"
private let hostile = conf + "# it's \"$(rm -rf /)\" `id` \\ back\\\\slash\n#\tend\n"

private func data(_ s: String) -> Data { Data(s.utf8) }

/// The base64 words of a script, decoded.
private func payloads(_ script: String) -> [Data] {
    script.components(separatedBy: "/usr/bin/printf %s '").dropFirst()
        .compactMap { Data(base64Encoded: String($0.prefix { $0 != "'" })) }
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
    let s = try #require(try ConfEditor.saveCommand(
        oldName: "home", newName: "home", original: data(conf), content: data(new), helperPath: helper))
    let b64 = data(new).base64EncodedString()
    #expect(s == "do shell script \"/usr/bin/printf %s '\(b64)' | /usr/bin/base64 -D | '\(helper)' replace 'home'\""
        + " with administrator privileges")
}

@Test func saveNameOnlyIsRename() throws {
    let s = try #require(try ConfEditor.saveCommand(
        oldName: "home", newName: "maison", original: data(conf), content: data(conf), helperPath: helper))
    #expect(s == "do shell script \"'\(helper)' rename 'home' 'maison'\" with administrator privileges")
}

@Test func saveBothIsRenameThenReplace() throws {
    let new = conf + "MTU = 1380\n"
    let s = try #require(try ConfEditor.saveCommand(
        oldName: "home", newName: "maison", original: data(conf), content: data(new), helperPath: helper))
    let b64 = data(new).base64EncodedString()
    #expect(s == "do shell script \"'\(helper)' rename 'home' 'maison' && "
        + "/usr/bin/printf %s '\(b64)' | /usr/bin/base64 -D | '\(helper)' replace 'maison'\""
        + " with administrator privileges")
}

@Test func saveNothingChangedIsNil() throws {
    #expect(try ConfEditor.saveCommand(
        oldName: "home", newName: "home", original: data(conf), content: data(conf), helperPath: helper) == nil)
}

@Test func saveHostileContentTravelsAsBase64Only() throws {
    let s = try #require(try ConfEditor.saveCommand(
        oldName: "home", newName: "home", original: data(conf), content: data(hostile), helperPath: helper))
    #expect(payloads(s) == [data(hostile)])
    for raw in ["$(", "`", "rm -rf", "it's", "\n", "\\ back"] {
        #expect(!s.contains(raw), "\(raw)")
    }
}

@Test func saveEscapesHelperPath() throws {
    let path = #"/tmp/it's "q"\b/helper"#
    let s = try #require(try ConfEditor.saveCommand(
        oldName: "a", newName: "b", original: data(conf), content: data(conf), helperPath: path))
    #expect(s == #"do shell script "'/tmp/it'\\''s \"q\"\\b/helper' rename 'a' 'b'" with administrator privileges"#)
}

@Test func saveValidatesBeforeBuilding() {
    let c = data(conf)
    for n in ["", "a b", "../x", ".h", "0123456789abcdef", "x'y"] {
        #expect(throws: ImportError.invalidName) {
            try ConfEditor.saveCommand(oldName: "home", newName: n, original: c, content: c, helperPath: helper)
        }
        #expect(throws: ImportError.invalidName) {
            try ConfEditor.saveCommand(oldName: n, newName: "home", original: c, content: c, helperPath: helper)
        }
    }
    #expect(throws: ImportError.tooLarge) {
        try ConfEditor.saveCommand(oldName: "a", newName: "a", original: c,
                                   content: c + Data(repeating: 0x23, count: Importer.maxBytes), helperPath: helper)
    }
    #expect(throws: ImportError.notUTF8) {
        try ConfEditor.saveCommand(oldName: "a", newName: "a", original: c, content: Data([0xff, 0xfe]),
                                   helperPath: helper)
    }
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4))) {
        try ConfEditor.saveCommand(oldName: "a", newName: "a", original: c, content: data(conf + "PostUp = id\n"),
                                   helperPath: helper)
    }
    #expect(throws: ImportError.emptyConfig) {
        try ConfEditor.saveCommand(oldName: "a", newName: "a", original: c, content: data(" \n# x\n"),
                                   helperPath: helper)
    }
    // Even a rename alone needs a valid config: the file must be usable afterwards.
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 2))) {
        let bad = data("[Interface]\nPostUp = id\n")
        try ConfEditor.saveCommand(oldName: "a", newName: "b", original: bad, content: bad, helperPath: helper)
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

@Test func problemReportsInFrench() {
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
        == "Configuration vide.")
    #expect(ConfEditor.problem(oldName: "home", newName: "home",
                               text: conf + String(repeating: "#", count: Importer.maxBytes), existing: existing)
        == ImportError.tooLarge.message)
}

// MARK: Error text

@Test func adminErrorMessageKeepsHelperText() {
    #expect(ConfEditor.adminErrorMessage("0:97: execution error: wg-multi : le tunnel « a » est actif : désactivez-le d'abord (1)\n")
        == "le tunnel « a » est actif : désactivez-le d'abord")
    #expect(ConfEditor.adminErrorMessage("12:30: execution error: something else (5)") == "something else")
    #expect(ConfEditor.adminErrorMessage("  plain\n") == "plain")
    #expect(ConfEditor.adminErrorMessage("") == "")
}
