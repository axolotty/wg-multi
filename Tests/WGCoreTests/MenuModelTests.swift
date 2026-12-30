import Foundation
import Testing
@testable import WGCore

private final class ScriptedRunner: CommandRunner, @unchecked Sendable {
    var results: [String: (status: Int32, out: String, err: String)] = [:]
    var fallback: (status: Int32, out: String, err: String) = (0, "", "")
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        results[args.dropFirst(2).joined(separator: " ")] ?? fallback
    }
}

private func client(_ r: ScriptedRunner, installed: Bool = true) -> HelperClient {
    HelperClient(runner: r, helperPath: "/x/helper", fileExists: { _ in installed })
}

@Test(.fr) func byteFormatFrenchUnits() {
    #expect(MenuModel.formatBytes(0) == "0 o")
    #expect(MenuModel.formatBytes(999) == "999 o")
    #expect(MenuModel.formatBytes(1000) == "1,0 Ko")
    #expect(MenuModel.formatBytes(1_500_000) == "1,5 Mo")
    #expect(MenuModel.formatBytes(1_000_000_000) == "1,0 Go")
    #expect(MenuModel.formatBytes(UInt64.max).hasSuffix(" To"))
}

@Test(.fr) func labelActiveShowsTraffic() {
    let row = TunnelRow(name: "home", address: "10.0.0.2/32", active: true, rx: 1_500_000, tx: 0)
    #expect(row.label == "● home  10.0.0.2/32  ↓1,5 Mo ↑0 o")
}

@Test func labelInactiveHasNoTraffic() {
    let row = TunnelRow(name: "work", address: "10.1.0.2/24", active: false, rx: 0, tx: 0)
    #expect(row.label == "○ work  10.1.0.2/24")
}

@Test func labelWithoutAddress() {
    let row = TunnelRow(name: "work", address: nil, active: false, rx: 0, tx: 0)
    #expect(row.label == "○ work")
}

@Test func rowsMergeStatusAndMissingMeansInactive() {
    let rows = MenuModel.rows(
        names: ["home", "work"],
        addresses: ["home": "10.0.0.2/32"],
        status: [TunnelStatus(name: "home", interface: "utun4", rx: 5, tx: 7)])
    #expect(rows == [
        TunnelRow(name: "home", address: "10.0.0.2/32", active: true, rx: 5, tx: 7),
        TunnelRow(name: "work", address: nil, active: false, rx: 0, tx: 0),
    ])
}

@Test func iconFollowsActiveRows() {
    let off = TunnelRow(name: "a", address: nil, active: false, rx: 0, tx: 0)
    let on = TunnelRow(name: "b", address: nil, active: true, rx: 0, tx: 0)
    #expect(MenuModel.iconName(rows: []) == "shield")
    #expect(MenuModel.iconName(rows: [off]) == "shield")
    #expect(MenuModel.iconName(rows: [off, on]) == "checkmark.shield.fill")
}

@Test func setupMapping() {
    #expect(MenuModel.setup(for: nil) == .ok)
    #expect(MenuModel.setup(for: HelperError.notInstalled) == .helperMissing)
    #expect(MenuModel.setup(for: HelperError.untrustedInstall) == .untrusted)
    #expect(MenuModel.setup(for: HelperError.failed("x")) == .ok)
}

@Test func errorTextMapping() {
    #expect(MenuModel.errorText(for: HelperError.notInstalled) == nil)
    #expect(MenuModel.errorText(for: HelperError.untrustedInstall) != nil)
    #expect(MenuModel.errorText(for: HelperError.failed("boum")) == "boum")
}

@Test func loadBuildsRows() {
    let r = ScriptedRunner()
    r.results["list"] = (0, "home\nwork\n", "")
    r.results["show home"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n", "")
    r.results["show work"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.1.0.2/24, fd00::2/64\n", "")
    r.results["status"] = (0, "home\tutun4\t10\t20\n", "")
    let s = MenuModel.load(client: client(r))
    #expect(s.error == nil)
    #expect(s.setup == .ok)
    #expect(s.rows == [
        TunnelRow(name: "home", address: "10.0.0.2/32", active: true, rx: 10, tx: 20),
        TunnelRow(name: "work", address: "10.1.0.2/24", active: false, rx: 0, tx: 0),
    ])
}

@Test func loadWithUnreadableConfigKeepsAllRows() {
    let r = ScriptedRunner()
    r.results["list"] = (0, "home\nwork\n", "")
    r.results["show home"] = (1, "", "boom")
    r.results["show work"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.1.0.2/24\n", "")
    r.results["status"] = (0, "home\tutun4\t10\t20\n", "")
    let s = MenuModel.load(client: client(r))
    #expect(s.rows == [
        TunnelRow(name: "home", address: nil, active: true, rx: 10, tx: 20),
        TunnelRow(name: "work", address: "10.1.0.2/24", active: false, rx: 0, tx: 0),
    ])
    #expect(s.setup == .ok)
    #expect(s.error?.contains("home") == true)
}

@Test func loadWithMissingHelper() {
    let s = MenuModel.load(client: client(ScriptedRunner(), installed: false))
    #expect(s.setup == .helperMissing)
    #expect(s.rows.isEmpty)
    #expect(s.error == nil)
}

@Test func loadWithFailureKeepsSetupOk() {
    let r = ScriptedRunner()
    r.results["list"] = (1, "", "oups")
    let s = MenuModel.load(client: client(r))
    #expect(s.setup == .ok)
    #expect(s.error == "oups")
}

@Test func installResourcesFromBundle() {
    let base = URL(fileURLWithPath: "/App/Contents/Resources")
    let res = MenuModel.installResources(resourceURL: base)
    #expect(res?.helper == "/App/Contents/Resources/helper")
    #expect(res?.installScript == "/App/Contents/Resources/install.sh")
    #expect(res?.tools == "/App/Contents/Resources/tools")
    #expect(MenuModel.installResources(resourceURL: nil) == nil)
}

@Test func loadKeepsConfigsOfActiveTunnels() {
    let r = ScriptedRunner()
    r.results["list"] = (0, "home\nwork\n", "")
    r.results["show home"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\nDNS = 1.1.1.1\n", "")
    r.results["show work"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.1.0.2/24\n", "")
    r.results["status"] = (0, "home\tutun4\t10\t20\n", "")
    let s = MenuModel.load(client: client(r))
    #expect(Array(s.activeConfigs.keys) == ["home"])
    #expect(s.activeConfigs["home"]?.dns == ["1.1.1.1"])
}

// MARK: Config cache (polling reads `show` only when needed)

private final class CountingRunner: CommandRunner, @unchecked Sendable {
    var results: [String: (status: Int32, out: String, err: String)] = [:]
    var calls: [String] = []
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        let key = args.dropFirst(2).joined(separator: " ")
        calls.append(key)
        return results[key] ?? (0, "", "")
    }
    var shows: [String] { calls.filter { $0.hasPrefix("show ") } }
}

private func counting() -> CountingRunner {
    let r = CountingRunner()
    r.results["list"] = (0, "home\nwork\n", "")
    r.results["show home"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\nDNS = 1.1.1.1\n", "")
    r.results["show work"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.1.0.2/24\n", "")
    r.results["status"] = (0, "home\tutun4\t10\t20\n", "")
    return r
}

private func countingClient(_ r: CountingRunner) -> HelperClient {
    HelperClient(runner: r, helperPath: "/x/helper", fileExists: { _ in true })
}

@Test func loadWithoutCacheReadsEveryConfig() {
    let r = counting()
    let s = MenuModel.load(client: countingClient(r), reusing: nil)
    #expect(r.shows == ["show home", "show work"])
    #expect(s.configCache?.names == ["home", "work"])
}

@Test func loadReusesConfigsWhileNamesAreUnchanged() {
    let r = counting()
    let first = MenuModel.load(client: countingClient(r), reusing: nil)
    r.calls = []
    r.results["status"] = (0, "work\tutun5\t1\t2\n", "")
    let s = MenuModel.load(client: countingClient(r), reusing: first.configCache)
    #expect(r.calls == ["list", "status"])
    #expect(s.rows == [
        TunnelRow(name: "home", address: "10.0.0.2/32", active: false, rx: 0, tx: 0),
        TunnelRow(name: "work", address: "10.1.0.2/24", active: true, rx: 1, tx: 2),
    ])
    // Conflict checks: the configs of the tunnels active now, from the cache.
    #expect(Array(s.activeConfigs.keys) == ["work"])
    #expect(s.configCache == first.configCache)
}

@Test func loadReadsConfigsAgainWhenNamesChange() {
    let r = counting()
    let first = MenuModel.load(client: countingClient(r), reusing: nil)
    r.calls = []
    r.results["list"] = (0, "home\nnew\n", "")
    r.results["show new"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.2.0.2/32\n", "")
    let s = MenuModel.load(client: countingClient(r), reusing: first.configCache)
    #expect(r.shows == ["show home", "show new"])
    #expect(s.rows.map(\.address) == ["10.0.0.2/32", "10.2.0.2/32"])
    #expect(s.configCache?.names == ["home", "new"])
}

@Test(.fr) func loadRetriesOnlyUnreadableConfigsFromTheCache() {
    let r = counting()
    r.results["show home"] = (1, "", "boom")
    let first = MenuModel.load(client: countingClient(r), reusing: nil)
    #expect(first.error?.contains("home") == true)
    r.calls = []
    let second = MenuModel.load(client: countingClient(r), reusing: first.configCache)
    #expect(r.shows == ["show home"])
    #expect(second.error?.contains("home") == true)
    r.calls = []
    r.results["show home"] = (0, "[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n", "")
    let third = MenuModel.load(client: countingClient(r), reusing: second.configCache)
    #expect(r.shows == ["show home"])
    #expect(third.error == nil)
    #expect(third.rows.first?.address == "10.0.0.2/32")
    r.calls = []
    _ = MenuModel.load(client: countingClient(r), reusing: third.configCache)
    #expect(r.shows.isEmpty)
}

@Test func failedLoadHasNoCache() {
    let r = counting()
    r.results["list"] = (1, "", "oups")
    #expect(MenuModel.load(client: countingClient(r), reusing: nil).configCache == nil)
}

@Test(.fr) func timeoutTextsAndLimits() {
    #expect(MenuModel.refreshLimit == 15)
    #expect(MenuModel.upDownLimit == 45)
    #expect(MenuModel.refreshTimedOutText == "L'assistant ne répond pas : l'état affiché n'est peut-être plus à jour.")
    #expect(MenuModel.upDownTimedOutText("home")
        == "« home » est toujours en cours après 45 secondes. Le prochain rafraîchissement montrera son état réel.")
}
