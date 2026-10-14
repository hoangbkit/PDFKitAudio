import Foundation

/// A reading choice, independent of semantic type and synthesis chunk size.
public enum PdfReadingDisposition: String, Hashable, Codable, Sendable {
    case read, skip
}

/// Classification evidence, not a numerical probability or a reading preference.
/// A provisional heading/list guess alone cannot establish running matter.
public enum PdfReadingEvidence: String, Hashable, Codable, Sendable {
    case supportedContent, confirmedPagination, confirmedRunningMatter, uncertainContent
}

/// Why a policy chose its disposition. Evidence is retained independently so a
/// caller can include a confirmed footer or exclude optional content explicitly.
public enum PdfReadingPolicyReason: String, Hashable, Codable, Sendable {
    case includeByDefault, skipRunningMatter, optionalContent, userOverride
}

public struct PdfReadingDecision: Hashable, Codable, Sendable {
    public let disposition: PdfReadingDisposition
    public let evidence: PdfReadingEvidence
    public let reason: PdfReadingPolicyReason

    public init(disposition: PdfReadingDisposition, evidence: PdfReadingEvidence,
                reason: PdfReadingPolicyReason) {
        self.disposition = disposition
        self.evidence = evidence
        self.reason = reason
    }
}

public enum PdfReadingError: Error, Equatable, Sendable {
    case invalidSourceElementIDs
    case invalidSourceMapping
    case unsupportedSchemaVersion(Int)
}

/// One logical reading block or one retained omission. `element` owns the text,
/// semantic kind, boundary decisions and UTF-16 source/output attribution.
///
/// A reconstructed paragraph can refer to several original semantic elements.
/// Splitting a mixed element can produce multiple items referring to the same
/// source ID; their source spans identify the individual occurrences. IDs are
/// references into the input semantic document, not a substitute for spans.
public struct PdfReadingItem: Hashable, Codable, Sendable {
    public let element: PdfSemanticElement
    public let sourceElementIDs: [String]
    public let decision: PdfReadingDecision

    public init(element: PdfSemanticElement, sourceElementIDs: [String],
                decision: PdfReadingDecision) throws {
        guard !sourceElementIDs.isEmpty,
              sourceElementIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              Set(sourceElementIDs).count == sourceElementIDs.count else {
            throw PdfReadingError.invalidSourceElementIDs
        }
        self.element = element
        self.sourceElementIDs = sourceElementIDs
        self.decision = decision
    }

    private enum CodingKeys: String, CodingKey { case element, sourceElementIDs, decision }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(element: values.decode(PdfSemanticElement.self, forKey: .element),
            sourceElementIDs: values.decode([String].self, forKey: .sourceElementIDs),
            decision: values.decode(PdfReadingDecision.self, forKey: .decision))
    }
}

/// Derived reading view produced by `PdfBook.readingResult(policy:)`.
/// Constructing/decoding a result does not classify, normalize or join text.
///
/// Items are supplied in accepted source order, anchored at their first source
/// occurrence. A paragraph spanning a skipped footer appears once, at its start;
/// the omitted footer retains its own item. Consequently spans across items need
/// not be globally monotonic. Each element's spans retain their source order.
///
/// Only retained semantic content is represented. Legacy cleanup removals cannot
/// be recovered here. All source ranges address cleaned `PdfPageContent.text`,
/// never native extraction, PDF glyph indexes or serialized export offsets.
public struct PdfReadingResult: Hashable, Codable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let title: String
    public let items: [PdfReadingItem]

    /// Logical blocks for app-owned speech segmentation, not TTS chunks.
    public var blocks: [PdfReadingItem] { items.filter { $0.decision.disposition == .read } }
    public var omissions: [PdfReadingItem] { items.filter { $0.decision.disposition == .skip } }

    /// Renders the already finalized read blocks, with no inference or new joins.
    /// Intentional internal line breaks are retained; no chapter titles are added.
    public func toPlainText(separator: String = "\n\n") -> String {
        blocks.map { $0.element.text }.joined(separator: separator)
    }

    public init(title: String, items: [PdfReadingItem]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.title = title
        self.items = items
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, title, items }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.currentSchemaVersion else {
            throw PdfReadingError.unsupportedSchemaVersion(version)
        }
        self.init(title: try values.decode(String.self, forKey: .title),
            items: try values.decode([PdfReadingItem].self, forKey: .items))
    }
}
