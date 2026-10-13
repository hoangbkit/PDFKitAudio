import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

/// Pass-1 desired outcomes are scoped strict expected failures, not weakened
/// goldens. Remove each wrapper when its implementation pass resolves the gap.
final class PdfListeningBaselineTests: XCTestCase {
    private let outgoing = [
        "Larger documents require careful reading order.",
        "Every physical line preserves the source wording.",
        "This ordinary prose explains why the program should continue"
    ]
    private let incoming = [
        "to work correctly while preserving sentence continuity.",
        "The following line still belongs to this paragraph.",
        "All contributing source ranges remain available."
    ]

    func testRetainedPaginationMustNotSplitSupportedBodyContinuation() throws {
        let inputs = [body(outgoing, y: 0.74) + [folio("Page 24")],
            [folio("Page 25", y: 0.04)] + body(incoming, y: 0.12)]
        let pages = try reconstruct(inputs)
        XCTAssertEqual(pages[0].elements.last?.kind, .pageFooter)
        XCTAssertEqual(pages[1].elements.first?.kind, .pageHeader)
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        let score = report("retained-pagination-continuation", elements: elements, pages: pages,
            gold: .init(paragraphs: [["0:0", "0:1", "0:2", "1:1", "1:2", "1:3"]], skipped: ["0:3", "1:0"]))
        assertConservation(score)
        XCTAssertEqual(score.missedRunningMatter, 0)
        XCTAssertEqual(score.falseMerges, 0)
        XCTAssertEqual(score.unresolvedParagraphs, 0)
        let spoken = elements.filter { $0.kind != .pageFooter && $0.kind != .pageHeader }
        XCTExpectFailure("#12 pass 5: retained running matter blocks page-edge body adjacency") {
            XCTAssertEqual(spoken.map(\.text), [(outgoing + incoming).joined(separator: " ")])
        }
    }

    func testNativeDashDecoratedFoliosSurviveTheRealRoleClassifierIncorrectly() throws {
        let labels = ["— 17 —", "— 18 —", "— 19 —"]
        let specs = labels.enumerated().map { page, label in
            TestLayoutPage(boxes: outgoing.enumerated().map { index, text in
                TestLayoutTextBox("body-\(page)-\(index)", text: text, x: 0.12,
                    y: 0.30 + CGFloat(index) * 0.025, width: 0.78, height: 0.022, fontSize: 12)
            } + [TestLayoutTextBox("folio-\(page)", text: label,
                x: 0.48, y: 0.94, width: 0.12, height: 0.022, fontSize: 12)])
        }
        let fixture = TestLayoutFixture(name: "listening-decorated-folios", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Original text; actual PDFKit extraction and role classification")
        let data = try TestPDFBuilder.layoutPDF(fixture)
        let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: .always),
            cleanup: .minimal, extractCoverImage: false)).parse(data: data)
        XCTAssertEqual(book.pages.count, 3)
        for (index, page) in book.pages.enumerated() {
            XCTAssertEqual(PdfSemanticPageEvidence.textLines(page.text).map(\.text), outgoing + [labels[index]])
        }
        let score = report("native-decorated-folios", elements: book.chapters.flatMap(\.elements), pages: book.pages,
            gold: .init(paragraphs: (0..<3).map { p in (0..<3).map { "\(p):\($0)" } },
                skipped: ["0:3", "1:3", "2:3"]))
        assertConservation(score)
        XCTExpectFailure("#12 pass 3: a leading dash can become a list role before pagination confirmation") {
            XCTAssertEqual(score.missedRunningMatter, 0)
        }
    }

    func testEstablishedSequenceMustReconsiderSparsePage() throws {
        let inputs = (0..<4).map { page in
            body(page == 3 ? [outgoing[0]] : outgoing, y: 0.30) + [folio(String(17 + page))]
        }
        let pages = try reconstruct(inputs)
        XCTAssertTrue(pages.prefix(3).allSatisfy { $0.elements.last?.kind == .pageFooter })
        let score = report("sparse-sequence-member", elements: pages.flatMap(\.elements), pages: pages,
            gold: .init(paragraphs: (0..<4).map { p in (0..<(p == 3 ? 1 : 3)).map { "\(p):\($0)" } },
                skipped: ["0:3", "1:3", "2:3", "3:1"]))
        assertConservation(score)
        XCTExpectFailure("#12 pass 3: an established sequence cannot rescue a page without two prose lines") {
            XCTAssertEqual(pages[3].elements.last?.kind, .pageFooter)
        }
    }

    func testRepeatedFoliosOutsideFixedTwelvePercentBandNeedReconciliation() throws {
        let pages = try reconstruct((0..<3).map { body(outgoing, y: 0.30) + [folio(String(17 + $0), y: 0.85)] })
        let score = report("inset-footer", elements: pages.flatMap(\.elements), pages: pages,
            gold: .init(paragraphs: (0..<3).map { p in (0..<3).map { "\(p):\($0)" } }, skipped: ["0:3", "1:3", "2:3"]))
        assertConservation(score)
        XCTExpectFailure("#12 pass 3: fixed edge eligibility rejects otherwise separated, repeated folios") {
            XCTAssertEqual(score.missedRunningMatter, 0)
        }
    }

    func testMeaningfulNumbersAreNotAutomaticallySkipped() throws {
        let text = [outgoing[0], "2026", outgoing[1], outgoing[2]]
        let pages = try reconstruct([body(text, y: 0.30)])
        let score = report("numeric-body-content", elements: pages.flatMap(\.elements), pages: pages,
            gold: .init(paragraphs: [["0:0", "0:1", "0:2", "0:3"]], skipped: []))
        assertConservation(score)
        XCTAssertEqual(score.missedRunningMatter, 0)
        XCTAssertEqual(pages[0].elements.map(\.text), [text.joined(separator: " ")])
    }

    func testUnmatchedLineMustNotEraseIndependentFooterEvidence() throws {
        let candidates = body(outgoing, y: 0.30) + [folio("Page 17")]
        let actual = ["An unmatched extracted body line."] + Array(outgoing.dropFirst()) + ["Page 17"]
        let text = actual.joined(separator: "\n")
        let page = PdfPageContent(pageIndex: 0, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        let evidence = PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal)
        let elements = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence).elements
        let score = report("local-alignment-failure", elements: elements, pages: [page],
            gold: .init(paragraphs: [["0:0", "0:1", "0:2"]], skipped: ["0:3"]))
        assertConservation(score)
        XCTExpectFailure("#12 pass 2: one unmatched line invalidates independent page-edge evidence") {
            XCTAssertEqual(elements.filter { $0.kind == .pageFooter }.map(\.text), ["Page 17"])
        }
    }

    func testGenuineHeadingRemainsReadableAndBlocksContinuation() throws {
        let heading = PdfSemanticLineCandidate(text: "Chapter Three",
            rect: CGRect(x: 0.12, y: 0.04, width: 0.3, height: 0.04), fontSize: 24, role: .heading, blockID: 2)
        let pages = try reconstruct([body(outgoing, y: 0.74), [heading] + body(incoming, y: 0.12)])
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        XCTAssertEqual(elements.map(\.kind), [.paragraph, .heading, .paragraph])
        XCTAssertEqual(elements.map(\.text), [outgoing.joined(separator: " "), "Chapter Three", incoming.joined(separator: " ")])
        XCTAssertFalse(elements.contains { $0.sourcePageIndexes == [0, 1] })
    }

    func testMetricsKeepAbstentionsLossAndFalseSkipsSeparate() {
        typealias Block = TestListeningEvaluation.Block
        let gold = TestListeningEvaluation.Gold(paragraphs: [["a", "b"], ["c"]], skipped: ["folio"])
        let score = TestListeningEvaluation.score([
            Block(occurrences: ["a"], isParagraph: false, skipped: false),
            Block(occurrences: ["b"], isParagraph: false, skipped: false),
            Block(occurrences: ["c"], isParagraph: true, skipped: true),
            Block(occurrences: ["folio"], isParagraph: false, skipped: false)
        ], gold: gold)
        XCTAssertEqual(score.falseSplits, 0)
        XCTAssertEqual(score.unresolvedParagraphs, 1)
        XCTAssertEqual(score.meaningfulSkipped, 1)
        XCTAssertEqual(score.missedRunningMatter, 1)
        XCTAssertEqual(score.missingOccurrences, 0)
        let loss = TestListeningEvaluation.score([], gold: gold)
        XCTAssertEqual(loss.missingOccurrences, 4)
        XCTAssertEqual(loss.missedRunningMatter, 0)
        let merge = TestListeningEvaluation.score([
            Block(occurrences: ["a", "b", "c", "folio"], isParagraph: true, skipped: false)
        ], gold: gold)
        XCTAssertEqual(merge.falseMerges, 1)
        XCTAssertEqual(merge.falseSplits, 0)
        let split = TestListeningEvaluation.score([
            Block(occurrences: ["a"], isParagraph: true, skipped: false),
            Block(occurrences: ["b"], isParagraph: true, skipped: false)
        ], gold: gold)
        XCTAssertEqual(split.falseSplits, 1)
        XCTAssertEqual(split.falseMerges, 0)
        let duplicate = TestListeningEvaluation.score([
            Block(occurrences: ["a", "a"], isParagraph: false, skipped: false)
        ], gold: gold)
        XCTAssertEqual(duplicate.duplicatedOccurrences, 1)
        XCTAssertEqual(duplicate.missingOccurrences, 3)
    }

    func testProjectionRequiresWholeOccurrenceAndCorrectPage() throws {
        let pages = (0..<2).map {
            PdfPageContent(pageIndex: $0, nativeText: "Repeated", text: "Repeated", extractionSource: .native, confidence: 1)
        }
        let element = try PdfSemanticElement(content: .preservedContent(text: "RepeRepeated"), sourceSpans: [
            PdfSourceSpan(pageIndex: 0, sourceRange: PdfTextRange(location: 0, length: 4),
                outputRange: PdfTextRange(location: 0, length: 4)),
            PdfSourceSpan(pageIndex: 1, sourceRange: PdfTextRange(location: 0, length: 8),
                outputRange: PdfTextRange(location: 4, length: 8))
        ])
        let projected = TestListeningEvaluation.projection([element], pages: pages)
        XCTAssertEqual(projected[0].occurrences, ["1:0"])
        let score = TestListeningEvaluation.score(projected, gold: .init(paragraphs: [["0:0"], ["1:0"]], skipped: []))
        XCTAssertEqual(score.missingOccurrences, 1)
        XCTAssertEqual(score.unresolvedParagraphs, 1)
    }

    private func body(_ texts: [String], y: CGFloat) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: 0.12, y: y + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                fontSize: 12, role: .body, blockID: 0)
        }
    }

    private func folio(_ text: String, y: CGFloat = 0.94) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: 0.48, y: y, width: 0.10, height: 0.015), fontSize: 12, role: .body, blockID: 1)
    }

    private func reconstruct(_ inputs: [[PdfSemanticLineCandidate]]) throws -> [PdfPageContent] {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = try inputs.enumerated().map { index, lines -> PdfPageContent in
            let text = lines.map(\.text).joined(separator: "\n")
            evidence[index] = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: lines, cleanup: .minimal))
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence)
        return pages.map { page in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.text, text: page.text, extractionSource: .native,
                confidence: 1, elements: result.elements, continuityEdges: result.edges)
        }
    }

    private func report(_ name: String, elements: [PdfSemanticElement], pages: [PdfPageContent],
                        gold: TestListeningEvaluation.Gold) -> TestListeningEvaluation.Score {
        let score = TestListeningEvaluation.score(TestListeningEvaluation.projection(elements, pages: pages), gold: gold)
        print("LISTENING_BASELINE case=\(name) proxy=semantic-type-filter \(score)")
        return score
    }

    private func assertConservation(_ score: TestListeningEvaluation.Score, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(score.meaningfulSkipped, 0, file: file, line: line)
        XCTAssertEqual(score.missingOccurrences, 0, file: file, line: line)
        XCTAssertEqual(score.duplicatedOccurrences, 0, file: file, line: line)
    }
}
