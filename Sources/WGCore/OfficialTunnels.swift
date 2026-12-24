import Foundation
import Security

/// Read access to the official WireGuard app's keychain items.
public protocol KeychainReading {
    /// Accounts of the items (attributes only, no secret read).
    func listAccounts() throws -> [String]
    /// The config text of one item (macOS asks the user first).
    func data(forAccount account: String) throws -> Data
}

public enum KeychainReadError: Error, Equatable, Sendable {
    case denied, notFound
    case other(OSStatus)

    public init(status: OSStatus) {
        switch status {
        case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed: self = .denied
        case errSecItemNotFound: self = .notFound
        default: self = .other(status)
        }
    }

    public var message: String {
        switch self {
        case .denied: return "accès refusé au trousseau"
        case .notFound: return "tunnel introuvable dans le trousseau"
        case .other(let s): return "lecture du trousseau impossible (code \(s))"
        }
    }
}

/// Tunnels of the official WireGuard app, stored as generic passwords in the
/// login keychain: service `com.wireguard.macos`, account "NAME: UUID",
/// data = the wg-quick config.
public enum OfficialTunnels {
    public static let service = "com.wireguard.macos"

    public struct Entry: Equatable, Sendable {
        public let account: String
        public let name: String
    }

    /// The tunnel name in "NAME: UUID" (split on the last ": " before a UUID);
    /// otherwise the whole account, trimmed.
    public static func name(fromAccount account: String) -> String {
        let trimmed = account.trimmingCharacters(in: .whitespaces)
        guard let sep = account.range(of: ": ", options: .backwards) else { return trimmed }
        let suffix = String(account[sep.upperBound...])
        let name = account[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
        guard UUID(uuidString: suffix) != nil, suffix.count == 36, !name.isEmpty else { return trimmed }
        return name
    }

    /// The items, one per account, sorted by name (case ignored). Reads no secret.
    public static func list(reader: KeychainReading) throws -> [Entry] {
        var seen = Set<String>()
        return try reader.listAccounts()
            .filter { seen.insert($0).inserted }
            .map { Entry(account: $0, name: name(fromAccount: $0)) }
            .sorted { ($0.name.lowercased(), $0.account) < ($1.name.lowercased(), $1.account) }
    }

    /// Reads the chosen items, then names and validates them as a file import does.
    /// An item that cannot be read is skipped alone, with its reason.
    public static func plan(accounts: [String], reader: KeychainReading, existing: Set<String>) throws -> ImportPlan {
        var candidates: [ImportCandidate] = []
        var unread: [SkippedFile] = []
        for account in accounts {
            let name = name(fromAccount: account)
            do {
                candidates.append(ImportCandidate(label: name, wantedName: name,
                                                  content: try reader.data(forAccount: account)))
            } catch {
                let e = error as? KeychainReadError ?? .other(errSecInternalComponent)
                unread.append(SkippedFile(path: name, reason: e.message))
            }
        }
        var plan = try Importer.plan(candidates, existing: existing)
        plan.skipped = unread + plan.skipped
        return plan
    }
}
