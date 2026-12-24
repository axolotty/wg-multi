import Foundation

/// A config to import: `label` names it in messages (file path or tunnel name),
/// `wantedName` is the tunnel name before correction.
public struct ImportCandidate: Equatable, Sendable {
    public let label: String
    public let wantedName: String
    public let content: Data

    public init(label: String, wantedName: String, content: Data) {
        self.label = label
        self.wantedName = wantedName
        self.content = content
    }

    /// A collected file: the tunnel name is the file name without `.conf`.
    public init(file: CollectedConf) {
        self.init(label: file.path, wantedName: Importer.tunnelName(fromFileName: file.fileName),
                  content: file.content)
    }
}

/// What will be imported, the corrected names and what is left out.
public struct ImportPlan: Equatable, Sendable {
    public struct Rename: Equatable, Sendable {
        public let from: String
        public let to: String
    }

    public var items: [ImportItem] = []
    public var renamed: [Rename] = []
    public var skipped: [SkippedFile] = []

    public init() {}
}

extension Importer {
    /// Names each valid candidate (free among `existing` and the batch); invalid ones
    /// are skipped, and so are the last ones when the admin command would be too large.
    public static func plan(_ candidates: [ImportCandidate], existing: Set<String>) throws -> ImportPlan {
        var plan = ImportPlan()
        var taken = existing
        for c in candidates {
            let name = suggestedName(for: c.wantedName, taken: taken)
            do { try validate(name: name, content: c.content) } catch {
                plan.skipped.append(SkippedFile(path: c.label, reason: (error as? ImportError)?.message ?? "Fichier invalide."))
                continue
            }
            guard plan.items.count < maxBatch else {
                plan.skipped.append(SkippedFile(path: c.label, reason: ImportError.tooManyItems.message))
                continue
            }
            taken.insert(name)
            plan.items.append(ImportItem(originalName: c.label, name: name, content: c.content))
            if name != c.wantedName { plan.renamed.append(.init(from: c.label, to: name)) }
        }
        let fit = try fitBatch(plan.items)
        let dropped = Set(fit.overflow.map(\.originalName))
        plan.items = fit.kept
        plan.renamed.removeAll { dropped.contains($0.from) }
        plan.skipped += fit.overflow.map { SkippedFile(path: $0.originalName, reason: ImportError.batchTooLarge.message) }
        return plan
    }
}
