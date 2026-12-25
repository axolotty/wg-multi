import Foundation

public enum DeleteError: Error, Equatable {
    case emptyBatch, tooManyItems, tooLarge
    case invalidName(String)
    case duplicateName(String)

    public var message: String {
        switch self {
        case .emptyBatch: return "Aucun tunnel à supprimer."
        case .tooManyItems: return "\(BatchDelete.maxItems) tunnels au maximum par suppression."
        case .tooLarge: return "Lot trop volumineux, à supprimer séparément."
        case .invalidName(let n): return "\(n) : \(ImportError.invalidName.message)"
        case .duplicateName(let n): return "« \(n) » apparaît deux fois."
        }
    }
}

/// Result of one tunnel, as printed by the batch command or returned by Touch ID.
public enum DeleteOutcome: Equatable, Sendable {
    case deleted(String)
    case failed(String, reason: String)
}

/// Deletes several tunnels after one confirmation and one authorization: the
/// administrator script below (password path) or one Touch ID prompt for N
/// signed deletes. Only names travel; no configuration is read.
public enum BatchDelete {
    public static let maxItems = 64

    /// 1 to `maxItems` valid names, no two equal without case.
    public static func check(names: [String]) throws {
        guard !names.isEmpty else { throw DeleteError.emptyBatch }
        guard names.count <= maxItems else { throw DeleteError.tooManyItems }
        var seen = Set<String>()
        for n in names {
            guard isValidTunnelName(n) else { throw DeleteError.invalidName(n) }
            guard seen.insert(n.lowercased()).inserted else { throw DeleteError.duplicateName(n) }
        }
    }

    /// One administrator prompt for the whole batch. Each tunnel is deleted in
    /// turn; a failure does not stop the others. Each prints "OK NAME" or
    /// "FAIL NAME REASON" (helper message on one line); read it with `parseOutput`.
    public static func command(names: [String], helperPath: String = ConfEditor.defaultHelper) throws -> String {
        try check(names: names)
        let helper = Installer.shellQuoted(helperPath)
        let steps = names.map { n -> String in
            let name = Installer.shellQuoted(n)
            return "if e=$({ \(helper) delete \(name) >/dev/null; } 2>&1);"
                + " then /usr/bin/printf 'OK %s\\n' \(name);"
                + " else /usr/bin/printf 'FAIL %s %s\\n' \(name)"
                + " \"$(/usr/bin/printf %s \"$e\" | /usr/bin/tr '\\r\\n' '  ')\"; fi"
        }
        let shell = steps.joined(separator: "; ") + "; exit 0"
        let script = "do shell script \"\(Installer.appleScriptEscaped(shell))\" with administrator privileges"
        guard script.utf8.count <= Importer.maxScriptBytes else { throw DeleteError.tooLarge }
        return script
    }

    /// Reads the batch command's output; other lines are ignored.
    public static func parseOutput(_ out: String) -> [DeleteOutcome] {
        Importer.parseBatchOutput(out).map {
            switch $0 {
            case .imported(let n): return .deleted(n)
            case .failed(let n, let reason): return .failed(n, reason: reason)
            }
        }
    }

    /// Outcomes of the Touch ID path, one per result, matched to `names` in order.
    public static func outcomes(names: [String], results: [SignedOpResult]) -> [DeleteOutcome] {
        zip(names, results).map { n, r in
            switch r {
            case .ok: return .deleted(n)
            case .failed(let msg): return .failed(n, reason: msg)
            }
        }
    }

    /// « N tunnels supprimés. » and one line per tunnel not deleted (a tunnel
    /// with no outcome counts as failed).
    public static func report(names: [String], outcomes: [DeleteOutcome]) -> (summary: String, failures: [String]) {
        var deleted = Set<String>(), reasons: [String: String] = [:]
        for o in outcomes {
            switch o {
            case .deleted(let n): deleted.insert(n)
            case .failed(let n, let reason): reasons[n] = reason
            }
        }
        let done = names.filter { deleted.contains($0) }.count
        let failures = names.filter { !deleted.contains($0) }.map { n in
            "\(n) : \(reasons[n].flatMap { $0.isEmpty ? nil : $0 } ?? "échec sans message")"
        }
        return (done <= 1 ? "\(done) tunnel supprimé." : "\(done) tunnels supprimés.", failures)
    }

    /// Title and text of the one confirmation; the names are capped.
    public static func confirmation(names: [String]) -> (title: String, lines: [String]) {
        if names.count == 1 {
            return ("Supprimer « \(names[0]) » ?",
                    ["La configuration sera effacée définitivement. Pour la garder, utilise d'abord « Exporter… »."])
        }
        return ("Supprimer \(names.count) tunnels ?",
                Importer.capped(names.map { "  " + $0 }) + ["",
                    "Les configurations seront effacées définitivement. Pour les garder, utilise d'abord « Exporter… »."])
    }

    /// Touch ID prompt text (« supprimer 3 tunnels »).
    public static func touchIDReason(names: [String]) -> String {
        names.count == 1 ? "supprimer « \(names[0]) »" : "supprimer \(names.count) tunnels"
    }
}
