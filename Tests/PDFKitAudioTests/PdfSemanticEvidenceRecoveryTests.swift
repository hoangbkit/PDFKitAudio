import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticEvidenceRecoveryTests: XCTestCase {
    private let prose = [
        "The first physical line contains enough words to establish prose.",
        "The second physical line continues with useful details for readers.",
        "The third physical line completes this ordinary body paragraph."
    ]

    func testUniqueSuffixSurvivesMismatchWithoutBorrowingUnknownGeometry() throws {
        let candidates = body(prose) + [folio()]
        let texts = ["An unmatched body line."] + Array(prose.dropFirst()) + ["Page 17"]
        let evidence = try capture(texts, candidates)
        XCTAssertEqual(evidence.lines.map(\.isAligned), [false, true, true, true])
        XCTAssertNil(evidence.lines[0].rect)
        XCTAssertEqual(evidence.lines[1].rect, candidates[1].rect)
        XCTAssertFalse(evidence.allowsPageContinuity)
        XCTAssertFalse(evidence.canSupplyBodyContext(excluding: [3]))
        XCTAssertTrue(evidence.diagnostics.contains { $0.code == .unmatchedText && $0.sourceRange == evidence.lines[0].range })
        try assertConservation(texts.joined(separator: "\n"), evidence: evidence)
    }

    func testCompleteRepeatedSequenceRetainsExactOccurrenceGeometry() throws {
        let texts = [prose[0], prose[0], prose[0]]
        let candidates = body(texts)
        let evidence = try capture(texts, candidates)
        XCTAssertEqual(evidence.lines.map(\.rect), candidates.map(\.rect))
        XCTAssertTrue(evidence.allowsPageContinuity)
        XCTAssertTrue(evidence.diagnostics.isEmpty)
    }

    func testPartialRecoveryNeverGuessesBetweenRepeatedOccurrences() throws {
        let candidates = body(["Repeated", "Repeated", "Unique ending"])
        let evidence = try capture(["Changed", "Repeated", "Unique ending"], candidates)
        XCTAssertEqual(evidence.lines.map(\.isAligned), [false, false, true])
        XCTAssertNil(evidence.lines[1].rect)
        XCTAssertTrue(evidence.diagnostics.contains { $0.code == .ambiguousText && $0.sourceRange == evidence.lines[1].range })
        XCTAssertEqual(evidence.lines[2].rect, candidates[2].rect)
    }

    func testRepeatedActualLinesCannotReuseOneCandidateBox() throws {
        let evidence = try capture(["Repeated", "Repeated", "Unique ending"], body(["Repeated", "Unique ending"]))
        XCTAssertEqual(evidence.lines.map(\.isAligned), [false, false, true])
        XCTAssertEqual(evidence.diagnostics.filter { $0.code == .ambiguousText }.count, 2)
    }

    func testCrossingUniqueAnchorsAreBothRejected() throws {
        let candidates = body(["First", "Second", "Third", "Last"])
        let evidence = try capture(["First", "Third", "Second", "Last"], candidates)
        XCTAssertEqual(evidence.lines.map(\.isAligned), [true, false, false, true])
        XCTAssertEqual(evidence.diagnostics.filter { $0.code == .conflictingSourceOrder }.count, 2)
        XCTAssertTrue(evidence.lines[3].alignmentBarrierBefore)
        XCTAssertFalse(evidence.allowsPageContinuity)
        try assertConservation("First\nThird\nSecond\nLast", evidence: evidence)
    }

    func testCandidateGapCannotCreateNewAdjacencyOrColumnTransition() throws {
        let transition = PdfSemanticColumnTransition(previousBlockID: 0, fromLane: "body", confidence: 1)
        var candidates = body(prose)
        candidates.append(.init(text: "A later line continues the body discussion.", rect: CGRect(x: 0.12, y: 0.40, width: 0.75, height: 0.02),
            fontSize: 12, role: .body, lane: "body", blockID: 0, transitionBefore: transition))
        let texts = [prose[0], prose[2], candidates[3].text]
        let evidence = try capture(texts, candidates)
        XCTAssertTrue(evidence.lines[1].alignmentBarrierBefore)
        XCTAssertNil(evidence.lines[2].transitionBefore)
        XCTAssertFalse(evidence.canSupplyBodyContext(excluding: []))
        let page = makePage(texts.joined(separator: "\n"))
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence)
        XCTAssertFalse(result.elements.contains { $0.sourceSpans.contains { $0.sourceRange.location == 0 }
            && $0.text.contains(prose[2]) })
        try assertConservation(page.text, evidence: evidence)
    }

    func testCompletelyUnmatchedPagePreservesTextAndReportsFallback() throws {
        let text = "Unknown content\n\nSecond unknown line."
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: [], cleanup: .minimal))
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: makePage(text), evidence: evidence)
        XCTAssertEqual(result.elements.map(\.text), [text])
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent])
        XCTAssertEqual(result.diagnostics.filter { $0.code == .unmatchedText }.count, 2)
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconstructionFallback })
    }

    func testInvalidAndAbsentBoxesRemainLocalAndInspectable() throws {
        let inputs = [PdfSemanticLineCandidate(text: "No box"),
            PdfSemanticLineCandidate(text: "Invalid box", rect: CGRect(x: -0.2, y: 0.3, width: 0.5, height: 0.02)), folio()]
        let evidence = try capture(inputs.map(\.text), inputs)
        XCTAssertNil(evidence.lines[0].rect)
        XCTAssertNil(evidence.lines[1].rect)
        XCTAssertEqual(evidence.lines[2].rect, inputs[2].rect)
        XCTAssertEqual(evidence.diagnostics.map(\.code), [.missingGeometry, .invalidGeometry])
    }

    func testRoleConfidenceAndSignalsSurviveCaptureAndCleanupRebasing() throws {
        let inputs: [PdfSemanticLineCandidate] = [.init(text: "Header", rect: CGRect(x: 0.1, y: 0.02, width: 0.4, height: 0.02), role: .runningMatter)]
            + body(prose) + [folio(role: .listItem)]
        let old = inputs.map(\.text).joined(separator: "\n")
        let evidence = try capture(inputs.map(\.text), inputs)
        let cleaned = (prose + ["Page 17"]).joined(separator: "\n")
        let remapped = try XCTUnwrap(evidence.removingLines([0], from: old, newText: cleaned))
        XCTAssertEqual(remapped.lines.last?.roleConfidence, 0.96)
        XCTAssertEqual(remapped.lines.last?.roleSignals, ["explicit list marker"])
        XCTAssertEqual(remapped.lines.last?.role, .listItem)
        XCTAssertEqual(try remapped.lines.last?.range.substring(in: cleaned), "Page 17")
        XCTAssertFalse(remapped.lines[0].explicitBreakBefore)
    }

    func testCleanupRemapsDiagnosticsAndDropsRemovedOccurrences() throws {
        let texts = ["Unknown header"] + prose + ["Unknown footer"]
        let inputs = [PdfSemanticLineCandidate(text: texts[0])] + body(prose) + [.init(text: texts.last!)]
        let evidence = try capture(texts, inputs)
        let old = texts.joined(separator: "\n"), cleaned = texts.dropFirst().joined(separator: "\n")
        let remapped = try XCTUnwrap(evidence.removingLines([0], from: old, newText: cleaned))
        XCTAssertEqual(remapped.diagnostics.count, 1)
        XCTAssertEqual(try remapped.diagnostics[0].sourceRange?.substring(in: cleaned), "Unknown footer")
        XCTAssertNotEqual(remapped.diagnostics[0].sourceRange, evidence.diagnostics.last?.sourceRange)
        XCTAssertEqual(evidence.diagnostics.count, 2)
    }

    func testCleanupMismatchPreservesUniqueRegionsWithoutReusingStaleOffsets() throws {
        let inputs = body(prose) + [folio()]
        let evidence = try capture(inputs.map(\.text), inputs)
        let old = inputs.map(\.text).joined(separator: "\n")
        let cleaned = (Array(prose.prefix(2)) + ["Changed text 🐈", "Page 17"]).joined(separator: "\n")
        let remapped = try XCTUnwrap(evidence.removingLines([], from: old, newText: cleaned))
        XCTAssertEqual(remapped.lines.map(\.isAligned), [true, true, false, true])
        XCTAssertNil(remapped.lines[2].rect)
        XCTAssertEqual(remapped.lines[3].rect, inputs[3].rect)
        XCTAssertFalse(remapped.allowsPageContinuity)
        XCTAssertTrue(remapped.diagnostics.contains { $0.code == .cleanupAlignmentFailure })
        try assertConservation(cleaned, evidence: remapped)
    }

    func testMergedPhysicalLinesKeepWeakestRoleConfidenceWithoutInventingBox() throws {
        let inputs = [PdfSemanticLineCandidate(text: "An impor-", rect: CGRect(x: 0.1, y: 0.3, width: 0.5, height: 0.02),
            role: .body, roleConfidence: 0.9, roleSignals: ["first"]),
            PdfSemanticLineCandidate(text: "tant detail.", rect: CGRect(x: 0.1, y: 0.33, width: 0.5, height: 0.02),
                role: .body, roleConfidence: 0.7, roleSignals: ["second"])]
        let text = PdfTextCleaner.cleanPage(inputs.map(\.text).joined(separator: "\n"), configuration: .audiobookDefault)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: inputs, cleanup: .audiobookDefault))
        XCTAssertEqual(evidence.lines.count, 1)
        XCTAssertNil(evidence.lines[0].rect)
        XCTAssertEqual(evidence.lines[0].roleConfidence, 0.7)
        XCTAssertEqual(evidence.lines[0].roleSignals, ["first", "second"])
        XCTAssertEqual(evidence.diagnostics.map(\.code), [.mergedPhysicalLines])
    }

    func testPaginationRejectionsHaveReasonsWithoutChangingClassification() throws {
        for (candidate, reason) in [(folio(role: .listItem), PdfSemanticDiagnosticCode.paginationRoleConflict),
            (folio(y: 0.65), .paginationGeometryRejected),
            (folio(text: "17"), .paginationSequenceUnconfirmed)] {
            let inputs = body(prose) + [candidate]
            let evidence = try capture(inputs.map(\.text), inputs)
            let page = makePage(inputs.map(\.text).joined(separator: "\n"))
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence)
            XCTAssertTrue(result.diagnostics.contains { $0.code == reason && $0.sourceRange == evidence.lines.last?.range })
            XCTAssertFalse(result.elements.contains { $0.kind == .pageFooter })
        }
    }

    func testPublicOCRPathRetainsDiagnosticsWhenNativeTextIsDropped() throws {
        let texts = prose + ["17"]
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, retainNativeText: false, ocrRecognizer: { _, _ in
                .init(text: texts.joined(separator: "\n"), confidence: 1, observations: texts.enumerated().map { index, text in
                    .init(text: text, rect: CGRect(x: index == 3 ? 0.48 : 0.12,
                        y: index == 3 ? 0.94 : 0.30 + CGFloat(index) * 0.025,
                        width: index == 3 ? 0.10 : 0.75, height: 0.02), confidence: 1, sourceOrder: index)
                })
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: [""]))
        let page = try XCTUnwrap(book.pages.first)
        XCTAssertTrue(page.nativeText.isEmpty)
        XCTAssertTrue(page.semanticDiagnostics.contains { $0.code == .paginationSequenceUnconfirmed })
        for diagnostic in page.semanticDiagnostics {
            if let range = diagnostic.sourceRange { XCTAssertNoThrow(try range.substring(in: page.text)) }
        }
        let canonical = PdfPageContent(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text,
            extractionSource: page.extractionSource, confidence: page.confidence)
        XCTAssertEqual(page, canonical)
        XCTAssertEqual(Set([page, canonical]).count, 1)
    }

    func testTextLinesHandlesUnicodeLineSeparatorsAndCRLFSourceBreaksSafely() throws {
        let text = "\u{2028}First line\n\u{2029}Second line"
        let lines = PdfSemanticPageEvidence.textLines(text)
        XCTAssertEqual(lines.map(\.text), ["First line", "Second line"])
        for line in lines {
            XCTAssertEqual(try line.range.substring(in: text), line.text)
        }

        let crlfSource = "First paragraph.\r\n\r\nSecond paragraph."
        let candidates = [
            PdfSemanticLineCandidate(text: "First paragraph."),
            PdfSemanticLineCandidate(text: "Second paragraph.")
        ]
        let marked = PdfSemanticLineCandidate.markingSourceBreaks(candidates, sourceText: crlfSource)
        XCTAssertEqual(marked.map(\.explicitBreakBefore), [false, true])
    }

    private func body(_ texts: [String]) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: 0.12, y: 0.30 + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                fontSize: 12, role: .body, lane: "body", blockID: 0)
        }
    }

    private func folio(text: String = "Page 17", y: CGFloat = 0.94, role: PdfLayoutRole = .body) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: 0.48, y: y, width: 0.10, height: 0.015), fontSize: 12,
            role: role, lane: "body", blockID: 1, roleConfidence: role == .listItem ? 0.96 : nil,
            roleSignals: role == .listItem ? ["explicit list marker"] : [])
    }

    private func capture(_ texts: [String], _ candidates: [PdfSemanticLineCandidate]) throws -> PdfSemanticPageEvidence {
        try XCTUnwrap(PdfSemanticPageEvidence.capture(text: texts.joined(separator: "\n"), candidates: candidates, cleanup: .minimal))
    }

    private func makePage(_ text: String) -> PdfPageContent {
        .init(pageIndex: 0, nativeText: text, text: text, extractionSource: .native, confidence: 1)
    }

    private func assertConservation(_ text: String, evidence: PdfSemanticPageEvidence,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let page = makePage(text)
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence)
        let spans = result.elements.flatMap(\.sourceSpans)
        let original = try spans.map { try $0.sourceText(in: page) }.joined()
        XCTAssertEqual(original.filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace }, file: file, line: line)
        for element in result.elements {
            for span in element.sourceSpans {
                XCTAssertEqual(try span.sourceText(in: page), try span.outputRange.substring(in: element.text), file: file, line: line)
            }
        }
    }
}
