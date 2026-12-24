import Foundation

public func isValidTunnelName(_ name: String) -> Bool {
    guard !name.hasPrefix(".") else { return false }
    return name.range(of: "^[a-zA-Z0-9_=+.-]{1,15}$", options: .regularExpression) != nil
}
