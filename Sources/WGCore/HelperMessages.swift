import Foundation

/// The root helper and the installer speak French, and they stay unchanged: the
/// app recognizes their known messages and shows them in the user's language.
/// Unknown text (wg-quick's own output, a newer helper) is shown as it is.
public enum HelperMessages {
    struct Entry {
        /// The script's French text; `{}` stands for a name, a number or a path.
        let pattern: String
        /// Its translation, with one `%@` per `{}`, in order.
        let key: String
        /// The captured text is itself a known message (the detail of
        /// « installation non fiable : … »).
        let nested: Bool
        let regex: NSRegularExpression

        init(_ pattern: String, _ key: String, nested: Bool = false) {
            self.pattern = pattern
            self.key = key
            self.nested = nested
            let parts = pattern.components(separatedBy: "{}").map(NSRegularExpression.escapedPattern(for:))
            regex = try! NSRegularExpression(pattern: "^" + parts.joined(separator: "(.+?)") + "$")
        }

        var captures: Int { regex.numberOfCaptureGroups }

        func match(_ text: String) -> [String]? {
            let ns = text as NSString
            guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
        }
    }

    /// First match wins: a specific message comes before a more general one.
    static let entries: [Entry] = [
        Entry("nom de tunnel invalide : « {} » (attendu : 1 à 15 caractères parmi a-z A-Z 0-9 _ = + . -, sans point initial)", "helper.invalid_name"),
        Entry("installation non fiable : {}", "helper.untrusted", nested: true),
        Entry("impossible de lire {}", "helper.cannot_read"),
        Entry("{} appartient à l'utilisateur {}", "helper.owned_by"),
        Entry("{} est modifiable par le groupe ou les autres (mode {})", "helper.writable"),
        Entry("trop de liens symboliques : {}", "helper.too_many_links"),
        Entry("dossier introuvable pour {}", "helper.folder_not_found_for"),
        Entry("lien illisible : {}", "helper.unreadable_link"),
        Entry("introuvable : {}", "helper.not_found"),
        Entry("dossier illisible : {}", "helper.unreadable_folder"),
        Entry("dossier illisible pour {}", "helper.unreadable_folder_for"),
        Entry("chemin du helper inconnu : {}", "helper.unknown_helper_path"),
        Entry("{} est un lien symbolique", "helper.is_symlink"),
        Entry("outil manquant : {}", "helper.missing_tool"),
        Entry("{} existe et n'est pas un dossier", "helper.exists_not_folder"),
        Entry("{} n'est pas un dossier", "helper.not_folder"),
        Entry("tunnel introuvable : {}", "helper.tunnel_not_found"),
        Entry("configuration refusée : ligne {} mal formée", "helper.conf_malformed"),
        Entry("configuration refusée : section interdite « {} » ligne {}", "helper.conf_section"),
        Entry("configuration refusée : clé hors section ligne {}", "helper.conf_outside"),
        Entry("configuration refusée : clé interdite « {} » ligne {}", "helper.conf_key"),
        Entry("configuration illisible", "helper.conf_unreadable"),
        Entry("configuration refusée : caractère de contrôle interdit", "helper.conf_control"),
        Entry("configuration refusée : caractère de contrôle interdit ligne {}", "helper.conf_control_line"),
        Entry("configuration refusée : caractère générique (* ? [ ( )) interdit ligne {}", "helper.conf_glob"),
        Entry("configuration refusée : marque d'ordre des octets (BOM) en début de fichier", "helper.conf_bom"),
        Entry("désactivation de « {} » refusée : sa configuration a changé et ne passe plus la vérification", "helper.down_refused"),
        Entry("configuration refusée : valeur commençant par « - » interdite ligne {}", "helper.conf_dash"),
        Entry("copie de la configuration impossible", "helper.conf_copy"),
        Entry("échec de wg-quick {} pour « {} »", "helper.wg_quick_failed"),
        Entry("interface {} ({}) illisible, ignorée", "helper.interface_skipped"),
        Entry("sortie inattendue de wg pour {}", "helper.wg_output"),
        Entry("calcul du sha256 impossible", "helper.sha256"),
        Entry("{} refusé quand le helper est lancé via sudo", "helper.via_sudo"),
        Entry("le tunnel « {} » est actif : désactivez-le d'abord", "helper.active"),
        Entry("fichier temporaire impossible à créer", "helper.temp_file"),
        Entry("dossier temporaire impossible à créer", "helper.temp_folder"),
        Entry("configuration trop volumineuse (max {} octets)", "helper.conf_too_large"),
        Entry("configuration vide ou incomplète", "helper.conf_empty"),
        Entry("configuration différente de celle validée : modifiée avant sa lecture, rien n'est écrit", "helper.conf_digest_mismatch"),
        Entry("empreinte sha256 invalide (attendu : 64 caractères hexadécimaux en minuscules)", "helper.bad_digest"),
        Entry("le tunnel « {} » existe déjà", "helper.exists"),
        Entry("remplacement de « {} » impossible", "helper.replace_failed"),
        Entry("renommage de « {} » en « {} » incomplet : supprimez {}", "helper.rename_incomplete"),
        Entry("suppression de « {} » impossible", "helper.delete_failed"),
        Entry("sous-commande non disponible : {}", "helper.subcommand"),
        Entry("clé publique trop volumineuse (max {} octets)", "helper.key_too_large"),
        Entry("clé publique illisible (PEM attendu)", "helper.key_unreadable"),
        Entry("clé publique refusée : P-256 attendue", "helper.key_refused"),
        Entry("enregistrement de la clé impossible", "helper.key_save"),
        Entry("suppression de la clé impossible", "helper.key_delete"),
        Entry("suppression de {} impossible", "helper.path_delete"),
        Entry("Touch ID n'est pas activé", "helper.not_enrolled"),
        Entry("création impossible : {}", "helper.create_failed"),
        Entry("génération du défi impossible", "helper.challenge_gen"),
        Entry("enregistrement du défi impossible", "helper.challenge_save"),
        Entry("défi inconnu ou expiré", "helper.challenge_unknown"),
        Entry("défi invalide", "helper.bad_challenge"),
        Entry("signature absente ou mal formée", "helper.bad_signature"),
        Entry("aucun contenu attendu pour {}", "helper.no_content"),
        Entry("signature refusée", "helper.signature_refused"),
        Entry("fichier non fiable (lien symbolique) : {}", "helper.untrusted_file_symlink"),
        Entry("fichier non fiable (lien physique) : {}", "helper.untrusted_file_hardlink"),
        Entry("fichier non fiable : {}", "helper.untrusted_file"),
        Entry("dossier non fiable (lien symbolique) : {}", "helper.untrusted_folder_symlink"),
        Entry("app incomplète, retélécharge-la (manquant : {})", "helper.app_incomplete"),
        Entry("utilisateur invalide : « {} »", "helper.invalid_user"),
        Entry("utilisateur inconnu : « {} »", "helper.unknown_user"),
        Entry("utilisateur système refusé : « {} »", "helper.system_user"),
        Entry("copie impossible : {}", "helper.copy_failed"),
        Entry("l'installation doit être lancée en root", "helper.needs_root"),
        Entry("chemin d'installation non pris en charge : {}", "helper.install_path"),
        Entry("règle sudoers refusée par visudo", "helper.visudo"),
        Entry("remplacement impossible : {}", "helper.replace_path_failed"),
        Entry("installation de la règle sudoers impossible", "helper.sudoers_install"),
    ]

    /// Each line translated; a line's « wg-multi : » prefix is kept.
    public static func localized(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            let prefix = "wg-multi : "
            return line.hasPrefix(prefix) ? prefix + message(String(line.dropFirst(prefix.count))) : message(line)
        }.joined(separator: "\n")
    }

    /// The entry that translates `text`: the first that matches.
    static func entry(for text: String) -> Entry? {
        entries.first { $0.match(text) != nil }
    }

    private static func message(_ text: String) -> String {
        // An older helper's usage line: the command needs this app's helper.
        if HelperGate.isUsageLine(text) { return HelperGate.outdatedText }
        guard let e = entry(for: text), let captured = e.match(text) else { return text }
        return L10n.tr(e.key, arguments: captured.map { e.nested ? message($0) : $0 })
    }
}
