import Foundation

/// Immutable chapter with logical content and canonical navigation identity.
public struct PdfChapter: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let pageRange: ClosedRange<Int>
    public let order: Int
    /// Parser output uses semantic conversion with all elements and no generated
    /// metadata title. Manual initializers retain the supplied string.
    public let plainText: String
    /// Parser output uses a complete styled HTML document with chapter titles
    /// enabled and duplicate titles suppressed. Manual strings remain unchanged.
    public let htmlPreview: String
    public let confidence: Double
    public let isOCRSourced: Bool

    /// Ordered document content, independent of TTS segmentation. Supported
    /// paragraphs may span pages. Synthetic sections own them by starting page;
    /// use `semanticContent.sourcePageIndexes` for exact semantic attribution.
    public let elements: [PdfSemanticElement]

    public var semanticContent: PdfSemanticChapter {
        PdfSemanticChapter(id: id, title: title, order: order, elements: elements)
    }

    /// Derived from immutable `plainText`, so the value can never become stale.
    public var wordCount: Int {
        plainText.split { $0.isWhitespace }.count
    }

    /// Estimated reading time at 220 words/minute, preserving the legacy minimum
    /// of one minute for a chapter value.
    public var readingTimeMinutes: Int {
        max(1, wordCount / 220)
    }

    public init(
        id: String? = nil,
        title: String,
        pageRange: ClosedRange<Int>,
        order: Int,
        plainText: String,
        htmlPreview: String,
        confidence: Double = 1.0,
        isOCRSourced: Bool = false
    ) {
        self.init(id: id, title: title, pageRange: pageRange, order: order,
            plainText: plainText, htmlPreview: htmlPreview, confidence: confidence,
            isOCRSourced: isOCRSourced, elements: nil)
    }

    /// Additive initializer for explicit typed content. Supplying `nil` uses the
    /// legacy preserved-text fallback; an explicit empty array stays empty.
    public init(
        id: String? = nil,
        title: String,
        pageRange: ClosedRange<Int>,
        order: Int,
        plainText: String,
        htmlPreview: String,
        confidence: Double = 1.0,
        isOCRSourced: Bool = false,
        elements: [PdfSemanticElement]?
    ) {
        self.title = title
        self.pageRange = pageRange
        self.order = order
        self.plainText = plainText
        self.htmlPreview = htmlPreview
        self.confidence = min(1, max(0, confidence))
        self.isOCRSourced = isOCRSourced
        self.id = id ?? PdfStableIdentifier.make(
            prefix: "chapter",
            components: [
                String(order),
                String(pageRange.lowerBound),
                String(pageRange.upperBound),
                title,
                plainText
            ]
        )
        // The legacy initializer remains valid. It preserves supplied text as
        // unclassified content without inventing character/page provenance.
        // Explicit elements are additive; legacy text/identity stay unchanged.
        self.elements = elements ?? PdfSemanticContentBuilder.elements(fromLegacyText: plainText)
    }

    /// Chapter identity intentionally defines equality, preserving the package's
    /// pre-hardening semantics while making generated identity deterministic.
    public static func == (lhs: PdfChapter, rhs: PdfChapter) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public func ttsChunks(maxCharacters: Int = 2_800) -> [String] {
        TTSChunker.chunk(text: plainText, maxLength: maxCharacters)
    }

    public func ttsChunks(configuration: TTSChunkingConfiguration) -> [String] {
        TTSChunker.chunk(text: plainText, configuration: configuration)
    }
}

public struct PdfResource: Sendable {
    public let pageIndex: Int
    public let imageData: Data?
}
