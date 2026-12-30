import Foundation

public struct WGPeer: Equatable, Sendable {
    public var allowedIPs: [String] = []
    public var endpoint: String?
}

public struct WGConfig: Equatable, Sendable {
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
    /// A control character other than tab (and CR before LF).
    case controlCharacter(line: Int)
    /// A glob character (`*`, `?`, `[`) or a parenthesis (extglob) in a value.
    case forbiddenCharacter(line: Int)
    /// The text starts with a UTF-8 byte order mark (U+FEFF).
    case byteOrderMark
    /// A word of Address, DNS or AllowedIPs starts with "-".
    case leadingDash(line: Int)
}

private enum Section { case interface, peer }

private let interfaceKeys: Set<String> = ["privatekey", "address", "dns", "mtu", "listenport", "table"]
private let peerKeys: Set<String> = ["publickey", "presharedkey", "allowedips", "endpoint", "persistentkeepalive"]

private func splitList(_ value: String) -> [String] {
    value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// Address and DNS as wg-quick reads them: commas become spaces, then the
/// unquoted value is split on IFS (space, tab, newline).
private func splitWords(_ value: String) -> [String] {
    value.unicodeScalars.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" })
        .map { String(Substring($0)) }
}

// The parser reads text the way the helper does (bash, LC_ALL=C): by Unicode
// scalar rather than by Character (a combining mark never hides a "#" or an
// "="), lines split on LF only, ASCII-only trimming and lowercasing. What
// the app accepts is then what the helper accepts.

/// Control characters the helper refuses: all but tab, LF and CR.
private func isForbiddenControl(_ c: Unicode.Scalar) -> Bool {
    (c.value < 0x20 && c != "\t" && c != "\n" && c != "\r") || c.value == 0x7F
}

/// bash's [:space:] in the C locale.
private let asciiSpace = CharacterSet(charactersIn: " \t\n\r\u{0B}\u{0C}")

private func asciiTrim(_ s: Substring.UnicodeScalarView) -> Substring.UnicodeScalarView {
    var start = s.startIndex, end = s.endIndex
    while start < end, asciiSpace.contains(s[start]) { start = s.index(after: start) }
    while end > start, asciiSpace.contains(s[s.index(before: end)]) { end = s.index(before: end) }
    return s[start..<end]
}

private func asciiLower(_ s: Substring.UnicodeScalarView) -> String {
    var out = String.UnicodeScalarView()
    for c in s { out.append(("A"..."Z").contains(c) ? Unicode.Scalar(c.value + 32)! : c) }
    return String(out)
}

private func scalarText(_ s: Substring.UnicodeScalarView) -> String { String(Substring(s)) }

extension WGConfig {
    public static func parse(_ text: String) throws -> WGConfig {
        var config = WGConfig()
        var section: Section?
        let scalars = Substring(text).unicodeScalars
        // The helper reads bytes: a BOM would glue itself to the first line.
        if scalars.first == "\u{FEFF}" { throw ConfigError.byteOrderMark }
        if let bad = scalars.firstIndex(where: isForbiddenControl) {
            throw ConfigError.controlCharacter(line: scalars[..<bad].filter { $0 == "\n" }.count + 1)
        }
        let lines = scalars.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, rawLine) in lines.enumerated() {
            let lineNo = index + 1
            var line = rawLine
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let trimmed = asciiTrim(line)
            if trimmed.isEmpty { continue }
            // A CR is accepted at the end of a line (CRLF files) only.
            if trimmed.contains("\r") { throw ConfigError.controlCharacter(line: lineNo) }

            if trimmed.first == "[" {
                guard trimmed.last == "]" else { throw ConfigError.malformedLine(lineNo) }
                let name = trimmed.dropFirst().dropLast()
                switch asciiLower(name) {
                case "interface": section = .interface
                case "peer":
                    section = .peer
                    config.peers.append(WGPeer())
                default: throw ConfigError.unknownSection(scalarText(name), line: lineNo)
                }
                continue
            }

            guard let eq = trimmed.firstIndex(of: "=") else { throw ConfigError.malformedLine(lineNo) }
            let keyScalars = asciiTrim(trimmed[..<eq])
            let key = scalarText(keyScalars)
            let valueScalars = asciiTrim(trimmed[trimmed.index(after: eq)...])
            let value = scalarText(valueScalars)
            if key.isEmpty { throw ConfigError.malformedLine(lineNo) }
            guard let section else { throw ConfigError.keyOutsideSection(lineNo) }

            let lower = asciiLower(keyScalars)
            switch section {
            case .interface:
                guard interfaceKeys.contains(lower) else { throw ConfigError.forbiddenKey(key, line: lineNo) }
            case .peer:
                guard peerKeys.contains(lower) else { throw ConfigError.forbiddenKey(key, line: lineNo) }
            }
            // wg-quick word-splits some values unquoted (Address, DNS): a glob
            // character would be expanded, and with extglob on so would +(…),
            // @(…) and !(…). Endpoint is never split, and an IPv6 endpoint is
            // written "[address]:port".
            if valueScalars.contains(where: {
                $0 == "*" || $0 == "?" || $0 == "(" || $0 == ")" || ($0 == "[" && lower != "endpoint")
            }) {
                throw ConfigError.forbiddenCharacter(line: lineNo)
            }
            // wg-quick hands these words to ifconfig, route and networksetup:
            // one starting with "-" would be read as an option.
            if ["address", "dns", "allowedips"].contains(lower), splitWords(value).contains(where: { $0.hasPrefix("-") }) {
                throw ConfigError.leadingDash(line: lineNo)
            }
            switch section {
            case .interface:
                switch lower {
                case "address": config.addresses += splitWords(value)
                case "dns": config.dns += splitWords(value)
                case "table": config.table = value
                case "privatekey": config.hasPrivateKey = true
                default: break
                }
            case .peer:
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
