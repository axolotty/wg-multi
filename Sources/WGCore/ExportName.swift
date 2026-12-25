import Foundation

/// File name for an exported config: exactly one trailing ".conf" (any case kept),
/// appended when missing, repeated ones collapsed.
public func exportFileName(_ name: String) -> String {
    func hasConf(_ s: Substring) -> Bool { s.lowercased().hasSuffix(".conf") }
    var s = Substring(name)
    while hasConf(s), hasConf(s.dropLast(5)) { s = s.dropLast(5) }
    return hasConf(s) ? String(s) : String(s) + ".conf"
}
