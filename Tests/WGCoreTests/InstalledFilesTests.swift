import Foundation
import Testing
@testable import WGCore

private let v123 = SemVer("1.2.3")
private let v124 = SemVer("1.2.4")

@Test func sameFilesAreCurrentWhateverTheVersions() {
    #expect(InstalledFiles.state(differing: [], installedVersion: v123, appVersion: v123) == .current)
    #expect(InstalledFiles.state(differing: [], installedVersion: nil, appVersion: v124) == .current)
}

@Test func differingFilesWithTheSameVersionMeanAModifiedApp() {
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: v123, appVersion: SemVer("1.2.3"))
        == .modified)
}

@Test func differingFilesAfterAGenuineUpdateAreOutdated() {
    #expect(InstalledFiles.state(differing: ["helper", "wg"], installedVersion: v123, appVersion: v124) == .outdated)
}

@Test func differingFilesFromAnUnstampedInstallAreOutdated() {
    // Installed by a version that wrote no stamp (v0.1.0): this app is newer.
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: nil, appVersion: v123) == .outdated)
}

@Test func anAppThatIsNotNewerThanTheInstallIsModified() {
    // Semantic order, not text: 1.2.10 is newer than 1.2.9.
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: SemVer("1.2.9"),
                                 appVersion: SemVer("1.2.10")) == .outdated)
    // An older app (a downgrade, or an old copy rewritten) is not an update.
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: v124, appVersion: v123) == .modified)
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: SemVer("1.10.0"),
                                 appVersion: SemVer("1.9.9")) == .modified)
    // Unknown or 0.0.0 is never newer.
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: v123, appVersion: nil) == .modified)
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: v123, appVersion: SemVer("0.0.0")) == .modified)
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: nil, appVersion: nil) == .modified)
    #expect(InstalledFiles.state(differing: ["helper"], installedVersion: nil, appVersion: SemVer("0.0.0")) == .modified)
}

@Test func theInstallerIsComparedToo() {
    #expect(InstalledFiles.comparedFiles(installDir: "/i", helper: "/a/helper", installScript: "/a/install.sh",
                                         tools: "/a/tools", toolNames: ["wg"])
        == (installed: ["helper": "/i/helper", "install.sh": "/i/install.sh", "wg": "/i/bin/wg"],
            bundled: ["helper": "/a/helper", "install.sh": "/a/install.sh", "wg": "/a/tools/wg"]))
}

@Test func stampIsOneVersionLine() {
    #expect(InstalledFiles.stampVersion(Data("1.2.3\n".utf8)) == v123)
    #expect(InstalledFiles.stampVersion(Data("1.2.3".utf8)) == v123)
    #expect(InstalledFiles.stampVersion(nil) == nil)
    #expect(InstalledFiles.stampVersion(Data()) == nil)
    #expect(InstalledFiles.stampVersion(Data("1.2.3\n\n".utf8)) == nil)
    #expect(InstalledFiles.stampVersion(Data(" 1.2.3\n".utf8)) == nil)
    #expect(InstalledFiles.stampVersion(Data("1.2\n".utf8)) == nil)
    #expect(InstalledFiles.stampVersion(Data((String(repeating: "1", count: 100) + ".0.0\n").utf8)) == nil)
}

@Test func stampIsReadFromTheInstallDir() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-stamp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(InstalledFiles.installedVersion(installDir: dir.path) == nil)
    try Data("1.2.4\n".utf8).write(to: dir.appendingPathComponent("app-version"))
    #expect(InstalledFiles.installedVersion(installDir: dir.path) == v124)
}

@Test(.fr) func modifiedPromptRepeatsTheWarningAndDefaultsToCancel() {
    let p = InstalledFiles.modifiedPrompt
    #expect(p.text == "Les fichiers de WG-Multi ont été modifiés depuis l'installation de l'assistant. Réinstalle WG-Multi depuis la page officielle avant de mettre à jour l'assistant.")
    #expect(p.title == "Fichiers de WG-Multi modifiés")
    #expect(p.buttons == ["Annuler", "Mettre à jour quand même…"])
    #expect(InstalledFiles.menuItem(.modified) == "Fichiers de WG-Multi modifiés…")
    #expect(InstalledFiles.menuItem(.outdated) == "Mettre à jour l'assistant… (mot de passe administrateur)")
    #expect(InstalledFiles.menuItem(.current) == nil)
    // Only the explicit second button updates; Return and Escape cancel.
    #expect(!InstalledFiles.confirmsUpdate(button: 0))
    #expect(InstalledFiles.confirmsUpdate(button: 1))
    #expect(!InstalledFiles.confirmsUpdate(button: 2))
}
