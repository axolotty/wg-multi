import CryptoKit
import Foundation

public enum SignedCommandError: Error, Equatable {
    /// Wrong argument count, or content for a command that takes none.
    case badArguments
    /// Not the 64 lowercase hex digits printed by `helper challenge`.
    case badNonce
}

/// An admin command authorized by a Touch ID signature (`helper signed`).
/// Builds the exact bytes the helper verifies and the stdin it expects.
public struct SignedCommand: Equatable, Sendable {
    public enum Verb: String, Sendable, CaseIterable {
        case `import`, export, replace, rename, delete

        var argumentCount: Int { self == .rename ? 2 : 1 }
        var takesContent: Bool { self == .import || self == .replace }
    }

    public let verb: Verb
    public let args: [String]
    /// The configuration for import and replace; empty otherwise.
    public let content: Data

    public init(verb: Verb, args: [String], content: Data = Data()) throws {
        guard args.count == verb.argumentCount else { throw SignedCommandError.badArguments }
        for a in args where !isValidTunnelName(a) { throw ImportError.invalidName }
        if verb.takesContent {
            guard content.count <= Importer.maxBytes else { throw ImportError.tooLarge }
        } else {
            guard content.isEmpty else { throw SignedCommandError.badArguments }
        }
        self.verb = verb
        self.args = args
        self.content = content
    }

    public static func `import`(_ name: String, content: Data) throws -> SignedCommand {
        try SignedCommand(verb: .import, args: [name], content: content)
    }
    public static func export(_ name: String) throws -> SignedCommand {
        try SignedCommand(verb: .export, args: [name])
    }
    public static func replace(_ name: String, content: Data) throws -> SignedCommand {
        try SignedCommand(verb: .replace, args: [name], content: content)
    }
    public static func rename(from old: String, to new: String) throws -> SignedCommand {
        try SignedCommand(verb: .rename, args: [old, new])
    }
    public static func delete(_ name: String) throws -> SignedCommand {
        try SignedCommand(verb: .delete, args: [name])
    }

    /// Arguments after the helper path: no signature, no content.
    public var helperArguments: [String] { ["signed", verb.rawValue] + args }

    /// The signed message: "wgm1", nonce, command, each argument, then the
    /// lowercase hex SHA-256 of the content, every line ended by "\n".
    public func message(nonce: String) throws -> Data {
        guard nonce.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, !nonce.contains("\n")
        else { throw SignedCommandError.badNonce }
        let digest = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let lines = ["wgm1", nonce, verb.rawValue] + args + [digest]
        return Data(lines.map { $0 + "\n" }.joined().utf8)
    }

    /// The helper's stdin: the base64 DER signature on one line, then the content.
    public func stdinPayload(signature: Data) -> Data {
        Data((signature.base64EncodedString() + "\n").utf8) + content
    }
}
