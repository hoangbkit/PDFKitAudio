import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticReconciliationTests: XCTestCase {
    func testMixedPreservedBlockSplitsOnlyConfirmedLineWithExactUnicodeMapping() throws {
        let text = "A meaningful café 🐈 paragraph.\nPage 17\n下一段 keeps its words."
        let (page, evidence) = try fixture(text)
        let original = try element(.preservedContent(text: text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [1: .footer])
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .pageFooter, .preservedContent])
        XCTAssertEqual(result.elements.map(\.text), ["A meaningful café 🐈 paragraph.\n", "Page 17", "\n下一段 keeps its words."])
        XCTAssertEqual(result.elements[2].leadingBoundary?.decision, .newParagraph)
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationSplit })
        try assertExactConservation(result, original: original, page: page)
    }

    func testEveryProvisionalKindIsInspectedAndExplicitStructuresAreProtected() throws {
        let (page, evidence) = try fixture("17")
        let contents: [PdfSemanticContent] = [.paragraph(text: "17"), .heading(level: 2, text: "17"),
            .listItem(marker: nil, text: "17"), .code(language: "swift", text: "17"), .poetry(text: "17"),
            .table(text: "17"), .formula(text: "17"), .caption(text: "17"), .footnote(text: "17"),
            .pageHeader(text: "17"), .pageFooter(text: "17"), .preservedContent(text: "17")]
        XCTAssertEqual(Set(contents.map(\.kind)), Set(PdfElementKind.allCases))
        for content in contents {
            let original = try element(content, page: page)
            let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
            let protected: Set<PdfElementKind> = [.code, .poetry, .table, .formula]
            if protected.contains(content.kind) {
                XCTAssertEqual(result.elements, [original])
                XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationProtectedStructure })
            } else {
                XCTAssertEqual(result.elements.map(\.kind), [.pageFooter])
                XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationConfirmedRunningMatter })
            }
            try assertExactConservation(result, original: original, page: page)
        }
    }

    func testStrongSourceHeadingAndActualListMarkerRemainProtected() throws {
        for role in [PdfLayoutRole.heading, .caption, .sidebar, .tableCell] {
            let (page, evidence) = try fixture("17", role: role, confidence: 0.96)
            let original = try element(.preservedContent(text: "17"), page: page)
            let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
            XCTAssertEqual(result.elements, [original])
            XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationProtectedStructure })
        }
        let (page, evidence) = try fixture("17")
        let list = try element(.listItem(marker: "1.", text: "17"), page: page)
        XCTAssertEqual(reconcile(page, evidence, [list], confirmed: [0: .footer]).elements, [list])
    }

    func testMixedDashListGuessUsesSourceLineRatherThanWholeBlockGrammar() throws {
        let text = "Body text before a mistaken list block.\n— 17 —"
        let (page, base) = try fixture(text)
        let candidates = PdfSemanticPageEvidence.textLines(text).enumerated().map { index, line in
            PdfSemanticLineCandidate(text: line.text, rect: base.lines[index].rect,
                role: .listItem, roleConfidence: 0.96, roleSignals: ["explicit list marker"])
        }
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal))
        let original = try element(.listItem(marker: "—", text: text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [1: .footer])
        XCTAssertEqual(result.elements.map(\.kind), [.listItem, .pageFooter])
        try assertExactConservation(result, original: original, page: page)
    }

    func testNoDocumentDecisionDoesNotInferFromExistingTypesOrPunctuation() throws {
        let (page, evidence) = try fixture("17\nAn ordinary sentence.")
        let original = try element(.pageFooter(text: page.text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [:])
        XCTAssertEqual(result.elements, [original])
        XCTAssertTrue(result.diagnostics.isEmpty)
    }

    func testAmbiguousCrossElementOwnershipDoesNotRewriteEitherElement() throws {
        let (page, evidence) = try fixture("Page 17")
        let first = try element(.preservedContent(text: page.text), page: page)
        let duplicate = try element(.paragraph(text: page.text), page: page)
        let result = reconcile(page, evidence, [first, duplicate], confirmed: [0: .footer])
        XCTAssertEqual(result.elements, [first, duplicate])
        XCTAssertEqual(result.diagnostics.map(\.code), [.reconciliationRejectedMapping])
    }

    func testPartialLineAcrossElementsIsNotGuessedOrMerged() throws {
        let (page, evidence) = try fixture("Page 17")
        let first = try element(.preservedContent(text: "Page "), page: page, location: 0)
        let second = try element(.preservedContent(text: "17"), page: page, location: 5)
        let result = reconcile(page, evidence, [first, second], confirmed: [0: .footer])
        XCTAssertEqual(result.elements, [first, second])
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationRejectedMapping })
    }

    func testMissingOrStaleEvidenceKeepsOriginalAndReportsRejection() throws {
        let (page, evidence) = try fixture("Page 17")
        let original = try element(.preservedContent(text: page.text), page: page)
        let (_, stale) = try fixture("Changed line\nPage 17")
        for source in [Optional<PdfSemanticPageEvidence>.none, stale] {
            let result = reconcile(page, source, [original], confirmed: [0: .footer])
            XCTAssertEqual(result.elements, [original])
            XCTAssertEqual(result.diagnostics.map(\.code), [.reconciliationRejectedMapping])
        }
        let invalidIndex = reconcile(page, evidence, [original], confirmed: [12: .footer])
        XCTAssertEqual(invalidIndex.elements, [original])
    }

    func testMissingGeometryCannotApplyAClaimEvenWithMatchingText() throws {
        let (page, _) = try fixture("Page 17")
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: page.text,
            candidates: [.init(text: page.text)], cleanup: .minimal))
        let original = try element(.preservedContent(text: page.text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
        XCTAssertEqual(result.elements, [original])
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationRejectedMapping })
    }

    func testManyToOneNormalizationAndUnmappedWordsAreNotSplit() throws {
        let (page, evidence) = try fixture("Page 17")
        for output in ["17", "Page 17 extra"] {
            let outputLength = output == "17" ? 2 : 7
            let span = try PdfSourceSpan(pageIndex: 0, sourceRange: .init(location: 0, length: 7),
                outputRange: .init(location: 0, length: outputLength))
            let original = try PdfSemanticElement(content: .preservedContent(text: output), sourceSpans: [span])
            let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
            XCTAssertEqual(result.elements, [original])
            XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationRejectedMapping })
        }
    }

    func testForeignPageAndOverlappingSpansAreRejectedAtomically() throws {
        let (page, evidence) = try fixture("Page 17")
        let own = try PdfSourceSpan(pageIndex: 0, sourceRange: .init(location: 0, length: 7), outputRange: .init(location: 0, length: 7))
        let foreign = try PdfSourceSpan(pageIndex: 1, sourceRange: own.sourceRange, outputRange: own.outputRange)
        for spans in [[own, own], [own, foreign]] {
            let original = try PdfSemanticElement(content: .paragraph(text: page.text), sourceSpans: spans)
            let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
            XCTAssertEqual(result.elements, [original])
            XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationRejectedMapping })
        }
    }

    func testSourceTextMismatchCannotBorrowGeometryByMatchingLengths() throws {
        let (page, evidence) = try fixture("Page 17")
        let original = try element(.preservedContent(text: "Page 18"), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
        XCTAssertEqual(result.elements, [original])
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationRejectedMapping })
    }

    func testSplitPreservesInternalContinuationsAndDropsCrossingOnes() throws {
        let text = "First\nPage 17\nSecond\nThird"
        let (page, evidence) = try fixture(text)
        let offsets = [6, 14, 20]
        let original = try element(.paragraph(text: text), page: page,
            continuations: offsets.map { try .init(outputOffset: $0, reasons: [.columnTransition]) })
        let result = reconcile(page, evidence, [original], confirmed: [1: .footer])
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .pageFooter, .paragraph])
        XCTAssertTrue(result.elements[0].continuations.isEmpty)
        XCTAssertTrue(result.elements[1].continuations.isEmpty)
        // The last piece starts at the newline immediately after Page 17 (13).
        XCTAssertEqual(result.elements[2].continuations.map(\.outputOffset), [7])
        try assertExactConservation(result, original: original, page: page)
    }

    func testWhitespaceOnlyPiecesAreAttachedWithoutCreatingEmptyBlocks() throws {
        let (page, evidence) = try fixture("  Page 17  \n")
        let original = try element(.preservedContent(text: page.text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [0: .footer])
        XCTAssertEqual(result.elements.count, 1)
        XCTAssertEqual(result.elements[0].kind, .pageFooter)
        XCTAssertEqual(result.elements[0].text, page.text)
        try assertExactConservation(result, original: original, page: page)
    }

    func testRepeatedTextUsesExactOccurrenceAndDoesNotRelabelBodyCopy() throws {
        let (page, evidence) = try fixture("17\nBody text.\n17")
        let original = try element(.preservedContent(text: page.text), page: page)
        let result = reconcile(page, evidence, [original], confirmed: [2: .footer])
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .pageFooter])
        XCTAssertEqual(result.elements[0].text, "17\nBody text.\n")
        XCTAssertEqual(result.elements[1].sourceSpans.first?.sourceRange, evidence.lines[2].range)
        try assertExactConservation(result, original: original, page: page)
    }

    func testReconciliationIsIdempotentIncludingIDsDiagnosticsAndBoundaries() throws {
        let (page, evidence) = try fixture("Title\nBody 🐈 text.\nPage 17")
        let original = try element(.preservedContent(text: page.text), page: page)
        let first = reconcile(page, evidence, [original], confirmed: [0: .header, 2: .footer])
        let second = PdfSemanticReconciler.reconcile(page: page, provisional: first, evidence: evidence,
            confirmed: [2: .footer, 0: .header])
        XCTAssertEqual(first.elements, second.elements)
        XCTAssertEqual(first.diagnostics, second.diagnostics)
        XCTAssertEqual(Set(first.elements.map(\.id)).count, first.elements.count)
        try assertExactConservation(first, original: original, page: page)
    }

    func testUnaffectedCallerSuppliedIDRemainsStableWithinProvisionalInput() throws {
        let (page, evidence) = try fixture("Body\nPage 17")
        let body = try element(.paragraph(text: "Body\n"), page: page, id: "keep-this-id")
        let number = try element(.preservedContent(text: "Page 17"), page: page, location: 5)
        let result = reconcile(page, evidence, [body, number], confirmed: [1: .footer])
        XCTAssertEqual(result.elements[0], body)
        XCTAssertNotEqual(result.elements[1].id, number.id)
        XCTAssertEqual(page.text, "Body\nPage 17")
    }

    func testPublicMockOCRParserRunsReconciliationAndKeepsCanonicalPages() throws {
        let prose = ["This body line provides enough ordinary narrative for readers.",
                     "The second line continues this independently supported paragraph.",
                     "The final line preserves all its original source wording."]
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, retainNativeText: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let values = prose + [String(17 + index)]
                return .init(text: values.joined(separator: "\n"), confidence: 1, observations: values.enumerated().map { offset, text in
                    .init(text: text, rect: CGRect(x: offset == 3 ? 0.48 : 0.12, y: offset == 3 ? 0.94 : 0.3 + CGFloat(offset) * 0.025,
                        width: offset == 3 ? 0.08 : 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
                })
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", ""]))
        for (index, page) in book.pages.enumerated() {
            XCTAssertEqual(page.elements.last?.kind, .pageFooter)
            XCTAssertTrue(page.text.hasSuffix(String(index + 17)))
            XCTAssertTrue(page.semanticDiagnostics.contains { $0.code == .reconciliationConfirmedRunningMatter })
            XCTAssertTrue(page.nativeText.isEmpty)
            for diagnostic in page.semanticDiagnostics {
                if let range = diagnostic.sourceRange { XCTAssertNoThrow(try range.substring(in: page.text)) }
            }
        }
    }

    func testNormalizedParagraphWithSeparateSourceSpansKeepsInsertedSpacesUnmapped() throws {
        let (page, evidence) = try fixture("Body 🐈 words.\nPage 17\nMore words.")
        let texts = PdfSemanticPageEvidence.textLines(page.text)
        var offset = 0
        let spans = try texts.map { line -> PdfSourceSpan in
            defer { offset += line.text.utf16.count + 1 }
            return try .init(pageIndex: 0, sourceRange: line.range,
                outputRange: .init(location: offset, length: line.text.utf16.count))
        }
        let original = try PdfSemanticElement(content: .paragraph(text: texts.map(\.text).joined(separator: " ")), sourceSpans: spans)
        let result = reconcile(page, evidence, [original], confirmed: [1: .footer])
        XCTAssertEqual(result.elements.map(\.text), ["Body 🐈 words. ", "Page 17", " More words."])
        XCTAssertEqual(result.elements[2].sourceSpans[0].outputRange.location, 1)
        try assertExactConservation(result, original: original, page: page)
    }

    func testChangedEdgesAreInvalidatedAndUntouchedBodyEdgeSurvives() throws {
        let (page, evidence) = try fixture("Body\nPage 17")
        let body = try element(.paragraph(text: "Body\n"), page: page)
        let footer = try element(.paragraph(text: "Page 17"), page: page, location: 5)
        let provisional = PdfSemanticPageResult(elements: [body, footer],
            edges: .init(first: edge(body.id), last: edge(footer.id)))
        let result = PdfSemanticReconciler.reconcile(page: page, provisional: provisional, evidence: evidence, confirmed: [1: .footer])
        XCTAssertEqual(result.edges?.first?.elementID, body.id)
        XCTAssertNil(result.edges?.last)
        let mixed = try element(.paragraph(text: page.text), page: page)
        let split = PdfSemanticReconciler.reconcile(page: page,
            provisional: .init(elements: [mixed], edges: .init(first: edge(mixed.id), last: edge(mixed.id))),
            evidence: evidence, confirmed: [1: .footer])
        XCTAssertNil(split.edges?.first)
        XCTAssertNil(split.edges?.last)
    }

    func testFollowingElementLosesCrossingBoundaryAndLeadingContinuation() throws {
        let (page, evidence) = try fixture("Page 17\nBody text")
        let footer = try element(.preservedContent(text: "Page 17\n"), page: page)
        let body = try element(.paragraph(text: "Body text"), page: page, location: 8)
        let boundaries: [PdfSemanticBoundary] = [
            .init(decision: .continues, reasons: [.columnTransition]),
            .init(decision: .newParagraph, reasons: [.structuralBoundary])
        ]
        for boundary in boundaries {
            let continuing = try PdfSemanticElement(content: body.content, sourceSpans: body.sourceSpans,
                leadingBoundary: boundary, continuations: [.init(outputOffset: 0, reasons: [.columnTransition])])
            let result = reconcile(page, evidence, [footer, continuing], confirmed: [0: .footer])
            XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .newParagraph)
            XCTAssertTrue(result.elements[1].continuations.isEmpty)
            XCTAssertNotEqual(result.elements[1].id, continuing.id)
            XCTAssertEqual(result.elements[1].sourceSpans, continuing.sourceSpans)
        }
    }

    func testWholePageFallbackStillReconcilesIndependentFrozenFooterEvidence() throws {
        let texts = ["This first body line supplies independent ordinary narrative.",
                     "This second body line provides enough separate typography.", "Page 17"]
        let text = texts.joined(separator: "\n")
        let page = PdfPageContent(pageIndex: 0, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        let candidates = texts.enumerated().map { index, text in
            PdfSemanticLineCandidate(text: text, rect: CGRect(x: index == 2 ? 0.48 : 0.12,
                y: index == 2 ? 0.94 : 0.30 + CGFloat(index) * 0.025,
                width: index == 2 ? 0.08 : 0.75, height: 0.02), fontSize: 12, role: .body)
        }
        let reliable = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal))
        let context = PdfSemanticParagraphReconstructor.context(pages: [page], evidence: [0: reliable])
        var lines = reliable.lines
        lines[0] = .init(range: try .init(location: text.utf16.count + 1, length: 3), physicalIndex: 0,
            rect: lines[0].rect, fontSize: 12, role: .body, lane: "source", blockID: nil, explicitBreakBefore: false)
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: page,
            evidence: .init(lines: lines), context: context)
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .pageFooter])
        XCTAssertEqual(result.elements.map(\.text).joined(), text)
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconstructionFallback })
        XCTAssertTrue(result.diagnostics.contains { $0.code == .reconciliationSplit })
        try assertExactConservation(result, original: element(.preservedContent(text: text), page: page), page: page)
    }

    private func edge(_ id: String) -> PdfSemanticProseEdge {
        .init(elementID: id, hasReliableProfile: true, atMargin: true, paragraphIndent: false,
            unexplainedIndent: false, fullLine: true, nearFullLine: true, ordinaryHeight: true,
            fontSize: 12, rightToLeft: false, y: 0.1, explicitBreak: false, discretionaryHyphen: false)
    }

    private func fixture(_ text: String, role: PdfLayoutRole = .body, confidence: Double? = nil) throws -> (PdfPageContent, PdfSemanticPageEvidence) {
        let page = PdfPageContent(pageIndex: 0, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        let candidates = PdfSemanticPageEvidence.textLines(text).enumerated().map { index, line in
            PdfSemanticLineCandidate(text: line.text, rect: CGRect(x: 0.12, y: 0.1 + CGFloat(index) * 0.1, width: 0.3, height: 0.02),
                role: role, roleConfidence: confidence)
        }
        return (page, try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal)))
    }

    private func element(_ content: PdfSemanticContent, page: PdfPageContent, location: Int = 0, id: String? = nil,
                         continuations: [PdfSemanticContinuation] = []) throws -> PdfSemanticElement {
        try .init(id: id, content: content, sourceSpans: [.init(pageIndex: page.pageIndex,
            sourceRange: .init(location: location, length: content.text.utf16.count),
            outputRange: .init(location: 0, length: content.text.utf16.count), extractionSource: page.extractionSource)],
            leadingBoundary: nil, continuations: continuations)
    }

    private func reconcile(_ page: PdfPageContent, _ evidence: PdfSemanticPageEvidence?, _ elements: [PdfSemanticElement],
                           confirmed: [Int: PdfSemanticPagination.Side]) -> PdfSemanticPageResult {
        PdfSemanticReconciler.reconcile(page: page, provisional: .init(elements: elements, edges: nil),
            evidence: evidence, confirmed: confirmed)
    }

    private func assertExactConservation(_ result: PdfSemanticPageResult, original: PdfSemanticElement, page: PdfPageContent,
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(result.elements.map(\.text).joined(), original.text, file: file, line: line)
        let expected = try original.sourceSpans.map { try $0.sourceText(in: page) }.joined()
        let actual = try result.elements.flatMap(\.sourceSpans).map { try $0.sourceText(in: page) }.joined()
        XCTAssertEqual(actual, expected, file: file, line: line)
        for element in result.elements {
            for span in element.sourceSpans {
                XCTAssertEqual(try span.sourceText(in: page), try span.outputRange.substring(in: element.text), file: file, line: line)
            }
        }
    }
}
