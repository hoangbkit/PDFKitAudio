import Foundation

/// Reading preferences, separate from classification and paragraph evidence.
/// Excluding a kind never authorizes a join across it. Including confirmed
/// running matter keeps it in spoken source order and prevents crossing it.
public struct PdfReadingPolicy: Hashable, Codable, Sendable {
    public var includesFootnotes: Bool
    public var includesCaptions: Bool
    public var includesTables: Bool
    public var includesRunningMatter: Bool
    /// Explicit kind-level choices take precedence over the preset. Uncertain
    /// content remains readable unless a caller deliberately overrides it.
    public var overrides: [PdfElementKind: PdfReadingDisposition]

    public init(includesFootnotes: Bool = false, includesCaptions: Bool = true,
                includesTables: Bool = true, includesRunningMatter: Bool = false,
                overrides: [PdfElementKind: PdfReadingDisposition] = [:]) {
        self.includesFootnotes = includesFootnotes
        self.includesCaptions = includesCaptions
        self.includesTables = includesTables
        self.includesRunningMatter = includesRunningMatter
        self.overrides = overrides
    }

    public static let listening = PdfReadingPolicy()
    public static let includeAll = PdfReadingPolicy(includesFootnotes: true, includesRunningMatter: true)

    func decision(kind: PdfElementKind, evidence: PdfReadingEvidence) -> PdfReadingDecision {
        if let disposition = overrides[kind] {
            return .init(disposition: disposition, evidence: evidence, reason: .userOverride)
        }
        if evidence == .confirmedPagination || evidence == .confirmedRunningMatter {
            return .init(disposition: includesRunningMatter ? .read : .skip, evidence: evidence,
                reason: includesRunningMatter ? .userOverride : .skipRunningMatter)
        }
        let included: Bool
        switch kind {
        case .footnote: included = includesFootnotes
        case .caption: included = includesCaptions
        case .table: included = includesTables
        default: return .init(disposition: .read, evidence: evidence, reason: .includeByDefault)
        }
        return .init(disposition: included ? .read : .skip, evidence: evidence,
            reason: kind == .footnote || !included ? .optionalContent : .includeByDefault)
    }
}
