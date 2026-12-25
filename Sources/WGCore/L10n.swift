import Foundation

/// One translation of the app: the `<language>.lproj` folder of WGCore's
/// resources, and the locale whose plural rules its counts follow.
public struct Localization: @unchecked Sendable {
    public let language: String
    public let locale: Locale
    let bundle: Bundle
    /// Keys of Localizable.stringsdict: texts with a count.
    let pluralKeys: Set<String>

    /// Nil when there is no such translation.
    public init?(language: String) { self.init(language: language, resources: L10n.resources) }

    /// `language` matches its `.lproj` folder whatever the case: Xcode's SwiftPM
    /// writes zh-hans.lproj for zh-Hans.lproj. `language` is then the canonical code.
    init?(language: String, resources: Bundle) {
        let folder = resources.localizations.first { $0.caseInsensitiveCompare(language) == .orderedSame } ?? language
        guard let path = resources.path(forResource: folder, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        self.init(language: L10n.canonical(language), bundle: bundle)
    }

    private init(language: String, bundle: Bundle) {
        self.language = language
        self.locale = Locale(identifier: language)
        self.bundle = bundle
        let dict = bundle.path(forResource: "Localizable", ofType: "stringsdict").flatMap(NSDictionary.init(contentsOfFile:))
        pluralKeys = Set(dict?.allKeys.compactMap { $0 as? String } ?? [])
    }

    /// The translation macOS picks for the app from the user's languages (the
    /// app's Info.plist lists them in CFBundleLocalizations); English otherwise.
    public static let system = preferred(in: L10n.resources)

    /// With no translations at all (resources missing), English with no texts:
    /// the app shows the keys rather than crash.
    static func preferred(in resources: Bundle) -> Localization {
        let language = resources.preferredLocalizations.first ?? L10n.development
        return Localization(language: language, resources: resources)
            ?? Localization(language: L10n.development, resources: resources)
            ?? Localization(language: L10n.development, bundle: resources)
    }

    /// Localizable.strings as a table (for the completeness tests).
    var strings: [String: String] {
        guard let path = bundle.path(forResource: "Localizable", ofType: "strings") else { return [:] }
        return NSDictionary(contentsOfFile: path) as? [String: String] ?? [:]
    }

    /// Localizable.stringsdict: for each key, the forms (one, other…) of its count.
    var plurals: [String: [String: String]] {
        guard let path = bundle.path(forResource: "Localizable", ofType: "stringsdict"),
              let table = NSDictionary(contentsOfFile: path) as? [String: [String: Any]] else { return [:] }
        return table.mapValues { entry in
            var forms: [String: String] = [:]
            for (key, value) in entry where key != "NSStringLocalizedFormatKey" {
                guard let rule = value as? [String: String] else { continue }
                for (form, text) in rule where !form.hasPrefix("NSString") { forms[form] = text }
            }
            return forms
        }
    }
}

/// The app's texts, all in WGCore's resources: `<language>.lproj/Localizable.strings`
/// and, for texts with a count, `Localizable.stringsdict`. English is the
/// development language and the fallback.
public enum L10n {
    public static let development = "en"
    /// WGCore's resource bundle. Looked for first where the app keeps it
    /// (Contents/Resources) and where a test or command-line build puts it (next
    /// to the executable or the .xctest). Otherwise: in a debug build, SwiftPM's
    /// generated `Bundle.module`, whose other candidates depend on the toolchain
    /// (Xcode's bakes in the build folder); in a release build, the main bundle,
    /// so that a damaged app shows keys instead of crashing (`Bundle.module`
    /// calls fatalError when it finds nothing).
    static let resources: Bundle = {
        let own = Bundle(for: BundleFinder.self)
        if let found = resourceBundle(in: [
            Bundle.main.resourceURL, own.resourceURL, own.bundleURL.deletingLastPathComponent(),
            Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent(),
        ]) { return found }
        #if DEBUG
        return Bundle.module
        #else
        return Bundle.main
        #endif
    }()

    static let resourceBundleName = "WGMulti_WGCore.bundle"
    private final class BundleFinder {}

    /// The first `WGMulti_WGCore.bundle` in `folders`.
    static func resourceBundle(in folders: [URL?]) -> Bundle? {
        folders.lazy.compactMap { $0.flatMap { Bundle(url: $0.appendingPathComponent(resourceBundleName)) } }.first
    }

    /// The translations present, e.g. ["en", "fr"], as canonical codes ("zh-Hans").
    public static var languages: [String] { languages(in: resources) }

    static func languages(in resources: Bundle) -> [String] {
        resources.localizations.filter { $0 != "Base" }.map(canonical).sorted()
    }

    /// The canonical form of a language code: "zh-hans" → "zh-Hans".
    static func canonical(_ code: String) -> String { Locale.canonicalLanguageIdentifier(from: code) }

    /// The translation in use; tests pin one with `$current.withValue`.
    @TaskLocal public static var current: Localization = .system

    private static let english = Localization(language: development)
    private static let missing = "\u{0}missing\u{0}"

    /// The text of `key` in the current language (English when it has none, the key
    /// itself when no language has it), formatted with `args`. A text with a count
    /// takes the form (one, other…) the language's plural rules give; other numbers
    /// are written plainly (no grouping: « 65536 octets », as before translations).
    public static func tr(_ key: String, _ args: CVarArg...) -> String { tr(key, arguments: args) }

    public static func tr(_ key: String, arguments args: [CVarArg]) -> String {
        let loc = current
        var format = loc.bundle.localizedString(forKey: key, value: missing, table: nil)
        if format == missing {
            format = english?.bundle.localizedString(forKey: key, value: key, table: nil) ?? key
        }
        if args.isEmpty { return format }
        let plural = loc.pluralKeys.contains(key) || english?.pluralKeys.contains(key) == true
        return String(format: format, locale: plural ? loc.locale : nil, arguments: args)
    }

    /// A format argument: its position (1-based) and its type ("@", "lld"…).
    public struct Placeholder: Hashable, Sendable {
        public let position: Int
        public let type: String
        public init(position: Int, type: String) {
            self.position = position
            self.type = type
        }
    }

    /// "%%", or one format argument. Only object and number conversions count, and
    /// no space flag: in « 50 % sûr », "% s" would read a C string.
    private static let formatRegex = try! NSRegularExpression(
        pattern: #"%(?:%|(?:([0-9]+)\$)?[-+#0']*[0-9]*(?:\.[0-9]+)?(hh|h|ll|l|q|z|t|j|L)?([@dDiuUxXfFeEgG]))"#)

    /// True when a "%" is neither "%%" nor a known argument ("50 %", "%k"):
    /// String(format:) would misread it. "%#@n@" (a .stringsdict variable) is fine.
    public static func hasStrayPercent(_ format: String) -> Bool {
        var rest = formatRegex.stringByReplacingMatches(
            in: format, range: NSRange(location: 0, length: (format as NSString).length), withTemplate: "")
        rest = rest.replacingOccurrences(of: #"%#@[A-Za-z0-9_]+@"#, with: "", options: .regularExpression)
        return rest.contains("%")
    }

    /// The arguments a format string expects; "%%" is not one.
    public static func placeholders(_ format: String) -> Set<Placeholder> {
        let regex = formatRegex
        var result = Set<Placeholder>(), next = 1
        let ns = format as NSString
        for m in regex.matches(in: format, range: NSRange(location: 0, length: ns.length)) {
            guard m.range(at: 3).location != NSNotFound else { continue }  // "%%"
            let group = { (i: Int) in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            let position = Int(group(1)) ?? next
            next = position + 1
            result.insert(Placeholder(position: position, type: group(2) + group(3)))
        }
        return result
    }
}
