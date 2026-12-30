import AppKit
import Foundation
import WGCore

/// Checks GitHub for a newer release (automatically), and installs it only
/// when the user clicks, after checking our Ed25519 signature.
@MainActor
final class Updater: ObservableObject {
    struct Available: Equatable {
        let version: SemVer
        let zipURL: URL
        let sigURL: URL
    }

    @Published private(set) var available: Available?
    @Published private(set) var working = false

    /// Set by the app. A user action starts / failed / has an informational outcome.
    var onBegin: @MainActor () -> Void = {}
    var onFailure: @MainActor (String) -> Void = { _ in }
    var onInfo: @MainActor (String) -> Void = { _ in }
    /// Set by the app: waits for the tunnel ups and downs in flight before the
    /// relaunch quits; false when the user chose to stay.
    var beforeRelaunch: @MainActor () async -> Bool = { true }
    /// The relaunch did not happen after `beforeRelaunch` returned true.
    var relaunchAborted: @MainActor () -> Void = {}

    private static let latestURL = URL(string: "https://api.github.com/repos/axolotty/wg-multi/releases/latest")!
    private static let lastCheckKey = "lastUpdateCheck"
    private static let interval: TimeInterval = 24 * 60 * 60

    private var loop: Task<Void, Never>?

    /// Version of the running app; nil outside a packaged app.
    static var currentVersion: SemVer? {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(SemVer.init)
    }

    /// Checks now, then whenever 24 h have passed since the last check.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.check(userInitiated: false)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
                let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
                if Date().timeIntervalSince(last) >= Self.interval {
                    await self?.check(userInitiated: false)
                }
            }
        }
    }

    // MARK: Check

    nonisolated static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }

    func check(userInitiated: Bool) async {
        guard !working else { return }
        if userInitiated { onBegin() }
        guard let current = Self.currentVersion else {
            if userInitiated { onFailure(L10n.tr("update.unknown_version")) }
            return
        }
        working = true
        defer { working = false }
        var request = URLRequest(url: Self.latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("WG-Multi", forHTTPHeaderField: "User-Agent")
        let data: Data
        let status: Int
        do {
            let (d, response) = try await Self.session().data(for: request)
            data = d
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            if userInitiated { onFailure(L10n.tr("update.check_failed_network")) }
            return
        }
        UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        if status == 404 {  // no release published yet
            available = nil
            if userInitiated { onInfo(L10n.tr("update.up_to_date", current.description)) }
            return
        }
        guard status == 200, let release = try? ReleaseInfo.parse(json: data) else {
            if userInitiated { onFailure(L10n.tr("update.check_failed")) }
            return
        }
        if UpdatePolicy.isOffered(latest: release.version, current: current) {
            available = Available(version: release.version, zipURL: release.zipURL, sigURL: release.sigURL)
        } else {
            available = nil
            if userInitiated { onInfo(L10n.tr("update.up_to_date", current.description)) }
        }
    }

    // MARK: Install

    /// Downloads, verifies and installs `available`, then relaunches. Any
    /// failure leaves the installed app untouched.
    func install() {
        guard !working, let update = available, let current = Self.currentVersion else { return }
        working = true
        onBegin()
        let appURL = Bundle.main.bundleURL
        Task {
            let outcome: Result<URL, UpdateInstall.UpdateFailure> = await Task.detached {
                switch await UpdateInstall.download(update, appURL: appURL) {
                case .failure(let f): return .failure(f)
                case .success(let files):
                    return UpdateInstall.replace(appURL: appURL, update: update, current: current, files: files)
                }
            }.value
            switch outcome {
            case .success(let installed):
                guard await beforeRelaunch() else {
                    working = false
                    available = nil
                    onFailure(L10n.tr("update.installed_relaunch"))
                    return
                }
                if !Self.relaunch(installed) {
                    relaunchAborted()
                    working = false
                    available = nil
                    onFailure(L10n.tr("update.installed_relaunch"))
                }
            case .failure(let f):
                working = false
                onFailure(f.message)
            }
        }
    }

    /// Opens the new app once this process has exited; false if that cannot start.
    private static func relaunch(_ app: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = Relaunch.shellArguments(appPath: app.path,
                                              pid: ProcessInfo.processInfo.processIdentifier)
        do { try p.run() } catch { return false }
        NSApp.terminate(nil)
        return true
    }
}

/// Download, checks and swap, off the main actor.
enum UpdateInstall {
    enum UpdateFailure: Error {
        case notWritable, download, signature, archive, bundle(BundleRejection), codesign, replace

        var message: String {
            switch self {
            case .notWritable:
                return L10n.tr("update.not_writable")
            case .download: return L10n.tr("update.download_failed")
            case .signature: return L10n.tr("update.bad_signature")
            case .archive: return L10n.tr("update.bad_archive")
            case .bundle(let r): return r.message
            case .codesign: return L10n.tr("update.bad_codesign")
            case .replace: return L10n.tr("update.replace_failed")
            }
        }
    }

    /// Fresh temporary directory holding the downloaded zip, already verified.
    struct Downloaded: Sendable {
        let workDir: URL
        let zip: URL
        /// SHA-256 of the bytes whose signature was verified.
        let sha256: String
    }

    private static let maxZipBytes = 200 * 1024 * 1024
    private static let maxSigBytes = 1024

    static func download(_ update: Updater.Available, appURL: URL) async -> Result<Downloaded, UpdateFailure> {
        let folder = appURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: folder.path), fm.isWritableFile(atPath: appURL.path) else {
            return .failure(.notWritable)
        }
        // On the app's volume, so replaceItemAt can move the new app in place.
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: appURL, create: true)
        else { return .failure(.notWritable) }
        func fail(_ f: UpdateFailure) -> Result<Downloaded, UpdateFailure> {
            try? fm.removeItem(at: work)
            return .failure(f)
        }
        let session = Updater.session()
        guard let zip = await fetch(update.zipURL, session: session, max: maxZipBytes),
              let sig = await fetch(update.sigURL, session: session, max: maxSigBytes)
        else { return fail(.download) }
        guard let sigText = String(data: sig, encoding: .utf8),
              UpdateVerifier.verify(data: zip, signatureBase64: sigText, publicKeyBase64: UpdateKey.publicKeyBase64)
        else { return fail(.signature) }
        let zipFile = work.appendingPathComponent("update.zip")
        do { try zip.write(to: zipFile, options: .withoutOverwriting) } catch { return fail(.download) }
        return .success(Downloaded(workDir: work, zip: zipFile, sha256: FileDigest.sha256(data: zip)))
    }

    private static func fetch(_ url: URL, session: URLSession, max: Int) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue("WG-Multi", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= max
        else { return nil }
        return data
    }

    /// Blocking: extracts, checks and swaps the app. Returns the installed app.
    static func replace(appURL: URL, update: Updater.Available, current: SemVer,
                        files: Downloaded) -> Result<URL, UpdateFailure> {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: files.workDir) }
        let out = files.workDir.appendingPathComponent("extracted")
        do { try fm.createDirectory(at: out, withIntermediateDirectories: false) } catch { return .failure(.archive) }
        let runner = ProcessRunner()
        // The verified bytes went through a file: it must still hold them.
        guard FileDigest.matches(path: files.zip.path, sha256: files.sha256) else { return .failure(.signature) }
        guard runner.run("/usr/bin/ditto", ["-x", "-k", files.zip.path, out.path], stdin: nil).status == 0,
              let entries = try? fm.contentsOfDirectory(atPath: out.path),
              entries == ["WG-Multi.app"]
        else { return .failure(.archive) }
        let newApp = out.appendingPathComponent("WG-Multi.app")
        guard let values = try? newApp.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true
        else { return .failure(.archive) }

        let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        do {
            try UpdatePolicy.checkBundle(bundleID: info?["CFBundleIdentifier"] as? String,
                                         version: info?["CFBundleShortVersionString"] as? String,
                                         releaseVersion: update.version, current: current)
        } catch let r as BundleRejection {
            return .failure(.bundle(r))
        } catch {
            return .failure(.bundle(.wrongBundleID))
        }

        guard runner.run("/usr/bin/codesign", ["--verify", "--strict", newApp.path], stdin: nil).status == 0
        else { return .failure(.codesign) }

        do {
            let installed = try fm.replaceItemAt(appURL, withItemAt: newApp, backupItemName: nil,
                                              options: .usingNewMetadataOnly)
            return .success(installed ?? appURL)
        } catch {
            return .failure(.replace)
        }
    }
}
