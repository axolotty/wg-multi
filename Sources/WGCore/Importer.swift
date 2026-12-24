import Foundation

public enum ImportError: Error, Equatable {
    case invalidName, tooLarge, notUTF8
    case alreadyExists(String)
    case invalidConfig(ConfigError)

    public var message: String {
        switch self {
        case .invalidName:
            return "Nom invalide : lettres, chiffres et _=+.- uniquement, 15 caractères maximum, sans point au début."
        case .alreadyExists(let n): return "Un tunnel « \(n) » existe déjà : renomme le fichier avant de l'importer."
        case .tooLarge: return "Fichier trop volumineux (\(Importer.maxBytes) octets maximum)."
        case .notUTF8: return "Fichier illisible (texte UTF-8 attendu)."
        case .invalidConfig(let e):
            switch e {
            case .forbiddenKey(let k, let line): return "Clé interdite : \(k) (ligne \(line))"
            case .unknownSection(let s, let line): return "Section interdite : [\(s)] (ligne \(line))"
            case .malformedLine(let line): return "Ligne \(line) illisible."
            case .keyOutsideSection(let line): return "Ligne \(line) : clé hors d'une section."
            }
        }
    }
}

/// Builds the AppleScript that imports a validated config through an administrator prompt.
/// The app reads the file itself; root only receives the content on stdin.
public enum Importer {
    public static let maxBytes = 65536

    public static func tunnelName(fromFileName file: String) -> String {
        file.suffix(5).lowercased() == ".conf" ? String(file.dropLast(5)) : file
    }

    /// Pure check: the helper refuses an existing name, so refuse before any admin prompt.
    public static func checkNotExisting(name: String, existing: [String]) throws {
        if existing.contains(name) { throw ImportError.alreadyExists(name) }
    }

    /// A valid tunnel name for `raw`, distinct from `taken` (compared without case:
    /// the configs folder is on a case-insensitive volume). A valid free name is kept.
    /// Otherwise: accents folded (é → e), other characters → "-", runs of "-" collapsed,
    /// leading dots and dashes and trailing dashes trimmed, 15 characters at most,
    /// "tunnel" when nothing is left; a taken name gets "-2", "-3"… within 15 characters.
    public static func suggestedName(for raw: String, taken: Set<String>) -> String {
        let used = Set(taken.map { $0.lowercased() })
        let base = isValidTunnelName(raw) ? raw : sanitized(raw)
        if !used.contains(base.lowercased()) { return base }
        var n = 2
        while true {
            let suffix = "-\(n)"
            var stem = String(base.prefix(15 - suffix.count))
            while stem.hasSuffix("-") { stem.removeLast() }
            let candidate = (stem.isEmpty ? "tunnel" : stem) + suffix
            if !used.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    private static func sanitized(_ raw: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=+.-".unicodeScalars)
        let folded = raw.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        for scalar in folded.unicodeScalars {
            let c: Character = allowed.contains(scalar) ? Character(scalar) : "-"
            if c == "-" && out.hasSuffix("-") { continue }
            out.append(c)
        }
        while let f = out.first, f == "." || f == "-" { out.removeFirst() }
        out = String(out.prefix(15))
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "tunnel" : out
    }

    public static func importCommand(
        name: String, content: Data, helperPath: String = "/usr/local/libexec/wg-multi/helper"
    ) throws -> String {
        guard isValidTunnelName(name) else { throw ImportError.invalidName }
        guard content.count <= maxBytes else { throw ImportError.tooLarge }
        guard let text = String(data: content, encoding: .utf8) else { throw ImportError.notUTF8 }
        do { _ = try WGConfig.parse(text) } catch let e as ConfigError { throw ImportError.invalidConfig(e) }
        let command = "/usr/bin/printf %s \(Installer.shellQuoted(content.base64EncodedString()))"
            + " | /usr/bin/base64 -D | \(Installer.shellQuoted(helperPath)) import \(Installer.shellQuoted(name))"
        return "do shell script \"\(Installer.appleScriptEscaped(command))\" with administrator privileges"
    }
}
