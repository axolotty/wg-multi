import Foundation

public enum OfficialVPN {
    /// scutil lives in /usr/sbin on macOS; /usr/bin/scutil does not exist.
    public static let scutilPath = "/usr/sbin/scutil"

    /// Names of connected tunnels of the official WireGuard app, from `scutil --nc list`.
    /// Only lines with `(Connected)` and `VPN (com.wireguard.macos)` count; the name is the
    /// quoted text and may contain spaces or non-ASCII characters.
    public static func connectedNames(scutilOutput: String) -> [String] {
        var names: [String] = []
        for line in scutilOutput.split(whereSeparator: \.isNewline) {
            guard line.contains("(Connected)"), line.contains("VPN (com.wireguard.macos)"),
                  let open = line.firstIndex(of: "\"") else { continue }
            let rest = line[line.index(after: open)...]
            guard let close = rest.firstIndex(of: "\"") else { continue }
            names.append(String(rest[..<close]))
        }
        return names
    }
}
