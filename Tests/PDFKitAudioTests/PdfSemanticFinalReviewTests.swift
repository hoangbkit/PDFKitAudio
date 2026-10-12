import Foundation
import XCTest
@testable import PDFKitAudio

final class PdfSemanticFinalReviewTests: XCTestCase {
    private struct ExportCase: Decodable {
        let name: String
        let kind: PdfElementKind
        let text: String
        let markdown: String
        let html: String
    }

    func testExportsMatchContractsCheckedByIndependentRenderers() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "semantic-export-cases", withExtension: "json", subdirectory: "PDFLayout"))
        let cases = try JSONDecoder().decode([ExportCase].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 8)
        for row in cases {
            let content: PdfSemanticContent
            switch row.kind {
            case .paragraph: content = .paragraph(text: row.text)
            case .preservedContent: content = .preservedContent(text: row.text)
            case .poetry: content = .poetry(text: row.text)
            case .table: content = .table(text: row.text)
            case .formula: content = .formula(text: row.text)
            case .code: content = .code(language: "swift", text: row.text)
            default: XCTFail("Unsupported review fixture kind"); continue
            }
            let element = try PdfSemanticElement(content: content)
            let chapter = PdfSemanticChapter(id: "review", title: "Review", order: 0, elements: [element])
            XCTAssertEqual(chapter.toPlainText(), row.text, row.name)
            XCTAssertEqual(chapter.toMarkdown(), row.markdown, row.name)
            XCTAssertEqual(chapter.toHTML(), "<section data-chapter-id=\"review\">\n" + row.html + "\n</section>", row.name)
            XCTAssertEqual(chapter.elements[0], element)
        }
    }

    func testBulkUTF16ValidationKeepsUnsortedOverlappingAndEmptyIntervals() throws {
        let text = "A😀B café 日本語"
        let ranges = try [(3, 1), (1, 2), (0, 4), (4, 0)].map { try PdfTextRange(location: $0.0, length: $0.1) }
        let spans = try ranges.map { try PdfSourceSpan(pageIndex: 0, sourceRange: $0, outputRange: $0) }
        let joins = try [4, 1].map { try PdfSemanticContinuation(outputOffset: $0) }
        let element = try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: spans, continuations: joins)
        XCTAssertEqual(element.sourceSpans, spans)
        XCTAssertEqual(element.continuations, joins)
        XCTAssertEqual(try ranges.map { try $0.substring(in: text) }, ["B", "😀", "A😀B", ""])
        XCTAssertEqual(try JSONDecoder().decode(PdfSemanticElement.self, from: JSONEncoder().encode(element)), element)
        let invalidSpan = try PdfSourceSpan(pageIndex: 0, sourceRange: ranges[0], outputRange: PdfTextRange(location: 2, length: 1))
        XCTAssertThrowsError(try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: [invalidSpan]))
        XCTAssertThrowsError(try PdfSemanticElement(content: .paragraph(text: text), continuations: [PdfSemanticContinuation(outputOffset: 2)]))
        XCTAssertThrowsError(try PdfSemanticElement(content: .paragraph(text: text), continuations: [PdfSemanticContinuation(outputOffset: text.utf16.count + 1)]))
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(element)) as? [String: Any])
        encoded["continuations"] = [["outputOffset": 2, "reasons": []]]
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticElement.self, from: JSONSerialization.data(withJSONObject: encoded)))
        encoded["continuations"] = []
        var encodedSpans = try XCTUnwrap(encoded["sourceSpans"] as? [[String: Any]])
        encodedSpans[0]["outputRange"] = ["location": 2, "length": 1]
        encoded["sourceSpans"] = encodedSpans
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticElement.self, from: JSONSerialization.data(withJSONObject: encoded)))
    }
}
