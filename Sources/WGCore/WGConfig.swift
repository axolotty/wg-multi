import Foundation

public struct WGPeer: Equatable {
    public var allowedIPs: [String] = []
    public var endpoint: String?
}

public struct WGConfig: Equatable {
    public var addresses: [String] = []
    public var dns: [String] = []
    public var table: String?
    public var peers: [WGPeer] = []
    /// An [Interface] section has a PrivateKey (wg-quick needs one).
    public var hasPrivateKey = false

    public var allAllowedIPs: [String] { peers.flatMap { $0.allowedIPs } }
}

public enum ConfigError: Error, Equatable {
    case unknownSection(String, line: Int)
    case forbiddenKey(String, line: Int)
    case malformedLine(Int)
    case keyOutsideSection(Int)
}

private enum Section { case interface, peer }

private let interfaceKeys: Set<String> = ["privatekey", "address", "dns", "mtu", "listenport", "table"]
private let peerKeys: Set<String> = ["publickey", "presharedkey", "allowedips", "endpoint", "persistentkeepalive"]

private func splitList(_ value: String) -> [String] {
    value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

extension WGConfig {
    public static func parse(_ text: String) throws -> WGConfig {
        var config = WGConfig()
        var section: Section?
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, rawLine) in lines.enumerated() {
            let lineNo = index + 1
            var line = Substring(rawLine)
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[") {
                guard trimmed.hasSuffix("]") else { throw ConfigError.malformedLine(lineNo) }
                let name = String(trimmed.dropFirst().dropLast())
                switch name.lowercased() {
                case "interface": section = .interface
                case "peer":
                    section = .peer
                    config.peers.append(WGPeer())
                default: throw ConfigError.unknownSection(name, line: lineNo)
                }
                continue
            }

            guard let eq = trimmed.firstIndex(of: "=") else { throw ConfigError.malformedLine(lineNo) }
            let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key.isEmpty { throw ConfigError.malformedLine(lineNo) }
            guard let section else { throw ConfigError.keyOutsideSection(lineNo) }

            let lower = key.lowercased()
            switch section {
            case .interface:
                guard interfaceKeys.contains(lower) else { throw ConfigError.forbiddenKey(key, line: lineNo) }
                switch lower {
                case "address": config.addresses += splitList(value)
                case "dns": config.dns += splitList(value)
                case "table": config.table = value
                case "privatekey": config.hasPrivateKey = true
                default: break
                }
            case .peer:
                guard peerKeys.contains(lower) else { throw ConfigError.forbiddenKey(key, line: lineNo) }
                let i = config.peers.count - 1
                switch lower {
                case "allowedips": config.peers[i].allowedIPs += splitList(value)
                case "endpoint": config.peers[i].endpoint = value
                default: break
                }
            }
        }
        return config
    }
}
