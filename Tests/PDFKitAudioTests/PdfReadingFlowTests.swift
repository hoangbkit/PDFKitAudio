import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfReadingFlowTests: XCTestCase {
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

    func testRetainedMarginsProduceOneParagraphAndSeparatelyAttributedOmissions() throws {
        let pages = try pair()
        let canonical = pages.flatMap(\.elements)
        let entries = PdfReadingFlowBuilder.entries(from: pages)
        XCTAssertEqual(entries.map { $0.element.kind }, [.paragraph, .pageFooter, .pageHeader])
        XCTAssertEqual(entries[0].element.text, (outgoing + incoming).joined(separator: " "))
        XCTAssertEqual(entries[0].element.sourcePageIndexes, [0, 1])
        XCTAssertEqual(entries[0].sourceElementIDs, [canonical[0].id, canonical[3].id])
        XCTAssertEqual(entries[0].startPageIndex, 0)
        XCTAssertEqual(entries.filter(\.isConfirmedRunningMatter).map { $0.element.text }, ["Page 24", "Page 25"])
        let continuation = try XCTUnwrap(entries[0].element.continuations.first)
        XCTAssertEqual(continuation.outputOffset, outgoing.joined(separator: " ").utf16.count + 1)
        XCTAssertTrue(continuation.reasons.contains(.confirmedRunningMatter))
        XCTAssertTrue(continuation.reasons.contains(.sourcePageBoundary))
        XCTAssertEqual(pages.flatMap(\.elements), canonical)
        XCTAssertEqual(PdfSemanticContentBuilder.elements(from: pages).map(\.kind), [.paragraph, .pageFooter, .pageHeader, .paragraph])
        try assertAccounting(entries, pages: pages)
    }

    func testRepeatedExecutionIsDeterministicAndCanonicalExportsRemainUnchanged() throws {
        let pages = try pair()
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        let book = PdfBook(metadata: .init(title: "Book", pageCount: 2), pages: pages, chapters: chapters,
            toc: [], cover: nil, fileURL: nil)
        let before = try JSONEncoder().encode(book.semanticDocument)
        let first = PdfReadingFlowBuilder.entries(from: pages)
        let second = PdfReadingFlowBuilder.entries(from: pages)
        XCTAssertEqual(first.map(\.element), second.map(\.element))
        XCTAssertEqual(first.map(\.sourceElementIDs), second.map(\.sourceElementIDs))
        XCTAssertEqual(book.allPlainText(), pages.map(\.text).joined(separator: "\n\n"))
        XCTAssertEqual(try JSONDecoder().decode(PdfSemanticDocument.self, from: before), book.semanticDocument)
        let text = chapters[0].semanticContent.toPlainText(options: .init(elementFilter: .excluding([.pageHeader, .pageFooter])))
        XCTAssertNotEqual(text, first[0].element.text)
    }

    func testSamePageCompatibleBlocksJoinAcrossConfirmedMarginOccurrence() throws {
        let lines = body(outgoing, y: 0.70) + [folio("Page 24")]
            + body(incoming, y: 0.775, block: 2)
        let pages = try reconstruct([lines])
        XCTAssertEqual(pages[0].elements.map(\.kind), [.paragraph, .pageFooter, .paragraph])
        let entries = PdfReadingFlowBuilder.entries(from: pages)
        XCTAssertEqual(entries.map { $0.element.kind }, [.paragraph, .pageFooter])
        XCTAssertEqual(entries[0].element.text, (outgoing + incoming).joined(separator: " "))
        XCTAssertTrue(entries[0].element.continuations[0].reasons.contains(.layoutBlockBoundary))
        try assertAccounting(entries, pages: pages)
    }

    func testAcceptedColumnTransitionCanCrossOnlyConfirmedRunningMatter() throws {
        for accepted in [true, false] {
            let pages = try reconstruct([columns(accepted: accepted)])
            let entries = PdfReadingFlowBuilder.entries(from: pages)
            let prose = entries.filter { $0.element.kind == .paragraph }
            XCTAssertEqual(prose.count, accepted ? 1 : 2)
            if accepted {
                XCTAssertEqual(prose[0].element.text, (outgoing + incoming).joined(separator: " "))
                XCTAssertTrue(prose[0].element.continuations[0].reasons.contains(.acceptedReadingOrder))
                XCTAssertTrue(prose[0].element.continuations[0].reasons.contains(.columnTransition))
            }
            try assertAccounting(entries, pages: pages)
        }
    }

    func testPhysicalWrapsWithoutRunningMatterRetainExistingColumnAndBlockBehavior() throws {
        let page = try reconstruct([body(outgoing, y: 0.30) + body(incoming, y: 0.375, block: 2)])
        let entries = PdfReadingFlowBuilder.entries(from: page)
        XCTAssertEqual(entries.map { $0.element.text }, [(outgoing + incoming).joined(separator: " ")])
        XCTAssertTrue(entries[0].element.continuations.isEmpty)
        try assertAccounting(entries, pages: page)
    }

    func testSamePageParagraphGapAndExplicitBreakAreNotErased() throws {
        for explicit in [false, true] {
            var right = body(incoming, y: explicit ? 0.775 : 0.82, block: 2)
            right[0].explicitBreakBefore = explicit
            let pages = try reconstruct([body(outgoing, y: 0.70) + [folio("Page 24")] + right])
            let entries = PdfReadingFlowBuilder.entries(from: pages)
            XCTAssertEqual(entries.filter { $0.element.kind == .paragraph }.count, 2)
            XCTAssertTrue(entries.allSatisfy { $0.element.continuations.isEmpty })
            try assertAccounting(entries, pages: pages)
        }
    }

    func testFullStopAndUppercaseNeitherPreventNorAuthorizeAJoin() throws {
        var left = outgoing
        left[2] = "The preceding sentence ends here."
        var right = incoming
        right[0] = "Another sentence belongs to the same paragraph."
        let supported = try pair(left: left, right: right)
        XCTAssertEqual(read(supported).map(\.text), [(left + right).joined(separator: " ")])
        let unsupported = try pair(left: left, right: right, lastWidth: 0.30)
        XCTAssertEqual(read(unsupported).count, 2)
        XCTAssertEqual(read(unsupported)[1].leadingBoundary?.decision, .newParagraph)
    }

    func testNearFullLineNeedsTextualSupportAndShortIncompleteLineAbstains() throws {
        for width: CGFloat in [0.60, 0.30] {
            let pages = try pair(lastWidth: width)
            XCTAssertEqual(read(pages).count, width == 0.60 ? 1 : 2)
        }
        var capitalized = incoming
        capitalized[0] = "To work correctly while preserving sentence continuity."
        XCTAssertEqual(read(try pair(right: capitalized, lastWidth: 0.60)).count, 2)
    }

    func testStyleMissingGeometryUnsafeOrderAndLargeBlankSpaceBlockJoins() throws {
        let variants = try [
            pair(font: 18), pair(allowsContinuity: false), pair(leftY: 0.30),
            pair(missingGeometry: true)
        ]
        for pages in variants {
            let entries = PdfReadingFlowBuilder.entries(from: pages)
            XCTAssertFalse(entries.contains { $0.element.sourcePageIndexes.count > 1 })
            try assertAccounting(entries, pages: pages)
        }
    }

    func testIndentAndExplicitBodyBreakRemainPageBoundaries() throws {
        for explicit in [false, true] {
            var right = body(incoming + incoming, y: 0.12, indents: explicit ? [] : [0, 3])
            right[0].explicitBreakBefore = explicit
            let pages = try reconstruct([body(outgoing, y: 0.74) + [folio("Page 24")],
                [folio("Page 25", header: true)] + right])
            XCTAssertFalse(read(pages).contains { $0.sourcePageIndexes.count > 1 })
        }
    }

    func testEveryMeaningfulStructureAndUnconfirmedHeaderIsABarrier() throws {
        let pages = try pair()
        for kind in PdfElementKind.allCases where kind != .paragraph {
            let original = pages[0].elements.last!
            let replacement = try PdfSemanticElement(content: content(kind, text: original.text), sourceSpans: original.sourceSpans)
            let left = copy(pages[0], elements: [pages[0].elements[0], replacement])
            let entries = PdfReadingFlowBuilder.entries(from: [left, pages[1]])
            XCTAssertFalse(entries.contains { $0.element.sourcePageIndexes.count > 1 }, "\(kind)")
            XCTAssertFalse(entries.first { $0.element.id == replacement.id }?.isConfirmedRunningMatter ?? true)
            try assertAccounting(entries, pages: [left, pages[1]])
        }
    }

    func testMissingEmptyAndRunningMatterOnlyPagesCannotBeBridged() throws {
        let pages = try pair(rightIndex: 2)
        let empty = PdfPageContent(pageIndex: 1, nativeText: "", text: "", extractionSource: .empty, confidence: 0)
        let onlyFooter = try reconstruct([[folio("Page 25")]], indexes: [1],
            frozen: [1: [0: .init(side: .footer, kind: .pagination)]])[0]
        for input in [pages, [pages[0], empty, pages[1]], [pages[0], onlyFooter, pages[1]]] {
            let entries = PdfReadingFlowBuilder.entries(from: input)
            XCTAssertFalse(entries.contains { $0.element.sourcePageIndexes.count > 1 })
            XCTAssertTrue(read(input).last?.leadingBoundary?.reasons.contains(.missingOrEmptyPage) == true)
            try assertAccounting(entries, pages: input)
        }
    }

    func testDuplicatePageIndexesNeverAuthorizeAJoin() throws {
        let pages = try pair()
        let entries = PdfReadingFlowBuilder.entries(from: [pages[0], pages[0], pages[1]])
        XCTAssertFalse(entries.contains { $0.element.sourcePageIndexes.count > 1 })
    }

    func testHardAndDiscretionaryHyphensAndCJKUseSharedJoinRules() throws {
        for soft in [false, true] {
            var left = outgoing
            left[2] = "The design describes an impor" + (soft ? "\u{00AD}" : "-")
            let right = ["tant result with several details for the reader."] + Array(incoming.dropFirst())
            let pages = try pair(left: left, right: right)
            let entries = PdfReadingFlowBuilder.entries(from: pages)
            XCTAssertTrue(entries[0].element.text.contains(soft ? "important result" : "impor-tant result"))
            try assertAccounting(entries, pages: pages)
        }
        let cjk = ["这是第一行中文正文包含足够文字", "这是第二行中文正文继续同一段落", "这是第三行中文正文仍然继续描述"]
        XCTAssertEqual(read(try pair(left: cjk, right: cjk)).map(\.text), [(cjk + cjk).joined()])
    }

    func testUnicodeRepeatedOccurrencesAndThreePageChainHaveExactAttribution() throws {
        let repeated = "Café 😀 日本語 repeats with enough words for ordinary prose."
        let left = Array(repeating: repeated, count: 3)
        let middle = Array(repeating: repeated, count: 25)
        let pages = try reconstruct([
            body(left, y: 0.74) + [folio("Page 24")],
            [folio("Page 25", header: true)] + body(middle, y: 0.12, step: 0.028) + [folio("Page 25")],
            [folio("Page 26", header: true)] + body(left, y: 0.12)
        ])
        let entries = PdfReadingFlowBuilder.entries(from: pages)
        XCTAssertEqual(read(pages).map(\.text), [(left + middle + left).joined(separator: " ")])
        XCTAssertEqual(entries[0].element.continuations.count, 2)
        XCTAssertEqual(entries[0].sourceElementIDs.count, 3)
        XCTAssertEqual(entries.filter(\.isConfirmedRunningMatter).count, 4)
        try assertAccounting(entries, pages: pages)
    }

    func testTOCBoundaryBlocksOtherwiseCompatibleFlow() throws {
        let pages = try pair()
        let toc = [PdfTOCItem(id: "a", title: "First", pageIndex: 0), PdfTOCItem(id: "b", title: "Second", pageIndex: 1)]
        let starts = PdfChapterBuilder.bodyFlowBarriers(toc: toc, pages: pages)
        let entries = PdfReadingFlowBuilder.entries(from: pages, chapterStarts: starts)
        XCTAssertEqual(starts, [0, 1])
        XCTAssertFalse(entries.contains { $0.element.sourcePageIndexes.count > 1 })
        XCTAssertEqual(entries.last?.element.leadingBoundary?.decision, .newParagraph)
    }

    func testConfirmedChapterHeaderDoesNotManufactureAChapterBoundary() throws {
        let heading = PdfSemanticLineCandidate(text: "Chapter II", rect: CGRect(x: 0.12, y: 0.03, width: 0.30, height: 0.02),
            fontSize: 12, role: .runningMatter, lane: "margin", blockID: 9)
        let pages = try reconstruct([body(outgoing, y: 0.74) + [folio("Page 24")], [heading] + body(incoming, y: 0.12)],
            frozen: [0: [3: .init(side: .footer, kind: .pagination)], 1: [0: .init(side: .header, kind: .repeated)]])
        XCTAssertTrue(PdfChapterBuilder.bodyFlowBarriers(toc: [], pages: pages).isEmpty)
        XCTAssertEqual(PdfChapterBuilder.build(toc: [], pages: pages).count, 1)
        XCTAssertEqual(read(pages).count, 1)
        let unconfirmed = copy(pages[1], flow: .init())
        XCTAssertEqual(PdfChapterBuilder.bodyFlowBarriers(toc: [], pages: [pages[0], unconfirmed]), [1])
        XCTAssertFalse(PdfReadingFlowBuilder.entries(from: [pages[0], unconfirmed], chapterStarts: [1])
            .contains { $0.element.sourcePageIndexes.count > 1 })
    }

    func testActualHeadingRemainsABarrierWithTheSameRunningTitleWording() throws {
        let heading = PdfSemanticLineCandidate(text: "Chapter II", rect: CGRect(x: 0.12, y: 0.08, width: 0.4, height: 0.04),
            fontSize: 24, role: .heading, roleConfidence: 0.98)
        let pages = try reconstruct([body(outgoing, y: 0.74) + [folio("Page 24")], [heading] + body(incoming, y: 0.18)])
        XCTAssertEqual(PdfChapterBuilder.bodyFlowBarriers(toc: [], pages: pages), [1])
        XCTAssertFalse(read(pages).contains { $0.sourcePageIndexes.count > 1 })
        XCTAssertTrue(read(pages).contains { $0.kind == .heading && $0.text == "Chapter II" })
    }

    func testArtificialPageGroupingDoesNotCutOrDuplicateBodyFlow() throws {
        let texts = Array(repeating: outgoing[0], count: 25)
        let pages = try reconstruct((0..<26).map { index in
            [folio("Page \(index + 1)", header: true)] + body(texts, y: 0.12, step: 0.028) + [folio("Page \(index + 1)")]
        })
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        XCTAssertEqual(chapters.map(\.pageRange), [0...24, 25...25])
        let starts = PdfChapterBuilder.bodyFlowBarriers(toc: [], pages: pages)
        XCTAssertTrue(starts.isEmpty)
        let entries = PdfReadingFlowBuilder.entries(from: pages, chapterStarts: starts)
        let prose = entries.filter { $0.element.kind == .paragraph }
        XCTAssertEqual(prose.count, 1)
        XCTAssertEqual(prose.first?.startPageIndex, 0)
        XCTAssertEqual(prose.first?.element.sourcePageIndexes, Array(0..<26))
        XCTAssertEqual(prose.first?.element.text, Array(repeating: outgoing[0], count: 650).joined(separator: " "))
        XCTAssertEqual(entries.filter(\.isConfirmedRunningMatter).count, 52)
        try assertAccounting(entries, pages: pages)
    }

    func testMockOCRRetainsFlowWhenNativeTextIsDiscardedAndMatchesCleanupRemoval() throws {
        let middle = Array(repeating: outgoing[0], count: 25)
        let inputs = [body(outgoing, y: 0.74) + [folio("24")],
            body(middle, y: 0.12, step: 0.028) + [folio("25")], body(incoming, y: 0.12) + [folio("26")]]
        var values: [[String]] = []
        for cleanup in [PdfCleanupConfiguration.minimal, .init()] {
            let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: cleanup,
                extractCoverImage: false, retainNativeText: false, layoutConfiguration: .init(mode: .disabled),
                ocrRecognizer: { page, _ in
                    let index = page.document?.index(for: page) ?? 0
                    let lines = inputs[index]
                    return .init(text: lines.map(\.text).joined(separator: "\n"), confidence: 1,
                        observations: lines.enumerated().map { offset, line in
                            .init(text: line.text, rect: line.rect!, confidence: 1, sourceOrder: offset)
                        })
                })
            let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", ""]))
            XCTAssertTrue(book.pages.allSatisfy { $0.nativeText.isEmpty })
            let entries = PdfReadingFlowBuilder.entries(from: book.pages)
            values.append(entries.filter { !$0.isConfirmedRunningMatter }.map { $0.element.text })
            try assertAccounting(entries, pages: book.pages)
        }
        XCTAssertEqual(values[0], [(outgoing + middle + incoming).joined(separator: " ")])
        XCTAssertEqual(values[0], values[1])
    }

    func testNativeParserSuppliesRetainedMarginFlowFacts() throws {
        let inputs = [body(outgoing, y: 0.74) + [folio("Page 24")], [folio("Page 25", header: true)] + body(incoming, y: 0.12)]
        let specs = inputs.enumerated().map { page, lines in
            TestLayoutPage(boxes: lines.enumerated().map { index, line in
                TestLayoutTextBox("\(page)-\(index)", text: line.text, x: line.rect!.minX, y: line.rect!.minY,
                    width: line.rect!.width, height: line.rect!.height, fontSize: 12)
            })
        }
        let data = try TestPDFBuilder.layoutPDF(.init(name: "listening-retained-margins", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Generated native prose and separated labeled margins"))
        let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: .always),
            cleanup: .minimal, extractCoverImage: false)).parse(data: data)
        XCTAssertEqual(read(book.pages).map(\.text), [(outgoing + incoming).joined(separator: " ")])
        XCTAssertEqual(PdfReadingFlowBuilder.entries(from: book.pages).filter(\.isConfirmedRunningMatter).count, 2)
    }

    func testReadingFlowHonorsCancellationCheckpoint() throws {
        enum Stopped: Error { case cancelled }
        let pages = try pair()
        var calls = 0
        XCTAssertThrowsError(try PdfReadingFlowBuilder.entries(from: pages, checkpoint: {
            calls += 1
            if calls == 3 { throw Stopped.cancelled }
        }))
        XCTAssertEqual(calls, 3)
    }

    private func read(_ pages: [PdfPageContent]) -> [PdfSemanticElement] {
        PdfReadingFlowBuilder.entries(from: pages,
            chapterStarts: PdfChapterBuilder.bodyFlowBarriers(toc: [], pages: pages))
            .filter { !$0.isConfirmedRunningMatter }.map(\.element)
    }

    private func pair(left: [String]? = nil, right: [String]? = nil, lastWidth: CGFloat = 0.75,
                      font: CGFloat = 12, allowsContinuity: Bool = true, leftY: CGFloat = 0.74,
                      missingGeometry: Bool = false, rightIndex: Int = 1) throws -> [PdfPageContent] {
        var a = body(left ?? outgoing, y: leftY)
        let old = a[2]
        a[2] = .init(text: old.text, rect: CGRect(x: 0.12, y: old.rect!.minY, width: lastWidth, height: 0.02),
            fontSize: 12, role: .body, lane: old.lane, blockID: old.blockID)
        var b = body(right ?? incoming, y: 0.12, font: font)
        if missingGeometry { b[0] = .init(text: b[0].text, role: .body) }
        return try reconstruct([a + [folio("Page 24")], [folio("Page 25", header: true)] + b],
            indexes: [0, rightIndex], allowsContinuity: allowsContinuity)
    }

    private func body(_ texts: [String], y: CGFloat, step: CGFloat = 0.025, font: CGFloat = 12,
                      x: CGFloat = 0.12, width: CGFloat = 0.75, lane: String = "body", block: Int = 0,
                      indents: Set<Int> = []) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: x + (indents.contains(index) ? 0.025 : 0),
                y: y + CGFloat(index) * step, width: width - (indents.contains(index) ? 0.025 : 0), height: 0.02),
                fontSize: font, role: .body, lane: lane, blockID: block)
        }
    }

    private func folio(_ text: String, header: Bool = false) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: 0.48, y: header ? 0.03 : 0.94, width: 0.10, height: 0.015),
            fontSize: 12, role: .body, lane: "margin", blockID: 9)
    }

    private func columns(accepted: Bool) -> [PdfSemanticLineCandidate] {
        let a = body(outgoing, y: 0.12, x: 0.08, width: 0.32, lane: "left")
        var b = body(incoming, y: 0.12, x: 0.56, width: 0.32, lane: "right", block: 2)
        let first = b[0]
        b[0] = .init(text: first.text, rect: first.rect, fontSize: 12, role: .body, lane: "right", blockID: 2,
            transitionBefore: accepted ? .init(previousBlockID: 0, fromLane: "left", confidence: 0.94) : nil)
        return a + [folio("Page 24")] + b
    }

    private func reconstruct(_ inputs: [[PdfSemanticLineCandidate]], indexes: [Int]? = nil,
                             allowsContinuity: Bool = true, frozen: PdfDocumentRunningMatter.Decisions? = nil) throws -> [PdfPageContent] {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = try inputs.enumerated().map { offset, lines -> PdfPageContent in
            let index = indexes?[offset] ?? offset
            let text = PdfTextCleaner.cleanPage(lines.map(\.text).joined(separator: "\n"), configuration: .minimal)
            evidence[index] = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: lines,
                cleanup: .minimal, allowsPageContinuity: allowsContinuity))
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence, runningMatter: frozen)
        return pages.map { page in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text,
                extractionSource: .native, confidence: 1, elements: result.elements, continuityEdges: result.edges,
                semanticDiagnostics: result.diagnostics, bodyFlow: result.bodyFlow)
        }
    }

    private func copy(_ page: PdfPageContent, elements: [PdfSemanticElement]? = nil, flow: PdfSemanticBodyFlow? = nil) -> PdfPageContent {
        .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text, extractionSource: page.extractionSource,
            confidence: page.confidence, elements: elements ?? page.elements, continuityEdges: page.continuityEdges,
            bodyFlow: flow ?? page.bodyFlow)
    }

    private func content(_ kind: PdfElementKind, text: String) -> PdfSemanticContent {
        switch kind {
        case .paragraph: return .paragraph(text: text)
        case .heading: return .heading(level: 1, text: text)
        case .listItem: return .listItem(marker: "1.", text: text)
        case .code: return .code(language: nil, text: text)
        case .poetry: return .poetry(text: text)
        case .table: return .table(text: text)
        case .formula: return .formula(text: text)
        case .caption: return .caption(text: text)
        case .footnote: return .footnote(text: text)
        case .pageHeader: return .pageHeader(text: text)
        case .pageFooter: return .pageFooter(text: text)
        case .preservedContent: return .preservedContent(text: text)
        }
    }

    private func assertAccounting(_ entries: [PdfReadingFlowBuilder.Entry], pages: [PdfPageContent],
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        // Joining across omissions interleaves ranges across items. Sort by
        // source offset for occurrence accounting, never by visible wording.
        for page in pages {
            let expected = page.elements.flatMap(\.sourceSpans).map(\.sourceRange).sorted { $0.location < $1.location }
            let actual = entries.flatMap { $0.element.sourceSpans }.filter { $0.pageIndex == page.pageIndex }
                .map(\.sourceRange).sorted { $0.location < $1.location }
            XCTAssertEqual(actual, expected, file: file, line: line)
        }
        for entry in entries {
            for span in entry.element.sourceSpans {
                let page = try XCTUnwrap(pages.first { $0.pageIndex == span.pageIndex }, file: file, line: line)
                XCTAssertEqual(try span.sourceText(in: page), try span.outputRange.substring(in: entry.element.text), file: file, line: line)
            }
        }
        let expectedIDs = pages.flatMap(\.elements).map(\.id).sorted()
        XCTAssertEqual(entries.flatMap(\.sourceElementIDs).sorted(), expectedIDs, file: file, line: line)
    }
}
