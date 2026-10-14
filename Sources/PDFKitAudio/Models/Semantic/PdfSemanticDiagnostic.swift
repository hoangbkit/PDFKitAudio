import Foundation

/// Evidence quality and reconciliation outcomes. These explain accepted
/// corrections and conservative fallback; they are not reading-policy choices.
public enum PdfSemanticDiagnosticCode: String, Hashable, Codable, Sendable {
    case missingGeometry, invalidGeometry, mergedPhysicalLines
    case unmatchedText, ambiguousText, conflictingSourceOrder, unusedSourceCandidates
    case cleanupAlignmentFailure, unreliableReadingOrder
    case paginationRoleConflict, paginationGeometryRejected
    case paginationInsufficientSeparation, paginationSequenceUnconfirmed
    case reconstructionFallback
    case reconciliationConfirmedRunningMatter, reconciliationSplit
    case reconciliationRejectedMapping, reconciliationProtectedStructure
}

/// Compact diagnostic scoped to its owning `PdfPageContent`. Ranges address
/// cleaned page text in UTF-16, never native extraction or PDF glyph offsets.
/// A nil range describes the page as a whole. No extracted text is retained.
public struct PdfSemanticDiagnostic: Hashable, Codable, Sendable {
    public let code: PdfSemanticDiagnosticCode
    public let sourceRange: PdfTextRange?

    public init(code: PdfSemanticDiagnosticCode, sourceRange: PdfTextRange? = nil) {
        self.code = code
        self.sourceRange = sourceRange
    }
}
