import Testing
@testable import WGCore

@Test func cidrParsesV4() {
    let c = CIDR("10.0.0.2/24")
    #expect(c != nil)
    #expect(c?.isV6 == false)
    #expect(c?.prefix == 24)
    #expect(CIDR("10.0.0.2")?.prefix == 32)
    #expect(CIDR("0.0.0.0/0")?.isDefaultRoute == true)
    #expect(CIDR("10.0.0.0/8")?.isDefaultRoute == false)
}

@Test func cidrParsesV6() {
    #expect(CIDR("::/0")?.isDefaultRoute == true)
    #expect(CIDR("::/0")?.isV6 == true)
    #expect(CIDR("fd00::2/128")?.prefix == 128)
    #expect(CIDR("fd00::2")?.prefix == 128)
    #expect(CIDR("2001:db8:0:0:0:0:0:1/64") != nil)
    #expect(CIDR("::ffff:192.168.1.1/128") != nil)
    #expect(CIDR("fd00::2")?.address == CIDR("fd00:0:0:0:0:0:0:2")?.address)
}

@Test func cidrRejectsInvalid() {
    for bad in ["", "abc", "10.0.0", "10.0.0.256", "10.0.0.1.1", "10.0.0.1/33", "10.0.0.1/",
                "10.0.0.1/-1", "10.0.0.1/a", "::/129", "1::2::3", "12345::1", "fd00:::1",
                "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7", "::g", "10.0.0.1/24/8", " 10.0.0.1", "+1.0.0.1"] {
        #expect(CIDR(bad) == nil, "should reject \(bad)")
    }
}

@Test func cidrOverlapV4() {
    let a = CIDR("10.0.0.0/24")!
    #expect(a.overlaps(CIDR("10.0.0.5/32")!))
    #expect(CIDR("10.0.0.5/32")!.overlaps(a))
    #expect(a.overlaps(CIDR("10.0.0.0/8")!))
    #expect(!a.overlaps(CIDR("10.0.1.0/24")!))
    #expect(a.overlaps(CIDR("10.0.0.9/24")!))
    #expect(!CIDR("192.168.0.0/16")!.overlaps(CIDR("192.169.0.1/32")!))
}

@Test func cidrOverlapV6AndMixed() {
    #expect(CIDR("fd00::/64")!.overlaps(CIDR("fd00::5/128")!))
    #expect(!CIDR("fd00::/64")!.overlaps(CIDR("fd01::/64")!))
    // Different families never overlap, even for default routes.
    #expect(!CIDR("0.0.0.0/0")!.overlaps(CIDR("::/0")!))
    #expect(!CIDR("::/0")!.overlaps(CIDR("10.0.0.1/32")!))
    #expect(!CIDR("::ffff:10.0.0.1/128")!.overlaps(CIDR("10.0.0.1/32")!))
}
