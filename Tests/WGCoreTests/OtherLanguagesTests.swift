import Foundation
import Testing
@testable import WGCore

// The es, it, de, ja and zh-Hans translations: completeness and placeholders are
// checked for every language by L10nTests; these check a representative set.

@Test func theAppHasSevenLanguages() {
    #expect(L10n.languages == ["de", "en", "es", "fr", "it", "ja", "zh-Hans"])
}

/// The plural categories each language's CLDR rules use for integers: required,
/// then allowed. A new language must be added here.
private let pluralCategories: [String: (required: Set<String>, allowed: Set<String>)] = [
    "en": (["one", "other"], ["one", "other"]),
    "fr": (["one", "other"], ["one", "many", "other"]),
    "de": (["one", "other"], ["one", "other"]),
    "es": (["one", "other"], ["one", "many", "other"]),
    "it": (["one", "other"], ["one", "many", "other"]),
    "ja": (["other"], ["other"]),
    "zh-Hans": (["other"], ["other"]),
]

@Test func pluralFormsFollowEachLanguagesCategories() throws {
    for lang in L10n.languages {
        let rule = try #require(pluralCategories[lang], "\(lang): no plural categories listed")
        let loc = try #require(Localization(language: lang))
        for (k, forms) in loc.plurals {
            let mine = Set(forms.keys)
            #expect(rule.required.isSubset(of: mine), "\(lang): \(k) lacks \(rule.required.subtracting(mine))")
            #expect(mine.isSubset(of: rule.allowed), "\(lang): \(k) has \(mine.subtracting(rule.allowed))")
        }
    }
}

@Test func eachLanguageTranslatesTheMenu() {
    let expected: [String: [String]] = [
        "es": ["Cancelar", "Salir", "Gestionar túneles…", "Activar Touch ID…"],
        "it": ["Annulla", "Esci", "Gestisci i tunnel…", "Attiva Touch ID…"],
        "de": ["Abbrechen", "Beenden", "Tunnel verwalten…", "Touch ID aktivieren…"],
        "ja": ["キャンセル", "終了", "トンネルを管理…", "Touch IDをオンにする…"],
        "zh-Hans": ["取消", "退出", "管理隧道…", "启用 Touch ID…"],
    ]
    for (lang, texts) in expected {
        #expect(inLanguage(lang) {
            ["common.cancel", "menu.quit", "menu.manage", "menu.touchid_enable"].map { L10n.tr($0) }
        } == texts, "\(lang)")
    }
}

@Test func eachLanguageCountsWithItsPlurals() {
    let expected: [String: [String]] = [
        "es": ["0 túneles eliminados.", "1 túnel eliminado.", "2 túneles eliminados."],
        "it": ["0 tunnel eliminati.", "1 tunnel eliminato.", "2 tunnel eliminati."],
        "de": ["0 Tunnel gelöscht.", "1 Tunnel gelöscht.", "2 Tunnel gelöscht."],
        "ja": ["0個のトンネルを削除しました。", "1個のトンネルを削除しました。", "2個のトンネルを削除しました。"],
        "zh-Hans": ["已删除 0 个隧道。", "已删除 1 个隧道。", "已删除 2 个隧道。"],
    ]
    for (lang, texts) in expected {
        #expect(inLanguage(lang) { [0, 1, 2].map { L10n.tr("delete.done", $0) } } == texts, "\(lang)")
    }
    #expect(inLanguage("de") { [1, 2].map { L10n.tr("import.confirm.title", $0) } }
        == ["1 Konfiguration importieren?", "2 Konfigurationen importieren?"])
    // A form that leaves the count out in English keeps it where there is one form only.
    #expect(inLanguage("ja") { L10n.tr("touchid.done_before", 1) } == "最初の1件の操作はすでに処理されています。")
}

@Test func reorderedArgumentsKeepTheirMeaning() {
    // ja and zh-Hans put the arguments in another order than English (%2$@ … %1$@).
    #expect(inLanguage("ja") { L10n.tr("config.error.forbidden_key", "PostUp", 4) } == "使用できないキー：PostUp（4行目）")
    #expect(inLanguage("ja") { HelperMessages.localized("x appartient à l'utilisateur bob") } == "xはユーザbobが所有しています")
    #expect(inLanguage("ja") { HelperMessages.localized("configuration refusée : clé interdite « PostUp » ligne 4") }
        == "構成を拒否しました：4行目に使用できないキー「PostUp」があります")
    #expect(inLanguage("zh-Hans") { HelperMessages.localized("échec de wg-quick up pour « vpn »") }
        == "“vpn”的 wg-quick up 失败")
}

@Test func eachLanguageTranslatesTheHelperMessages() {
    let msg = "le tunnel « vpn » est actif : désactivez-le d'abord"
    let expected: [String: String] = [
        "es": "el túnel “vpn” está activo: desactívalo antes",
        "it": "il tunnel “vpn” è attivo: disattivalo prima",
        "de": "Tunnel „vpn“ ist aktiv: Deaktiviere ihn zuerst",
        "ja": "トンネル「vpn」は有効です：先に無効にしてください",
        "zh-Hans": "隧道“vpn”处于活跃状态：请先停用",
    ]
    for (lang, text) in expected {
        #expect(inLanguage(lang) { HelperMessages.localized("wg-multi : " + msg) } == "wg-multi : " + text, "\(lang)")
    }
}
