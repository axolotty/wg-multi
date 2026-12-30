import Foundation

/// Why a Touch ID signature could not be made.
public enum TouchIDError: Error, Equatable, Sendable {
    /// The user dismissed the prompt: stop quietly.
    case cancelled
    /// The user chose the password from the prompt.
    case fallback
    /// Biometry locked out, absent or not set up (the reason, translated).
    case unavailable(String)
    /// The key no longer works: fingerprints changed since enrollment.
    case invalidated
    case failed(String)

    public var message: String {
        switch self {
        case .cancelled: return L10n.tr("touchid.cancelled")
        case .fallback: return L10n.tr("touchid.fallback")
        case .unavailable(let m): return m
        case .invalidated:
            return L10n.tr("touchid.invalidated")
        case .failed(let m): return m.isEmpty ? L10n.tr("touchid.sign_failed") : m
        }
    }
}

/// Signs with the enrolled key: ECDSA P-256 over SHA-256 of `message`,
/// returning the DER signature. The app's signer asks for Touch ID.
public protocol TouchIDSigner {
    func sign(_ message: Data) throws -> Data
}

public enum SignedOpResult: Equatable, Sendable {
    /// The helper's stdout (an exported config, or nothing).
    case ok(String)
    /// The helper refused this command; its message.
    case failed(String)
}

/// What stopped a run before every command had been tried.
public enum SignedStop: Error, Equatable, Sendable {
    case touchID(TouchIDError)
    case helper(SignedError)
}

public struct SignedRun: Equatable, Sendable {
    /// One per command tried, in order.
    public var results: [SignedOpResult]
    /// Set when the run stopped early; the commands after `results` did not run.
    public var stop: SignedStop?

    public init(results: [SignedOpResult], stop: SignedStop?) {
        self.results = results
        self.stop = stop
    }

    /// The commands of `ops` that were not tried.
    public func remaining(of ops: [SignedCommand]) -> [SignedCommand] {
        Array(ops.dropFirst(results.count))
    }
}

public enum SignedRunner {
    /// For each command in turn: challenge, sign, signed. A refused command is
    /// recorded and the next one runs, unless `stopOnFailure`. A Touch ID error,
    /// or a helper error that would fail every command (not enrolled, outdated,
    /// untrusted, signature refused, nonce unknown twice), stops the run. Blocking.
    public static func run(_ ops: [SignedCommand], client: SignedHelper, signer: TouchIDSigner,
                           stopOnFailure: Bool = false) -> SignedRun {
        var results: [SignedOpResult] = []
        for op in ops {
            // An unknown nonce only means that ours was dropped (a flood of
            // challenges, or expiry) before the call: one retry with a fresh
            // nonce (same Touch ID match, no new prompt). A refused signature
            // is not retried: the caller looks into it (see TouchIDKeyCheck).
            var outcome = attempt(op, client: client, signer: signer)
            if case .stop(.helper(.challengeUnknown)) = outcome {
                outcome = attempt(op, client: client, signer: signer)
            }
            switch outcome {
            case .stop(let stop): return SignedRun(results: results, stop: stop)
            case .done(let r):
                results.append(r)
                if case .failed = r, stopOnFailure { return SignedRun(results: results, stop: nil) }
            }
        }
        return SignedRun(results: results, stop: nil)
    }

    private enum Attempt {
        case done(SignedOpResult)
        case stop(SignedStop)
    }

    /// One challenge, one signature, one signed call.
    private static func attempt(_ op: SignedCommand, client: SignedHelper, signer: TouchIDSigner) -> Attempt {
        let message: Data, nonce: String
        do {
            nonce = try client.challenge()
            message = try op.message(nonce: nonce)
        } catch {
            return .stop(.helper(helperError(error)))
        }
        let signature: Data
        do { signature = try signer.sign(message) } catch {
            return .stop(.touchID(error as? TouchIDError ?? .failed(error.localizedDescription)))
        }
        do {
            return .done(.ok(try client.signed(op, nonce: nonce, signature: signature)))
        } catch {
            let e = helperError(error)
            guard case .failed(let msg) = e else { return .stop(.helper(e)) }
            return .done(.failed(msg))
        }
    }

    private static func helperError(_ error: Error) -> SignedError {
        if let e = error as? SignedError { return e }
        if error is SignedCommandError { return .failed(L10n.tr("client.unreadable_reply")) }
        return .failed(error.localizedDescription)
    }
}
