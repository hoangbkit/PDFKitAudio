import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticContinuityTests: XCTestCase {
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

    func testCrossPageSentenceBecomesOneParagraphWithExactSpansAndJoinOffset() throws {
        let pages = try [page(0, outgoing, y: 0.74), page(1, incoming)]
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        XCTAssertEqual(elements.map(\.kind), [.paragraph])
        XCTAssertEqual(elements.map(\.text), [(outgoing + incoming).joined(separator: " ")])
        XCTAssertEqual(elements[0].sourcePageIndexes, [0, 1])
        XCTAssertEqual(elements[0].continuations.map(\.outputOffset), [outgoing.joined(separator: " ").utf16.count + 1])
        XCTAssertTrue(elements[0].continuations[0].reasons.contains(.sourcePageBoundary))
        XCTAssertEqual(pages.map { $0.elements.count }, [1, 1])
        try assertAttribution(elements, pages: pages)
    }

    func testFullStopUppercaseAbbreviationAndDecimalDoNotIndependentlyBlockWraps() throws {
        for ending in ["A complete sentence ends here.", "The reader next meets Dr.", "The measured value is 3.14", "A description pauses here;"] {
            var text = outgoing
            text[2] = ending
            let pages = try [page(0, text, y: 0.74), page(1, ["Alice continues the discussion with several useful details."] + Array(incoming.dropFirst()))]
            let elements = PdfSemanticContentBuilder.elements(from: pages)
            XCTAssertEqual(elements.map(\.kind), [.paragraph])
            XCTAssertTrue(elements[0].text.contains(ending + " Alice"))
            try assertAttribution(elements, pages: pages)
        }
    }

    func testMirroredMarginsAndDifferentLocalDimensionsDoNotRequireAbsoluteEquality() throws {
        let pages = try [page(0, outgoing, y: 0.74, x: 0.08, width: 0.72),
                         page(1, incoming, x: 0.20, width: 0.65, height: 0.014, step: 0.021)]
        XCTAssertEqual(PdfSemanticContentBuilder.elements(from: pages).map(\.kind), [.paragraph])
    }

    func testShortCompletedEdgeEstablishesNewParagraphButShortIncompleteEdgeAbstains() throws {
        for complete in [true, false] {
            var text = outgoing
            text[2] = complete ? "The paragraph ends." : "The thought continues with"
            let pages = try [page(0, text, y: 0.74, lastWidth: 0.3), page(1, incoming)]
            let elements = PdfSemanticContentBuilder.elements(from: pages)
            XCTAssertEqual(elements.count, 2)
            XCTAssertEqual(elements[1].leadingBoundary?.decision, complete ? .newParagraph : .unresolved)
            XCTAssertEqual(elements.map(\.kind), [.paragraph, .paragraph])
            try assertAttribution(elements, pages: pages)
        }
    }

    func testLowercaseContinuationSupportsNearFullPageEdgeButNotShortOrUppercaseEdges() throws {
        for supported in [true, false] {
            let right = [supported ? "to work correctly while preserving sentence continuity."
                : "To work correctly while preserving sentence continuity."] + Array(incoming.dropFirst())
            let pages = try [page(0, outgoing, y: 0.74, lastWidth: 0.60), page(1, right)]
            let elements = PdfSemanticContentBuilder.elements(from: pages)
            XCTAssertEqual(elements.map(\.kind), supported ? [.paragraph] : [.paragraph, .paragraph])
            if supported {
                XCTAssertEqual(elements[0].text, (outgoing + right).joined(separator: " "))
                XCTAssertEqual(elements[0].sourcePageIndexes, [0, 1])
                XCTAssertTrue(try XCTUnwrap(elements[0].continuations.first).reasons.contains(.textualContinuation))
                XCTAssertFalse(elements[0].text.contains("\n"))
            }
            try assertAttribution(elements, pages: pages)
        }
    }

    func testLearnedPageStartIndentIsAParagraphBoundaryAndHyphenConflictAbstains() throws {
        let text = incoming + incoming
        let next = try page(1, text, indentIndexes: [0, 3])
        for hyphen in [false, true] {
            var previous = outgoing
            if hyphen { previous[2] += "-" }
            let elements = PdfSemanticContentBuilder.elements(from: [try page(0, previous, y: 0.74), next])
            XCTAssertEqual(elements.count, 3)
            XCTAssertEqual(elements[1].leadingBoundary?.decision, hyphen ? .unresolved : .newParagraph)
            XCTAssertTrue(elements[1].leadingBoundary?.reasons.contains(.indentation) == true)
            XCTAssertFalse(elements.contains { $0.sourcePageIndexes == [0, 1] })
        }
    }

    func testStyleChangeSparseProfilesAndUnreliableOrderRemainUnresolved() throws {
        let left = try page(0, outgoing, y: 0.74)
        let alternatives = try [page(1, incoming, font: 18), page(1, Array(incoming.prefix(2))),
                                page(1, incoming, allowsContinuity: false)]
        for (index, right) in alternatives.enumerated() {
            let elements = PdfSemanticContentBuilder.elements(from: [left, right])
            XCTAssertEqual(elements.map(\.kind), index == 1 ? [.paragraph, .preservedContent, .preservedContent] : [.paragraph, .paragraph])
            if index == 1 {
                // Sparse incoming physical lines are not normalized into a
                // complete paragraph without an independent spacing profile.
                XCTAssertEqual(elements.dropFirst().map(\.text), Array(incoming.prefix(2)))
            }
            XCTAssertEqual(elements[1].leadingBoundary?.decision, .unresolved)
            try assertAttribution(elements, pages: [left, right])
        }
    }

    func testLargeBottomBlankSpaceDoesNotEstablishPageContinuation() throws {
        let elements = PdfSemanticContentBuilder.elements(from: try [page(0, outgoing, y: 0.12), page(1, incoming)])
        XCTAssertEqual(elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(elements[1].leadingBoundary?.decision, .unresolved)
    }

    func testEmptyAndMissingPagesAreNotBridged() throws {
        let left = try page(0, outgoing, y: 0.74)
        let right = try page(2, incoming)
        let empty = PdfPageContent(pageIndex: 1, nativeText: "", text: "", extractionSource: .empty, confidence: 0)
        for pages in [[left, right], [left, empty, right]] {
            let elements = PdfSemanticContentBuilder.elements(from: pages)
            XCTAssertEqual(elements.count, 2)
            XCTAssertEqual(elements[1].leadingBoundary?.decision, .unresolved)
            XCTAssertTrue(elements[1].leadingBoundary?.reasons.contains(.missingOrEmptyPage) == true)
        }
    }

    func testHardHyphenIsKeptAndRawDiscretionaryHyphenSurvivesCleanupAsEvidence() throws {
        for soft in [false, true] {
            var leftText = outgoing
            leftText[2] = "The design describes an impor" + (soft ? "\u{00AD}" : "-")
            let rightText = ["tant result with several details for the reader."] + Array(incoming.dropFirst())
            let pages = try [page(0, leftText, y: 0.74), page(1, rightText)]
            let element = try XCTUnwrap(PdfSemanticContentBuilder.elements(from: pages).first)
            XCTAssertEqual(element.kind, .paragraph)
            XCTAssertTrue(element.text.contains(soft ? "important result" : "impor-tant result"))
            XCTAssertEqual(pages[0].text, PdfTextCleaner.cleanPage(leftText.joined(separator: "\n"), configuration: .minimal))
            try assertAttribution([element], pages: pages, removesSoftHyphens: soft)
        }
    }

    func testUnicodeCJKAndRepeatedTextKeepExactSourceOccurrencesAcrossThreePages() throws {
        let text = ["这是第一行中文正文包含足够文字", "这是第二行中文正文继续同一段落", "这是第三行中文正文仍然继续描述"]
        let middle = Array(repeating: text[0], count: 25)
        let pages = try [page(0, text, y: 0.74), page(1, middle, step: 0.028), page(2, text)]
        let elements = PdfSemanticContentBuilder.elements(from: pages)
        XCTAssertEqual(elements.map(\.kind), [.paragraph])
        XCTAssertEqual(elements[0].text, (text + middle + text).joined())
        XCTAssertEqual(elements[0].sourcePageIndexes, [0, 1, 2])
        XCTAssertEqual(elements[0].continuations.count, 2)
        try assertAttribution(elements, pages: pages)

        let unicode = "Café 👩🏽‍💻 日本語 repeats with enough words for ordinary prose."
        let repeated = try [page(0, [unicode, unicode, unicode], y: 0.74), page(1, [unicode, unicode, unicode])]
        let element = try XCTUnwrap(PdfSemanticContentBuilder.elements(from: repeated).first)
        let cleanedLine = PdfTextCleaner.cleanPage(unicode, configuration: .minimal)
        XCTAssertEqual(element.text, Array(repeating: cleanedLine, count: 6).joined(separator: " "))
        XCTAssertEqual(element.sourceSpans.filter { $0.pageIndex == 1 }.map { $0.sourceRange.location }, [0, cleanedLine.utf16.count + 1, (cleanedLine.utf16.count + 1) * 2])
        try assertAttribution([element], pages: repeated)
    }

    func testTOCAndDetectedChapterStartsPreventCrossPageJoins() throws {
        let pages = try [page(0, outgoing, y: 0.74), page(1, incoming)]
        let toc = [PdfTOCItem(id: "0", title: "First", pageIndex: 0), PdfTOCItem(id: "1", title: "Second", pageIndex: 1)]
        let chapters = PdfChapterBuilder.build(toc: toc, pages: pages)
        XCTAssertEqual(chapters.map(\.pageRange), [0...0, 1...1])
        XCTAssertEqual(chapters.map { $0.elements.count }, [1, 1])
        XCTAssertFalse(chapters.flatMap(\.elements).contains { $0.sourcePageIndexes == [0, 1] })
        let detected = try page(1, ["Chapter 2"] + incoming)
        let heuristic = PdfChapterBuilder.build(toc: [], pages: [pages[0], detected])
        XCTAssertEqual(heuristic.map(\.title), ["Front Matter", "Chapter 2"])
        XCTAssertFalse(heuristic.flatMap(\.elements).contains { $0.sourcePageIndexes == [0, 1] })
    }

    func testSyntheticSectionOwnsCrossingParagraphByStartPageWithoutDuplication() throws {
        var pages = (0..<24).map { PdfPageContent(pageIndex: $0, nativeText: "Earlier page \($0).", text: "Earlier page \($0).", extractionSource: .native, confidence: 1) }
        pages.append(try page(24, incoming + outgoing, y: 0.62, gapAfterThree: 0.06))
        pages.append(try page(25, incoming + incoming, gapAfterThree: 0.06))
        pages.append(try page(26, incoming))
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        XCTAssertEqual(chapters.map(\.pageRange), [0...24, 25...26])
        let crossing = try XCTUnwrap(chapters[0].elements.first { $0.sourcePageIndexes == [24, 25] })
        XCTAssertEqual(crossing.kind, .paragraph)
        XCTAssertEqual(crossing.text, (outgoing + incoming).joined(separator: " "))
        XCTAssertFalse(chapters[1].elements.contains { $0.id == crossing.id })
        XCTAssertTrue(chapters[0].semanticContent.sourcePageIndexes.contains(25))
        XCTAssertTrue(chapters[1].semanticContent.sourcePageIndexes.contains(25))
        let prefix = pages.prefix(24).map(\.text).joined(separator: "\n") + "\n" + incoming.joined(separator: " ")
        XCTAssertEqual(chapters[0].plainText, prefix + "\n\n" + (outgoing + incoming).joined(separator: " "))
        XCTAssertEqual(chapters[1].plainText, incoming.joined(separator: " ") + "\n\n" + incoming.joined(separator: " "))
        try assertAttribution(chapters.flatMap(\.elements), pages: pages)
        XCTAssertEqual(chapters.flatMap(\.elements), PdfSemanticContentBuilder.elements(from: pages))
    }

    func testParagraphCoveringEntireSyntheticSectionIsNotSpeechChunkedOrDuplicated() throws {
        let lines = Array(repeating: outgoing[0], count: 25)
        let pages = try (0..<26).map { try page($0, lines, step: 0.028) }
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].elements.count, 1)
        XCTAssertEqual(chapters[0].elements[0].sourcePageIndexes, Array(0..<26))
        XCTAssertTrue(chapters[1].elements.isEmpty)
        XCTAssertTrue(chapters[1].plainText.isEmpty)
        XCTAssertFalse(chapters[1].htmlPreview.contains("<section"))
        XCTAssertEqual(chapters[0].elements[0].text, Array(repeating: outgoing[0], count: 650).joined(separator: " "))
        try assertAttribution(chapters.flatMap(\.elements), pages: pages)
    }

    func testValidatedColumnTransitionJoinsProseAndRecordsAnInternalContinuation() throws {
        let result = try columnPage(validated: true)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
        XCTAssertEqual(result.elements[0].text, (outgoing + incoming).joined(separator: " "))
        XCTAssertEqual(result.elements[0].continuations.count, 1)
        XCTAssertTrue(result.elements[0].continuations[0].reasons.contains(.acceptedReadingOrder))
        XCTAssertTrue(result.elements[0].continuations[0].reasons.contains(.columnTransition))
        try assertAttribution(result.elements, pages: [result])
    }

    func testSpatiallyAdjacentColumnsWithoutValidationAreNotJoined() throws {
        let result = try columnPage(validated: false)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(result.elements.allSatisfy { $0.continuations.isEmpty })
    }

    func testColumnTransitionValidatorRejectsFallbackConflictsAndInterveningContent() {
        let columns = [
            PdfLayoutColumn(id: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.8), blockIDs: [0], confidence: 0.94),
            PdfLayoutColumn(id: 1, rect: CGRect(x: 0.55, y: 0.1, width: 0.3, height: 0.8), blockIDs: [1], confidence: 0.94)
        ]
        let layout = PdfPageRegionLayout(regions: [.init(id: 0, rect: CGRect(x: 0.1, y: 0.1, width: 0.75, height: 0.8),
            kind: .columnar, columns: columns, primaryBlockIDs: [0, 1], sidebarBlockIDs: [], spanningBlockIDs: [], confidence: 0.94)],
            primaryColumnCount: 2, sidebarBlockIDs: [], spanningBlockIDs: [])
        func order(_ ids: [Int] = [0, 1], fallback: Bool = false, conflicts: Int = 0, removed: [PdfReadingOrderEdge] = []) -> PdfReadingOrderResult {
            .init(orderedBlockIDs: ids, confidence: 0.94, writingDirection: .leftToRight, removedEdges: removed,
                geometryConflictCount: conflicts, usedFallback: fallback, diagnostics: [])
        }
        let lanes = [0: "left", 1: "right"]
        XCTAssertNotNil(PdfLayoutAnalyzer.semanticColumnTransitions(layout: layout, readingOrder: order(), lanes: lanes)[1])
        let rtl = PdfReadingOrderResult(orderedBlockIDs: [1, 0], confidence: 0.94, writingDirection: .rightToLeft,
            removedEdges: [], geometryConflictCount: 0, usedFallback: false, diagnostics: [])
        XCTAssertEqual(PdfLayoutAnalyzer.semanticColumnTransitions(layout: layout, readingOrder: rtl, lanes: lanes)[0]?.previousBlockID, 1)
        for rejected in [order(fallback: true), order(conflicts: 1), order([0, 9, 1]), order([1, 0]),
                         order(removed: [.init(fromBlockID: 0, toBlockID: 1, confidence: 0.94, reason: .columnSequence)])] {
            XCTAssertTrue(PdfLayoutAnalyzer.semanticColumnTransitions(layout: layout, readingOrder: rejected, lanes: lanes).isEmpty)
        }
    }

    func testContinuationsRoundTripAndOlderDocumentsDecodeWithoutThem() throws {
        let pages = try [page(0, outgoing, y: 0.74), page(1, incoming)]
        let element = try XCTUnwrap(PdfSemanticContentBuilder.elements(from: pages).first)
        let document = PdfSemanticDocument(title: "Book", chapters: [.init(id: "c", title: "Chapter", order: 0, elements: [element])])
        XCTAssertEqual(try JSONDecoder().decode(PdfSemanticDocument.self, from: JSONEncoder().encode(document)), document)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(element)) as? [String: Any])
        legacy.removeValue(forKey: "continuations")
        XCTAssertTrue(try JSONDecoder().decode(PdfSemanticElement.self, from: JSONSerialization.data(withJSONObject: legacy)).continuations.isEmpty)
        XCTAssertThrowsError(try PdfSemanticContinuation(outputOffset: -1))
        XCTAssertThrowsError(try PdfSemanticElement(content: .paragraph(text: "A😀B"), continuations: [PdfSemanticContinuation(outputOffset: 2)]))
        legacy["continuations"] = [["outputOffset": element.text.utf16.count + 1, "reasons": []]]
        XCTAssertThrowsError(try JSONDecoder().decode(PdfSemanticElement.self, from: JSONSerialization.data(withJSONObject: legacy)))
    }

    func testPublicNativeParserJoinsAcrossMirroredPagesOfDifferentSizes() throws {
        let specs = [TestLayoutPage(boxes: boxes(outgoing, x: 0.08, y: 0.74)),
                     TestLayoutPage(size: CGSize(width: 842, height: 1190), boxes: boxes(incoming, x: 0.20, y: 0.12))]
        let data = try TestPDFBuilder.layoutPDF(.init(name: "cross-page-semantic-prose", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Full outgoing line and a margin-aligned incoming line"))
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode), cleanup: .minimal,
                extractCoverImage: false)).parse(data: data)
            let elements = book.semanticDocument.chapters.flatMap(\.elements)
            XCTAssertEqual(elements.map(\.kind), [.paragraph], "layout \(mode)")
            XCTAssertEqual(elements[0].text, (outgoing + incoming).joined(separator: " "), "layout \(mode)")
            XCTAssertEqual(elements[0].sourcePageIndexes, [0, 1], "layout \(mode)")
            XCTAssertEqual(book.allPlainText(separator: " / "), book.pages.map(\.text).joined(separator: " / "))
            try assertAttribution(elements, pages: book.pages)
        }
    }

    func testPublicNativeParserJoinsOnlyAcceptedColumnSequence() throws {
        let left = ["The example begins with prose.", "Each sentence keeps its words.", "The ordinary program should continue"]
        let right = ["to work correctly with reliable output.", "This reading order stays intact.", "All source spans remain available."]
        let specs = left.enumerated().map { TestLayoutTextBox("l\($0.offset)", text: $0.element, x: 0.08, y: 0.12 + CGFloat($0.offset) * 0.025, width: 0.36, height: 0.022, fontSize: 10) }
            + right.enumerated().map { TestLayoutTextBox("r\($0.offset)", text: $0.element, x: 0.56, y: 0.12 + CGFloat($0.offset) * 0.025, width: 0.36, height: 0.022, fontSize: 10) }
        let data = try TestPDFBuilder.layoutPDF(.init(name: "column-continuity", category: "columns", support: .supported,
            pages: [.init(boxes: specs)], expectedMarkerOrder: [], notes: "Prose continues along a validated column sequence"))
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode), cleanup: .minimal,
                extractCoverImage: false)).parse(data: data)
            let elements = book.semanticDocument.chapters.flatMap(\.elements)
            XCTAssertEqual(elements.map(\.kind), [.paragraph])
            XCTAssertEqual(elements[0].text, (left + right).joined(separator: " "))
            XCTAssertTrue(elements[0].continuations.contains { $0.reasons.contains(.columnTransition) })
            try assertAttribution(elements, pages: book.pages)
        }
    }

    func testPublicOCRCleanupJoinsFinalBodyEdgesAndRetainsNativeRetentionPolicy() async throws {
        let source = [outgoing, incoming, incoming]
        // Three narrow, separated folios establish the sequence. The fourth
        // contains only the known folio and becomes an empty-page barrier.
        let parserWithSequence = PdfParser(ocrConfiguration: .init(mode: .always), extractCoverImage: false, retainNativeText: false,
            ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                if index < 3 { return parserOCR(source[index], index: index) }
                return .init(text: "4", confidence: 1, observations: [.init(text: "4", rect: CGRect(x: 0.48, y: 0.96, width: 0.08, height: 0.02), confidence: 1, sourceOrder: 0)])
            })
        let book = try await parserWithSequence.parseAsync(data: TestPDFBuilder.digitalPDF(pages: ["", "", "", ""]))
        XCTAssertTrue(book.pages.allSatisfy { $0.nativeText.isEmpty })
        XCTAssertTrue(book.pages[3].isEmpty)
        let elements = book.semanticDocument.chapters.flatMap(\.elements)
        XCTAssertEqual(elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(elements[0].sourcePageIndexes, [0, 1])
        XCTAssertEqual(elements[1].sourcePageIndexes, [2])
        try assertAttribution(elements, pages: book.pages)
    }

    func testSourceOrderFallbackRejectsSideBySideAndBacktrackingGeometry() {
        let rects = [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.02),
                     CGRect(x: 0.55, y: 0.1, width: 0.3, height: 0.02),
                     CGRect(x: 0.1, y: 0.125, width: 0.3, height: 0.02)]
        XCTAssertFalse(PdfSemanticPageEvidence.hasMonotonicSourceOrder(rects.map { .init(text: "Prose", rect: $0) }))
        XCTAssertFalse(PdfSemanticPageEvidence.hasMonotonicSourceOrder(rects.reversed().map { .init(text: "Prose", rect: $0) }))
    }

    func testHeaderCleanupInvalidatesBlankLineCueFromRemovedRunningMatter() throws {
        let raw = ["Header"] + incoming
        let candidates = raw.enumerated().map { index, text in
            PdfSemanticLineCandidate(text: text, rect: CGRect(x: 0.12, y: index == 0 ? 0.03 : 0.12 + CGFloat(index - 1) * 0.025,
                width: 0.75, height: 0.02), fontSize: 12, role: index == 0 ? .runningMatter : .body, blockID: index == 0 ? 9 : 0)
        }
        let source = "Header\n\n" + incoming.joined(separator: "\n")
        let marked = PdfSemanticLineCandidate.markingSourceBreaks(candidates, sourceText: source)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: source, candidates: marked, cleanup: .minimal))
        XCTAssertTrue(evidence.lines[1].explicitBreakBefore)
        let cleaned = incoming.joined(separator: "\n")
        let rebased = try XCTUnwrap(evidence.removingLines([0], from: source, newText: cleaned))
        XCTAssertFalse(rebased.lines[0].explicitBreakBefore)
        XCTAssertEqual(rebased.lines[0].range.location, 0)
        let original = PdfPageContent(pageIndex: 1, nativeText: source, text: cleaned, extractionSource: .native, confidence: 1)
        let reconstructed = PdfSemanticParagraphReconstructor.reconstruct(page: original, evidence: rebased)
        let right = PdfPageContent(pageIndex: 1, nativeText: source, text: cleaned, extractionSource: .native, confidence: 1,
            elements: reconstructed.elements, continuityEdges: reconstructed.edges)
        let left = try page(0, outgoing, y: 0.74)
        XCTAssertEqual(PdfSemanticContentBuilder.elements(from: [left, right]).map(\.kind), [.paragraph])
    }

    func testPublicOCRParserKeepsParagraphAcrossPageTwentyFiveInItsStartingSection() throws {
        let before = incoming, ending = outgoing
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, retainNativeText: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let texts = index < 24 ? ["Earlier page \(index)."] : index == 24 ? before + ending : index == 25 ? before + before : before
                let observations = texts.enumerated().map { offset, text in
                    PdfOCREngine.OCRObservation(text: text, rect: CGRect(x: 0.12,
                        y: (index == 24 ? 0.62 : 0.12) + CGFloat(offset) * 0.025 + (offset >= 3 ? 0.06 : 0),
                        width: 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
                }
                return .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: Array(repeating: "", count: 27)))
        XCTAssertEqual(book.chapters.map(\.pageRange), [0...24, 25...26])
        let crossing = try XCTUnwrap(book.chapters[0].elements.first { $0.sourcePageIndexes == [24, 25] })
        XCTAssertEqual(crossing.kind, .paragraph)
        XCTAssertEqual(crossing.text, (outgoing + incoming).joined(separator: " "))
        XCTAssertFalse(book.chapters[1].elements.contains { $0.id == crossing.id })
        try assertAttribution(book.chapters.flatMap(\.elements), pages: book.pages)
    }

    func testPublicOCRParserUsesDiscretionaryWordCueWithoutRewritingPageText() throws {
        var left = outgoing
        left[2] = "This ordinary prose explains the value of an impor\u{00AD}"
        let right = ["tant result with several details for the reader."] + Array(incoming.dropFirst())
        let sources = [left, right]
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let texts = sources[index]
                let observations = texts.enumerated().map { offset, text in
                    PdfOCREngine.OCRObservation(text: text, rect: CGRect(x: 0.12,
                        y: (index == 0 ? 0.74 : 0.12) + CGFloat(offset) * 0.025,
                        width: 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
                }
                return .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", ""]))
        let elements = book.semanticDocument.chapters.flatMap(\.elements)
        XCTAssertEqual(elements.map(\.kind), [.paragraph])
        XCTAssertTrue(elements[0].text.contains("an important result"))
        XCTAssertEqual(book.pages[0].text, PdfTextCleaner.cleanPage(left.joined(separator: "\n"), configuration: .minimal))
        try assertAttribution(elements, pages: book.pages, removesSoftHyphens: true)
    }

    func testInterveningFootnoteIsNotSkippedToConnectPageProse() throws {
        let left = try page(0, outgoing, y: 0.74)
        let noteText = "A retained footnote."
        let note = try PdfSemanticElement(content: .footnote(text: noteText), sourceSpans: [
            PdfSourceSpan(pageIndex: 0, sourceRange: PdfTextRange(location: left.text.utf16.count + 1, length: noteText.utf16.count),
                outputRange: PdfTextRange(location: 0, length: noteText.utf16.count), extractionSource: .native)
        ])
        let text = left.text + "\n" + noteText
        let withNote = PdfPageContent(pageIndex: 0, nativeText: text, text: text, extractionSource: .native, confidence: 1,
            elements: left.elements + [note], continuityEdges: left.continuityEdges)
        let right = try page(1, incoming)
        let elements = PdfSemanticContentBuilder.elements(from: [withNote, right])
        XCTAssertEqual(elements.map(\.kind), [.paragraph, .footnote, .paragraph])
        XCTAssertEqual(elements[2].leadingBoundary?.decision, .newParagraph)
        XCTAssertFalse(elements.contains { $0.sourcePageIndexes == [0, 1] })
        try assertAttribution(elements, pages: [withNote, right])
    }

    func testTypographicHeadingRemainsBarrierAtValidatedColumnTransition() throws {
        let result = try columnPage(validated: true, headingAtTransition: true)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .heading, .paragraph])
        XCTAssertEqual(result.elements[1].text, incoming[0])
        XCTAssertEqual(result.elements[2].text, (Array(incoming.dropFirst()) + ["The next physical line completes the new paragraph."]).joined(separator: " "))
        XCTAssertTrue(result.elements.allSatisfy { $0.continuations.isEmpty })
        try assertAttribution(result.elements, pages: [result])
    }

    func testMultiPageParagraphAccumulatorPreservesExactSpansContinuationsAndCompactsFallbackChapters() throws {
        // 26 lines at step 0.025 span y = 0.12...0.765 so both top (<= 0.35)
        // and bottom (>= 0.65) satisfy cross-page continuity across 26 pages.
        let pageCount = 26
        let pages: [PdfPageContent] = try (0..<pageCount).map { pageIndex in
            let lines = (0..<26).map { lineIndex in
                "Page \(pageIndex) line \(lineIndex) continues the same flowing narrative without terminating early"
            }
            return try page(pageIndex, lines, y: 0.12, step: 0.025)
        }

        let elements = PdfSemanticContentBuilder.elements(from: pages)
        XCTAssertEqual(elements.count, 1)
        XCTAssertEqual(elements[0].kind, .paragraph)
        XCTAssertEqual(elements[0].sourcePageIndexes, Array(0..<pageCount))
        XCTAssertEqual(elements[0].continuations.count, pageCount - 1)
        try assertAttribution(elements, pages: pages)

        let flow = PdfReadingFlowBuilder.entries(from: pages)
        XCTAssertEqual(flow.count, 1)
        XCTAssertEqual(flow[0].element, elements[0])

        // Page 25 crosses the 25-page fallback chunk boundary and is fully
        // absorbed into chunk 0; no empty ghost chapter may remain.
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        XCTAssertEqual(chapters.count, 1)
        XCTAssertEqual(chapters[0].pageRange, 0...(pageCount - 1))
        XCTAssertEqual(chapters[0].order, 0)
        XCTAssertFalse(chapters[0].elements.isEmpty)
        XCTAssertFalse(chapters[0].plainText.isEmpty)
    }

    private func page(_ index: Int, _ texts: [String], y: CGFloat = 0.12, x: CGFloat = 0.12, width: CGFloat = 0.75,
                      height: CGFloat = 0.02, step: CGFloat = 0.025, font: CGFloat = 12, lastWidth: CGFloat? = nil,
                      indentIndexes: Set<Int> = [], gapAfterThree: CGFloat = 0, allowsContinuity: Bool = true) throws -> PdfPageContent {
        let candidates = texts.enumerated().map { offset, text in
            PdfSemanticLineCandidate(text: text,
                rect: CGRect(x: x + (indentIndexes.contains(offset) ? 0.025 : 0),
                    y: y + CGFloat(offset) * step + (offset >= 3 ? gapAfterThree : 0),
                    width: offset == texts.count - 1 ? lastWidth ?? width : width - (indentIndexes.contains(offset) ? 0.025 : 0), height: height),
                fontSize: font, role: .body, blockID: 0)
        }
        return try reconstructed(index, candidates, allowsContinuity: allowsContinuity)
    }

    private func reconstructed(_ index: Int, _ candidates: [PdfSemanticLineCandidate], allowsContinuity: Bool = true) throws -> PdfPageContent {
        let text = PdfTextCleaner.cleanPage(candidates.map(\.text).joined(separator: "\n"), configuration: .minimal)
        let original = PdfPageContent(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal, allowsPageContinuity: allowsContinuity))
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: original, evidence: evidence)
        return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1,
            elements: result.elements, continuityEdges: result.edges)
    }

    private func columnPage(validated: Bool, headingAtTransition: Bool = false) throws -> PdfPageContent {
        // With a heading, supply three body lines after it so this barrier test
        // has an independent prose spacing baseline in the incoming lane.
        let texts = outgoing + incoming + (headingAtTransition ? ["The next physical line completes the new paragraph."] : [])
        let candidates = texts.enumerated().map { index, text in
            PdfSemanticLineCandidate(text: text, rect: CGRect(x: index < 3 ? 0.08 : 0.56,
                y: 0.12 + CGFloat(index < 3 ? index : index - 3) * 0.025, width: 0.32, height: index == 3 && headingAtTransition ? 0.035 : 0.02),
                fontSize: index == 3 && headingAtTransition ? 20 : 12, role: index == 3 && headingAtTransition ? .heading : .body,
                lane: index < 3 ? "left" : "right", blockID: index < 3 ? 0 : 1,
                transitionBefore: index == 3 && validated ? .init(previousBlockID: 0, fromLane: "left", confidence: 0.94) : nil)
        }
        return try reconstructed(0, candidates)
    }

    private func boxes(_ texts: [String], x: CGFloat, y: CGFloat) -> [TestLayoutTextBox] {
        texts.enumerated().map { TestLayoutTextBox("line\($0.offset)", text: $0.element, x: x,
            y: y + CGFloat($0.offset) * 0.025, width: 0.72, height: 0.022, fontSize: 12) }
    }

    private func assertAttribution(_ elements: [PdfSemanticElement], pages: [PdfPageContent], removesSoftHyphens: Bool = false,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        for page in pages {
            let spans = elements.flatMap(\.sourceSpans).filter { $0.pageIndex == page.pageIndex }
            var previousEnd = 0
            for span in spans {
                XCTAssertGreaterThanOrEqual(span.sourceRange.location, previousEnd, file: file, line: line)
                previousEnd = span.sourceRange.upperBound
            }
            let recovered = try spans.map { try $0.sourceText(in: page) }.joined()
            XCTAssertEqual(recovered.filter { !$0.isWhitespace }, page.text.filter { !$0.isWhitespace }, file: file, line: line)
        }
        for element in elements {
            for span in element.sourceSpans {
                let page = try XCTUnwrap(pages.first { $0.pageIndex == span.pageIndex })
                let source = try span.sourceText(in: page)
                let output = try span.outputRange.substring(in: element.text)
                XCTAssertEqual(removesSoftHyphens ? source.replacingOccurrences(of: "\u{00AD}", with: "") : source, output, file: file, line: line)
            }
        }
    }
}

private func parserOCR(_ body: [String], index: Int) -> PdfOCREngine.OCRResult {
    let texts = body + ["\(index + 1)"]
    let observations = texts.enumerated().map { offset, text in
        PdfOCREngine.OCRObservation(text: text, rect: CGRect(x: offset == 3 ? 0.48 : index == 0 ? 0.08 : 0.20,
            y: offset == 3 ? 0.96 : (index == 0 ? 0.74 : 0.12) + CGFloat(offset) * 0.025,
            width: offset == 3 ? 0.08 : 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
    }
    return .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
}
