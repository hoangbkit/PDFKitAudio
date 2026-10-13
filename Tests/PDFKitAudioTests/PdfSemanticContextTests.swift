import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

/// Declared source memberships, including short passages with independent context.
/// These are original fixtures, not a reproduction of the user's unavailable PDF.
final class PdfSemanticContextTests: XCTestCase {
    private let short = [
        "Small independent services work together to deliver useful behavior and",
        "keep their responsibilities clear while preserving the complete discussion."
    ]
    private let body = [
        "An ordinary body paragraph establishes the document's reading rhythm.",
        "Its physical lines use consistent spacing and familiar body typography.",
        "The final line completes the discussion with enough context for readers."
    ]

    func testTwoLinePassageBorrowsFromEitherAdjacentPageForNativeAndOCR() throws {
        let fonts: [CGFloat?] = [12, nil]
        for font in fonts {
            for donorFirst in [true, false] {
                let inputs = donorFirst ? [lines(body, font: font), lines(short, font: font)]
                    : [lines(short, font: font), lines(body, font: font)]
                let pages = try reconstruct(inputs)
                let target = pages[donorFirst ? 1 : 0]
                XCTAssertEqual(target.elements.map(\.kind), [.paragraph])
                XCTAssertEqual(target.elements.map(\.text), [short.joined(separator: " ")])
                XCTAssertEqual(target.text, short.joined(separator: "\n"))
                // Reusing spacing does not authorize joining pages with blank tails.
                let document = PdfSemanticContentBuilder.elements(from: pages)
                XCTAssertEqual(document.count, 2)
                XCTAssertEqual(document[1].leadingBoundary?.decision, .unresolved)
                XCTAssertTrue(document.allSatisfy { $0.kind == .paragraph })
                try assertSourceConservation(pages)
            }
        }
    }

    func testSamePageProfileSupportsShortLaneWithoutAuthorizingColumnJoin() throws {
        let inputs = lines(short, lane: "left", x: 0.08, width: 0.32)
            + lines(body, lane: "right", x: 0.56, width: 0.32)
        let page = try XCTUnwrap(reconstruct([inputs]).first)
        XCTAssertEqual(page.elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(page.elements.map(\.text), [short.joined(separator: " "), body.joined(separator: " ")])
        XCTAssertEqual(page.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(page.elements[1].leadingBoundary?.reasons.contains(.columnTransition) == true)
        XCTAssertTrue(page.elements.allSatisfy { $0.continuations.isEmpty })
        try assertSourceConservation([page])
    }

    func testMiddlePageParagraphsKeepTypeBesideUnknownContentIncludingOneLineParagraph() throws {
        let single = "This is a complete one-line paragraph in the middle of the page."
        let inputs = [PdfSemanticLineCandidate(text: "Unknown opening material")]
            + lines(body)
            + lines(short, y: 0.24)
            + lines([single], y: 0.38)
            + [PdfSemanticLineCandidate(text: "Unknown closing material")]
        let page = try XCTUnwrap(reconstruct([inputs]).first)
        XCTAssertEqual(page.elements.map(\.kind), [.preservedContent, .paragraph, .paragraph, .paragraph, .preservedContent])
        XCTAssertEqual(page.elements.map(\.text), ["Unknown opening material", body.joined(separator: " "),
            short.joined(separator: " "), single, "Unknown closing material"])
        XCTAssertEqual(page.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertEqual(page.elements[2].leadingBoundary?.decision, .newParagraph)
        XCTAssertEqual(page.elements[3].leadingBoundary?.decision, .newParagraph)
        XCTAssertEqual(page.elements[4].leadingBoundary?.decision, .unresolved)
        let chapter = PdfSemanticChapter(id: "middle", title: "Middle", order: 0, elements: page.elements)
        let options = PdfConversionOptions(elementFilter: .only([.paragraph]))
        let expected = [body.joined(separator: " "), short.joined(separator: " "), single].joined(separator: "\n\n")
        XCTAssertEqual(chapter.toPlainText(options: options), expected)
        XCTAssertEqual(chapter.toMarkdown(options: options), expected)
        XCTAssertTrue(chapter.toHTML(options: options).contains("<p data-boundary=\"unresolved\">"))
        XCTAssertFalse(chapter.toHTML(options: options).contains("<pre"))
        try assertSourceConservation([page])
    }

    func testIncompatibleOrUnreliableDonorsDoNotPromoteSparsePassage() throws {
        let donors = [
            lines(body, font: 18),
            lines(body, width: 0.40),
            lines(body, height: 0.035),
            lines(body, font: nil),
            lines(body, role: .tableCell),
            lines(["// first source comment with enough words", "// second source comment with enough words",
                   "// third source comment with enough words"])
        ]
        for donor in donors {
            let pages = try reconstruct([lines(short), donor])
            XCTAssertEqual(pages[0].elements.map(\.kind), [.preservedContent, .preservedContent])
            XCTAssertEqual(pages[0].elements.map(\.text), short)
            try assertSourceConservation(pages)
        }
        let unreliable = try reconstruct([lines(short), lines(body)], unreliablePages: [1])
        XCTAssertEqual(unreliable[0].elements.map(\.kind), [.preservedContent, .preservedContent])
    }

    func testConflictingIndependentSpacingProfilesAbstainDeterministically() throws {
        for reversed in [false, true] {
            let first = lines(body, step: reversed ? 0.04 : 0.025)
            let last = lines(body, step: reversed ? 0.025 : 0.04)
            let pages = try reconstruct([first, lines(short), last])
            XCTAssertEqual(pages[1].elements.map(\.kind), [.preservedContent, .preservedContent])
            XCTAssertEqual(pages[1].elements.map(\.text), short)
            try assertSourceConservation(pages)
        }
    }

    func testBorrowedProfilesDoNotPropagateOrSkipEmptyPages() throws {
        for inputs in [[lines(body), lines(short), lines(short)], [lines(body), [], lines(short)]] {
            let pages = try reconstruct(inputs)
            XCTAssertEqual(pages[2].elements.map(\.kind), [.preservedContent, .preservedContent])
            XCTAssertEqual(pages[2].elements.map(\.text), short)
            if !inputs[1].isEmpty { XCTAssertEqual(pages[1].elements.map(\.kind), [.paragraph]) }
            try assertSourceConservation(pages)
        }
    }

    func testLocalProfileWinsOverDifferentNeighborSpacing() throws {
        let pages = try reconstruct([lines(body, step: 0.04), lines(body)])
        XCTAssertEqual(pages.map { $0.elements.count }, [1, 1])
        XCTAssertTrue(pages.allSatisfy { $0.elements[0].kind == .paragraph })
        try assertSourceConservation(pages)
    }

    func testSamePageDonorTakesPrecedenceOverDifferentNeighborSpacing() throws {
        let target = lines(short, lane: "left", x: 0.08, width: 0.32, step: 0.04)
            + lines(body, lane: "right", x: 0.56, width: 0.32, step: 0.04)
        let pages = try reconstruct([target, lines(body, width: 0.32)])
        XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(pages[0].elements[0].text, short.joined(separator: " "))
        XCTAssertEqual(pages[0].elements[1].leadingBoundary?.decision, .unresolved)
        try assertSourceConservation(pages)
    }

    func testTextualCueResolvesOnlyModestSpacingOutlierAfterContextIsAvailable() throws {
        for lowercase in [true, false] {
            let text = [short[0], lowercase ? short[1] : "Keep their responsibilities clear while preserving the discussion."]
            let pages = try reconstruct([lines(text, step: 0.032), lines(body)])
            XCTAssertEqual(pages[0].elements.count, lowercase ? 1 : 2)
            XCTAssertEqual(pages[0].elements.map(\.text), lowercase ? [text.joined(separator: " ")] : text)
            if !lowercase { XCTAssertEqual(pages[0].elements[1].leadingBoundary?.decision, .unresolved) }
            try assertSourceConservation(pages)
        }
    }

    func testLargeRepeatedGapsDoNotBecomeAnOrdinaryLineSpacingBaseline() throws {
        let page = try XCTUnwrap(reconstruct([lines(body, step: 0.15)]).first)
        XCTAssertEqual(page.elements.map(\.kind), [.preservedContent, .preservedContent, .preservedContent])
        XCTAssertEqual(page.elements.map(\.text), body)
        try assertSourceConservation([page])
    }

    func testBorrowingSpacingDoesNotAuthorizePageContinuationEvenAtPageEdges() throws {
        let title = PdfSemanticLineCandidate(text: "Unclassified opening title",
            rect: CGRect(x: 0.12, y: 0.60, width: 0.75, height: 0.02), fontSize: 20, role: .unknown)
        let pages = try reconstruct([[title] + lines(short, y: 0.74), lines(body)])
        XCTAssertEqual(pages[0].elements.map(\.kind), [.preservedContent, .paragraph])
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        XCTAssertEqual(elements.count, 3)
        XCTAssertEqual(elements.last?.leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(elements.allSatisfy { $0.sourcePageIndexes.count == 1 })
        try assertSourceConservation(pages)
    }

    func testBorrowedSpacingCannotOverrideBlanksGapsIndentationStylesOrBacktracking() throws {
        for barrier in ["blank", "gap", "indent", "font", "reverse", "tooTight"] {
            var target = lines(short, step: barrier == "gap" ? 0.08 : barrier == "tooTight" ? 0.018 : 0.025)
            if barrier == "blank" { target[1].explicitBreakBefore = true }
            if barrier == "indent" { target[1] = lines([short[1]], y: 0.145, x: 0.22, width: 0.65)[0] }
            if barrier == "font" { target[1] = lines([short[1]], y: 0.145, font: 15)[0] }
            if barrier == "reverse" { target[1] = lines([short[1]], y: 0.10)[0] }
            let pages = try reconstruct([target, lines(body)])
            XCTAssertEqual(pages[0].elements.count, 2, barrier)
            XCTAssertEqual(pages[0].elements.map(\.text), short, barrier)
            XCTAssertEqual(pages[0].elements[1].leadingBoundary?.decision, .unresolved, barrier)
            try assertSourceConservation(pages)
        }
    }

    func testUppercaseStartDoesNotBlockOrdinaryWrapWithBorrowedProfile() throws {
        let text = ["The first sentence ends at this physical line boundary.",
                    "Another sentence continues inside the same body paragraph."]
        let pages = try reconstruct([lines(text), lines(body)])
        XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph])
        XCTAssertEqual(pages[0].elements.map(\.text), [text.joined(separator: " ")])
        try assertSourceConservation(pages)
    }

    func testRepeatedTwoLineParagraphsLearnWithinParagraphSpacingInsteadOfGaps() throws {
        let paragraph = [short[0], short[1]]
        let inputs = lines(paragraph) + lines(paragraph, y: 0.24) + lines(paragraph, y: 0.36)
        let page = try XCTUnwrap(reconstruct([inputs]).first)
        XCTAssertEqual(page.elements.map(\.kind), [.paragraph, .paragraph, .paragraph])
        XCTAssertEqual(page.elements.map(\.text), Array(repeating: paragraph.joined(separator: " "), count: 3))
        XCTAssertEqual(page.elements.dropFirst().map { $0.leadingBoundary?.decision }, [.newParagraph, .newParagraph])
        try assertSourceConservation([page])
    }

    func testPublicNativeParserUsesContextForShortPageWithoutChangingCanonicalText() throws {
        // Reuse lengths/typography across the two pages, with no running-matter cleanup.
        let texts = [Array(body.prefix(2)), body]
        let fixture = TestLayoutFixture(name: "short-context", category: "simple", support: .supported,
            pages: texts.map { values in
                .init(boxes: values.enumerated().map { index, text in
                    TestLayoutTextBox("line-\(index)", text: text, x: 0.12,
                        y: 0.12 + CGFloat(index) * 0.025, width: 0.78, height: 0.022, fontSize: 12)
                })
            }, expectedMarkerOrder: [], notes: "Short page uses compatible independently measured neighbor")
        let data = try TestPDFBuilder.layoutPDF(fixture)
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                cleanup: .minimal, extractCoverImage: false)).parse(data: data)
            XCTAssertEqual(book.pages[0].elements.map(\.kind), [.paragraph], "\(mode)")
            XCTAssertEqual(book.pages[0].elements.map(\.text), [texts[0].joined(separator: " ")])
            XCTAssertEqual(PdfSemanticPageEvidence.textLines(book.pages[0].text).map(\.text), texts[0])
            XCTAssertEqual(book.semanticDocument.chapters.flatMap(\.elements).count, 2)
            try assertSourceConservation(book.pages)
        }
    }

    func testPublicOCRParserUsesShortPageContextAndRetainsExportAndSourceMapping() throws {
        let texts = [short, body]
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let values = texts[index]
                let observations = values.enumerated().map { offset, text in
                    PdfOCREngine.OCRObservation(text: text,
                        rect: CGRect(x: 0.12, y: 0.12 + CGFloat(offset) * 0.025, width: 0.75, height: 0.02),
                        confidence: 1, sourceOrder: offset)
                }
                return .init(text: values.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", ""]))
        XCTAssertEqual(book.pages[0].elements.map(\.kind), [.paragraph])
        XCTAssertEqual(book.pages[0].elements.map(\.text), [short.joined(separator: " ")])
        let expected = texts.map { $0.joined(separator: " ") }.joined(separator: "\n\n")
        XCTAssertEqual(book.toPlainText(), expected)
        XCTAssertEqual(book.pages.map(\.text), texts.map { $0.joined(separator: "\n") })
        XCTAssertFalse(book.toHTML().contains("<pre"))
        try assertSourceConservation(book.pages)
    }

    func testSourceOrderBodyContextSurvivesOuterFoliosAndCleanupWithoutEnablingPageJoins() throws {
        let fonts: [CGFloat?] = [12, nil]
        for font in fonts {
            for x in [CGFloat(0.02), 0.94] {
                for cleaned in [true, false] {
                    let donor = lines(body, font: font) + lines(["18"], y: 0.94, x: x, width: 0.04, font: font)
                    XCTAssertFalse(PdfSemanticPageEvidence.hasMonotonicSourceOrder(donor))
                    let pages = try reconstruct([lines(short, y: 0.74, font: font), donor],
                        unreliablePages: [1], sourceOrderPages: [1], removingLastLinePages: cleaned ? [1] : [])
                    XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph])
                    XCTAssertEqual(pages[0].elements[0].text, short.joined(separator: " "))
                    let document = PdfSemanticContentBuilder.elements(from: pages)
                    XCTAssertEqual(document.count, cleaned ? 2 : 3)
                    XCTAssertEqual(document[1].leadingBoundary?.decision, .unresolved)
                    XCTAssertTrue(document.allSatisfy { $0.sourcePageIndexes.count == 1 })
                    try assertSourceConservation(pages)
                }
            }
        }
    }

    func testSourceOrderContextRejectsBacktrackingMissingGeometryAndUntrustedLayout() throws {
        let number = lines(["18"], y: 0.94, x: 0.94, width: 0.04)
        var reverse = lines(body)
        reverse.swapAt(0, 1)
        let missing = [PdfSemanticLineCandidate(text: body[0])] + Array(lines(body).dropFirst())
        for donor in [reverse + number, missing + number] {
            for cleaned in [true, false] {
                let pages = try reconstruct([lines(short), donor], unreliablePages: [1], sourceOrderPages: [1],
                    removingLastLinePages: cleaned ? [1] : [])
                XCTAssertEqual(pages[0].elements.map(\.kind), [.preservedContent, .preservedContent])
                try assertSourceConservation(pages)
            }
        }
        // Identical geometry from a rejected layout is not source-order fallback.
        let untrusted = try reconstruct([lines(short), lines(body) + number], unreliablePages: [1])
        XCTAssertEqual(untrusted[0].elements.map(\.kind), [.preservedContent, .preservedContent])
    }

    private func lines(_ texts: [String], lane: String = "source", y: CGFloat = 0.12,
                       x: CGFloat = 0.12, width: CGFloat = 0.75, height: CGFloat = 0.02,
                       step: CGFloat = 0.025, font: CGFloat? = 12,
                       role: PdfLayoutRole = .body) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: x, y: y + CGFloat(index) * step, width: width, height: height),
                fontSize: font, role: role, lane: lane, blockID: 0)
        }
    }

    private func reconstruct(_ inputs: [[PdfSemanticLineCandidate]], unreliablePages: Set<Int> = [],
                             sourceOrderPages: Set<Int> = [], removingLastLinePages: Set<Int> = []) throws -> [PdfPageContent] {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = inputs.enumerated().map { index, candidates -> PdfPageContent in
            var text = candidates.map(\.text).joined(separator: "\n")
            evidence[index] = PdfSemanticPageEvidence.capture(text: text, candidates: candidates,
                cleanup: .minimal, allowsPageContinuity: !unreliablePages.contains(index),
                usesSourceOrder: sourceOrderPages.contains(index))
            if removingLastLinePages.contains(index) {
                let cleaned = candidates.dropLast().map(\.text).joined(separator: "\n")
                evidence[index] = evidence[index]?.removingLines([candidates.count - 1], from: text, newText: cleaned)
                text = cleaned
            }
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence)
        return pages.map { page in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text,
                extractionSource: page.extractionSource, confidence: page.confidence,
                elements: result.elements, continuityEdges: result.edges)
        }
    }

    private func assertSourceConservation(_ pages: [PdfPageContent], file: StaticString = #filePath, line: UInt = #line) throws {
        for page in pages {
            let spans = page.elements.flatMap(\.sourceSpans)
            var previousEnd = 0
            for span in spans {
                XCTAssertGreaterThanOrEqual(span.sourceRange.location, previousEnd, file: file, line: line)
                previousEnd = span.sourceRange.upperBound
            }
            XCTAssertEqual(try spans.map { try $0.sourceText(in: page) }.joined().filter { !$0.isWhitespace },
                page.text.filter { !$0.isWhitespace }, file: file, line: line)
            for element in page.elements {
                for span in element.sourceSpans {
                    XCTAssertEqual(try span.sourceText(in: page), try span.outputRange.substring(in: element.text), file: file, line: line)
                }
            }
        }
    }
}
