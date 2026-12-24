import Testing
@testable import WGCore

private let full = """
[Interface]
PrivateKey = aaaa
Address = 10.0.0.2/32, fd00::2/128
DNS = 1.1.1.1, 9.9.9.9
MTU = 1420
ListenPort = 51820

[Peer]
PublicKey = bbbb
PresharedKey = cccc
AllowedIPs = 10.0.0.0/8, 192.168.1.0/24
Endpoint = vpn.example.com:51820
PersistentKeepalive = 25

[Peer]
PublicKey = dddd
AllowedIPs = ::/0
"""

@Test func parsesFullConfig() throws {
    let c = try WGConfig.parse(full)
    #expect(c.addresses == ["10.0.0.2/32", "fd00::2/128"])
    #expect(c.dns == ["1.1.1.1", "9.9.9.9"])
    #expect(c.table == nil)
    #expect(c.peers.count == 2)
    #expect(c.peers[0].endpoint == "vpn.example.com:51820")
    #expect(c.peers[1].endpoint == nil)
    #expect(c.allAllowedIPs == ["10.0.0.0/8", "192.168.1.0/24", "::/0"])
}

@Test func ignoresCommentsAndBlankLines() throws {
    let c = try WGConfig.parse("# top\n\n[Interface]\n# c\nAddress = 10.0.0.1/32 # inline\n\n")
    #expect(c.addresses == ["10.0.0.1/32"])
}

@Test func keyMatchingIsCaseAndSpaceInsensitive() throws {
    let c = try WGConfig.parse("[Interface]\nAddress=10.0.0.1/32\n[Peer]\nallowedips=10.0.0.0/8  # x\n")
    #expect(c.peers[0].allowedIPs == ["10.0.0.0/8"])
}

@Test func sectionHeaderIsCaseInsensitive() throws {
    let c = try WGConfig.parse("[INTERFACE]\nAddress = 10.0.0.1/32\n")
    #expect(c.addresses == ["10.0.0.1/32"])
}

@Test func rejectsPaddedSectionHeaders() {
    #expect(throws: ConfigError.unknownSection("interface ", line: 1)) {
        try WGConfig.parse("[interface ]\n")
    }
    #expect(throws: ConfigError.unknownSection(" Interface", line: 1)) {
        try WGConfig.parse("[ Interface]\n")
    }
}

@Test func rejectsPostUp() {
    #expect(throws: ConfigError.forbiddenKey("postup", line: 3)) {
        try WGConfig.parse("[Interface]\nAddress = 10.0.0.1/32\npostup = rm -rf /\n")
    }
}

@Test func rejectsSaveConfig() {
    #expect(throws: ConfigError.forbiddenKey("SaveConfig", line: 2)) {
        try WGConfig.parse("[Interface]\nSaveConfig = true\n")
    }
}

@Test func rejectsKeyInWrongSection() {
    #expect(throws: ConfigError.forbiddenKey("Endpoint", line: 2)) {
        try WGConfig.parse("[Interface]\nEndpoint = a:1\n")
    }
}

@Test func acceptsTableOff() throws {
    let c = try WGConfig.parse("[Interface]\nTable = off\n")
    #expect(c.table == "off")
}

@Test func rejectsUnknownSection() {
    #expect(throws: ConfigError.unknownSection("Foo", line: 1)) {
        try WGConfig.parse("[Foo]\n")
    }
}

@Test func rejectsKeyOutsideSection() {
    #expect(throws: ConfigError.keyOutsideSection(1)) {
        try WGConfig.parse("Address = 10.0.0.1/32\n")
    }
}

@Test func rejectsMalformedLine() {
    #expect(throws: ConfigError.malformedLine(2)) {
        try WGConfig.parse("[Interface]\nAddress\n")
    }
}

@Test func rejectsUppercasePostUp() {
    #expect(throws: ConfigError.forbiddenKey("POSTUP", line: 2)) {
        try WGConfig.parse("[Interface]\nPOSTUP = x\n")
    }
}

@Test(arguments: ["PreUp", "PreDown", "PostDown"])
func rejectsOtherHooks(key: String) {
    #expect(throws: ConfigError.forbiddenKey(key, line: 2)) {
        try WGConfig.parse("[Interface]\n\(key) = x\n")
    }
}

@Test func rejectsPostUpInPeer() {
    #expect(throws: ConfigError.forbiddenKey("PostUp", line: 2)) {
        try WGConfig.parse("[Peer]\nPostUp = x\n")
    }
}
