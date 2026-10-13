import Foundation

/// Invalid semantic model values or an attempted lookup in the wrong source.
public enum PdfSemanticError: Error, Equatable, Sendable {
    case invalidTextRange
    case rangeOutOfBounds
    case invalidPageIndex
    case sourcePageMismatch
    case invalidHeadingLevel
    case unsupportedSchemaVersion(Int)
}

/// A half-open range measured in UTF-16 code units, not Swift Characters.
///
/// Source ranges refer to cleaned `PdfPageContent.text`. Output ranges refer to
/// one semantic element's text, never native PDF indexes or serialized HTML.
public struct PdfTextRange: Hashable, Codable, Sendable {
    public let location: Int
    public let length: Int
    public var upperBound: Int { location + length }
    public var nsRange: NSRange { NSRange(location: location, length: length) }

    public init(location: Int, length: Int) throws {
        guard location >= 0, length >= 0,
              !location.addingReportingOverflow(length).overflow else {
            throw PdfSemanticError.invalidTextRange
        }
        self.location = location
        self.length = length
    }

    /// Checks bounds and Unicode boundaries before indexing a String.
    public func substring(in text: String) throws -> String {
        let range = try stringRange(in: text)
        return String(text[range])
    }

    func stringRange(in text: String) throws -> Range<String.Index> {
        try stringRange(in: text, utf16Count: text.utf16.count)
    }

    /// Internal bulk validation reuses a length measured from this exact String.
    /// Check scalar boundaries explicitly: Darwin Foundation can accept an
    /// NSRange endpoint in the middle of a UTF-16 surrogate pair.
    func stringRange(in text: String, utf16Count: Int) throws -> Range<String.Index> {
        guard upperBound <= utf16Count else {
            throw PdfSemanticError.rangeOutOfBounds
        }
        let units = text.utf16
        let start = units.index(units.startIndex, offsetBy: location)
        let end = units.index(start, offsetBy: length)
        func isScalarBoundary(_ index: String.UTF16View.Index) -> Bool {
            index == units.endIndex || !(0xDC00...0xDFFF).contains(units[index])
        }
        guard isScalarBoundary(start), isScalarBoundary(end),
              let range = Range(nsRange, in: text) else {
            throw PdfSemanticError.invalidTextRange
        }
        return range
    }

    private enum CodingKeys: String, CodingKey { case location, length }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            location: values.decode(Int.self, forKey: .location),
            length: values.decode(Int.self, forKey: .length)
        )
    }
}

/// Maps an interval in an element's text to an interval in a cleaned source page.
///
/// Source/output lengths may differ after normalization. This is an interval
/// attribution, not a promise of a character-by-character or PDF-glyph mapping.
/// Unmapped output gaps can represent inserted separators. A zero-length output
/// interval can attribute source characters removed during normalization.
public struct PdfSourceSpan: Hashable, Codable, Sendable {
    public let pageIndex: Int
    public let sourceRange: PdfTextRange
    public let outputRange: PdfTextRange
    public let extractionSource: PdfExtractionSource?

    public init(
        pageIndex: Int,
        sourceRange: PdfTextRange,
        outputRange: PdfTextRange,
        extractionSource: PdfExtractionSource? = nil
    ) throws {
        guard pageIndex >= 0 else { throw PdfSemanticError.invalidPageIndex }
        self.pageIndex = pageIndex
        self.sourceRange = sourceRange
        self.outputRange = outputRange
        self.extractionSource = extractionSource
    }

    public func sourceText(in page: PdfPageContent) throws -> String {
        guard page.pageIndex == pageIndex else {
            throw PdfSemanticError.sourcePageMismatch
        }
        return try sourceRange.substring(in: page.text)
    }

    private enum CodingKeys: String, CodingKey {
        case pageIndex, sourceRange, outputRange, extractionSource
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            pageIndex: values.decode(Int.self, forKey: .pageIndex),
            sourceRange: values.decode(PdfTextRange.self, forKey: .sourceRange),
            outputRange: values.decode(PdfTextRange.self, forKey: .outputRange),
            extractionSource: values.decodeIfPresent(PdfExtractionSource.self, forKey: .extractionSource)
        )
    }
}
