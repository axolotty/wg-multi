import Foundation
import Testing
@testable import WGCore

private let helper = "/usr/local/libexec/wg-multi/helper"

private func expectedStep(_ name: String, helper: String = helper) -> String {
    "if e=$({ '\(helper)' delete '\(name)' >/dev/null; } 2>&1);"
        + " then /usr/bin/printf 'OK %s\\\\n' '\(name)';"
        + " else /usr/bin/printf 'FAIL %s %s\\\\n' '\(name)' \\\"$(/usr/bin/printf %s \\\"$e\\\" | /usr/bin/tr '\\\\r\\\\n' '  ')\\\"; fi"
}

// MARK: Command

@Test func batchDeleteCommandExact() throws {
    let s = try BatchDelete.command(names: ["home", "work"], helperPath: helper)
    let want = "do shell script \"" + expectedStep("home") + "; " + expectedStep("work")
        + "; exit 0\" with administrator privileges"
    #expect(s == want)
}

@Test func batchDeleteQuotesTheHelperPath() throws {
    let odd = "/opt/it's \"x\"/helper"
    let s = try BatchDelete.command(names: ["a"], helperPath: odd)
    #expect(s.contains("'/opt/it'\\\\''s \\\"x\\\"/helper' delete 'a'"))
}

@Test func batchDeleteRejectsBadNames() {
    for n in ["", "../x", "a b", ".h", "a'b", "a\"b", "sixteen-chars-xx", "a;id", "$(id)"] {
        #expect(throws: DeleteError.invalidName(n)) { try BatchDelete.command(names: ["ok", n], helperPath: helper) }
    }
}

@Test func batchDeleteLimits() throws {
    #expect(throws: DeleteError.emptyBatch) { try BatchDelete.command(names: [], helperPath: helper) }
    let full = (1...BatchDelete.maxItems).map { "t\($0)" }
    _ = try BatchDelete.command(names: full, helperPath: helper)
    #expect(throws: DeleteError.tooManyItems) { try BatchDelete.command(names: full + ["extra"], helperPath: helper) }
    #expect(throws: DeleteError.duplicateName("Home")) {
        try BatchDelete.command(names: ["home", "Home"], helperPath: helper)
    }
    let huge = "/" + String(repeating: "h", count: Importer.maxScriptBytes)
    #expect(throws: DeleteError.tooLarge) { try BatchDelete.command(names: ["a"], helperPath: huge) }
}

@Test(.fr) func batchDeleteErrorMessagesInFrench() {
    #expect(DeleteError.emptyBatch.message == "Aucun tunnel à supprimer.")
    #expect(DeleteError.tooManyItems.message == "64 tunnels au maximum par suppression.")
    #expect(DeleteError.invalidName("a b").message.hasPrefix("a b : Nom invalide"))
    #expect(DeleteError.duplicateName("x").message == "« x » apparaît deux fois.")
    #expect(DeleteError.tooLarge.message == "Lot trop volumineux, à supprimer séparément.")
}

@Test(.fr) func batchDeleteShellRunsEveryItemWithFakeHelper() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-del-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for n in ["a", "c"] { try Data().write(to: dir.appendingPathComponent(n)) }
    let fake = dir.appendingPathComponent("helper")
    // Fails for "bad" with a two-line message on stderr (stdout is dropped),
    // else removes DIR/NAME, failing when it is missing.
    let script = """
        #!/bin/sh
        [ "$1" = delete ] || exit 9
        [ "$2" = bad ] && { echo 'ignored'; echo 'wg-multi : le tunnel « bad » est actif' >&2; echo 'suite' >&2; exit 1; }
        rm "\(dir.path)/$2" 2>/dev/null || { echo "wg-multi : tunnel introuvable : $2" >&2; exit 1; }
        echo 'noise on stdout'
        """
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
    let apple = try BatchDelete.command(names: ["a", "bad", "c", "gone"], helperPath: fake.path)
    let body = String(apple.dropFirst("do shell script \"".count).dropLast("\" with administrator privileges".count))
    let shell = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    let r = ProcessRunner().run("/bin/sh", ["-c", shell], stdin: nil)
    #expect(r.status == 0)
    #expect(BatchDelete.parseOutput(r.out) == [
        .deleted("a"),
        .failed("bad", reason: "le tunnel « bad » est actif suite"),
        .deleted("c"),
        .failed("gone", reason: "tunnel introuvable : gone"),
    ])
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("a").path))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("c").path))
}

// MARK: Outcomes

@Test func batchDeleteOutputParsing() {
    let out = "OK home\rFAIL work wg-multi : le tunnel « work » est actif \rnoise\nOK b\n"
    #expect(BatchDelete.parseOutput(out) == [
        .deleted("home"), .failed("work", reason: "le tunnel « work » est actif"), .deleted("b"),
    ])
    #expect(BatchDelete.parseOutput("") == [])
}

@Test func batchDeleteSignedResults() {
    #expect(BatchDelete.outcomes(names: ["a", "b", "c"], results: [.ok(""), .failed("actif")]) == [
        .deleted("a"), .failed("b", reason: "actif"),
    ])
}

@Test(.fr) func batchDeleteReport() {
    let all = BatchDelete.report(names: ["a", "b"], outcomes: [.deleted("a"), .deleted("b")])
    #expect(all.summary == "2 tunnels supprimés.")
    #expect(all.failures.isEmpty)
    let one = BatchDelete.report(names: ["a"], outcomes: [.deleted("a")])
    #expect(one.summary == "1 tunnel supprimé.")
    // A name with no line in the output counts as failed.
    let part = BatchDelete.report(names: ["a", "b", "c"], outcomes: [.failed("a", reason: "actif"), .deleted("b")])
    #expect(part.summary == "1 tunnel supprimé.")
    #expect(part.failures == ["a : actif", "c : échec sans message"])
    let none = BatchDelete.report(names: ["a"], outcomes: [.failed("a", reason: "")])
    #expect(none.summary == "0 tunnel supprimé.")
    #expect(none.failures == ["a : échec sans message"])
}

// MARK: Texts

@Test(.fr) func batchDeleteConfirmation() {
    let one = BatchDelete.confirmation(names: ["home"])
    #expect(one.title == "Supprimer « home » ?")
    #expect(one.lines == ["La configuration sera effacée définitivement. Pour la garder, utilise d'abord « Exporter… »."])
    let two = BatchDelete.confirmation(names: ["a", "b"])
    #expect(two.title == "Supprimer 2 tunnels ?")
    #expect(two.lines == ["  a", "  b", "",
                          "Les configurations seront effacées définitivement. Pour les garder, utilise d'abord « Exporter… »."])
    let many = BatchDelete.confirmation(names: (1...20).map { "t\($0)" })
    #expect(many.title == "Supprimer 20 tunnels ?")
    #expect(many.lines.count == 16 + 2)
    #expect(many.lines[15] == "… et 5 autres")
}

@Test(.fr) func batchDeleteTouchIDReason() {
    #expect(BatchDelete.touchIDReason(names: ["home"]) == "supprimer « home »")
    #expect(BatchDelete.touchIDReason(names: ["a", "b", "c"]) == "supprimer 3 tunnels")
}
