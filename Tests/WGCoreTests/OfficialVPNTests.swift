import Foundation
import Testing
@testable import WGCore

private let base = """
Available network connection services in the current set (*=enabled):
* (Connected)      00000001-0000-4000-8000-000000000001 VPN (com.wireguard.macos) "maison"                         [VPN:com.wireguard.macos]
* (Disconnected)   00000002-0000-4000-8000-000000000002 PPP --> L2TP       "Café"                           [PPP:L2TP]
* (Disconnected)   00000003-0000-4000-8000-000000000003 VPN (com.wireguard.macos) "bureau"                            [VPN:com.wireguard.macos]
* (Disconnected)   00000004-0000-4000-8000-000000000004 VPN (com.wireguard.macos) "labo2"                          [VPN:com.wireguard.macos]
* (Disconnected)   00000005-0000-4000-8000-000000000005 VPN (org.example.vpn) "AutreVPN"                       [VPN:org.example.vpn]
* (Disconnected)   00000006-0000-4000-8000-000000000006 VPN (com.wireguard.macos) "labo"                           [VPN:com.wireguard.macos]
* (Disconnected)   00000007-0000-4000-8000-000000000007 VPN (com.wireguard.macos) "serveur"                           [VPN:com.wireguard.macos]
* (Disconnected)   00000008-0000-4000-8000-000000000008 PPP --> L2TP       "Studio"                         [PPP:L2TP]
* (Disconnected)   00000009-0000-4000-8000-000000000009 VPN (com.wireguard.macos) "tout le trafic"                       [VPN:com.wireguard.macos]

"""

@Test func officialConnectedOne() {
    #expect(OfficialVPN.connectedNames(scutilOutput: base) == ["maison"])
}

@Test func officialConnectedNameWithSpaces() {
    let out = base
        .replacingOccurrences(of: "(Connected)      00000001", with: "(Disconnected)   00000001")
        .replacingOccurrences(of: "(Disconnected)   00000009", with: "(Connected)      00000009")
    #expect(OfficialVPN.connectedNames(scutilOutput: out) == ["tout le trafic"])
}

@Test func officialIgnoresOtherTypesEvenWhenConnected() {
    let out = base
        .replacingOccurrences(of: "(Disconnected)   00000002", with: "(Connected)      00000002")
        .replacingOccurrences(of: "(Disconnected)   00000005", with: "(Connected)      00000005")
    #expect(OfficialVPN.connectedNames(scutilOutput: out) == ["maison"])
}

@Test func officialNoneConnected() {
    let out = base.replacingOccurrences(of: "(Connected)      00000001", with: "(Disconnected)   00000001")
    #expect(OfficialVPN.connectedNames(scutilOutput: out).isEmpty)
    #expect(OfficialVPN.connectedNames(scutilOutput: "").isEmpty)
}

@Test func officialNonAsciiName() {
    let out = base.replacingOccurrences(
        of: "(Disconnected)   00000003-0000-4000-8000-000000000003 VPN (com.wireguard.macos) \"bureau\"",
        with: "(Connected)      00000003-0000-4000-8000-000000000003 VPN (com.wireguard.macos) \"Café\"")
    #expect(OfficialVPN.connectedNames(scutilOutput: out) == ["maison", "Café"])
}

@Test func scutilPathIsExecutable() {
    #expect(FileManager.default.isExecutableFile(atPath: OfficialVPN.scutilPath))
}
