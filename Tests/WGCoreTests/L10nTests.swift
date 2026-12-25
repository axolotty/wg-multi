import Foundation
import Testing
@testable import WGCore

@Test func translationsIncludeEnglishAndFrench() {
    #expect(L10n.languages.contains("en"))
    #expect(L10n.languages.contains("fr"))
    #expect(L10n.development == "en")
    #expect(Localization(language: "xx") == nil)
}

@Test func pinnedLanguageChoosesTheText() {
    #expect(inLanguage("fr") { L10n.tr("common.cancel") } == "Annuler")
    #expect(inLanguage("en") { L10n.tr("common.cancel") } == "Cancel")
}

@Test(.fr) func traitPinsFrench() {
    #expect(L10n.tr("common.cancel") == "Annuler")
}

@Test(.en) func traitPinsEnglish() {
    #expect(L10n.tr("common.cancel") == "Cancel")
}

@Test func argumentsAreFormatted() {
    #expect(inLanguage("fr") { L10n.tr("delete.confirm.one.title", "vpn") } == "Supprimer « vpn » ?")
    #expect(inLanguage("en") { L10n.tr("delete.confirm.one.title", "vpn") } == "Delete “vpn”?")
}

@Test func pluralsFollowTheLanguageRules() {
    // French: 0 and 1 are singular; English: only 1.
    #expect(inLanguage("fr") { [0, 1, 2].map { L10n.tr("delete.done", $0) } }
        == ["0 tunnel supprimé.", "1 tunnel supprimé.", "2 tunnels supprimés."])
    #expect(inLanguage("en") { [0, 1, 2].map { L10n.tr("delete.done", $0) } }
        == ["0 tunnels deleted.", "1 tunnel deleted.", "2 tunnels deleted."])
}

@Test func unknownKeyIsReturnedAsIs() {
    #expect(inLanguage("fr") { L10n.tr("no.such.key") } == "no.such.key")
}

@Test func everyKeyHasATranslationInEveryLanguage() throws {
    let en = try #require(Localization(language: "en"))
    #expect(en.strings.count > 0 && en.plurals.count > 0)
    for lang in L10n.languages {
        let loc = try #require(Localization(language: lang))
        #expect(Set(loc.strings.keys) == Set(en.strings.keys), "\(lang): keys differ from en")
        #expect(Set(loc.plurals.keys) == Set(en.plurals.keys), "\(lang): plural keys differ from en")
        #expect(Set(loc.strings.keys).isDisjoint(with: loc.plurals.keys), "\(lang): key in both tables")
        for (k, v) in loc.strings {
            #expect(!v.trimmingCharacters(in: .whitespaces).isEmpty, "\(lang): \(k) is empty")
        }
        for (k, forms) in loc.plurals {
            #expect(forms["other"].map { !$0.isEmpty } == true, "\(lang): \(k) has no other form")
            for (form, v) in forms { #expect(!v.isEmpty, "\(lang): \(k).\(form) is empty") }
        }
    }
}

@Test func placeholdersMatchEnglish() throws {
    let en = try #require(Localization(language: "en"))
    for lang in L10n.languages {
        let loc = try #require(Localization(language: lang))
        for (k, v) in loc.strings {
            guard let ref = en.strings[k] else { continue }
            #expect(L10n.placeholders(v) == L10n.placeholders(ref), "\(lang): \(k)")
            #expect(!L10n.hasStrayPercent(v), "\(lang): \(k) has a % that is no placeholder")
        }
        for (k, forms) in loc.plurals {
            guard let ref = en.plurals[k]?["other"] else { continue }
            for (form, v) in forms {
                #expect(!L10n.hasStrayPercent(v), "\(lang): \(k).\(form) has a % that is no placeholder")
                // A form may leave the count out ("one" → « un tunnel »), never add one.
                let mine = L10n.placeholders(v), theirs = L10n.placeholders(ref)
                #expect(mine.isSubset(of: theirs), "\(lang): \(k).\(form)")
            }
            #expect(L10n.placeholders(forms["other"] ?? "") == L10n.placeholders(ref), "\(lang): \(k).other")
        }
    }
}

@Test func placeholderParsing() {
    #expect(L10n.placeholders("a %@ b %lld") == [L10n.Placeholder(position: 1, type: "@"),
                                                 L10n.Placeholder(position: 2, type: "lld")])
    #expect(L10n.placeholders("%2$@ puis %1$lld") == [L10n.Placeholder(position: 1, type: "lld"),
                                                       L10n.Placeholder(position: 2, type: "@")])
    #expect(L10n.placeholders("100 %% sûr").isEmpty)
}

/// The Swift sources of the app and of WGCore.
private func sources() throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    #expect(files.count > 10)
    return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
}

@Test func everyKeyInTheCodeExistsAndEveryKeyIsUsed() throws {
    let code = try sources()
    let en = try #require(Localization(language: "en"))
    let known = Set(en.strings.keys).union(en.plurals.keys)
    let used = try NSRegularExpression(pattern: #"L10n\.tr\("([^"]+)""#)
    let ns = code as NSString
    #expect(used.numberOfMatches(in: code, range: NSRange(location: 0, length: ns.length)) > 200)
    for m in used.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
        let key = ns.substring(with: m.range(at: 1))
        #expect(known.contains(key), "missing key \(key)")
    }
    for key in known {
        #expect(code.contains("\"\(key)\""), "unused key \(key)")
    }
}

@Test func strayPercentIsCaught() {
    for ok in ["plain", "%@ et %lld", "%1$@ puis %2$lld", "100 %% sûr", "%#@n@"] {
        #expect(!L10n.hasStrayPercent(ok), "\(ok)")
    }
    for bad in ["50 %", "50 % sûr", "% d", "%s", "%k", "%n", "%1$", "%l", "fin %"] {
        #expect(L10n.hasStrayPercent(bad), "\(bad)")
    }
}

@Test func resourcesAreFoundWithoutBundleModule() throws {
    // The lookup that replaces Bundle.module's (which calls fatalError).
    #expect(L10n.resources.localizations.contains("fr"))
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-l10n-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: empty) }
    #expect(L10n.resourceBundle(in: [nil, empty]) == nil)
    #expect(L10n.resourceBundle(in: [empty, L10n.resources.bundleURL.deletingLastPathComponent()])?.bundleURL
        == L10n.resources.bundleURL)
}

@Test func missingResourcesShowKeysInsteadOfCrashing() throws {
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-l10n-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: empty) }
    let loc = Localization.preferred(in: try #require(Bundle(url: empty)))
    #expect(loc.language == "en")
    #expect(loc.bundle.localizedString(forKey: "common.cancel", value: nil, table: nil) == "common.cancel")
}

@Test func lowercasedLprojFoldersStillMatch() throws {
    // Xcode's SwiftPM writes zh-hans.lproj for zh-Hans.lproj; the code is the same language.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-l10n-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for (folder, cancel) in [("en", "Cancel"), ("zh-hans", "取消")] {
        let dir = root.appendingPathComponent("\(folder).lproj")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "\"common.cancel\" = \"\(cancel)\";\n".write(to: dir.appendingPathComponent("Localizable.strings"),
                                                         atomically: true, encoding: .utf8)
    }
    let resources = try #require(Bundle(url: root))
    #expect(L10n.languages(in: resources) == ["en", "zh-Hans"])
    for code in ["zh-Hans", "zh-hans", "ZH-HANS"] {
        let loc = try #require(Localization(language: code, resources: resources), "\(code)")
        #expect(loc.language == "zh-Hans")
        #expect(loc.strings["common.cancel"] == "取消")
    }
    #expect(L10n.canonical("zh-hans") == "zh-Hans" && L10n.canonical("en") == "en")
}
