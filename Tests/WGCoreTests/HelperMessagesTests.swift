import Foundation
import Testing
@testable import WGCore

private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// The French messages of a root script (`die N "…"`, `untrusted "…"` and the
/// helper's one warning), its variables replaced by `x`; usage lines left out.
private func scriptMessages(_ file: String) throws -> [String] {
    let text = try String(contentsOf: repo.appendingPathComponent("Resources/\(file)"), encoding: .utf8)
    let die = try NSRegularExpression(pattern: #"\b(die [0-9]|untrusted) "([^"]*)""#)
    let vars = try NSRegularExpression(pattern: #"\$(\{[^}]*\}|\([^)]*\)|[A-Za-z_][A-Za-z0-9_]*|[0-9*@])"#)
    var out: [String] = []
    let ns = text as NSString
    for m in die.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        var msg = ns.substring(with: m.range(at: 2))
        if msg.hasPrefix("usage : ") || msg == "installation non fiable : $*" { continue }
        if ns.substring(with: m.range(at: 1)) == "untrusted" { msg = "installation non fiable : " + msg }
        msg = vars.stringByReplacingMatches(in: msg, range: NSRange(location: 0, length: (msg as NSString).length),
                                            withTemplate: "x")
        out.append(msg)
    }
    return out
}

@Test func scriptsStillHaveTheirMessages() throws {
    #expect(try scriptMessages("helper").count >= 50)
    #expect(try scriptMessages("install.sh").count >= 25)
    #expect(try scriptMessages("helper").contains("le tunnel « x » existe déjà"))
}

@Test func everyScriptMessageIsTranslated() throws {
    #expect(L10n.languages.count > 2)
    for lang in L10n.languages where lang != "fr" {
        for file in ["helper", "install.sh"] {
            for msg in try scriptMessages(file) {
                #expect(inLanguage(lang) { HelperMessages.localized(msg) } != msg, "\(lang): \(file): \(msg)")
            }
        }
    }
}

@Test(.fr) func frenchGivesBackTheScriptMessages() throws {
    for file in ["helper", "install.sh"] {
        for msg in try scriptMessages(file) {
            #expect(HelperMessages.localized(msg) == msg, "\(file): \(msg)")
        }
    }
}

@Test(.fr) func frenchPatternsAreTheFrenchTranslations() {
    for e in HelperMessages.entries {
        #expect(L10n.tr(e.key, arguments: Array(repeating: "{}", count: e.captures)) == e.pattern, "\(e.key)")
    }
}

@Test(.en) func englishHelperMessages() {
    let cases: [(String, String)] = [
        ("le tunnel « vpn » existe déjà", "tunnel “vpn” already exists"),
        ("tunnel introuvable : vpn", "tunnel not found: vpn"),
        ("le tunnel « a.b » est actif : désactivez-le d'abord", "tunnel “a.b” is active: turn it off first"),
        ("configuration refusée : clé interdite « PostUp » ligne 4",
         "configuration refused: forbidden key “PostUp” on line 4"),
        ("renommage de « a » en « b » incomplet : supprimez /etc/wireguard/a.conf",
         "renaming “a” to “b” is incomplete: delete /etc/wireguard/a.conf"),
        ("suppression de la clé impossible", "cannot delete the key"),
        ("suppression de « vpn » impossible", "cannot delete “vpn”"),
        ("suppression de /etc/x impossible", "cannot delete /etc/x"),
        ("signature refusée", "signature refused"),
        ("installation non fiable : /etc/wireguard est modifiable par le groupe ou les autres (mode 775)",
         "untrusted install: /etc/wireguard is writable by group or others (mode 775)"),
        ("installation non fiable : un détail inconnu", "untrusted install: un détail inconnu"),
        ("/x existe et n'est pas un dossier", "/x exists and is not a folder"),
    ]
    for (fr, en) in cases { #expect(HelperMessages.localized(fr) == en) }
}

@Test(.en) func prefixLinesAndUnknownText() {
    #expect(HelperMessages.localized("wg-multi : défi invalide") == "wg-multi : invalid challenge")
    #expect(HelperMessages.localized("wg-multi : interface utun4 (a) illisible, ignorée\nwg-multi : défi invalide")
        == "wg-multi : interface utun4 (a) unreadable, skipped\nwg-multi : invalid challenge")
    #expect(HelperMessages.localized("Warning: `/etc/wireguard/a.conf' is world accessible")
        == "Warning: `/etc/wireguard/a.conf' is world accessible")
    #expect(HelperMessages.localized("") == "")
    // A known message inside other text is not a known message.
    #expect(HelperMessages.localized("erreur : défi invalide") == "erreur : défi invalide")
}

@Test(.en) func helperMessagesAreTranslatedWhereTheyArrive() {
    #expect(ConfEditor.adminErrorMessage("0:120: execution error: wg-multi : le tunnel « a » existe déjà (1)")
        == "tunnel “a” already exists")
    #expect(Importer.parseBatchOutput("FAIL a wg-multi : tunnel introuvable : a\n")
        == [.failed("a", reason: "tunnel not found: a")])
    #expect(MenuModel.errorText(for: HelperError.failed("wg-multi : défi invalide")) == "wg-multi : invalid challenge")
}

/// Script messages that more than one pattern matches, and the entry that must
/// win. The table's order decides; this pins it, so a reorder cannot silently
/// pick another translation.
private let ambiguous: [String: String] = [
    "installation non fiable : x appartient à l'utilisateur x": "helper.untrusted",
    "installation non fiable : x est modifiable par le groupe ou les autres (mode x)": "helper.untrusted",
    "installation non fiable : x est un lien symbolique": "helper.untrusted",
    "installation non fiable : x n'est pas un dossier": "helper.untrusted",
    "suppression de « x » impossible": "helper.delete_failed",
    "suppression de la clé impossible": "helper.key_delete",
    "x existe et n'est pas un dossier": "helper.exists_not_folder",
]

@Test func ambiguousMessagesPickTheIntendedEntry() throws {
    var seen = Set<String>()
    for file in ["helper", "install.sh"] {
        for msg in try scriptMessages(file) {
            let matching = HelperMessages.entries.filter { $0.match(msg) != nil }.map(\.key)
            #expect(!matching.isEmpty, "\(file): \(msg)")
            guard matching.count > 1 else { continue }
            seen.insert(msg)
            #expect(ambiguous[msg] != nil, "\(file): \(msg) matches \(matching)")
            #expect(HelperMessages.entry(for: msg)?.key == ambiguous[msg], "\(file): \(msg) matches \(matching)")
        }
    }
    #expect(seen == Set(ambiguous.keys))
}

// down of a tunnel whose configuration changed: two lines, both translated.
@Test(.en) func refusedDownExplainsThenNamesTheLine() {
    let err = "wg-multi : désactivation de « vpn » refusée : sa configuration a changé et ne passe plus la vérification\n"
        + "wg-multi : configuration refusée : clé interdite « PostUp » ligne 3"
    #expect(MenuModel.errorText(for: HelperError.failed(err))
        == "wg-multi : turning off “vpn” refused: its configuration has changed and no longer passes the check\n"
        + "wg-multi : configuration refused: forbidden key “PostUp” on line 3")
}
