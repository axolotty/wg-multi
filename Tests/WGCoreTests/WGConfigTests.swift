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

// The helper (bash 3.2) cuts a line at a NUL where wg-quick (bash 5) keeps
// what follows: control characters are refused, as the helper refuses them.
@Test(arguments: [
    "[Interface]\n\u{0}PostUp = x\n",
    "[Interface]\nPrivateKey = k\u{0}PostUp = x\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{1}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{8}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{B}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{C}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{E}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{1B}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{1F}\n",
    "[Interface]\nAddress = 10.0.0.1/32\u{7F}\n",
    "[Interface]\n# comment \u{0}\n",
])
func rejectsControlCharacters(text: String) {
    #expect(throws: ConfigError.controlCharacter(line: 2)) { try WGConfig.parse(text) }
}

@Test func rejectsACarriageReturnInsideALine() {
    #expect(throws: ConfigError.controlCharacter(line: 2)) {
        try WGConfig.parse("[Interface]\nPrivateKey = k\rPostUp = x\n")
    }
}

@Test func rejectsAFileOfNULsOnly() {
    #expect(throws: ConfigError.controlCharacter(line: 1)) { try WGConfig.parse("\u{0}\u{0}\u{0}") }
}

@Test func rejectsANULAsTheLastCharacter() {
    #expect(throws: ConfigError.controlCharacter(line: 2)) { try WGConfig.parse("[Interface]\nPrivateKey = k\u{0}") }
}

// Old Mac line endings: a lone CR is no line break for the helper, so the
// whole file is one line with a CR inside it.
@Test func rejectsLoneCRLineEndings() {
    #expect(throws: ConfigError.controlCharacter(line: 1)) {
        try WGConfig.parse("[Interface]\rPrivateKey = k\rAddress = 10.0.0.1/32\r")
    }
}

@Test func acceptsTabsAndUTF8Comments() throws {
    let c = try WGConfig.parse("# café \u{2028} ✓\n[Interface]\n\tAddress\t=\t10.0.0.1/32\t# clé\n")
    #expect(c.addresses == ["10.0.0.1/32"])
}

// Lines split as in the helper: on LF only, a CR before it is trimmed.
@Test func crlfLinesAreNumberedAsInTheHelper() throws {
    let c = try WGConfig.parse("[Interface]\r\nAddress = 10.0.0.1/32 \r\n\r\nPrivateKey = k\r\n")
    #expect(c.addresses == ["10.0.0.1/32"])
    #expect(c.hasPrivateKey)
    #expect(throws: ConfigError.forbiddenKey("PostUp", line: 3)) {
        try WGConfig.parse("[Interface]\r\n\r\nPostUp = x\r\n")
    }
}

@Test func unicodeLineSeparatorsDoNotSplitLines() throws {
    // The helper sees one comment line; so does the parser.
    let c = try WGConfig.parse("[Interface]\n# a\u{2028}PostUp = x\u{85}DNS = 1.1.1.1\nAddress = 10.0.0.1/32\n")
    #expect(c.dns.isEmpty)
    #expect(c.addresses == ["10.0.0.1/32"])
}

@Test func commentMarkFollowedByACombiningMarkStillStartsAComment() throws {
    let c = try WGConfig.parse("[Interface]\nAddress = 10.0.0.1/32 #\u{301} PostUp = x\n")
    #expect(c.addresses == ["10.0.0.1/32"])
}

@Test func keysAreComparedInASCIIOnly() {
    // "K" (Kelvin sign) lowercases to "k" in Unicode, not in the helper.
    #expect(throws: ConfigError.forbiddenKey("Private\u{212A}ey", line: 2)) {
        try WGConfig.parse("[Interface]\nPrivate\u{212A}ey = k\n")
    }
}

// wg-quick word-splits some values unquoted: glob characters are refused.
@Test(arguments: [
    "[Interface]\nAddress = 10.0.0.*/32\n",
    "[Interface]\nDNS = 10.0.0.?\n",
    "[Interface]\nAddress = [0-9]\n",
    "[Interface]\nMTU = *\u{301}\n",
    "[Peer]\nAllowedIPs = 10.*\n",
    "[Peer]\nEndpoint = h*:1\n",
    "[Interface]\nAddress = +(etc|usr)\n",
    "[Interface]\nDNS = @(tmp|var)\n",
    "[Interface]\nAddress = !(x)\n",
    "[Interface]\nTable = )\n",
    "[Peer]\nEndpoint = @(a|b):1\n",
])
func rejectsGlobCharactersInValues(text: String) {
    #expect(throws: ConfigError.forbiddenCharacter(line: 2)) { try WGConfig.parse(text) }
}

@Test func acceptsAnIPv6EndpointInBrackets() throws {
    let c = try WGConfig.parse("[Peer]\nEndpoint = [2001:db8::1]:51820\n")
    #expect(c.peers[0].endpoint == "[2001:db8::1]:51820")
}

// wg-quick splits Address and DNS on commas and on whitespace
// (${value//,/ } unquoted); AllowedIPs goes to wg, which does not.
@Test func addressAndDNSSplitOnCommasAndWhitespace() throws {
    let c = try WGConfig.parse("""
    [Interface]
    Address = 10.0.0.1/32 10.0.0.2/32,\tfd00::1/128 ,, 10.0.0.3/32
    DNS = 1.1.1.1\t9.9.9.9 example.com
    [Peer]
    AllowedIPs = 10.0.0.0/8, 192.168.0.0/16
    """)
    #expect(c.addresses == ["10.0.0.1/32", "10.0.0.2/32", "fd00::1/128", "10.0.0.3/32"])
    #expect(c.dns == ["1.1.1.1", "9.9.9.9", "example.com"])
    #expect(c.peers[0].allowedIPs == ["10.0.0.0/8", "192.168.0.0/16"])
}

// A UTF-8 byte order mark: the helper refuses it (line 1 is not a section for
// bash), so the app refuses it too, with its own message.
@Test func rejectsAByteOrderMark() {
    #expect(throws: ConfigError.byteOrderMark) { try WGConfig.parse("\u{FEFF}[Interface]\nPrivateKey = k\n") }
}

// wg-quick passes Address, DNS and AllowedIPs words to ifconfig, route and
// networksetup: a word starting with "-" would be an option there.
@Test(arguments: [
    "Address = -alias",
    "Address = 10.0.0.2/32, -6",
    "Address = 10.0.0.2/32 -x",
    "DNS = 1.1.1.1,-x",
    "DNS = 1.1.1.1\t-x",
])
func rejectsInterfaceWordsStartingWithADash(line: String) {
    #expect(throws: ConfigError.leadingDash(line: 3)) {
        try WGConfig.parse("[Interface]\nPrivateKey = k\n\(line)\n")
    }
}

@Test(arguments: ["AllowedIPs = -x", "AllowedIPs = 0.0.0.0/0, -x", "AllowedIPs = 0.0.0.0/0 -x"])
func rejectsAllowedIPsStartingWithADash(line: String) {
    #expect(throws: ConfigError.leadingDash(line: 4)) {
        try WGConfig.parse("[Interface]\nPrivateKey = k\n[Peer]\n\(line)\n")
    }
}

@Test func acceptsADashInsideAWordAndInOtherKeys() throws {
    let c = try WGConfig.parse("[Interface]\nPrivateKey = -k\nAddress = fd00::1-2/128\n[Peer]\nPublicKey = -p\nEndpoint = vpn-1.example.com:51820\n")
    #expect(c.addresses == ["fd00::1-2/128"])
}

@Test(.fr) func leadingDashMessage() {
    #expect(ImportError.invalidConfig(.leadingDash(line: 3)).message == "Ligne 3 : valeur commençant par « - » interdite.")
}
