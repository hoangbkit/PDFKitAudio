import Foundation

/// Document roles available to Swift renderers and future export filters.
public enum PdfElementKind: String, CaseIterable, Codable, Hashable, Sendable {
    case paragraph, heading, listItem, code, poetry, table, formula
    case caption, footnote, pageHeader, pageFooter, preservedContent
}

/// Typed content, independent of speech chunking or an interchange markup.
///
/// Code/poetry retain intentional line breaks. Table/formula content is preserved
/// text, not an inferred cell grid or mathematical syntax. No kind implies that
/// the current parser already detects that role.
public enum PdfSemanticContent: Hashable, Codable, Sendable {
    /// Supported prose. An unresolved outer boundary can leave a paragraph fragment;
    /// inspect boundary/continuation metadata when completeness matters.
    case paragraph(text: String)
    case heading(level: Int, text: String)
    case listItem(marker: String?, text: String)
    case code(language: String?, text: String)
    case poetry(text: String)
    case table(text: String)
    case formula(text: String)
    case caption(text: String)
    case footnote(text: String)
    case pageHeader(text: String)
    case pageFooter(text: String)
    /// Source content whose semantic structure has not been established.
    case preservedContent(text: String)

    public var kind: PdfElementKind {
        switch self {
        case .paragraph: return .paragraph
        case .heading: return .heading
        case .listItem: return .listItem
        case .code: return .code
        case .poetry: return .poetry
        case .table: return .table
        case .formula: return .formula
        case .caption: return .caption
        case .footnote: return .footnote
        case .pageHeader: return .pageHeader
        case .pageFooter: return .pageFooter
        case .preservedContent: return .preservedContent
        }
    }

    public var text: String {
        switch self {
        case let .heading(_, text), let .listItem(_, text), let .code(_, text):
            return text
        case let .paragraph(text), let .poetry(text), let .table(text),
             let .formula(text), let .caption(text), let .footnote(text),
             let .pageHeader(text), let .pageFooter(text), let .preservedContent(text):
            return text
        }
    }

    // Distinguish content with the same visible text but different typed payloads.
    var identityComponents: [String] {
        switch self {
        case let .heading(level, text): return [kind.rawValue, String(level), text]
        case let .listItem(marker, text):
            return [kind.rawValue, marker == nil ? "absent" : "present", marker ?? "", text]
        case let .code(language, text):
            return [kind.rawValue, language == nil ? "absent" : "present", language ?? "", text]
        default: return [kind.rawValue, text]
        }
    }
}

public enum PdfBoundaryDecision: String, Codable, Hashable, Sendable {
    case continues, newParagraph, unresolved
}

/// Evidence labels, not inferred probabilities or guarantees of correctness.
public enum PdfBoundaryReason: String, Codable, Hashable, Sendable {
    case legacyLayout, insufficientEvidence, physicalLineWrap, layoutBlockBoundary
    case sourcePageBoundary, columnTransition, missingOrEmptyPage
    case indentation, spacing, style, structuralBoundary, explicitParagraph
    case textualContinuation
    case lineExtent
    case acceptedReadingOrder
    case confirmedRunningMatter
}

/// Describes the boundary immediately before an element in reading order.
/// `nil` on an element means no boundary decision was supplied.
public struct PdfSemanticBoundary: Hashable, Codable, Sendable {
    public let decision: PdfBoundaryDecision
    public let reasons: [PdfBoundaryReason]

    public init(decision: PdfBoundaryDecision, reasons: [PdfBoundaryReason] = []) {
        self.decision = decision
        self.reasons = reasons
    }
}

/// A supported join inside an element, at the incoming text's UTF-16 offset.
/// The decision is always `continues`; it does not describe the leading boundary.
public struct PdfSemanticContinuation: Hashable, Codable, Sendable {
    public let outputOffset: Int
    public let reasons: [PdfBoundaryReason]

    public init(outputOffset: Int, reasons: [PdfBoundaryReason] = []) throws {
        _ = try PdfTextRange(location: outputOffset, length: 0)
        self.outputOffset = outputOffset
        self.reasons = reasons
    }

    private enum CodingKeys: String, CodingKey { case outputOffset, reasons }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(outputOffset: values.decode(Int.self, forKey: .outputOffset),
            reasons: values.decode([PdfBoundaryReason].self, forKey: .reasons))
    }
}

/// One immutable ordered element and its attribution to cleaned source pages.
///
/// Spans stay in caller/source order; inserted whitespace may be unmapped and
/// overlapping intervals may describe many-to-one normalization. Bounds in the
/// output text are validated here; source bounds are checked at page lookup.
public struct PdfSemanticElement: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let content: PdfSemanticContent
    public let sourceSpans: [PdfSourceSpan]
    public let leadingBoundary: PdfSemanticBoundary?
    public let continuations: [PdfSemanticContinuation]

    public var kind: PdfElementKind { content.kind }
    public var text: String { content.text }
    /// Exact distinct contributing pages, not an envelope that includes gaps.
    public var sourcePageIndexes: [Int] { Set(sourceSpans.map(\.pageIndex)).sorted() }

    public init(
        id: String? = nil,
        content: PdfSemanticContent,
        sourceSpans: [PdfSourceSpan] = [],
        leadingBoundary: PdfSemanticBoundary? = nil
    ) throws {
        try self.init(id: id, content: content, sourceSpans: sourceSpans,
            leadingBoundary: leadingBoundary, continuations: [])
    }

    public init(id: String? = nil, content: PdfSemanticContent,
                sourceSpans: [PdfSourceSpan] = [], leadingBoundary: PdfSemanticBoundary? = nil,
                continuations: [PdfSemanticContinuation]) throws {
        if case let .heading(level, _) = content, level < 1 {
            throw PdfSemanticError.invalidHeadingLevel
        }
        if !sourceSpans.isEmpty || !continuations.isEmpty {
            // Snapshot UTF-16 code units once so span/continuation validation
            // runs in O(text + spans) instead of O(spans * text) on UTF-8 String.
            let utf16 = Array(content.text.utf16)
            let textLength = utf16.count
            func validateScalarBoundary(_ offset: Int) throws {
                guard offset >= 0, offset <= textLength else {
                    throw PdfSemanticError.rangeOutOfBounds
                }
                if offset < textLength, (0xDC00...0xDFFF).contains(utf16[offset]) {
                    throw PdfSemanticError.invalidTextRange
                }
            }
            for span in sourceSpans {
                guard span.outputRange.upperBound <= textLength else {
                    throw PdfSemanticError.rangeOutOfBounds
                }
                try validateScalarBoundary(span.outputRange.location)
                try validateScalarBoundary(span.outputRange.upperBound)
            }
            for continuation in continuations {
                try validateScalarBoundary(continuation.outputOffset)
            }
        }
        self.content = content
        self.sourceSpans = sourceSpans
        self.leadingBoundary = leadingBoundary
        self.continuations = continuations

        var components = content.identityComponents
        components.append(String(sourceSpans.count))
        for span in sourceSpans {
            components += [String(span.pageIndex), String(span.sourceRange.location),
                String(span.sourceRange.length), String(span.outputRange.location),
                String(span.outputRange.length), span.extractionSource?.rawValue ?? "unknown"]
        }
        components += [leadingBoundary?.decision.rawValue ?? "unspecified"]
        components += leadingBoundary?.reasons.map(\.rawValue) ?? []
        if !continuations.isEmpty {
            components += ["continuations", String(continuations.count)]
            for continuation in continuations {
                components += [String(continuation.outputOffset), String(continuation.reasons.count)]
                components += continuation.reasons.map(\.rawValue)
            }
        }
        self.id = id ?? PdfStableIdentifier.make(prefix: "element", components: components)
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, sourceSpans, leadingBoundary, continuations
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(String.self, forKey: .id),
            content: values.decode(PdfSemanticContent.self, forKey: .content),
            sourceSpans: values.decode([PdfSourceSpan].self, forKey: .sourceSpans),
            leadingBoundary: values.decodeIfPresent(PdfSemanticBoundary.self, forKey: .leadingBoundary),
            continuations: values.decodeIfPresent([PdfSemanticContinuation].self, forKey: .continuations) ?? []
        )
    }
}
