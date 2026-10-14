import Foundation

/// How the selected text for a PDF page was obtained.
public enum PdfExtractionSource: String, Hashable, Codable, Sendable {
    /// Selectable text extracted directly by PDFKit.
    case native
    /// Text recognized from a rendered page image by Vision OCR.
    case ocr
    /// No usable text remained after extraction and page-local cleanup.
    case empty
}

/// Canonical page-level text and provenance retained by `PdfBook`.
///
/// Page indexes are zero-based and map directly to the source `PDFDocument`.
/// Keeping a deterministic page identity prevents downstream chapter or segment
/// transforms from losing their relationship to the original PDF.
public struct PdfPageContent: Identifiable, Hashable, Sendable {
    /// Stable identity for this page. Equal to `pageIndex`.
    public var id: Int { pageIndex }

    /// Zero-based page index in the source PDF.
    public let pageIndex: Int

    /// Native PDFKit text before page-local cleanup.
    ///
    /// This is retained even when OCR is selected so callers can diagnose why
    /// native extraction was rejected. It is intentionally not used for speech.
    public let nativeText: String

    /// Selected, cleaned text used by chapters and audiobook generation.
    public let text: String

    /// Source used for `text`.
    public let extractionSource: PdfExtractionSource

    /// Confidence in the selected extraction, normalized to `0...1`.
    /// Native text uses `1`, empty pages use `0`, and OCR uses Vision confidence.
    public let confidence: Double
    /// Derived semantic content does not redefine canonical page equality/hash.
    let reconstructedElements: [PdfSemanticElement]?
    let continuityEdges: PdfSemanticPageEdges?
    let bodyFlow: PdfSemanticBodyFlow
    /// Evidence/fallback diagnostics scoped to cleaned `text`. Like derived
    /// semantic content, these do not redefine canonical page equality/hash.
    public let semanticDiagnostics: [PdfSemanticDiagnostic]

    public init(
        pageIndex: Int,
        nativeText: String,
        text: String,
        extractionSource: PdfExtractionSource,
        confidence: Double
    ) {
        self.init(pageIndex: pageIndex, nativeText: nativeText, text: text,
            extractionSource: extractionSource, confidence: confidence, elements: nil)
    }

    init(pageIndex: Int, nativeText: String, text: String,
         extractionSource: PdfExtractionSource, confidence: Double,
         elements: [PdfSemanticElement]?, continuityEdges: PdfSemanticPageEdges? = nil,
         semanticDiagnostics: [PdfSemanticDiagnostic] = [], bodyFlow: PdfSemanticBodyFlow = .init()) {
        self.pageIndex = pageIndex
        self.nativeText = nativeText
        self.text = text
        self.extractionSource = extractionSource
        self.confidence = min(1, max(0, confidence))
        self.reconstructedElements = elements
        self.continuityEdges = continuityEdges
        self.bodyFlow = bodyFlow
        self.semanticDiagnostics = semanticDiagnostics
    }

    public var isOCRSourced: Bool { extractionSource == .ocr }
    public var isEmpty: Bool { extractionSource == .empty || text.isEmpty }

    /// Reconstructed same-page content when supported by captured geometry;
    /// otherwise preserves selected text without claiming semantic paragraphs.
    public var elements: [PdfSemanticElement] {
        reconstructedElements ?? PdfSemanticContentBuilder.elements(from: [self])
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pageIndex == rhs.pageIndex && lhs.nativeText == rhs.nativeText
            && lhs.text == rhs.text && lhs.extractionSource == rhs.extractionSource
            && lhs.confidence == rhs.confidence
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(pageIndex)
        hasher.combine(nativeText)
        hasher.combine(text)
        hasher.combine(extractionSource)
        hasher.combine(confidence)
    }
}
