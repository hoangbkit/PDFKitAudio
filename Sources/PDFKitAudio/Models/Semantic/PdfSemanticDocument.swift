import Foundation

/// Codable chapter content for rendering, storage and app-owned reading.
/// Array order is reading order; source page attribution is carried by elements.
public struct PdfSemanticChapter: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let order: Int
    public let elements: [PdfSemanticElement]

    public init(id: String, title: String, order: Int, elements: [PdfSemanticElement]) {
        self.id = id
        self.title = title
        self.order = order
        self.elements = elements
    }

    public var sourcePageIndexes: [Int] {
        Set(elements.flatMap(\.sourcePageIndexes)).sorted()
    }
}

/// A typed document projection. It contains neither PDFKit objects nor TTS chunks.
///
/// The current parser supplies preserved source content with unresolved boundaries.
/// Paragraph reconstruction and configurable format conversion are later passes.
public struct PdfSemanticDocument: Hashable, Codable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let title: String
    public let chapters: [PdfSemanticChapter]

    public init(title: String, chapters: [PdfSemanticChapter]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.title = title
        self.chapters = chapters
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, title, chapters }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.currentSchemaVersion else {
            throw PdfSemanticError.unsupportedSchemaVersion(version)
        }
        self.init(
            title: try values.decode(String.self, forKey: .title),
            chapters: try values.decode([PdfSemanticChapter].self, forKey: .chapters)
        )
    }
}
