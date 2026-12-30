import Foundation

public indirect enum ImportError: Error, Equatable {
    case invalidName, tooLarge, notUTF8, emptyConfig
    case invalidConfig(ConfigError)
    case emptyBatch, tooManyItems, batchTooLarge
    case duplicateName(String)
    case invalidUser(String)
    /// An item of a batch, by its original file name.
    case item(String, ImportError)

    public var message: String {
        switch self {
        case .invalidName:
            return L10n.tr("import.error.invalid_name")
        case .tooLarge: return L10n.tr("import.error.too_large", Importer.maxBytes)
        case .notUTF8: return L10n.tr("import.error.not_utf8")
        case .emptyConfig: return L10n.tr("import.error.empty_config")
        case .emptyBatch: return L10n.tr("import.error.empty_batch")
        case .batchTooLarge: return L10n.tr("import.error.batch_too_large")
        case .tooManyItems: return L10n.tr("import.error.too_many", Importer.maxBatch)
        case .invalidUser(let u): return L10n.tr("import.error.invalid_user", u)
        case .duplicateName(let n): return L10n.tr("import.error.duplicate", n)
        case .item(let file, let e): return L10n.tr("common.item_reason", file, e.message)
        case .invalidConfig(let e):
            switch e {
            case .forbiddenKey(let k, let line): return L10n.tr("config.error.forbidden_key", k, line)
            case .unknownSection(let s, let line): return L10n.tr("config.error.forbidden_section", s, line)
            case .malformedLine(let line): return L10n.tr("config.error.malformed", line)
            case .keyOutsideSection(let line): return L10n.tr("config.error.outside_section", line)
            case .controlCharacter(let line): return L10n.tr("config.error.control_character", line)
            case .forbiddenCharacter(let line): return L10n.tr("config.error.wildcard", line)
            case .byteOrderMark: return L10n.tr("config.error.bom")
            case .leadingDash(let line): return L10n.tr("config.error.leading_dash", line)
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

/// Builds the AppleScript that imports validated configs through one administrator prompt.
/// The app reads the file itself; root only receives the content on stdin.
public enum Importer {
    public static let maxBytes = 65536

    public static func tunnelName(fromFileName file: String) -> String {
        file.suffix(5).lowercased() == ".conf" ? String(file.dropLast(5)) : file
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


    /// Name, size, UTF-8 and whitelist checks, as the helper will do them.
    public static func validate(name: String, content: Data) throws {
        guard isValidTunnelName(name) else { throw ImportError.invalidName }
        guard content.count <= maxBytes else { throw ImportError.tooLarge }
        // String(data:encoding:) drops a leading BOM; the helper would not.
        guard !content.starts(with: [0xEF, 0xBB, 0xBF]) else { throw ImportError.invalidConfig(.byteOrderMark) }
        guard let text = String(data: content, encoding: .utf8) else { throw ImportError.notUTF8 }
        let config: WGConfig
        do { config = try WGConfig.parse(text) } catch let e as ConfigError { throw ImportError.invalidConfig(e) }
        // The helper refuses it too: an empty input must never become a config.
        guard config.hasPrivateKey else { throw ImportError.emptyConfig }
    }

    public static let maxBatch = 64

    /// The batch rules: 1 to `maxBatch` items, each valid, no two names equal
    /// without case. Both the password and the Touch ID paths apply them first.
    public static func check(items: [ImportItem]) throws {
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
    }

    /// Outcomes of the Touch ID path, one per result, matched to `items` in order.
    public static func outcomes(items: [ImportItem], results: [SignedOpResult]) -> [ImportOutcome] {
        zip(items, results).map { it, r in
            switch r {
            case .ok: return .imported(it.name)
            case .failed(let msg): return .failed(it.name, reason: msg)
            }
        }
    }

    /// One administrator prompt for the whole batch. Each item is imported in turn;
    /// a failure does not stop the others. Each prints "OK NAME" or
    /// "FAIL NAME REASON" (helper message on one line); read it with `parseBatchOutput`.
    /// Every item is validated first; then `stage` writes each content to a private
    /// file and returns its path, which root reads through `reader` (as the user).
    /// No content is ever on a command line; each item's SHA-256 is, so that the
    /// helper refuses a staged file changed after validation.
    public static func batchCommand(
        items: [ImportItem], reader: ConfReader, helperPath: String = "/usr/local/libexec/wg-multi/helper",
        stage: (Data) throws -> String
    ) throws -> String {
        try check(items: items)
        let helper = Installer.shellQuoted(helperPath)
        var steps: [String] = []
        for it in items {
            let file = try stage(it.content)
            let name = Installer.shellQuoted(it.name)
            let sha = Installer.shellQuoted(ConfDigest.sha256Hex(it.content))
            // pipefail (set below): a failed read must not import an empty config.
            steps.append("if e=$({ \(reader.command(file)) | \(helper) import \(name) \(sha) >/dev/null; } 2>&1);"
                + " then /usr/bin/printf 'OK %s\\n' \(name);"
                + " else /usr/bin/printf 'FAIL %s %s\\n' \(name)"
                + " \"$(/usr/bin/printf %s \"$e\" | /usr/bin/tr '\\r\\n' '  ')\"; fi")
        }
        // Without pipefail (a /bin/sh lacking it), stop before importing anything.
        let shell = "set -o pipefail || exit 1; " + steps.joined(separator: "; ") + "; exit 0"
        let script = "do shell script \"\(Installer.appleScriptEscaped(shell))\" with administrator privileges"
        guard script.utf8.count <= maxScriptBytes else { throw ImportError.batchTooLarge }
        return script
    }

    /// Budget for the whole AppleScript (UTF-8 bytes): do shell script hands it to
    /// sh -c as one argument, and ARG_MAX is 1 MiB. Configs are no longer in it, so
    /// with at most `maxBatch` items only absurdly long paths could reach it.
    public static let maxScriptBytes = 512 * 1024

    /// At most `limit` lines, then « … et N autres », so an alert stays on screen.
    public static func capped(_ lines: [String], limit: Int = 15) -> [String] {
        guard lines.count > limit else { return lines }
        let rest = lines.count - limit
        return Array(lines.prefix(limit)) + [L10n.tr("common.and_more", rest)]
    }

    /// Short text for the menu's error line; the details go in the alert.
    public static func failureSummary(count: Int) -> String {
        L10n.tr("import.failure_summary", count)
    }

    /// Reads the batch command's output (reasons in the user's language); other
    /// lines are ignored.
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
            return .failed(name, reason: HelperMessages.localized(reason))
        }
    }
}
