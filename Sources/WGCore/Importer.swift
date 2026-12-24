import Foundation

public indirect enum ImportError: Error, Equatable {
    case invalidName, tooLarge, notUTF8
    case alreadyExists(String)
    case invalidConfig(ConfigError)
    case emptyBatch, tooManyItems, batchTooLarge
    case duplicateName(String)
    /// An item of a batch, by its original file name.
    case item(String, ImportError)

    public var message: String {
        switch self {
        case .invalidName:
            return "Nom invalide : lettres, chiffres et _=+.- uniquement, 15 caractères maximum, sans point au début."
        case .alreadyExists(let n): return "Un tunnel « \(n) » existe déjà : renomme le fichier avant de l'importer."
        case .tooLarge: return "Fichier trop volumineux (\(Importer.maxBytes) octets maximum)."
        case .notUTF8: return "Fichier illisible (texte UTF-8 attendu)."
        case .emptyBatch: return "Aucune configuration à importer."
        case .batchTooLarge: return "Lot trop volumineux, à importer séparément."
        case .tooManyItems: return "\(Importer.maxBatch) fichiers au maximum par import."
        case .duplicateName(let n): return "Deux fichiers du lot donnent le même nom « \(n) »."
        case .item(let file, let e): return "\(file) : \(e.message)"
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

/// One file of a batch import: its original file name (for messages), the target
/// tunnel name and the file content.
public struct ImportItem: Equatable, Sendable {
    public let originalName: String
    public let name: String
    public let content: Data

    public init(originalName: String, name: String, content: Data) {
        self.originalName = originalName
        self.name = name
        self.content = content
    }
}

/// Result of one item, as printed by the batch command.
public enum ImportOutcome: Equatable, Sendable {
    case imported(String)
    case failed(String, reason: String)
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
        try validate(name: name, content: content)
        let command = "/usr/bin/printf %s \(Installer.shellQuoted(content.base64EncodedString()))"
            + " | /usr/bin/base64 -D | \(Installer.shellQuoted(helperPath)) import \(Installer.shellQuoted(name))"
        return "do shell script \"\(Installer.appleScriptEscaped(command))\" with administrator privileges"
    }

    /// Name, size, UTF-8 and whitelist checks, as the helper will do them.
    public static func validate(name: String, content: Data) throws {
        guard isValidTunnelName(name) else { throw ImportError.invalidName }
        guard content.count <= maxBytes else { throw ImportError.tooLarge }
        guard let text = String(data: content, encoding: .utf8) else { throw ImportError.notUTF8 }
        do { _ = try WGConfig.parse(text) } catch let e as ConfigError { throw ImportError.invalidConfig(e) }
    }

    public static let maxBatch = 64

    /// One administrator prompt for the whole batch. Each item is imported in turn;
    /// a failure does not stop the others. Each prints "OK NAME" or
    /// "FAIL NAME REASON" (helper message on one line); read it with `parseBatchOutput`.
    public static func batchCommand(
        items: [ImportItem], helperPath: String = "/usr/local/libexec/wg-multi/helper"
    ) throws -> String {
        guard !items.isEmpty else { throw ImportError.emptyBatch }
        guard items.count <= maxBatch else { throw ImportError.tooManyItems }
        var seen = Set<String>()
        for it in items {
            do { try validate(name: it.name, content: it.content) } catch let e as ImportError {
                throw ImportError.item(it.originalName, e)
            }
            // Config files live on a case-insensitive volume.
            guard seen.insert(it.name.lowercased()).inserted else { throw ImportError.duplicateName(it.name) }
        }
        let script = scriptPrefix + steps(items, helperPath: helperPath).joined(separator: stepSeparator)
            + scriptSuffix
        guard script.utf8.count <= maxScriptBytes else { throw ImportError.batchTooLarge }
        return script
    }

    /// Budget for the whole AppleScript (UTF-8 bytes): osascript -e and then sh -c
    /// get it as one argument, and ARG_MAX is 1 MiB.
    public static let maxScriptBytes = 512 * 1024

    /// Splits `items`, in order, into the ones that fit in `maxScriptBytes` and
    /// the rest (from the first that does not fit). Throws if none fits.
    public static func fitBatch(
        _ items: [ImportItem], helperPath: String = "/usr/local/libexec/wg-multi/helper"
    ) throws -> (kept: [ImportItem], overflow: [ImportItem]) {
        let fixed = scriptPrefix.utf8.count + scriptSuffix.utf8.count
        var total = fixed, count = 0
        for step in steps(items, helperPath: helperPath) {
            let add = step.utf8.count + (count == 0 ? 0 : stepSeparator.utf8.count)
            if total + add > maxScriptBytes { break }
            total += add
            count += 1
        }
        guard count > 0 || items.isEmpty else { throw ImportError.batchTooLarge }
        return (Array(items.prefix(count)), Array(items.dropFirst(count)))
    }

    /// Size in UTF-8 bytes of the script `batchCommand` would build (no validation).
    public static func scriptSize(items: [ImportItem], helperPath: String = "/usr/local/libexec/wg-multi/helper") -> Int {
        let parts = steps(items, helperPath: helperPath)
        return scriptPrefix.utf8.count + scriptSuffix.utf8.count
            + parts.reduce(0) { $0 + $1.utf8.count } + max(0, parts.count - 1) * stepSeparator.utf8.count
    }

    private static let scriptPrefix = "do shell script \""
    private static let scriptSuffix = Installer.appleScriptEscaped("; exit 0") + "\" with administrator privileges"
    private static let stepSeparator = Installer.appleScriptEscaped("; ")

    /// Each item's shell step, already escaped for the AppleScript string.
    private static func steps(_ items: [ImportItem], helperPath: String) -> [String] {
        let helper = Installer.shellQuoted(helperPath)
        return items.map { it in
            let name = Installer.shellQuoted(it.name)
            let step = "if e=$(/usr/bin/printf %s \(Installer.shellQuoted(it.content.base64EncodedString()))"
                + " | /usr/bin/base64 -D | \(helper) import \(name) 2>&1 >/dev/null);"
                + " then /usr/bin/printf 'OK %s\\n' \(name);"
                + " else /usr/bin/printf 'FAIL %s %s\\n' \(name)"
                + " \"$(/usr/bin/printf %s \"$e\" | /usr/bin/tr '\\r\\n' '  ')\"; fi"
            return Installer.appleScriptEscaped(step)
        }
    }

    /// At most `limit` lines, then « … et N autres », so an alert stays on screen.
    public static func capped(_ lines: [String], limit: Int = 15) -> [String] {
        guard lines.count > limit else { return lines }
        let rest = lines.count - limit
        return Array(lines.prefix(limit)) + [rest == 1 ? "… et 1 autre" : "… et \(rest) autres"]
    }

    /// Short text for the menu's error line; the details go in the alert.
    public static func failureSummary(count: Int) -> String {
        count == 1 ? "1 import en échec (détails dans l'alerte)" : "\(count) imports en échec (détails dans l'alerte)"
    }

    /// Reads the batch command's output; other lines are ignored.
    public static func parseBatchOutput(_ out: String) -> [ImportOutcome] {
        out.components(separatedBy: .newlines).compactMap { line in
            if line.hasPrefix("OK ") {
                let name = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : .imported(name)
            }
            guard line.hasPrefix("FAIL ") else { return nil }
            let rest = line.dropFirst(5)
            let name = String(rest.prefix { $0 != " " })
            guard !name.isEmpty else { return nil }
            var reason = rest.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
            if reason.hasPrefix("wg-multi : ") { reason = String(reason.dropFirst(11)) }
            return .failed(name, reason: reason)
        }
    }
}
