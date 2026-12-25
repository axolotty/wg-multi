import Foundation
import Testing
@testable import WGCore

private let la = "com.apple.LocalAuthentication"
private let osStatus = NSOSStatusErrorDomain

private func classify(_ domain: String, _ code: Int, changed: Bool = false) -> TouchIDError {
    TouchIDFailure.classify(domain: domain, code: code, message: "boom", stateChanged: changed)
}

@Test func cancelsAreQuiet() {
    for code in [-2, -4, -9] { #expect(classify(la, code) == .cancelled) }
    #expect(classify(osStatus, -128) == .cancelled)
    // Even with changed fingerprints: the user said no, nothing more.
    #expect(classify(osStatus, -128, changed: true) == .cancelled)
}

@Test func fallbackIsThePassword() {
    #expect(classify(la, -3) == .fallback)
}

@Test(.fr) func unavailableBiometryIsExplained() {
    for code in [-5, -6, -7, -8, -12, -13] {
        guard case .unavailable(let m) = classify(la, code) else {
            Issue.record("code \(code)")
            continue
        }
        #expect(!m.isEmpty)
    }
    guard case .unavailable(let m) = classify(la, -8) else { return }
    #expect(m.contains("verrouillé"))
}

@Test(.fr) func aSecondPromptIsAFailureNotAnInvalidation() {
    // interactionNotAllowed: LA -1004, Security -25308.
    for (d, c) in [(la, -1004), (osStatus, -25308)] {
        guard case .failed(let m) = classify(d, c) else {
            Issue.record("\(d) \(c)")
            continue
        }
        #expect(m.contains("empreinte"))
    }
}

@Test(.fr) func unknownErrorsOfferThePasswordAndKeepTheKey() {
    #expect(classify("CryptoKit.CryptoKitError", 3) == .failed("boom"))
    #expect(classify(osStatus, -25300) == .failed("boom"))
    #expect(TouchIDFailure.classify(domain: "x", code: 1, message: "", stateChanged: false)
        == .failed("Signature Touch ID impossible."))
    #expect(classify(la, -1) == .failed("Empreinte non reconnue."))
}

@Test func onlyAChangedDomainStateMeansInvalidated() {
    #expect(classify("CryptoKit.CryptoKitError", 3, changed: true) == .invalidated)
    #expect(classify(osStatus, -25300, changed: true) == .invalidated)
}

@Test func domainStateComparison() {
    let a = Data([1, 2]), b = Data([3])
    #expect(TouchIDFailure.stateChanged(stored: a, current: b))
    #expect(!TouchIDFailure.stateChanged(stored: a, current: a))
    // Unknown on either side is not evidence.
    #expect(!TouchIDFailure.stateChanged(stored: nil, current: b))
    #expect(!TouchIDFailure.stateChanged(stored: a, current: nil))
    #expect(!TouchIDFailure.stateChanged(stored: Data(), current: b))
}
