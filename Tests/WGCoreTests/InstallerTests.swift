import Testing
@testable import WGCore

@Test func installCommandPlainPaths() {
    let s = Installer.installCommand(
        user: "val", helperSource: "/A/helper", toolsSource: "/A/tools", installScript: "/A/install.sh")
    #expect(s == #"do shell script "/bin/bash -p '/A/install.sh' 'val' '/A/helper' '/A/tools'" with administrator privileges"#)
}

@Test func installCommandEscapesShellAndAppleScript() {
    let s = Installer.installCommand(
        user: "val",
        helperSource: #"/tmp/it's "q"\b/helper"#,
        toolsSource: "/tmp/t",
        installScript: "/Applications/WG multi.app/Contents/Resources/install.sh")
    let want = #"do shell script "/bin/bash -p '/Applications/WG multi.app/Contents/Resources/install.sh' 'val' '/tmp/it'\\''s \"q\"\\b/helper' '/tmp/t'" with administrator privileges"#
    #expect(s == want)
}

@Test func installCommandPassesTheAppVersion() {
    let s = Installer.installCommand(
        user: "val", helperSource: "/A/helper", toolsSource: "/A/tools", installScript: "/A/install.sh",
        appVersion: SemVer("1.2.3"))
    #expect(s == #"do shell script "/bin/bash -p '/A/install.sh' 'val' '/A/helper' '/A/tools' '1.2.3'" with administrator privileges"#)
}
