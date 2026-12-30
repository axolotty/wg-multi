import Foundation

public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String)
}

public struct ProcessRunner: CommandRunner {
    public init() {}

    public func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = inPipe
        do { try process.run() } catch { return (127, "", error.localizedDescription) }

        // Drain both pipes concurrently so large output cannot block the child.
        // Dedicated threads, not GCD: callers often run on Swift's cooperative
        // pool, and blocking every cooperative thread while waiting for work
        // queued on DispatchQueue.global() can starve it on machines with few
        // cores (seen on a 3-core CI runner: the drains never ran).
        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box(), errBox = Box()
        let group = DispatchGroup()
        for (pipe, box) in [(outPipe, outBox), (errPipe, errBox)] {
            group.enter()
            let handle = pipe.fileHandleForReading
            Thread.detachNewThread {
                box.data = handle.readDataToEndOfFile()
                group.leave()
            }
        }
        if let stdin { try? inPipe.fileHandleForWriting.write(contentsOf: stdin) }
        try? inPipe.fileHandleForWriting.close()
        group.wait()
        process.waitUntilExit()
        return (process.terminationStatus,
                String(decoding: outBox.data, as: UTF8.self),
                String(decoding: errBox.data, as: UTF8.self))
    }
}

public struct TunnelStatus: Equatable, Sendable {
    public let name: String
    public let interface: String
    public let rx: UInt64
    public let tx: UInt64

    public init(name: String, interface: String, rx: UInt64, tx: UInt64) {
        self.name = name
        self.interface = interface
        self.rx = rx
        self.tx = tx
    }
}

public enum HelperError: Error, Equatable {
    case notInstalled
    case untrustedInstall
    case failed(String)
}

/// Failures of the Touch ID path (`challenge`, `signed`).
public enum SignedError: Error, Equatable, Sendable {
    case notInstalled
    /// sudo asks for a password: the installed sudoers rule predates Touch ID.
    case helperOutdated
    case untrustedInstall
    /// The helper holds no enrolled key.
    case notEnrolled
    /// The helper checked the signature and refused it.
    case signatureRefused
    /// Refused although `helper keyid` names the app's key: an anomaly.
    case signatureRefusedKeyMatches
    /// The nonce named was never issued, already used, dropped or expired.
    case challengeUnknown
    /// The key enrolled in the helper (`helper keyid`) is not the app's.
    case keyMismatch
    /// The helper's own message (e.g. « le tunnel « x » existe déjà »).
    case failed(String)

    public var message: String {
        switch self {
        case .notInstalled: return L10n.tr("client.not_installed")
        case .helperOutdated:
            return L10n.tr("client.outdated")
        case .untrustedInstall: return L10n.tr("setup.untrusted")
        case .notEnrolled: return L10n.tr("client.not_enrolled")
        case .signatureRefused:
            return L10n.tr("client.signature_refused")
        case .signatureRefusedKeyMatches: return L10n.tr("touchid.refused_anomaly")
        case .challengeUnknown: return L10n.tr("client.challenge_unknown")
        case .keyMismatch: return L10n.tr("touchid.key_mismatch")
        case .failed(let m): return m.isEmpty ? L10n.tr("common.action_failed") : HelperMessages.localized(m)
        }
    }
}

/// The helper calls of the Touch ID path, separate so that flows can be tested.
public protocol SignedHelper: Sendable {
    /// A fresh single-use nonce (64 lowercase hex digits).
    func challenge() throws -> String
    /// Runs `command` authorized by `signature` over its message for `nonce`;
    /// returns the helper's stdout.
    func signed(_ command: SignedCommand, nonce: String, signature: Data) throws -> String
    /// SHA-256 hex of the enrolled public key (DER), nil when none is enrolled.
    func keyID() throws -> String?
}

public final class HelperClient: SignedHelper, Sendable {
    private let runner: CommandRunner
    private let helperPath: String
    private let fileExists: @Sendable (String) -> Bool

    public init(runner: CommandRunner,
                helperPath: String = "/usr/local/libexec/wg-multi/helper",
                fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.runner = runner
        self.helperPath = helperPath
        self.fileExists = fileExists
    }

    private func call(_ args: [String]) throws -> String {
        guard fileExists(helperPath) else { throw HelperError.notInstalled }
        let r = runner.run("/usr/bin/sudo", ["-n", helperPath] + args, stdin: nil)
        if r.status == 0 { return r.out }
        if r.err.contains("a password is required") { throw HelperError.notInstalled }
        if HelperGate.isOutdatedUsage(status: r.status, text: r.err) { throw HelperError.failed(HelperGate.outdatedText) }
        if r.status == 3 { throw HelperError.untrustedInstall }
        throw HelperError.failed(r.err.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// sudo -n with the payload on stdin; errors as SignedError.
    private func callSigned(_ args: [String], stdin: Data?) throws -> String {
        guard fileExists(helperPath) else { throw SignedError.notInstalled }
        let r = runner.run("/usr/bin/sudo", ["-n", helperPath] + args, stdin: stdin)
        if r.status == 0 { return r.out }
        if r.err.contains("a password is required") || HelperGate.isOutdatedUsage(status: r.status, text: r.err) {
            throw SignedError.helperOutdated
        }
        if r.status == 3 { throw SignedError.untrustedInstall }
        if r.err.contains("Touch ID n'est pas activé") { throw SignedError.notEnrolled }
        if r.err.contains("défi inconnu ou expiré") { throw SignedError.challengeUnknown }
        if r.err.contains("signature refusée") { throw SignedError.signatureRefused }
        throw SignedError.failed(ConfEditor.adminErrorMessage(r.err))
    }

    public func challenge() throws -> String {
        let nonce = try callSigned(["challenge"], stdin: nil).trimmingCharacters(in: .newlines)
        guard nonce.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw SignedError.failed(L10n.tr("client.unreadable_reply"))
        }
        return nonce
    }

    public func signed(_ command: SignedCommand, nonce: String, signature: Data) throws -> String {
        try callSigned(command.helperArguments, stdin: try command.stdinPayload(nonce: nonce, signature: signature))
    }

    public func keyID() throws -> String? {
        let out = try callSigned(["keyid"], stdin: nil)
        let id = out.hasSuffix("\n") ? String(out.dropLast()) : out
        if id == "none" { return nil }
        guard TouchIDKeyID.isValid(id) else { throw SignedError.failed(L10n.tr("client.unreadable_reply")) }
        return id
    }

    private func checked(_ name: String) throws {
        guard isValidTunnelName(name) else { throw HelperError.failed(L10n.tr("client.invalid_name", name)) }
    }

    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init)
    }

    public func list() throws -> [String] {
        lines(try call(["list"]))
    }

    public func config(_ name: String) throws -> WGConfig {
        try checked(name)
        let out = try call(["show", name])
        do { return try WGConfig.parse(out) } catch {
            throw HelperError.failed(L10n.tr("client.unreadable_config", name))
        }
    }

    public func status() throws -> [TunnelStatus] {
        try lines(try call(["status"])).map { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, let rx = UInt64(f[2]), let tx = UInt64(f[3]) else {
                throw HelperError.failed(L10n.tr("client.unreadable_reply"))
            }
            return TunnelStatus(name: f[0], interface: f[1], rx: rx, tx: tx)
        }
    }

    public func up(_ name: String) throws {
        try checked(name)
        _ = try call(["up", name])
    }

    public func down(_ name: String) throws {
        try checked(name)
        _ = try call(["down", name])
    }

    public func version() throws -> (version: String, sha256: String) {
        let f = try call(["version"]).trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard f.count == 2 else { throw HelperError.failed(L10n.tr("client.unreadable_reply")) }
        return (f[0], f[1])
    }
}
