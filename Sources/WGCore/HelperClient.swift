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
        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box(), errBox = Box()
        let group = DispatchGroup()
        for (pipe, box) in [(outPipe, outBox), (errPipe, errBox)] {
            group.enter()
            DispatchQueue.global().async {
                box.data = pipe.fileHandleForReading.readDataToEndOfFile()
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

public struct TunnelStatus: Equatable {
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

public final class HelperClient: Sendable {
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
        if r.status == 3 { throw HelperError.untrustedInstall }
        throw HelperError.failed(r.err.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func checked(_ name: String) throws {
        guard isValidTunnelName(name) else { throw HelperError.failed("Nom de tunnel invalide : \(name)") }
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
            throw HelperError.failed("Configuration illisible : \(name)")
        }
    }

    public func status() throws -> [TunnelStatus] {
        try lines(try call(["status"])).map { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, let rx = UInt64(f[2]), let tx = UInt64(f[3]) else {
                throw HelperError.failed("Réponse du helper illisible")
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
        guard f.count == 2 else { throw HelperError.failed("Réponse du helper illisible") }
        return (f[0], f[1])
    }
}
