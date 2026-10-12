import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticModelTests: XCTestCase {
    func testAllContentKindsAndBoundariesSurviveDocumentRoundTrip() throws {
        let contents: [PdfSemanticContent] = [
            .paragraph(text: "Café 👩🏽‍💻 日本語"),
            .heading(level: 2, text: "Title"),
            .listItem(marker: "2.", text: "Second item"),
            .code(language: "swift", text: "let x = 1\nprint(x)"),
            .poetry(text: "Line one\nLine two"),
            .table(text: "A\tB\n1\t2"), .formula(text: "x² + y²"),
            .caption(text: "Figure 1"), .footnote(text: "Note"),
            .pageHeader(text: "Header"), .pageFooter(text: "Footer"),
            .preservedContent(text: "Unresolved\nsource")
        ]
        let decisions: [PdfBoundaryDecision] = [.continues, .newParagraph, .unresolved]
        let elements = try contents.enumerated().map { index, content in
            let range = try PdfTextRange(location: 0, length: content.text.utf16.count)
            let span = try PdfSourceSpan(pageIndex: index, sourceRange: range,
                outputRange: range, extractionSource: index.isMultiple(of: 2) ? .native : .ocr)
            return try PdfSemanticElement(content: content, sourceSpans: [span],
                leadingBoundary: .init(decision: decisions[index % decisions.count],
                    reasons: [.indentation, .spacing]))
        }
        let document = PdfSemanticDocument(title: "Document", chapters: [
            .init(id: "chapter", title: "Chapter", order: 0, elements: elements)
        ])
        let decoded = try JSONDecoder().decode(PdfSemanticDocument.self,
            from: JSONEncoder().encode(document))
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(Set(elements.map(\.kind)), Set(PdfElementKind.allCases))
        XCTAssertEqual(decoded.chapters[0].elements.map(\.id), elements.map(\.id))
        XCTAssertEqual(decoded.chapters[0].sourcePageIndexes, Array(contents.indices))
        requireSendable(document)
    }

    func testRepeatedTextIsAttributedByRangeNotSubstringSearch() throws {
        let page = makePage(4, "Same text. Same text.")
        let range = try PdfTextRange(location: 11, length: 10)
        let output = try PdfTextRange(location: 0, length: 10)
        let span = try PdfSourceSpan(pageIndex: 4, sourceRange: range, outputRange: output)
        let element = try PdfSemanticElement(content: .paragraph(text: "Same text."), sourceSpans: [span])
        XCTAssertEqual(try element.sourceSpans[0].sourceText(in: page), "Same text.")
        XCTAssertEqual(element.sourceSpans[0].sourceRange.location, 11)
        XCTAssertThrowsError(try span.sourceText(in: makePage(5, page.text))) {
            XCTAssertEqual($0 as? PdfSemanticError, .sourcePageMismatch)
        }
    }

    func testCrossPageMappingAllowsInsertedSpacesAndNormalizedLengths() throws {
        let first = makePage(2, "An impor-")
        let second = makePage(3, "tant result.")
        let spans = [
            try PdfSourceSpan(pageIndex: 2,
                sourceRange: PdfTextRange(location: 0, length: 9),
                outputRange: PdfTextRange(location: 0, length: 8)),
            try PdfSourceSpan(pageIndex: 3,
                sourceRange: PdfTextRange(location: 0, length: 12),
                outputRange: PdfTextRange(location: 8, length: 12))
        ]
        let element = try PdfSemanticElement(content: .paragraph(text: "An important result."), sourceSpans: spans)
        XCTAssertEqual(element.sourcePageIndexes, [2, 3])
        XCTAssertEqual(try spans[0].sourceText(in: first), "An impor-")
        XCTAssertEqual(try spans[1].sourceText(in: second), "tant result.")
        XCTAssertEqual(try spans[0].outputRange.substring(in: element.text), "An impor")

        let spaced = try PdfSemanticElement(content: .paragraph(text: "First second"), sourceSpans: [
            PdfSourceSpan(pageIndex: 0, sourceRange: PdfTextRange(location: 0, length: 5),
                outputRange: PdfTextRange(location: 0, length: 5)),
            PdfSourceSpan(pageIndex: 1, sourceRange: PdfTextRange(location: 0, length: 6),
                outputRange: PdfTextRange(location: 6, length: 6))
        ])
        XCTAssertEqual(spaced.sourceSpans[1].outputRange.location, 6)
        // A removed source hyphen can also be represented by a zero-length output span.
        let removed = try PdfSourceSpan(pageIndex: 2,
            sourceRange: PdfTextRange(location: 8, length: 1),
            outputRange: PdfTextRange(location: 8, length: 0))
        XCTAssertEqual(try removed.outputRange.substring(in: element.text), "")
    }

    func testUTF16AndInvalidValuesAreCheckedAtConstructionAndDecoding() throws {
        let text = "A😀B"
        XCTAssertEqual(text.count, 3)
        XCTAssertEqual(text.utf16.count, 4)
        XCTAssertEqual(try PdfTextRange(location: 1, length: 2).substring(in: text), "😀")
        XCTAssertThrowsError(try PdfTextRange(location: 1, length: 1).substring(in: text))
        XCTAssertThrowsError(try PdfTextRange(location: 2, length: 0).substring(in: text))
        XCTAssertThrowsError(try PdfTextRange(location: 2, length: 1).substring(in: text))
        XCTAssertEqual(try PdfTextRange(location: 1, length: 0).substring(in: text), "")
        XCTAssertEqual(try PdfTextRange(location: 3, length: 0).substring(in: text), "")
        XCTAssertEqual(try PdfTextRange(location: 4, length: 0).substring(in: text), "")
        XCTAssertThrowsError(try PdfTextRange(location: -1, length: 1))
        XCTAssertThrowsError(try PdfTextRange(location: Int.max, length: 1))
        XCTAssertThrowsError(try JSONDecoder().decode(PdfTextRange.self,
            from: Data("{\"location\":0,\"length\":-1}".utf8)))
        let range = try PdfTextRange(location: 0, length: 5)
        XCTAssertThrowsError(try PdfSourceSpan(pageIndex: -1, sourceRange: range, outputRange: range))
        let span = try PdfSourceSpan(pageIndex: 0, sourceRange: range, outputRange: range)
        XCTAssertThrowsError(try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: [span]))
        XCTAssertThrowsError(try PdfSemanticElement(content: .heading(level: 0, text: "Invalid")))

        let valid = try PdfSemanticElement(content: .paragraph(text: "12345"), sourceSpans: [span])
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
        var encodedSpans = try XCTUnwrap(encoded["sourceSpans"] as? [[String: Any]])
        encodedSpans[0]["outputRange"] = ["location": 0, "length": 6]
        encoded["sourceSpans"] = encodedSpans
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticElement.self,
            from: JSONSerialization.data(withJSONObject: encoded)))
        encodedSpans[0]["pageIndex"] = -1
        encoded["sourceSpans"] = encodedSpans
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticElement.self,
            from: JSONSerialization.data(withJSONObject: encoded)))
    }

    func testUnknownDocumentSchemaIsRejected() throws {
        let document = PdfSemanticDocument(title: "Document", chapters: [])
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        encoded["schemaVersion"] = 99
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticDocument.self,
            from: JSONSerialization.data(withJSONObject: encoded))) {
            XCTAssertEqual($0 as? PdfSemanticError, .unsupportedSchemaVersion(99))
        }
    }

    func testElementIdentityAccountsForRolePayloadAndSourceOccurrence() throws {
        let one = try PdfSemanticElement(content: .heading(level: 1, text: "Title"))
        let repeated = try PdfSemanticElement(content: .heading(level: 1, text: "Title"))
        let two = try PdfSemanticElement(content: .heading(level: 2, text: "Title"))
        XCTAssertEqual(one.id, repeated.id)
        XCTAssertNotEqual(one.id, two.id)
        XCTAssertNotEqual(makePage(0, "Repeated").elements[0].id, makePage(1, "Repeated").elements[0].id)
    }

    func testLegacyChapterKeepsTextIdentityMetricsAndUnknownAttribution() {
        let text = "First line.\nAnother line.\n\nSecond paragraph."
        let chapter = PdfChapter(title: "Chapter", pageRange: 4...9, order: 0,
            plainText: text, htmlPreview: "<p>Original</p>")
        XCTAssertEqual(chapter.plainText, text)
        XCTAssertEqual(chapter.htmlPreview, "<p>Original</p>")
        XCTAssertEqual(chapter.elements.map(\.text), [text])
        XCTAssertEqual(chapter.elements.map(\.kind), [.preservedContent])
        XCTAssertTrue(chapter.elements[0].sourceSpans.isEmpty)
        XCTAssertEqual(chapter.elements[0].leadingBoundary?.decision, .unresolved)
        XCTAssertEqual(chapter.semanticContent.id, chapter.id)
        let explicit = PdfChapter(title: "Chapter", pageRange: 4...9, order: 0,
            plainText: text, htmlPreview: "<p>Original</p>", elements: [])
        XCTAssertTrue(explicit.elements.isEmpty)
        XCTAssertEqual(explicit.id, chapter.id)
        XCTAssertEqual(explicit.wordCount, chapter.wordCount)
        XCTAssertEqual(explicit.ttsChunks(), chapter.ttsChunks())
    }

    func testOriginalChapterInitializerStillWorksAsAFunctionValue() {
        let legacyInitializer: (String?, String, ClosedRange<Int>, Int, String, String, Double, Bool) -> PdfChapter = PdfChapter.init
        let chapter = legacyInitializer(nil, "Chapter", 0...0, 0, "Text", "", 1, false)
        XCTAssertEqual(chapter.plainText, "Text")
        XCTAssertEqual(chapter.elements.map(\.text), ["Text"])
    }

    func testChapterProjectionKeepsPageAttributionAndUnresolvedGaps() throws {
        let pages = [makePage(2, "Second page."), makePage(1, ""), makePage(0, "First\npage."), makePage(3, "   ")]
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        let elements = try XCTUnwrap(chapters.first).elements
        XCTAssertEqual(elements.map(\.text), ["First\npage.", "Second page."])
        XCTAssertEqual(elements.flatMap(\.sourcePageIndexes), [0, 2])
        XCTAssertEqual(elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(elements[1].leadingBoundary?.reasons.contains(.missingOrEmptyPage) == true)
        XCTAssertEqual(try elements[0].sourceSpans[0].sourceText(in: pages[2]), pages[2].text)
        let book = PdfBook(metadata: .init(title: "Book", pageCount: 4), pages: pages,
            chapters: chapters, toc: [], cover: nil, fileURL: nil)
        XCTAssertEqual(book.semanticDocument.chapters.map(\.elements), [elements])
        XCTAssertEqual(book.allPlainText(separator: " / "), "First\npage. / Second page.")
        XCTAssertEqual(chapters[0].plainText, "First\npage.\nSecond page.")
    }

    func testLongPreservedContentIsNotSpeechChunked() {
        let text = String(repeating: "word ", count: 2_000)
        let page = makePage(0, text)
        XCTAssertEqual(page.elements.count, 1)
        XCTAssertEqual(page.elements[0].text, text)
        XCTAssertEqual(page.elements[0].sourceSpans[0].outputRange.length, text.utf16.count)
        XCTAssertTrue(makePage(1, "").elements.isEmpty)
        XCTAssertTrue(makePage(-1, text).elements[0].sourceSpans.isEmpty)
    }

    func testPublicNativeAndOCRParserPathsExposeConservativeSemanticContent() throws {
        let data = try TestPDFBuilder.digitalPDF(pages: [
            "A complete native page with enough readable text for extraction.",
            "Another complete page that remains separate in pass one."
        ])
        let native = try PdfParser(configuration: .init(ocr: .init(mode: .never),
            extractCoverImage: false)).parse(data: data)
        let source = "OCR text with physical\nwraps and explicit\n\nblank lines."
        let scannedData = try TestPDFBuilder.digitalPDF(pages: ["", ""])
        let ocr = try PdfParser(ocrConfiguration: .init(mode: .always), extractCoverImage: false,
            ocrRecognizer: { _, _ in .init(text: source, confidence: 1) }).parse(data: scannedData)
        XCTAssertTrue(native.pages.allSatisfy { $0.extractionSource == .native })
        XCTAssertTrue(ocr.pages.allSatisfy { $0.extractionSource == .ocr })
        for book in [native, ocr] {
            let elements = book.semanticDocument.chapters.flatMap(\.elements)
            let nonEmpty = book.pages.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            XCTAssertFalse(elements.isEmpty)
            XCTAssertEqual(elements.map(\.text), nonEmpty.map(\.text))
            XCTAssertTrue(elements.allSatisfy { $0.kind == .preservedContent })
            // Reconstructed first-page content has no preceding boundary. The
            // legacy fallback explicitly supplies unresolved/legacyLayout.
            if book === native {
                XCTAssertNil(elements[0].leadingBoundary)
            } else {
                XCTAssertEqual(elements[0].leadingBoundary?.decision, .unresolved)
            }
            XCTAssertTrue(elements.dropFirst().allSatisfy { $0.leadingBoundary?.decision == .unresolved })
            for element in elements {
                let span = try XCTUnwrap(element.sourceSpans.first)
                let page = try XCTUnwrap(book.pages.first { $0.pageIndex == span.pageIndex })
                XCTAssertEqual(try span.sourceText(in: page), element.text)
                XCTAssertEqual(span.extractionSource, page.extractionSource)
            }
        }
    }

    private func makePage(_ index: Int, _ text: String) -> PdfPageContent {
        PdfPageContent(pageIndex: index, nativeText: text, text: text,
            extractionSource: text.isEmpty ? .empty : .native, confidence: text.isEmpty ? 0 : 1)
    }

    private func requireSendable<T: Sendable>(_ value: T) {}
}
