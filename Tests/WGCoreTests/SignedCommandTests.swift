import Foundation
import Testing
@testable import WGCore

private let nonce = String(repeating: "ab", count: 32)
private let emptySHA = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

// Vectors shared with Tests/helper/test-helper.sh.
@Test func renameMessageMatchesHelperVector() throws {
    let cmd = try SignedCommand.rename(from: "old", to: "new")
    let expected = "wgm1\n" + nonce + "\nrename\nold\nnew\n" + emptySHA + "\n"
    #expect(try cmd.message(nonce: nonce) == Data(expected.utf8))
}

@Test func importMessageMatchesHelperVector() throws {
    let cmd = try SignedCommand(verb: .import, args: ["t1"], content: Data("x".utf8))
    let expected = "wgm1\n" + nonce
        + "\nimport\nt1\n2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881\n"
    #expect(try cmd.message(nonce: nonce) == Data(expected.utf8))
}

@Test func contentlessCommandsHashTheEmptyString() throws {
    for cmd in [try SignedCommand.export("wg0"), try SignedCommand.delete("wg0")] {
        let text = String(decoding: try cmd.message(nonce: nonce), as: UTF8.self)
        #expect(text == "wgm1\n\(nonce)\n\(cmd.verb.rawValue)\nwg0\n\(emptySHA)\n")
    }
}

@Test func helperArgumentsAreCommandThenArgs() throws {
    #expect(try SignedCommand.rename(from: "a", to: "b").helperArguments == ["signed", "rename", "a", "b"])
    #expect(try SignedCommand.export("a").helperArguments == ["signed", "export", "a"])
}

@Test func payloadIsNonceLineThenBase64LineThenContent() throws {
    let sig = Data([0x30, 0x44, 0xff, 0x00, 0x10])
    let nonce = String(repeating: "a1", count: 32)
    let content = Data("[Interface]\n".utf8)
    let cmd = try SignedCommand.replace("wg0", content: content)
    #expect(try cmd.stdinPayload(nonce: nonce, signature: sig)
        == Data((nonce + "\n" + sig.base64EncodedString() + "\n").utf8) + content)
    let bare = try SignedCommand.delete("wg0").stdinPayload(nonce: nonce, signature: sig)
    #expect(bare == Data((nonce + "\nMET/ABA=\n").utf8))
}

@Test func payloadRefusesAMalformedNonce() throws {
    let cmd = try SignedCommand.delete("wg0")
    for bad in ["", "zz", String(repeating: "A", count: 64), String(repeating: "a", count: 63), "../" + String(repeating: "a", count: 61)] {
        #expect(throws: SignedCommandError.badNonce) { try cmd.stdinPayload(nonce: bad, signature: Data([1])) }
    }
}

@Test func invalidNamesAreRefused() {
    #expect(throws: ImportError.invalidName) { try SignedCommand.export("../x") }
    #expect(throws: ImportError.invalidName) { try SignedCommand.rename(from: "ok", to: "a b") }
    #expect(throws: ImportError.invalidName) { try SignedCommand.import("0123456789abcdef", content: Data("x".utf8)) }
}

@Test func argumentCountAndContentMustFitTheVerb() {
    #expect(throws: SignedCommandError.self) { try SignedCommand(verb: .rename, args: ["a"]) }
    #expect(throws: SignedCommandError.self) { try SignedCommand(verb: .export, args: ["a", "b"]) }
    #expect(throws: SignedCommandError.self) { try SignedCommand(verb: .delete, args: ["a"], content: Data("x".utf8)) }
    #expect(throws: ImportError.tooLarge) {
        try SignedCommand.import("a", content: Data(count: Importer.maxBytes + 1))
    }
}

@Test func malformedNoncesAreRefused() throws {
    let cmd = try SignedCommand.export("a")
    for bad in ["", String(repeating: "AB", count: 32), String(repeating: "a", count: 63),
                nonce + "\n", String(repeating: "g", count: 64)] {
        #expect(throws: SignedCommandError.badNonce) { try cmd.message(nonce: bad) }
    }
}
