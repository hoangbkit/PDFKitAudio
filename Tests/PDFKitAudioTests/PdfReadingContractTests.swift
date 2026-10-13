import Foundation
import XCTest
@testable import PDFKitAudio

final class PdfReadingContractTests: XCTestCase {
    func testMultiPageParagraphAndRetainedOmissionsRoundTripWithExactAttribution() throws {
        let left = "She opened the door and", right = "walked into the garden."
        let pageTexts = [left + "\n24", "Chapter Three\n" + right]
        let paragraph = try PdfSemanticElement(content: .paragraph(text: left + " " + right), sourceSpans: [
            span(page: 0, source: 0, output: 0, text: left),
            span(page: 1, source: "Chapter Three\n".utf16.count, output: left.utf16.count + 1, text: right)
        ], leadingBoundary: nil, continuations: [
            PdfSemanticContinuation(outputOffset: left.utf16.count + 1, reasons: [.sourcePageBoundary])
        ])
        let footer = try PdfSemanticElement(content: .pageFooter(text: "24"), sourceSpans: [
            span(page: 0, source: left.utf16.count + 1, output: 0, text: "24")
        ])
        let header = try PdfSemanticElement(content: .pageHeader(text: "Chapter Three"), sourceSpans: [
            span(page: 1, source: 0, output: 0, text: "Chapter Three")
        ])
        let result = try PdfReadingResult(title: "Book", items: [
            PdfReadingItem(element: paragraph, sourceElementIDs: ["left", "right"],
                decision: .init(disposition: .read, evidence: .supportedContent, reason: .includeByDefault)),
            PdfReadingItem(element: footer, sourceElementIDs: ["footer"],
                decision: .init(disposition: .skip, evidence: .confirmedPagination, reason: .skipRunningMatter)),
            PdfReadingItem(element: header, sourceElementIDs: ["header"],
                decision: .init(disposition: .skip, evidence: .confirmedRunningMatter, reason: .skipRunningMatter))
        ])
        let restored = try JSONDecoder().decode(PdfReadingResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(restored, result)
        XCTAssertEqual(restored.blocks.map(\.element.text), [left + " " + right])
        XCTAssertEqual(restored.blocks[0].sourceElementIDs, ["left", "right"])
        XCTAssertEqual(restored.blocks[0].element.sourcePageIndexes, [0, 1])
        XCTAssertEqual(restored.omissions.map(\.element.text), ["24", "Chapter Three"])
        for item in restored.items {
            for mapping in item.element.sourceSpans {
                XCTAssertEqual(try mapping.sourceRange.substring(in: pageTexts[mapping.pageIndex]),
                    try mapping.outputRange.substring(in: item.element.text))
            }
        }
    }

    func testDecisionKeepsClassificationIndependentOfUserPreference() throws {
        let element = try PdfSemanticElement(content: .pageFooter(text: "24"))
        let read = try PdfReadingItem(element: element, sourceElementIDs: [element.id],
            decision: .init(disposition: .read, evidence: .confirmedPagination, reason: .userOverride))
        let skip = try PdfReadingItem(element: element, sourceElementIDs: [element.id],
            decision: .init(disposition: .skip, evidence: .confirmedPagination, reason: .skipRunningMatter))
        XCTAssertEqual(read.element, skip.element)
        XCTAssertEqual(read.decision.evidence, skip.decision.evidence)
        XCTAssertEqual(PdfReadingResult(title: "", items: [read]).blocks.count, 1)
        XCTAssertEqual(PdfReadingResult(title: "", items: [skip]).omissions.count, 1)
    }

    func testUncertainContentKeepsIntentionalLinesAndDoesNotImplyParagraph() throws {
        let element = try PdfSemanticElement(content: .preservedContent(text: "First line\n  第二行 🐈"))
        let item = try PdfReadingItem(element: element, sourceElementIDs: ["original"],
            decision: .init(disposition: .read, evidence: .uncertainContent, reason: .includeByDefault))
        let result = PdfReadingResult(title: "", items: [item])
        XCTAssertEqual(result.blocks[0].element, element)
        XCTAssertEqual(result.blocks[0].element.kind, .preservedContent)
        XCTAssertTrue(result.omissions.isEmpty)
    }

    func testSourceReferencesAreValidatedDuringConstructionAndDecoding() throws {
        let element = try PdfSemanticElement(content: .paragraph(text: "Text"))
        let decision = PdfReadingDecision(disposition: .read, evidence: .supportedContent, reason: .includeByDefault)
        let valid = try PdfReadingItem(element: element, sourceElementIDs: ["original"], decision: decision)
        for ids in [[], [""], [" \n"], ["original", "original"]] as [[String]] {
            XCTAssertThrowsError(try PdfReadingItem(element: element, sourceElementIDs: ids, decision: decision)) {
                XCTAssertEqual($0 as? PdfReadingError, .invalidSourceElementIDs)
            }
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
            json["sourceElementIDs"] = ids
            XCTAssertThrowsError(try JSONDecoder().decode(PdfReadingItem.self,
                from: JSONSerialization.data(withJSONObject: json))) {
                XCTAssertEqual($0 as? PdfReadingError, .invalidSourceElementIDs)
            }
        }
    }

    func testUnsupportedReadingSchemaIsRejected() throws {
        let result = PdfReadingResult(title: "", items: [])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        json["schemaVersion"] = 999
        XCTAssertThrowsError(try JSONDecoder().decode(PdfReadingResult.self,
            from: JSONSerialization.data(withJSONObject: json))) {
            XCTAssertEqual($0 as? PdfReadingError, .unsupportedSchemaVersion(999))
        }
    }

    func testGenericFilteringDoesNotReconstructAcrossAnExcludedElement() throws {
        let elements = try [PdfSemanticElement(content: .paragraph(text: "The first fragment")),
            PdfSemanticElement(content: .footnote(text: "A meaningful note.")),
            PdfSemanticElement(content: .paragraph(text: "continues here."))]
        let chapter = PdfSemanticChapter(id: "chapter", title: "", order: 0, elements: elements)
        let before = try JSONEncoder().encode(chapter)
        XCTAssertEqual(chapter.toPlainText(options: .init(elementFilter: .excluding([.footnote]))),
            "The first fragment\n\ncontinues here.")
        XCTAssertEqual(chapter.elements, elements)
        XCTAssertEqual(try JSONDecoder().decode(PdfSemanticChapter.self, from: before), chapter)
    }

    private func span(page: Int, source: Int, output: Int, text: String) throws -> PdfSourceSpan {
        try PdfSourceSpan(pageIndex: page,
            sourceRange: PdfTextRange(location: source, length: text.utf16.count),
            outputRange: PdfTextRange(location: output, length: text.utf16.count), extractionSource: .native)
    }
}
