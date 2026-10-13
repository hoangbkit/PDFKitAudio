import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticPaginationTests: XCTestCase {
    private let prose = [
        "This ordinary paragraph contains enough words to establish body text.",
        "The next physical line continues the same discussion for the reader.",
        "The final line completes the paragraph with its original wording."
    ]

    func testSequentialRetainedFoliosBecomeFootersForNativeAndOCRGeometry() throws {
        let formats = [["17", "18", "19"], ["— 17 —", "— 18 —", "— 19 —"],
                       ["17 / 240", "18 / 240", "19 / 240"], ["17 of 240", "18 of 240", "19 of 240"],
                       ["iv", "v", "vi"]]
        let fonts: [CGFloat?] = [12, nil]
        for labels in formats {
            for font in fonts {
                let pages = try reconstruct(labels.map { body(font: font) + [folio($0, font: font)] })
                for (index, page) in pages.enumerated() {
                    XCTAssertEqual(page.elements.map(\.kind), [.paragraph, .pageFooter])
                    XCTAssertEqual(page.elements.map(\.text), [prose.joined(separator: " "), labels[index]])
                    XCTAssertEqual(page.elements[1].leadingBoundary?.decision, .newParagraph)
                }
                try assertMapping(pages)
            }
        }
    }

    func testMirroredHeadersUseSequenceOffsetRatherThanPDFPageNumberEquality() throws {
        let inputs = (0..<4).map { index in
            [folio(String(27 + index), y: 0.04, x: index.isMultiple(of: 2) ? 0.05 : 0.91)] + body()
        }
        // Positioned folios may fail the fast-path monotonic horizontal-overlap
        // test. Their own sequence/geometry does not rely on paragraph continuity.
        let pages = try reconstruct(inputs, allowsContinuity: false)
        for page in pages {
            XCTAssertEqual(page.elements.map(\.kind), [.pageHeader, .paragraph])
            XCTAssertEqual(page.elements[1].text, prose.joined(separator: " "))
        }
        try assertMapping(pages)
    }

    func testExplicitLabelNeedsSeparatedEdgePlacementEvenOnOnePage() throws {
        for label in ["Page 17", "p. 17", "PAGE iv", "Page 17 of 240"] {
            let pages = try reconstruct([body() + [folio(label)]])
            XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph, .pageFooter])
            try assertMapping(pages)
        }
        let crowded = try reconstruct([body(y: 0.84) + [folio("Page 17", y: 0.915)]])
        XCTAssertEqual(crowded[0].elements.last?.kind, .preservedContent)
        XCTAssertEqual(crowded[0].elements.last?.text, "Page 17")
    }

    func testBareEdgeNumbersRemainSeparateAndUnclassifiedWithoutSequence() throws {
        for labels in [["17"], ["17", "18"], ["17", "19", "18"], ["2026", "2026", "2026"]] {
            let pages = try reconstruct(labels.map { body() + [folio($0)] })
            for (index, page) in pages.enumerated() {
                XCTAssertEqual(page.elements.map(\.kind), [.paragraph, .preservedContent])
                XCTAssertEqual(page.elements[1].text, labels[index])
                XCTAssertEqual(page.elements[1].leadingBoundary?.decision, .unresolved)
            }
            try assertMapping(pages)
        }
    }

    func testPageNumberCannotSupplyThirdBodyLineOrJoinAnUnsupportedGroup() throws {
        let source = Array(body(y: 0.85).prefix(2)) + [folio("17", y: 0.90)]
        let pages = try reconstruct([source])
        XCTAssertEqual(pages[0].elements.map(\.kind), [.preservedContent, .preservedContent, .preservedContent])
        XCTAssertEqual(pages[0].elements.map(\.text), source.map(\.text))
        try assertMapping(pages)
    }

    func testOrdinaryNumericContentAndExplicitStructuralRolesAreNotPagination() throws {
        let texts = ["The year 2026 is part of this ordinary paragraph.", "17",
                     "The total is 17 / 240 and remains part of the discussion.", prose[2]]
        let lines = texts.enumerated().map { index, text in
            PdfSemanticLineCandidate(text: text, rect: CGRect(x: 0.12, y: 0.3 + CGFloat(index) * 0.025,
                width: 0.75, height: 0.02), fontSize: 12, role: .body)
        }
        let middle = try reconstruct([lines])
        XCTAssertEqual(middle[0].elements.map(\.kind), [.paragraph])
        XCTAssertEqual(middle[0].elements[0].text, texts.joined(separator: " "))
        for role in [PdfLayoutRole.tableCell, .listItem, .caption, .heading, .sidebar] {
            let pages = try reconstruct((0..<3).map { body() + [folio(String(17 + $0), role: role)] })
            XCTAssertFalse(pages.flatMap(\.elements).contains { $0.kind == .pageFooter || $0.kind == .pageHeader })
            try assertMapping(pages)
        }
        let numberedList = try reconstruct((0..<3).map { body() + [folio("\(17 + $0)."), folio("[\(17 + $0)]", y: 0.97)] })
        XCTAssertFalse(numberedList.flatMap(\.elements).contains { $0.kind == .pageFooter })
        try assertMapping(middle)
    }

    func testDocumentSequenceOverridesOnlyCompetingFootnoteAndPullQuoteGuesses() throws {
        for role in [PdfLayoutRole.footnote, .pullQuote] {
            for y in [CGFloat(0.04), 0.94] {
                let pages = try reconstruct((0..<3).map { index in
                    let number = folio(String(17 + index), y: y, font: 9, role: role)
                    return y < 0.5 ? [number] + body() : body() + [number]
                })
                XCTAssertTrue(pages.allSatisfy { page in
                    (y < 0.5 ? page.elements.first?.kind : page.elements.last?.kind)
                        == (y < 0.5 ? .pageHeader : .pageFooter)
                })
                try assertMapping(pages)
            }
            for labels in [["17"], ["17", "18"], ["17", "17", "17"], ["Page 17"]] {
                let pages = try reconstruct(labels.map { body() + [folio($0, font: 9, role: role)] })
                XCTAssertTrue(pages.allSatisfy { $0.elements.last?.kind == .preservedContent })
                try assertMapping(pages)
            }
            let notes = try reconstruct((0..<3).map { body() + [folio("\($0 + 1). A real referenced note", font: 9, role: role)] })
            XCTAssertFalse(notes.flatMap(\.elements).contains { $0.kind == .pageFooter })
        }
    }

    func testNumericBodyWrapAtEitherPageEdgeWinsOverUnconfirmedPattern() throws {
        let fonts: [CGFloat?] = [12, nil]
        for font in fonts {
            for atTop in [true, false] {
                let values = atTop ? ["2026"] + prose : prose + ["2026"]
                let start: CGFloat = atTop ? 0.08 : 0.81
                let input = values.enumerated().map { offset, value in
                    PdfSemanticLineCandidate(text: value,
                        rect: CGRect(x: 0.12, y: start + CGFloat(offset) * 0.025,
                            width: value == "2026" ? 0.06 : 0.75, height: 0.02),
                        fontSize: font, role: .body, blockID: 0)
                }
                let pages = try reconstruct([input])
                XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph])
                XCTAssertEqual(pages[0].elements[0].text, values.joined(separator: " "))
                try assertMapping(pages)
                var blank = input
                blank[atTop ? 1 : 3].explicitBreakBefore = true
                let separated = try reconstruct([blank])
                XCTAssertEqual(separated[0].elements.count, 2)
                XCTAssertEqual(atTop ? separated[0].elements.first?.kind : separated[0].elements.last?.kind,
                    .preservedContent)
                try assertMapping(separated)
            }
        }
    }

    func testPublicNativeParserHandlesSmallFootersAndCenteredHeadersThroughLayoutRoles() throws {
        for header in [true, false] {
            let specs = (0..<3).map { index in
                TestLayoutPage(boxes: prose.enumerated().map { offset, text in
                    TestLayoutTextBox("body-\(offset)", text: text, x: 0.12,
                        y: 0.3 + CGFloat(offset) * 0.025, width: 0.78, height: 0.022, fontSize: 12)
                } + [TestLayoutTextBox("folio", text: String(17 + index), x: 0.48,
                    y: header ? 0.04 : 0.94, width: 0.08, height: 0.022, fontSize: header ? 12 : 9)])
            }
            let fixture = TestLayoutFixture(name: "folio-role-conflicts", category: "simple", support: .supported,
                pages: specs, expectedMarkerOrder: [], notes: "Real layout role guesses cannot veto corroborated pagination")
            let data = try TestPDFBuilder.layoutPDF(fixture)
            for mode in [PdfLayoutMode.auto, .always] {
                let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                    cleanup: .minimal, extractCoverImage: false)).parse(data: data)
                for (index, page) in book.pages.enumerated() {
                    let numbers = page.elements.filter { $0.kind == (header ? .pageHeader : .pageFooter) }
                    XCTAssertEqual(numbers.map(\.text), [String(17 + index)], "\(mode), header=\(header)")
                }
                try assertMapping(book.pages)
            }
        }
    }

    func testLargeChapterNumbersAndSameRowNumericCellsCannotBecomeFolios() throws {
        let chapters = try reconstruct((0..<3).map { index in
            [PdfSemanticLineCandidate(text: String(index + 1), rect: CGRect(x: 0.12, y: 0.04, width: 0.04, height: 0.04),
                fontSize: 24, role: .heading)] + body()
        })
        XCTAssertTrue(chapters.allSatisfy { $0.elements.first?.kind == .heading })
        let rows = try reconstruct((0..<3).map { index in
            body() + [folio(String(17 + index), x: 0.2), folio(String(50 + index), x: 0.6)]
        })
        XCTAssertFalse(rows.flatMap(\.elements).contains { $0.kind == .pageFooter })
        try assertMapping(chapters + rows)
    }

    func testDifferentPlacementAndDifferentTotalsDoNotCorroboratePagination() throws {
        let moved = try reconstruct((0..<3).map { index in
            body() + [folio(String(17 + index), x: [CGFloat(0.12), 0.48, 0.82][index])]
        })
        let totals = try reconstruct((0..<3).map { body() + [folio("\(17 + $0) / \(240 + $0)")] })
        for pages in [moved, totals] {
            XCTAssertTrue(pages.allSatisfy { $0.elements.last?.kind == .preservedContent })
            try assertMapping(pages)
        }
    }

    func testOneUnusualPlacementDoesNotDiscardTheSupportedSequence() throws {
        let pages = try reconstruct((0..<5).map { index in
            let x: CGFloat = index == 3 ? 0.48 : index.isMultiple(of: 2) ? 0.05 : 0.91
            return body() + [folio(String(17 + index), x: x)]
        })
        for (index, page) in pages.enumerated() {
            XCTAssertEqual(page.elements.last?.kind, index == 3 ? .preservedContent : .pageFooter)
        }
        try assertMapping(pages)
    }

    func testMissingGeometryCannotInventPaginationEvenWithExplicitLabels() throws {
        let pages = try reconstruct((0..<3).map { index in
            (prose + ["Page \(17 + index)"]).map { PdfSemanticLineCandidate(text: $0) }
        })
        XCTAssertTrue(pages.allSatisfy { $0.elements.map(\.kind) == [.preservedContent] })
        try assertMapping(pages)
    }

    func testRomanAndDecimalSequencesDoNotCorroborateEachOther() throws {
        let mixed = try reconstruct(["iv", "5", "vi"].map { body() + [folio($0)] })
        XCTAssertTrue(mixed.allSatisfy { $0.elements.last?.kind == .preservedContent })
        let invalid = try reconstruct(["IIII", "VX", "17 / 10"].map { body() + [folio($0)] })
        XCTAssertFalse(invalid.flatMap(\.elements).contains { $0.kind == .pageFooter })
        try assertMapping(mixed + invalid)
    }

    func testFilteringRemovesConfirmedPaginationFromEveryExportWithoutChangingSource() throws {
        let pages = try reconstruct((0..<3).map { index in
            [folio("Page \(index + 17)", y: 0.04)] + body() + [folio(String(index + 17))]
        })
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        let chapter = PdfSemanticChapter(id: "pages", title: "Pages", order: 0, elements: elements)
        let options = PdfConversionOptions(elementFilter: .excluding([.pageHeader, .pageFooter]))
        let expected = Array(repeating: prose.joined(separator: " "), count: 3).joined(separator: "\n\n")
        XCTAssertEqual(chapter.toPlainText(options: options), expected)
        XCTAssertEqual(chapter.toMarkdown(options: options), expected)
        XCTAssertFalse(chapter.toHTML(options: options).contains("page-footer"))
        XCTAssertFalse(chapter.toHTML(options: options).contains("page-header"))
        XCTAssertTrue(chapter.toHTML().contains("class=\"page-footer\""))
        XCTAssertTrue(chapter.toPlainText().contains("Page 17"))
        XCTAssertTrue(pages[0].text.hasSuffix("\n17"))
        XCTAssertTrue(elements.allSatisfy { $0.sourcePageIndexes.count == 1 })
        try assertMapping(pages)
    }

    func testPublicOCRParserRetainsTypedPaginationWithMinimalCleanup() throws {
        let text = prose
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let values = text + [String(17 + index)]
                let observations = values.enumerated().map { offset, value in
                    PdfOCREngine.OCRObservation(text: value, rect: CGRect(x: offset == 3 ? 0.48 : 0.12,
                        y: offset == 3 ? 0.94 : 0.3 + CGFloat(offset) * 0.025,
                        width: offset == 3 ? 0.04 : 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
                }
                return .init(text: values.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", ""]))
        XCTAssertTrue(book.pages.allSatisfy { $0.elements.last?.kind == .pageFooter })
        XCTAssertEqual(book.pages[0].elements.last?.text, "17")
        XCTAssertTrue(book.pages[0].text.hasSuffix("17"))
        XCTAssertFalse(book.toPlainText(options: .init(elementFilter: .only([.paragraph]))).contains("17"))
        try assertMapping(book.pages)
    }

    func testPublicNativeParserRetainsTypedPaginationWithMinimalCleanup() throws {
        let specs = (0..<3).map { index in
            TestLayoutPage(boxes: prose.enumerated().map { offset, text in
                TestLayoutTextBox("body-\(offset)", text: text, x: 0.12, y: 0.3 + CGFloat(offset) * 0.025,
                    width: 0.78, height: 0.022, fontSize: 12)
            } + [TestLayoutTextBox("folio", text: String(17 + index), x: 0.48, y: 0.94,
                width: 0.08, height: 0.022, fontSize: 12)])
        }
        let fixture = TestLayoutFixture(name: "retained-folios", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Pagination is typed without cleanup deleting source")
        let data = try TestPDFBuilder.layoutPDF(fixture)
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                cleanup: .minimal, extractCoverImage: false)).parse(data: data)
            for (index, page) in book.pages.enumerated() {
                XCTAssertEqual(page.elements.last?.kind, .pageFooter, "layout \(mode)")
                XCTAssertEqual(page.elements.last?.text, String(index + 17))
            }
            try assertMapping(book.pages)
        }
    }

    private func body(y: CGFloat = 0.3, font: CGFloat? = 12) -> [PdfSemanticLineCandidate] {
        prose.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: 0.12, y: y + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                fontSize: font, role: .body, blockID: 0)
        }
    }

    private func folio(_ text: String, y: CGFloat = 0.94, x: CGFloat = 0.48,
                       font: CGFloat? = 12, role: PdfLayoutRole = .body) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: x, y: y, width: 0.04, height: 0.015),
            fontSize: font, role: role, blockID: 0)
    }

    private func reconstruct(_ inputs: [[PdfSemanticLineCandidate]], allowsContinuity: Bool = true) throws -> [PdfPageContent] {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = inputs.enumerated().map { index, lines -> PdfPageContent in
            let text = lines.map(\.text).joined(separator: "\n")
            evidence[index] = PdfSemanticPageEvidence.capture(text: text, candidates: lines,
                cleanup: .minimal, allowsPageContinuity: allowsContinuity)
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        XCTAssertEqual(evidence.count, inputs.count)
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence)
        return pages.map { page in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text,
                extractionSource: page.extractionSource, confidence: page.confidence,
                elements: result.elements, continuityEdges: result.edges)
        }
    }

    private func assertMapping(_ pages: [PdfPageContent], file: StaticString = #filePath, line: UInt = #line) throws {
        for page in pages {
            let spans = page.elements.flatMap(\.sourceSpans)
            XCTAssertEqual(try spans.map { try $0.sourceText(in: page) }.joined().filter { !$0.isWhitespace },
                page.text.filter { !$0.isWhitespace }, file: file, line: line)
            var previousEnd = 0
            for span in spans {
                XCTAssertGreaterThanOrEqual(span.sourceRange.location, previousEnd, file: file, line: line)
                previousEnd = span.sourceRange.upperBound
            }
            for element in page.elements {
                for span in element.sourceSpans {
                    XCTAssertEqual(try span.sourceText(in: page), try span.outputRange.substring(in: element.text), file: file, line: line)
                }
            }
        }
    }
}
