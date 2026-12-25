import Testing
@testable import WGCore

@Test func exportNameKeepsSingleExtension() {
    #expect(exportFileName("a.conf") == "a.conf")
    #expect(exportFileName("wgmtest-3.conf") == "wgmtest-3.conf")
}

@Test func exportNameAppendsMissingExtension() {
    #expect(exportFileName("a") == "a.conf")
    #expect(exportFileName("a.txt") == "a.txt.conf")
}

@Test func exportNameCollapsesRepeatedExtension() {
    #expect(exportFileName("a.conf.conf") == "a.conf")
    #expect(exportFileName("a.conf.conf.conf") == "a.conf")
    #expect(exportFileName("a.CONF.conf") == "a.CONF")
}

@Test func exportNameKeepsUppercaseExtension() {
    #expect(exportFileName("A.CONF") == "A.CONF")
    #expect(exportFileName("a.Conf") == "a.Conf")
}
