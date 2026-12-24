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

// MARK: Batch import

private func item(_ name: String, _ text: String = sample, original: String? = nil) -> ImportItem {
    ImportItem(originalName: original ?? name + ".conf", name: name, content: Data(text.utf8))
}

private func expectedStep(_ name: String, _ text: String) -> String {
    let b64 = Data(text.utf8).base64EncodedString()
    return "if e=$(/usr/bin/printf %s '\(b64)' | /usr/bin/base64 -D | '\(helper)' import '\(name)' 2>&1 >/dev/null);"
        + " then /usr/bin/printf 'OK %s\\\\n' '\(name)';"
        + " else /usr/bin/printf 'FAIL %s %s\\\\n' '\(name)' \\\"$(/usr/bin/printf %s \\\"$e\\\" | /usr/bin/tr '\\\\r\\\\n' '  ')\\\"; fi"
}

@Test func batchCommandExactOutput() throws {
    let other = sample + "MTU = 1380\n"
    let s = try Importer.batchCommand(items: [item("home"), item("work", other)], helperPath: helper)
    let want = "do shell script \"" + expectedStep("home", sample) + "; " + expectedStep("work", other)
        + "; exit 0\" with administrator privileges"
    #expect(s == want)
}

@Test func batchCommandCarriesEachContent() throws {
    let other = sample + "MTU = 1380\n"
    let s = try Importer.batchCommand(items: [item("a"), item("b", other)], helperPath: helper)
    let b64s = s.components(separatedBy: "/usr/bin/printf %s '").dropFirst()
        .map { String($0.prefix { $0 != "'" }) }
    #expect(b64s.compactMap { Data(base64Encoded: $0) } == [Data(sample.utf8), Data(other.utf8)])
}

@Test func batchCommandValidatesEachItem() {
    #expect(throws: ImportError.item("x y.conf", .invalidName)) {
        try Importer.batchCommand(items: [item("ok"), item("x y")], helperPath: helper)
    }
    #expect(throws: ImportError.item("big.conf", .tooLarge)) {
        let big = ImportItem(originalName: "big.conf", name: "big",
                             content: Data(repeating: 0x23, count: Importer.maxBytes + 1))
        try Importer.batchCommand(items: [big], helperPath: helper)
    }
    #expect(throws: ImportError.item("bin.conf", .notUTF8)) {
        try Importer.batchCommand(
            items: [ImportItem(originalName: "bin.conf", name: "bin", content: Data([0xff, 0xfe]))],
            helperPath: helper)
    }
    #expect(throws: ImportError.item("bad.conf", .invalidConfig(.forbiddenKey("PostUp", line: 4)))) {
        try Importer.batchCommand(items: [item("bad", sample + "PostUp = id\n")], helperPath: helper)
    }
}

@Test func batchCommandRefusesDuplicateNames() {
    #expect(throws: ImportError.duplicateName("Home")) {
        try Importer.batchCommand(items: [item("home"), item("Home")], helperPath: helper)
    }
}

@Test func batchCommandSizeLimits() throws {
    #expect(throws: ImportError.emptyBatch) { try Importer.batchCommand(items: [], helperPath: helper) }
    let full = (1...Importer.maxBatch).map { item("t\($0)") }
    _ = try Importer.batchCommand(items: full, helperPath: helper)
    #expect(throws: ImportError.tooManyItems) {
        try Importer.batchCommand(items: full + [item("extra")], helperPath: helper)
    }
}

@Test func batchErrorMessagesInFrench() {
    #expect(ImportError.item("a b.conf", .invalidName).message.hasPrefix("a b.conf : Nom invalide"))
    #expect(ImportError.duplicateName("home").message == "Deux fichiers du lot donnent le même nom « home ».")
    #expect(ImportError.tooManyItems.message == "64 fichiers au maximum par import.")
    #expect(ImportError.emptyBatch.message == "Aucune configuration à importer.")
}

@Test func batchOutputParsing() {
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
    // Fails for "bad" with a two-line message, else stores stdin as DIR/NAME.
    let script = """
        #!/bin/sh
        [ "$2" = bad ] && { echo 'wg-multi : non'; echo 'suite' >&2; echo 'x' >&2; exit 1; }
        cat > "\(dir.path)/$2"
        """
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
    let other = sample + "MTU = 1380\n"
    let apple = try Importer.batchCommand(items: [item("a"), item("bad"), item("c", other)], helperPath: fake.path)
    // Undo the AppleScript string literal to get the shell command back.
    let body = String(apple.dropFirst("do shell script \"".count).dropLast("\" with administrator privileges".count))
    let shell = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    let r = ProcessRunner().run("/bin/sh", ["-c", shell], stdin: nil)
    #expect(r.status == 0)
    #expect(Importer.parseBatchOutput(r.out) == [.imported("a"), .failed("bad", reason: "suite x"), .imported("c")])
    #expect(try Data(contentsOf: dir.appendingPathComponent("a")) == Data(sample.utf8))
    #expect(try Data(contentsOf: dir.appendingPathComponent("c")) == Data(other.utf8))
}

// MARK: Script size budget

/// A valid config of about `bytes` bytes (padded with comment lines).
private func bigConfig(_ bytes: Int) -> String {
    var s = sample
    let line = "# " + String(repeating: "x", count: 97) + "\n"
    while s.utf8.count + line.utf8.count <= bytes { s += line }
    return s
}

@Test func fitBatchKeepsWhatFitsInOrder() throws {
    let items = (1...20).map { item("t\($0)", bigConfig(60 * 1024)) }
    let fit = try Importer.fitBatch(items, helperPath: helper)
    #expect(!fit.kept.isEmpty && !fit.overflow.isEmpty)
    #expect(fit.kept + fit.overflow == items)
    let script = try Importer.batchCommand(items: fit.kept, helperPath: helper)
    #expect(script.utf8.count <= Importer.maxScriptBytes)
    // One more item would not fit.
    let more = Importer.scriptSize(items: fit.kept + [fit.overflow[0]], helperPath: helper)
    #expect(more > Importer.maxScriptBytes)
}

@Test func fitBatchKeepsNormalBatch() throws {
    let items = [item("a"), item("b"), item("c")]
    let fit = try Importer.fitBatch(items, helperPath: helper)
    #expect(fit.kept == items)
    #expect(fit.overflow.isEmpty)
}

@Test func scriptSizeIsExact() throws {
    let items = [item("a"), item("b", bigConfig(5000)), item("c")]
    #expect(Importer.scriptSize(items: items, helperPath: helper)
        == (try Importer.batchCommand(items: items, helperPath: helper)).utf8.count)
}

@Test func batchOverBudgetRefused() {
    let items = (1...20).map { item("t\($0)", bigConfig(60 * 1024)) }
    #expect(throws: ImportError.batchTooLarge) { try Importer.batchCommand(items: items, helperPath: helper) }
    #expect(ImportError.batchTooLarge.message == "Lot trop volumineux, à importer séparément.")
}

@Test func fitBatchRefusesWhenFirstItemCannotFit() {
    let huge = "/" + String(repeating: "h", count: Importer.maxScriptBytes)
    #expect(throws: ImportError.batchTooLarge) { try Importer.fitBatch([item("a")], helperPath: huge) }
}

@Test func failureSummaryForMenu() {
    #expect(Importer.failureSummary(count: 1) == "1 import en échec (détails dans l'alerte)")
    #expect(Importer.failureSummary(count: 2) == "2 imports en échec (détails dans l'alerte)")
}

@Test func cappedLinesForAlert() {
    let ten = (1...10).map { "l\($0)" }
    #expect(Importer.capped(ten) == ten)
    let fifteen = (1...15).map { "l\($0)" }
    #expect(Importer.capped(fifteen) == fifteen)
    #expect(Importer.capped(fifteen + ["l16"]) == fifteen + ["… et 1 autre"])
    #expect(Importer.capped(fifteen + ["l16", "l17", "l18"]) == fifteen + ["… et 3 autres"])
    #expect(Importer.capped(["a", "b", "c"], limit: 2) == ["a", "b", "… et 1 autre"])
}
