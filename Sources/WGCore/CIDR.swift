import Foundation

/// An IPv4 or IPv6 address with a prefix length. A missing prefix means a host (/32 or /128).
public struct CIDR: Equatable, Sendable {
    public let isV6: Bool
    /// Address bytes as written (4 or 16), host bits not cleared.
    public let address: [UInt8]
    public let prefix: Int

    public init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let ip = String(parts[0])
        let v6 = ip.contains(":")
        guard let bytes = v6 ? CIDR.parseV6(ip) : CIDR.parseV4(ip) else { return nil }
        let maxPrefix = bytes.count * 8
        var prefix = maxPrefix
        if parts.count == 2 {
            let p = parts[1]
            guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let n = Int(p), n <= maxPrefix else { return nil }
            prefix = n
        }
        self.isV6 = v6
        self.address = bytes
        self.prefix = prefix
    }

    /// 0.0.0.0/0 or ::/0 (any prefix of length 0).
    public var isDefaultRoute: Bool { prefix == 0 }

    /// Same family, and the shorter prefix contains the other's network address.
    public func overlaps(_ other: CIDR) -> Bool {
        guard isV6 == other.isV6 else { return false }
        let bits = min(prefix, other.prefix)
        let full = bits / 8
        if full > 0 && Array(address[..<full]) != Array(other.address[..<full]) { return false }
        let rest = bits % 8
        if rest == 0 { return true }
        let mask = UInt8(truncatingIfNeeded: 0xFF << (8 - rest))
        return address[full] & mask == other.address[full] & mask
    }

    /// Address without the prefix, e.g. "10.0.0.2" (IPv6 in canonical expanded form).
    public var addressText: String {
        if !isV6 { return address.map(String.init).joined(separator: ".") }
        return stride(from: 0, to: 16, by: 2)
            .map { String(Int(address[$0]) << 8 | Int(address[$0 + 1]), radix: 16) }
            .joined(separator: ":")
    }

    /// "address/prefix" as used in messages.
    public var text: String { "\(addressText)/\(prefix)" }

    private static func parseV4(_ s: String) -> [UInt8]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        for p in parts {
            guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let n = UInt8(p) else { return nil }
            out.append(n)
        }
        return out
    }

    private static func groups(_ s: Substring) -> [UInt16]? {
        if s.isEmpty { return [] }
        var out: [UInt16] = []
        let items = s.split(separator: ":", omittingEmptySubsequences: false)
        for (i, item) in items.enumerated() {
            if item.contains(".") {  // embedded IPv4 tail, last group only
                guard i == items.count - 1, let v4 = parseV4(String(item)) else { return nil }
                out.append(UInt16(v4[0]) << 8 | UInt16(v4[1]))
                out.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
            } else {
                guard !item.isEmpty, item.count <= 4, item.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                      let n = UInt16(item, radix: 16) else { return nil }
                out.append(n)
            }
        }
        return out
    }

    private static func parseV6(_ s: String) -> [UInt8]? {
        let halves = s.components(separatedBy: "::")
        var words: [UInt16]
        switch halves.count {
        case 1:
            guard let g = groups(Substring(halves[0])), g.count == 8 else { return nil }
            words = g
        case 2:
            guard let head = groups(Substring(halves[0])), let tail = groups(Substring(halves[1])),
                  head.count + tail.count <= 7 else { return nil }
            words = head + Array(repeating: 0, count: 8 - head.count - tail.count) + tail
        default: return nil
        }
        return words.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }
}
