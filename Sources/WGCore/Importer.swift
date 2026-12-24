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
