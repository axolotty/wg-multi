import Foundation

public struct ConflictReport: Equatable, Sendable {
    public var blocking: [String]
    public var warnings: [String]

    public init(blocking: [String] = [], warnings: [String] = []) {
        self.blocking = blocking
        self.warnings = warnings
    }
}

public enum ConflictChecker {
    /// Checks a tunnel about to go up against the active ones.
    ///
    /// Blocking:
    /// - DNS: the candidate and an active tunnel both set DNS (counts even with `Table = off`).
    /// - Default route: 0.0.0.0/0 or ::/0 in any peer's AllowedIPs counts as a default route,
    ///   per family. Blocks when candidate and active tunnel both have one in the same family.
    ///   A v4 default on one side and a v6 default on the other is only a warning.
    ///
    /// Warnings: overlapping AllowedIPs (default routes excluded), same host address,
    /// and connected tunnels of the official WireGuard app (nil `officialConnected` means
    /// the check failed, which is also a warning).
    ///
    /// `Table = off` (case-insensitive) installs no routes, so that tunnel's AllowedIPs are
    /// ignored for the default-route rule and the overlaps, on both sides.
    public static func check(candidate: WGConfig, candidateName: String,
                             active: [String: WGConfig], officialConnected: [String]?) -> ConflictReport {
        var report = ConflictReport()
        let mine = routes(candidate)
        let myAddresses = hostAddresses(candidate)

        for name in active.keys.sorted() where name != candidateName {
            let other = active[name]!
            let theirs = routes(other)

            if !candidate.dns.isEmpty && !other.dns.isEmpty {
                report.blocking.append("DNS déjà fourni par « \(name) » : un seul tunnel avec DNS à la fois.")
            }

            let myV4 = mine.contains { $0.isDefaultRoute && !$0.isV6 }
            let myV6 = mine.contains { $0.isDefaultRoute && $0.isV6 }
            let theirV4 = theirs.contains { $0.isDefaultRoute && !$0.isV6 }
            let theirV6 = theirs.contains { $0.isDefaultRoute && $0.isV6 }
            if myV4 && theirV4 {
                report.blocking.append("Route par défaut (IPv4) déjà utilisée par « \(name) ».")
            }
            if myV6 && theirV6 {
                report.blocking.append("Route par défaut (IPv6) déjà utilisée par « \(name) ».")
            }
            if (myV4 && !theirV4 && theirV6 && !myV6) || (myV6 && !theirV6 && theirV4 && !myV4) {
                let (here, there) = myV4 ? ("IPv4", "IPv6") : ("IPv6", "IPv4")
                // wg-quick installs only the default route of each family it is given.
                report.warnings.append(
                    "Route par défaut \(here) ici, \(there) chez « \(name) » : "
                        + "\(here) passera par ce tunnel, \(there) par l'autre.")
            }

            var pairs: [String] = []
            for a in mine where !a.isDefaultRoute {
                for b in theirs where !b.isDefaultRoute && a.overlaps(b) {
                    let pair = "\(a.text) et \(b.text)"
                    if !pairs.contains(pair) { pairs.append(pair) }
                }
            }
            if !pairs.isEmpty {
                report.warnings.append(
                    "AllowedIPs qui se chevauchent avec « \(name) » : " + pairs.joined(separator: ", ") + ".")
            }

            let shared = myAddresses.filter { hostAddresses(other).contains($0) }
            if !shared.isEmpty {
                report.warnings.append(
                    "Même adresse que « \(name) » : " + shared.joined(separator: ", ") + ".")
            }
        }

        if let officialConnected {
            if !officialConnected.isEmpty {
                let list = officialConnected.map { "« \($0) »" }.joined(separator: ", ")
                report.warnings.append("Tunnel actif dans l'app WireGuard officielle : \(list).")
            }
        } else {
            report.warnings.append("Impossible de vérifier l'app WireGuard officielle.")
        }
        return report
    }

    /// Parsed AllowedIPs, empty when the tunnel installs no routes (`Table = off`,
    /// lowercase only, as darwin wg-quick compares it).
    private static func routes(_ config: WGConfig) -> [CIDR] {
        if config.table == "off" { return [] }
        return config.allAllowedIPs.compactMap { CIDR($0) }
    }

    /// Interface addresses compared by IP, ignoring the prefix length.
    private static func hostAddresses(_ config: WGConfig) -> [String] {
        config.addresses.compactMap { CIDR($0)?.addressText }
    }
}
