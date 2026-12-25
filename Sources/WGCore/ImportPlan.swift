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
    /// are skipped, and so are those beyond `maxBatch`.
    public static func plan(_ candidates: [ImportCandidate], existing: Set<String>) -> ImportPlan {
        var plan = ImportPlan()
        var taken = existing
        for c in candidates {
            let name = suggestedName(for: c.wantedName, taken: taken)
            do { try validate(name: name, content: c.content) } catch {
                plan.skipped.append(SkippedFile(path: c.label, reason: (error as? ImportError)?.message ?? L10n.tr("import.skip.invalid")))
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
        return plan
    }
}
