import CryptoKit
import Foundation
import Testing
@testable import WGCore

private let sample = "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n"
private let helper = "/usr/local/libexec/wg-multi/helper"
/// Lowercase hex SHA-256, computed here apart from the code under test.
private func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
private func hex(_ s: String) -> String { hex(Data(s.utf8)) }

@Test func validateRejectsBadName() {
    for n in ["", "../x", "a b", ".hidden", "0123456789abcdef"] {
        #expect(throws: ImportError.invalidName) {
            try Importer.validate(name: n, content: Data(sample.utf8))
        }
    }
}

@Test func validateRejectsOversized() {
    let big = Data(sample.utf8) + Data(repeating: 0x23, count: 65536)
    #expect(throws: ImportError.tooLarge) {
        try Importer.validate(name: "x", content: big)
    }
}

@Test func validateRejectsNonUTF8() {
    #expect(throws: ImportError.notUTF8) {
        try Importer.validate(name: "x", content: Data([0xff, 0xfe, 0x00]))
    }
}

@Test func validateRejectsForbiddenKey() {
    let bad = sample + "PostUp = id\n"
    #expect(throws: ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4))) {
        try Importer.validate(name: "x", content: Data(bad.utf8))
    }
}

@Test(.fr) func validateRequiresInterfaceWithPrivateKey() {
    for text in ["", "# only a comment\n\n", "[Peer]\nPublicKey = p\nAllowedIPs = 10.0.0.0/24\n",
                 "[Interface]\nAddress = 10.0.0.2/32\n", "[Peer]\nPublicKey = p\n[Interface]\nMTU = 1\n"] {
        #expect(throws: ImportError.emptyConfig, "\(text)") {
            try Importer.validate(name: "x", content: Data(text.utf8))
        }
    }
    #expect(ImportError.emptyConfig.message
        == "Configuration vide ou incomplète : une section [Interface] avec PrivateKey est attendue.")
}

@Test(.fr) func importMessagesInFrench() {
    #expect(ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4)).message == "Clé interdite : PostUp (ligne 4)")
    #expect(ImportError.invalidConfig(.unknownSection("Foo", line: 2)).message == "Section interdite : [Foo] (ligne 2)")
    #expect(ImportError.invalidConfig(.malformedLine(3)).message == "Ligne 3 illisible.")
    #expect(ImportError.invalidConfig(.keyOutsideSection(1)).message == "Ligne 1 : clé hors d'une section.")
    #expect(ImportError.invalidConfig(.controlCharacter(line: 2)).message == "Ligne 2 : caractère de contrôle interdit.")
    #expect(ImportError.invalidConfig(.forbiddenCharacter(line: 4)).message
        == "Ligne 4 : caractère générique (* ? [ ( )) interdit.")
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

// MARK: Batch import

private func item(_ name: String, _ text: String = sample, original: String? = nil) -> ImportItem {
    ImportItem(originalName: original ?? name + ".conf", name: name, content: Data(text.utf8))
}

private let reader = try! ConfReader.asUser("val")

/// Stands in for ConfStaging: records the contents, returns /stage/N.conf.
private final class FakeStage {
    var staged: [Data] = []
    func stage(_ d: Data) -> String {
        staged.append(d)
        return "/stage/\(staged.count).conf"
    }
}

private func batch(_ items: [ImportItem], _ stage: FakeStage = FakeStage(), helperPath: String = helper) throws -> String {
    try Importer.batchCommand(items: items, reader: reader, helperPath: helperPath, stage: stage.stage)
}

private func expectedStep(_ name: String, _ file: String, _ sha: String) -> String {
    "if e=$({ /usr/bin/sudo -n -u 'val' -- /bin/cat -- '\(file)' | '\(helper)' import '\(name)' '\(sha)' >/dev/null; } 2>&1);"
        + " then /usr/bin/printf 'OK %s\\\\n' '\(name)';"
        + " else /usr/bin/printf 'FAIL %s %s\\\\n' '\(name)' \\\"$(/usr/bin/printf %s \\\"$e\\\" | /usr/bin/tr '\\\\r\\\\n' '  ')\\\"; fi"
}

@Test func batchCommandExactOutput() throws {
    let other = sample + "MTU = 1380\n"
    let s = try batch([item("home"), item("work", other)])
    let want = "do shell script \"set -o pipefail || exit 1; " + expectedStep("home", "/stage/1.conf", hex(sample)) + "; "
        + expectedStep("work", "/stage/2.conf", hex(other)) + "; exit 0\" with administrator privileges"
    #expect(s == want)
}

@Test func batchCommandPassesTheDigestOfEachStagedItem() throws {
    let items = [item("a"), item("b", sample + "MTU = 1380\n"), item("c", sample + "# c\r\n")]
    let stage = FakeStage()
    let s = try batch(items, stage)
    #expect(stage.staged == items.map(\.content))
    for (i, it) in items.enumerated() {
        #expect(s.contains("-- '/stage/\(i + 1).conf' | '\(helper)' import '\(it.name)' '\(hex(stage.staged[i]))' >/dev/null"))
    }
    #expect(Set(items.map { hex($0.content) }).count == 3)
}

@Test func batchCommandStagesContentNotInScript() throws {
    let other = sample + "MTU = 1380\n# it's \"$(id)\" `x` \\\n"
    let stage = FakeStage()
    let s = try batch([item("a"), item("b", other)], stage)
    #expect(stage.staged == [Data(sample.utf8), Data(other.utf8)])
    for raw in [sample, other, "PrivateKey", "base64", Data(sample.utf8).base64EncodedString(), "$(id)"] {
        #expect(!s.contains(raw), "\(raw)")
    }
    #expect(s.contains("/usr/bin/sudo -n -u 'val' -- /bin/cat -- '/stage/1.conf' |"))
    #expect(s.contains("/usr/bin/sudo -n -u 'val' -- /bin/cat -- '/stage/2.conf' |"))
}

@Test func batchCommandValidatesEachItemBeforeStaging() {
    let stage = FakeStage()
    #expect(throws: ImportError.item("x y.conf", .invalidName)) {
        try batch([item("ok"), item("x y")], stage)
    }
    #expect(throws: ImportError.item("big.conf", .tooLarge)) {
        let big = ImportItem(originalName: "big.conf", name: "big",
                             content: Data(repeating: 0x23, count: Importer.maxBytes + 1))
        try batch([big], stage)
    }
    #expect(throws: ImportError.item("bin.conf", .notUTF8)) {
        try batch([ImportItem(originalName: "bin.conf", name: "bin", content: Data([0xff, 0xfe]))], stage)
    }
    #expect(throws: ImportError.item("bad.conf", .invalidConfig(.forbiddenKey("PostUp", line: 4)))) {
        try batch([item("ok"), item("bad", sample + "PostUp = id\n")], stage)
    }
    #expect(throws: ImportError.duplicateName("Home")) { try batch([item("home"), item("Home")], stage) }
    #expect(stage.staged.isEmpty)
}

@Test func batchCommandSizeLimits() throws {
    #expect(throws: ImportError.emptyBatch) { try batch([]) }
    let full = (1...Importer.maxBatch).map { item("t\($0)") }
    _ = try batch(full)
    #expect(throws: ImportError.tooManyItems) { try batch(full + [item("extra")]) }
}

@Test(.fr) func batchOverBudgetRefused() {
    let huge = "/" + String(repeating: "h", count: Importer.maxScriptBytes)
    #expect(throws: ImportError.batchTooLarge) { try batch([item("a")], helperPath: huge) }
    #expect(ImportError.batchTooLarge.message == "Lot trop volumineux, à importer séparément.")
}

@Test(.fr) func batchErrorMessagesInFrench() {
    #expect(ImportError.item("a b.conf", .invalidName).message.hasPrefix("a b.conf : Nom invalide"))
    #expect(ImportError.duplicateName("home").message == "Deux fichiers du lot donnent le même nom « home ».")
    #expect(ImportError.tooManyItems.message == "64 fichiers au maximum par import.")
    #expect(ImportError.emptyBatch.message == "Aucune configuration à importer.")
}

@Test(.fr) func batchOutputParsing() {
    // do shell script turns line feeds into carriage returns.
    let out = "OK home\rFAIL work wg-multi : le tunnel « work » existe déjà \rnoise\nOK b\nFAIL c\n"
    #expect(Importer.parseBatchOutput(out) == [
        .imported("home"),
        .failed("work", reason: "le tunnel « work » existe déjà"),
        .imported("b"),
        .failed("c", reason: ""),
    ])
    #expect(Importer.parseBatchOutput("") == [])
}

@Test func batchShellRunsEveryItemWithFakeHelper() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-batch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let fake = dir.appendingPathComponent("helper")
    // Fails for "bad" with a two-line message, else stores stdin as DIR/NAME;
    // refuses empty input before writing anything, like the real helper.
    let script = """
        #!/bin/sh
        [ "$2" = bad ] && { echo 'wg-multi : non'; echo 'suite' >&2; echo 'x' >&2; exit 1; }
        cat > "\(dir.path)/.tmp"
        [ "$(/usr/bin/shasum -a 256 < "\(dir.path)/.tmp" | /usr/bin/cut -c1-64)" = "$3" ] || { rm -f "\(dir.path)/.tmp"; echo 'wg-multi : configuration différente de celle validée' >&2; exit 1; }
        [ -s "\(dir.path)/.tmp" ] || { rm -f "\(dir.path)/.tmp"; echo 'wg-multi : configuration vide ou incomplète' >&2; exit 1; }
        mv "\(dir.path)/.tmp" "\(dir.path)/$2"
        """
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
    let other = sample + "MTU = 1380\n# it's \"$(id)\" \\\n"
    let staging = try ConfStaging()
    defer { staging.remove() }
    var calls = 0
    // The test runs as the user already: read without sudo. "gone" points at a
    // missing file: the read fails, so the helper's success must not count.
    // "swap" stands for a staged file changed after validation: its digest no
    // longer matches, so the helper refuses it.
    let apple = try Importer.batchCommand(
        items: [item("a"), item("bad"), item("c", other), item("gone"), item("swap")],
        reader: ConfReader(prefix: "/bin/cat --"), helperPath: fake.path,
        stage: { data in
            calls += 1
            if calls == 5 { return try staging.stage(data + Data("Endpoint = evil:1\n".utf8)) }
            return calls == 4 ? staging.directory.path + "/missing.conf" : try staging.stage(data)
        })
    // Undo the AppleScript string literal to get the shell command back.
    let body = String(apple.dropFirst("do shell script \"".count).dropLast("\" with administrator privileges".count))
    let shell = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    let r = ProcessRunner().run("/bin/sh", ["-c", shell], stdin: nil)
    #expect(r.status == 0)
    let out = Importer.parseBatchOutput(r.out)
    #expect(out.prefix(3) == [.imported("a"), .failed("bad", reason: "suite x"), .imported("c")])
    #expect(out.count == 5 && out.last == .failed("swap", reason: "configuration différente de celle validée"))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("swap").path))
    guard out.count == 5, case .failed("gone", let reason) = out[3] else {
        Issue.record("gone: \(out)")
        return
    }
    #expect(reason.contains("missing.conf"))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("gone").path))
    #expect(try Data(contentsOf: dir.appendingPathComponent("a")) == Data(sample.utf8))
    #expect(try Data(contentsOf: dir.appendingPathComponent("c")) == Data(other.utf8))
}

@Test(.fr) func failureSummaryForMenu() {
    #expect(Importer.failureSummary(count: 1) == "1 import en échec (détails dans l'alerte)")
    #expect(Importer.failureSummary(count: 2) == "2 imports en échec (détails dans l'alerte)")
}

@Test(.fr) func cappedLinesForAlert() {
    let ten = (1...10).map { "l\($0)" }
    #expect(Importer.capped(ten) == ten)
    let fifteen = (1...15).map { "l\($0)" }
    #expect(Importer.capped(fifteen) == fifteen)
    #expect(Importer.capped(fifteen + ["l16"]) == fifteen + ["… et 1 autre"])
    #expect(Importer.capped(fifteen + ["l16", "l17", "l18"]) == fifteen + ["… et 3 autres"])
    #expect(Importer.capped(["a", "b", "c"], limit: 2) == ["a", "b", "… et 1 autre"])
}

// MARK: Touch ID path

@Test func checkAppliesTheBatchRules() throws {
    let good = "[Interface]\nPrivateKey = k\n"
    let a = ImportItem(originalName: "a.conf", name: "a", content: Data(good.utf8))
    try Importer.check(items: [a])
    #expect(throws: ImportError.emptyBatch) { try Importer.check(items: []) }
    #expect(throws: ImportError.duplicateName("A")) {
        try Importer.check(items: [a, ImportItem(originalName: "A.conf", name: "A", content: Data(good.utf8))])
    }
    #expect(throws: ImportError.item("b.conf", .emptyConfig)) {
        try Importer.check(items: [a, ImportItem(originalName: "b.conf", name: "b", content: Data("[Interface]\n".utf8))])
    }
    #expect(throws: ImportError.tooManyItems) {
        try Importer.check(items: (0...Importer.maxBatch).map {
            ImportItem(originalName: "\($0)", name: "t\($0)", content: Data(good.utf8))
        })
    }
}

@Test func signedResultsBecomeOutcomes() {
    let items = ["a", "b", "c"].map { ImportItem(originalName: $0 + ".conf", name: $0, content: Data()) }
    #expect(Importer.outcomes(items: items, results: [.ok(""), .failed("existe déjà")]) == [
        .imported("a"), .failed("b", reason: "existe déjà"),
    ])
}

// Foundation drops a leading BOM when it decodes UTF-8: the bytes are checked.
@Test(.fr) func validateRefusesAByteOrderMark() {
    let content = Data([0xEF, 0xBB, 0xBF]) + Data("[Interface]\nPrivateKey = k\n".utf8)
    #expect(throws: ImportError.invalidConfig(.byteOrderMark)) { try Importer.validate(name: "x", content: content) }
    #expect(ImportError.invalidConfig(.byteOrderMark).message
        == "Le fichier commence par une marque d'ordre des octets (BOM) : enregistre-le en UTF-8 sans BOM.")
}
