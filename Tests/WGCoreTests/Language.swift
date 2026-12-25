import Testing
@testable import WGCore

/// Pins the language of WGCore's messages for a test (or every test of a suite),
/// whatever the language of the Mac or of the CI runner.
struct LanguageTrait: TestTrait, SuiteTrait, TestScoping {
    let language: String
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        guard let localization = Localization(language: language) else {
            Issue.record("no \(language) translation")
            return
        }
        try await L10n.$current.withValue(localization) { try await function() }
    }
}

extension Trait where Self == LanguageTrait {
    static var fr: Self { LanguageTrait(language: "fr") }
    static var en: Self { LanguageTrait(language: "en") }
}

/// Runs `body` with WGCore's messages in `language`.
func inLanguage<T>(_ language: String, _ body: () throws -> T) rethrows -> T {
    guard let localization = Localization(language: language) else {
        Issue.record("no \(language) translation")
        return try body()
    }
    return try L10n.$current.withValue(localization, operation: body)
}
