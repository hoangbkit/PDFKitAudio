import Foundation

/// Filters completed semantic elements without changing their text or structure.
public enum PdfElementFilter: Hashable, Codable, Sendable {
    case all
    case only(Set<PdfElementKind>)
    case excluding(Set<PdfElementKind>)

    func includes(_ kind: PdfElementKind) -> Bool {
        switch self {
        case .all: return true
        case let .only(kinds): return kinds.contains(kind)
        case let .excluding(kinds): return !kinds.contains(kind)
        }
    }
}

public enum PdfHTMLFormat: String, Hashable, Codable, Sendable {
    case fragment, document
}

/// HTML presentation settings; text/Markdown conversion ignores this value.
public struct PdfHTMLConversionOptions: Hashable, Codable, Sendable {
    public var format: PdfHTMLFormat
    public var includesDefaultStyles: Bool

    public init(format: PdfHTMLFormat = .fragment, includesDefaultStyles: Bool = false) {
        self.format = format
        self.includesDefaultStyles = includesDefaultStyles
    }
}

/// Shared options for plain text, Markdown and HTML. Titles are independent of
/// element filters and are omitted when already represented in retained content.
public struct PdfConversionOptions: Hashable, Codable, Sendable {
    public var elementFilter: PdfElementFilter
    public var includeChapterTitles: Bool
    public var html: PdfHTMLConversionOptions

    public init(elementFilter: PdfElementFilter = .all, includeChapterTitles: Bool = false,
                html: PdfHTMLConversionOptions = .init()) {
        self.elementFilter = elementFilter
        self.includeChapterTitles = includeChapterTitles
        self.html = html
    }
}
