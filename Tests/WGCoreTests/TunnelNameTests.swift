import Testing
@testable import WGCore

@Test func validTunnelNames() {
    #expect(isValidTunnelName("home"))
    #expect(isValidTunnelName("a_b=c+d.e-f"))
    #expect(isValidTunnelName("123456789012345"))
}

@Test func invalidTunnelNames() {
    #expect(!isValidTunnelName(".hidden"))
    #expect(!isValidTunnelName("1234567890123456"))
    #expect(!isValidTunnelName("a b"))
    #expect(!isValidTunnelName("../x"))
    #expect(!isValidTunnelName("a/b"))
    #expect(!isValidTunnelName(""))
    #expect(!isValidTunnelName("a\n"))
}
