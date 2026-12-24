import Foundation
import Testing
@testable import WGCore

private let sample = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"
private let helper = "/usr/local/libexec/wg-multi/helper"

@Test func importCommandExactOutput() throws {
    let s = try Importer.importCommand(name: "home", content: Data(sample.utf8), helperPath: helper)
    let b64 = Data(sample.utf8).base64EncodedString()
    let want = "do shell script \"/usr/bin/printf %s '\(b64)' | /usr/bin/base64 -D | '\(helper)' import 'home'\" with administrator privileges"
    #expect(s == want)
}

@Test func importCommandRoundTrip() throws {
    let s = try Importer.importCommand(name: "a-b", content: Data(sample.utf8), helperPath: helper)
    let parts = s.components(separatedBy: "'")
    let decoded = try #require(Data(base64Encoded: parts[1]))
    #expect(decoded == Data(sample.utf8))
}

@Test func importRejectsBadName() {
    for n in ["", "../x", "a b", ".hidden", "0123456789abcdef"] {
        #expect(throws: ImportError.invalidName) {
            try Importer.importCommand(name: n, content: Data(sample.utf8), helperPath: helper)
        }
    }
}

@Test func importRejectsOversized() {
    let big = Data(sample.utf8) + Data(repeating: 0x23, count: 65536)
    #expect(throws: ImportError.tooLarge) {
        try Importer.importCommand(name: "x", content: big, helperPath: helper)
    }
}

@Test func importRejectsNonUTF8() {
    #expect(throws: ImportError.notUTF8) {
        try Importer.importCommand(name: "x", content: Data([0xff, 0xfe, 0x00]), helperPath: helper)
    }
}

@Test func importRejectsForbiddenKey() {
    let bad = sample + "PostUp = id\n"
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4))) {
        try Importer.importCommand(name: "x", content: Data(bad.utf8), helperPath: helper)
    }
}

@Test func importMessagesInFrench() {
    #expect(ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4)).message == "Clé interdite : PostUp (ligne 4)")
    #expect(ImportError.invalidConfig(.unknownSection("Foo", line: 2)).message == "Section interdite : [Foo] (ligne 2)")
    #expect(ImportError.invalidConfig(.malformedLine(3)).message == "Ligne 3 illisible.")
    #expect(ImportError.invalidConfig(.keyOutsideSection(1)).message == "Ligne 1 : clé hors d'une section.")
    #expect(ImportError.tooLarge.message == "Fichier trop volumineux (65536 octets maximum).")
}

@Test func baseNameStripsConf() {
    #expect(Importer.tunnelName(fromFileName: "home.conf") == "home")
    #expect(Importer.tunnelName(fromFileName: "a.b.conf") == "a.b")
    #expect(Importer.tunnelName(fromFileName: "plain") == "plain")
}

@Test func baseNameStripsConfAnyCase() {
    #expect(Importer.tunnelName(fromFileName: "home.CONF") == "home")
    #expect(Importer.tunnelName(fromFileName: "home.Conf") == "home")
    #expect(Importer.tunnelName(fromFileName: "a.conf.CONF") == "a.conf")
    #expect(Importer.tunnelName(fromFileName: ".conf") == "")
    #expect(Importer.tunnelName(fromFileName: "homeconf") == "homeconf")
}

@Test func existingNameRefused() {
    #expect(throws: ImportError.alreadyExists("home")) {
        try Importer.checkNotExisting(name: "home", existing: ["work", "home"])
    }
    #expect(ImportError.alreadyExists("home").message == "Un tunnel « home » existe déjà : renomme le fichier avant de l'importer.")
    #expect(throws: Never.self) { try Importer.checkNotExisting(name: "new", existing: ["home"]) }
}

// MARK: Suggested names

@Test func suggestedNameKeepsValidFreeName() {
    #expect(Importer.suggestedName(for: "home", taken: []) == "home")
    #expect(Importer.suggestedName(for: "a--b-", taken: []) == "a--b-")
}

@Test func suggestedNameReplacesInvalidCharacters() {
    #expect(Importer.suggestedName(for: "Mac full", taken: []) == "Mac-full")
    #expect(Importer.suggestedName(for: "a  /  b", taken: []) == "a-b")
    #expect(Importer.suggestedName(for: "Mac full (2)", taken: []) == "Mac-full-2")
}

@Test func suggestedNameFoldsAccents() {
    #expect(Importer.suggestedName(for: "été", taken: []) == "ete")
    #expect(Importer.suggestedName(for: "Café Paris", taken: []) == "Cafe-Paris")
}

@Test func suggestedNameTrimsLeadingDotsAndDashes() {
    #expect(Importer.suggestedName(for: ".hidden", taken: []) == "hidden")
    #expect(Importer.suggestedName(for: "- .x", taken: []) == "x")
    #expect(Importer.suggestedName(for: "../x", taken: []) == "x")
}

@Test func suggestedNameTruncatesTo15() {
    let s = Importer.suggestedName(for: "abcdefghijklmnopqrst", taken: [])
    #expect(s == "abcdefghijklmno")
    // A cut that ends on a dash drops it.
    #expect(Importer.suggestedName(for: "abcdefghijklmn opq", taken: []) == "abcdefghijklmn")
}

@Test func suggestedNameFallsBackToTunnel() {
    #expect(Importer.suggestedName(for: "", taken: []) == "tunnel")
    #expect(Importer.suggestedName(for: "日本", taken: []) == "tunnel")
    #expect(Importer.suggestedName(for: "...", taken: []) == "tunnel")
    #expect(Importer.suggestedName(for: "", taken: ["tunnel"]) == "tunnel-2")
}

@Test func suggestedNameAvoidsTakenNames() {
    #expect(Importer.suggestedName(for: "Mac", taken: ["Mac"]) == "Mac-2")
    #expect(Importer.suggestedName(for: "Mac", taken: ["Mac", "Mac-2", "Mac-3"]) == "Mac-4")
    // Config files live on a case-insensitive volume.
    #expect(Importer.suggestedName(for: "Mac", taken: ["mac"]) == "Mac-2")
}

@Test func suggestedNameSuffixStaysWithin15() {
    let s = Importer.suggestedName(for: "abcdefghijklmno", taken: ["abcdefghijklmno"])
    #expect(s == "abcdefghijklm-2")
    var taken: Set<String> = ["abcdefghijklmno"]
    for i in 2...9 { taken.insert("abcdefghijklm-\(i)") }
    #expect(Importer.suggestedName(for: "abcdefghijklmno", taken: taken) == "abcdefghijkl-10")
}

@Test func suggestedNameAlwaysValid() {
    for raw in ["", "x", "a b c", "été", ".hidden", "😀", "a/b\\c", String(repeating: "z", count: 40), "-", "+=_."] {
        let s = Importer.suggestedName(for: raw, taken: [])
        #expect(isValidTunnelName(s), "\(raw) -> \(s)")
    }
}
