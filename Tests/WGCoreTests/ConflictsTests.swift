import Testing
@testable import WGCore

private func cfg(addr: [String] = [], dns: [String] = [], table: String? = nil,
                 allowed: [String] = []) -> WGConfig {
    var c = WGConfig()
    c.addresses = addr
    c.dns = dns
    c.table = table
    c.peers = [WGPeer(allowedIPs: allowed, endpoint: nil)]
    return c
}

private func check(_ cand: WGConfig, active: [String: WGConfig] = [:],
                   official: [String]? = []) -> ConflictReport {
    ConflictChecker.check(candidate: cand, candidateName: "nouveau", active: active,
                          officialConnected: official)
}

@Test func noConflicts() {
    let r = check(cfg(addr: ["10.0.0.2/32"], dns: ["1.1.1.1"], allowed: ["10.0.0.0/24"]))
    #expect(r.blocking.isEmpty && r.warnings.isEmpty)
}

@Test(.fr) func dnsBlocks() {
    let r = check(cfg(dns: ["1.1.1.1"]), active: ["bureau": cfg(dns: ["9.9.9.9"])])
    #expect(r.blocking == ["DNS déjà fourni par « bureau » : un seul tunnel avec DNS à la fois."])
    #expect(check(cfg(dns: ["1.1.1.1"]), active: ["bureau": cfg()]).blocking.isEmpty)
}

@Test func dnsStillCountsWithTableOff() {
    let r = check(cfg(dns: ["1.1.1.1"], table: "OFF"), active: ["b": cfg(dns: ["9.9.9.9"], table: "off")])
    #expect(r.blocking.count == 1)
}

@Test(.fr) func defaultRouteBlocksSameFamily() {
    let v4 = check(cfg(allowed: ["0.0.0.0/0"]), active: ["bureau": cfg(allowed: ["0.0.0.0/0", "::/0"])])
    #expect(v4.blocking == ["Route par défaut (IPv4) déjà utilisée par « bureau »."])
    let v6 = check(cfg(allowed: ["::/0"]), active: ["bureau": cfg(allowed: ["10.0.0.0/8", "::/0"])])
    #expect(v6.blocking == ["Route par défaut (IPv6) déjà utilisée par « bureau »."])
    let both = check(cfg(allowed: ["0.0.0.0/0", "::/0"]), active: ["b": cfg(allowed: ["0.0.0.0/0", "::/0"])])
    #expect(both.blocking.count == 2)
}

@Test(.fr) func defaultRouteAcrossFamiliesIsWarning() {
    let r = check(cfg(allowed: ["0.0.0.0/0"]), active: ["bureau": cfg(allowed: ["::/0"])])
    #expect(r.blocking.isEmpty)
    #expect(r.warnings == ["Route par défaut IPv4 ici, IPv6 chez « bureau » : IPv4 passera par ce tunnel, IPv6 par l'autre."])
    let r2 = check(cfg(allowed: ["::/0"]), active: ["bureau": cfg(allowed: ["0.0.0.0/0"])])
    #expect(r2.blocking.isEmpty)
    #expect(r2.warnings == ["Route par défaut IPv6 ici, IPv4 chez « bureau » : IPv6 passera par ce tunnel, IPv4 par l'autre."])
    #expect(!(r.warnings + r2.warnings).contains { $0.contains("partagé") })
}

@Test func tableOffIgnoresRoutes() {
    // Candidate with Table = off: no default-route block, no overlap warning.
    let off = cfg(table: "off", allowed: ["0.0.0.0/0", "10.0.0.0/24"])
    let act = ["bureau": cfg(allowed: ["0.0.0.0/0", "10.0.0.0/24"])]
    #expect(check(off, active: act).blocking.isEmpty)
    #expect(check(off, active: act).warnings.isEmpty)
    // Same on the active side.
    let on = cfg(allowed: ["0.0.0.0/0", "10.0.0.0/24"])
    let actOff = ["bureau": cfg(table: "off", allowed: ["0.0.0.0/0", "10.0.0.0/24"])]
    let r = check(on, active: actOff)
    #expect(r.blocking.isEmpty && r.warnings.isEmpty)
}

@Test(.fr) func tableOffIsLowercaseOnly() {
    // darwin wg-quick compares `[[ $TABLE != off ]]` with case matching on:
    // "Off" or "OFF" install routes (or fail), so their routes still count.
    let act = ["bureau": cfg(allowed: ["0.0.0.0/0"])]
    for value in ["Off", "OFF"] {
        let r = check(cfg(table: value, allowed: ["0.0.0.0/0"]), active: act)
        #expect(r.blocking == ["Route par défaut (IPv4) déjà utilisée par « bureau »."], "Table = \(value)")
    }
}

@Test(.fr) func overlapWarns() {
    let r = check(cfg(allowed: ["10.0.0.0/24", "192.168.1.0/24"]),
                  active: ["bureau": cfg(allowed: ["10.0.0.5/32", "172.16.0.0/12"])])
    #expect(r.blocking.isEmpty)
    #expect(r.warnings.count == 1)
    #expect(r.warnings[0].contains("« bureau »"))
    #expect(r.warnings[0].contains("10.0.0.0/24"))
    #expect(r.warnings[0].contains("10.0.0.5/32"))
}

@Test func defaultRoutesExcludedFromOverlap() {
    let r = check(cfg(allowed: ["0.0.0.0/0"]), active: ["bureau": cfg(allowed: ["10.0.0.0/24"])])
    #expect(r.blocking.isEmpty && r.warnings.isEmpty)
}

@Test func sameHostAddressWarns() {
    let r = check(cfg(addr: ["10.0.0.2/32"]), active: ["bureau": cfg(addr: ["10.0.0.2/24"])])
    #expect(r.blocking.isEmpty)
    #expect(r.warnings.count == 1)
    #expect(r.warnings[0].contains("bureau") && r.warnings[0].contains("10.0.0.2"))
    let none = check(cfg(addr: ["10.0.0.2/32"]), active: ["bureau": cfg(addr: ["10.0.0.3/32"])])
    #expect(none.warnings.isEmpty)
    let v6 = check(cfg(addr: ["fd00::2/128"]), active: ["b": cfg(addr: ["fd00:0::2"])])
    #expect(v6.warnings.count == 1)
}

@Test(.fr) func officialConnectedWarns() {
    let r = check(cfg(), official: ["maison", "labo"])
    #expect(r.blocking.isEmpty)
    #expect(r.warnings.count == 1)
    #expect(r.warnings[0].contains("« maison »") && r.warnings[0].contains("« labo »"))
}

@Test func invalidEntriesDoNotCrash() {
    let r = check(cfg(addr: ["bogus"], allowed: ["nope", "::/0"]),
                  active: ["b": cfg(addr: ["bogus"], allowed: ["0.0.0.0/0", "zzz"])])
    #expect(r.blocking.isEmpty)
    #expect(r.warnings.count == 1)  // v6 default vs v4 default
}

@Test func activeEntryWithCandidateNameIsSkipped() {
    let r = ConflictChecker.check(candidate: cfg(dns: ["1.1.1.1"]), candidateName: "x",
                                  active: ["x": cfg(dns: ["1.1.1.1"])], officialConnected: [])
    #expect(r.blocking.isEmpty)
}

@Test(.fr) func failedOfficialCheckWarns() {
    let r = check(cfg(), official: nil)
    #expect(r.blocking.isEmpty)
    #expect(r.warnings == ["Impossible de vérifier l'app WireGuard officielle."])
}

// MARK: Active configs at up (fresh status, cached configs)

private struct ReadFailed: Error {}

@Test func activeConfigsWithoutStatusUseTheLastLoad() {
    let last = ["b": cfg(dns: ["1.1.1.1"])]
    var reads: [String] = []
    let r = ConflictChecker.activeConfigs(status: nil, cache: nil, lastLoad: last, excluding: "a") {
        reads.append($0); return cfg()
    }
    #expect(r == last)
    #expect(reads.isEmpty)
}

@Test func activeConfigsFollowFreshStatusAndUseTheCache() {
    let cache = ConfigCache(names: ["a", "b", "c"], configs: ["b": cfg(dns: ["1.1.1.1"]), "c": cfg()], unreadable: [])
    var reads: [String] = []
    // The last load saw c active; status now says b (and the candidate a).
    let status = [TunnelStatus(name: "b", interface: "utun4", rx: 0, tx: 0),
                  TunnelStatus(name: "a", interface: "utun5", rx: 0, tx: 0)]
    let r = ConflictChecker.activeConfigs(status: status, cache: cache, lastLoad: ["c": cfg()], excluding: "a") {
        reads.append($0); return cfg()
    }
    #expect(r == ["b": cfg(dns: ["1.1.1.1"])])
    #expect(reads.isEmpty)
}

@Test func activeConfigsReadWhatTheCacheLacks() {
    let cache = ConfigCache(names: ["a", "b"], configs: ["b": cfg()], unreadable: [])
    var reads: [String] = []
    let status = [TunnelStatus(name: "b", interface: "utun4", rx: 0, tx: 0),
                  TunnelStatus(name: "new", interface: "utun6", rx: 0, tx: 0),
                  TunnelStatus(name: "bad", interface: "utun7", rx: 0, tx: 0)]
    let r = ConflictChecker.activeConfigs(status: status, cache: cache, lastLoad: [:], excluding: "a") { name in
        reads.append(name)
        if name == "bad" { throw ReadFailed() }
        return cfg(dns: ["9.9.9.9"])
    }
    #expect(reads == ["new", "bad"])
    // An unreadable config cannot be checked: left out, as before.
    #expect(r == ["b": cfg(), "new": cfg(dns: ["9.9.9.9"])])
}
