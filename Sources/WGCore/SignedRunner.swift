import Foundation

/// Why a Touch ID signature could not be made.
public enum TouchIDError: Error, Equatable, Sendable {
    /// The user dismissed the prompt: stop quietly.
    case cancelled
    /// The user chose the password from the prompt.
    case fallback
    /// Biometry locked out, absent or not set up (French reason).
    case unavailable(String)
    /// The key no longer works: fingerprints changed since enrollment.
    case invalidated
    case failed(String)

    public var message: String {
        switch self {
        case .cancelled: return "Touch ID annulé."
        case .fallback: return "Mot de passe choisi."
        case .unavailable(let m): return m
        case .invalidated:
            return "La clé Touch ID n'est plus utilisable : les empreintes ont changé depuis l'activation. "
                + "Touch ID a été désactivé ; réactive-le avec « Activer Touch ID… »."
        case .failed(let m): return m.isEmpty ? "Signature Touch ID impossible." : m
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
    /// For each command in turn: challenge, sign, signed. The helper keeps one
    /// nonce at a time, so the commands never overlap. A refused command is
    /// recorded and the next one runs, unless `stopOnFailure`. A Touch ID error,
    /// or a helper error that would fail every command (not enrolled, outdated,
    /// untrusted, signature refused twice), stops the run. Blocking.
    public static func run(_ ops: [SignedCommand], client: SignedHelper, signer: TouchIDSigner,
                           stopOnFailure: Bool = false) -> SignedRun {
        var results: [SignedOpResult] = []
        for op in ops {
            // A refused signature may only mean that another challenge replaced
            // ours before the call: one retry with a fresh nonce (same Touch ID
            // match, no new prompt). A second refusal means the key is wrong.
            var outcome = attempt(op, client: client, signer: signer)
            if case .stop(.helper(.signatureRefused)) = outcome {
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
        let message: Data
        do {
            message = try op.message(nonce: try client.challenge())
        } catch {
            return .stop(.helper(helperError(error)))
        }
        let signature: Data
        do { signature = try signer.sign(message) } catch {
            return .stop(.touchID(error as? TouchIDError ?? .failed(error.localizedDescription)))
        }
        do {
            return .done(.ok(try client.signed(op, signature: signature)))
        } catch {
            let e = helperError(error)
            guard case .failed(let msg) = e else { return .stop(.helper(e)) }
            return .done(.failed(msg))
        }
    }

    private static func helperError(_ error: Error) -> SignedError {
        if let e = error as? SignedError { return e }
        if error is SignedCommandError { return .failed("Réponse du helper illisible") }
        return .failed(error.localizedDescription)
    }
}
