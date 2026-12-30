import Foundation

public enum SetupState: Equatable, Sendable {
    case ok, helperMissing, untrusted, toolsMissing
}

public struct TunnelRow: Equatable, Identifiable, Sendable {
    public let name: String
    public let address: String?
    public let active: Bool
    public let rx: UInt64
    public let tx: UInt64
    public var id: String { name }

    public init(name: String, address: String?, active: Bool, rx: UInt64, tx: UInt64) {
        self.name = name
        self.address = address
        self.active = active
        self.rx = rx
        self.tx = tx
    }

    /// "● nom  adresse  ↓x ↑y" when active, "○ nom  adresse" otherwise.
    public var label: String {
        var text = (active ? "●" : "○") + " " + name
        if let address { text += "  " + address }
        if active { text += "  ↓\(MenuModel.formatBytes(rx)) ↑\(MenuModel.formatBytes(tx))" }
        return text
    }
}

public struct InstallResources: Equatable, Sendable {
    public let helper: String
    public let installScript: String
    public let tools: String
}

public struct MenuSnapshot: Equatable, Sendable {
    public var rows: [TunnelRow]
    public var setup: SetupState
    public var error: String?
    /// Configs of the tunnels active at load time, for conflict checks at up.
    public var activeConfigs: [String: WGConfig] = [:]
    /// Configs read by this load, for the next one (nil when the load failed).
    public var configCache: ConfigCache?
}

/// The configs `show` gave for a list of names. Polling reuses them while the
/// list stays the same, so that a tick costs `list` and `status` only.
public struct ConfigCache: Equatable, Sendable {
    public let names: [String]
    public let configs: [String: WGConfig]
    /// Names whose `show` failed: read again by every load.
    public let unreadable: [String]
}

public enum MenuModel {
    /// Base 1000: no decimals for bytes, one decimal from kilobytes up (« 1,5 Ko »,
    /// "1.5 KB").
    public static func formatBytes(_ n: UInt64) -> String {
        if n < 1000 { return L10n.tr("bytes.b", Int(n)) }
        let units = ["bytes.kb", "bytes.mb", "bytes.gb", "bytes.tb"]
        var tenths = n / 100  // value in tenths of the first unit (Ko)
        var i = 0
        while tenths >= 10_000 && i < units.count - 1 { tenths /= 1000; i += 1 }
        return L10n.tr(units[i], Int(tenths / 10), Int(tenths % 10))
    }

    public static func rows(names: [String], addresses: [String: String],
                            status: [TunnelStatus]) -> [TunnelRow] {
        let byName = Dictionary(status.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return names.map { name in
            let s = byName[name]
            return TunnelRow(name: name, address: addresses[name],
                             active: s != nil, rx: s?.rx ?? 0, tx: s?.tx ?? 0)
        }
    }

    /// `waiting`: Quit or an update's relaunch waits for operations to end.
    public static func iconName(rows: [TunnelRow], waiting: Bool = false) -> String {
        if waiting { return "hourglass" }
        return rows.contains { $0.active } ? "checkmark.shield.fill" : "shield"
    }

    public static func setup(for error: Error?) -> SetupState {
        switch error as? HelperError {
        case .notInstalled?: return .helperMissing
        case .untrustedInstall?: return .untrusted
        default: return .ok
        }
    }

    /// Text for the top of the menu; setup problems get their own menu item.
    public static func errorText(for error: Error) -> String? {
        switch error as? HelperError {
        case .notInstalled?: return nil
        case .untrustedInstall?:
            return L10n.tr("setup.untrusted")
        case .failed(let message)?: return HelperMessages.localized(message)
        case nil: return error.localizedDescription
        }
    }

    /// Blocking: runs helper commands. Never call on the main thread.
    /// `list` and `status` every time; `show` for every name when `cache` is nil
    /// or was made for another list of names, else only for the names whose
    /// `show` failed last time.
    public static func load(client: HelperClient, reusing cache: ConfigCache? = nil) -> MenuSnapshot {
        do {
            let names = try client.list()
            let status = try client.status()
            let reuse = cache?.names == names ? cache : nil
            var configs = reuse?.configs ?? [:]
            var unreadable: [String] = []
            for name in names where reuse == nil || reuse?.unreadable.contains(name) == true {
                do { configs[name] = try client.config(name) } catch { unreadable.append(name) }
            }
            var addresses: [String: String] = [:]
            for (name, config) in configs {
                if let first = config.addresses.first { addresses[name] = first }
            }
            let activeNames = Set(status.map(\.name))
            let activeConfigs = configs.filter { activeNames.contains($0.key) }
            let note = unreadable.isEmpty ? nil
                : L10n.tr("client.unreadable_config", unreadable.joined(separator: ", "))
            return MenuSnapshot(rows: rows(names: names, addresses: addresses, status: status),
                                setup: .ok, error: note, activeConfigs: activeConfigs,
                                configCache: ConfigCache(names: names, configs: configs, unreadable: unreadable))
        } catch {
            return MenuSnapshot(rows: [], setup: setup(for: error), error: errorText(for: error))
        }
    }

    /// Seconds a load (list, status, show) may take before its result is dropped.
    public static let refreshLimit = 15.0
    /// Seconds an up or down may take (wg-quick may wait on DNS for an Endpoint).
    public static let upDownLimit = 45.0

    /// The load did not answer within `refreshLimit`.
    public static var refreshTimedOutText: String { L10n.tr("refresh.timed_out") }

    /// The up or down of `name` did not answer within `upDownLimit`.
    public static func upDownTimedOutText(_ name: String) -> String { L10n.tr("toggle.timed_out", name) }

    public static func installResources(resourceURL: URL?) -> InstallResources? {
        guard let base = resourceURL else { return nil }
        return InstallResources(
            helper: base.appendingPathComponent("helper").path,
            installScript: base.appendingPathComponent("install.sh").path,
            tools: base.appendingPathComponent("tools").path)
    }
}
