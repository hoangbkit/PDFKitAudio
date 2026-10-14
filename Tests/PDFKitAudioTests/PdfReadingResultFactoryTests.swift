import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfReadingResultFactoryTests: XCTestCase {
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

    func testListeningDefaultsReadMeaningfulKindsAndOnlyOmitTypedFootnotesWithoutProof() throws {
        let elements = try PdfElementKind.allCases.map { try PdfSemanticElement(content: content($0, text: $0.rawValue)) }
        let result = try document(elements).readingResult()
        XCTAssertEqual(result.omissions.map { $0.element.kind }, [.footnote])
        XCTAssertEqual(result.omissions[0].decision, .init(disposition: .skip, evidence: .supportedContent, reason: .optionalContent))
        XCTAssertEqual(result.items.filter { $0.decision.evidence == .uncertainContent }.map { $0.element.kind },
            [.pageHeader, .pageFooter, .preservedContent])
        XCTAssertTrue(result.items.filter { $0.decision.evidence == .uncertainContent }.allSatisfy { $0.decision.disposition == .read })
        XCTAssertEqual(result.items.map(\.element), elements)
    }

    func testExplicitOptionalContentAndKindOverridesHaveIndependentReasons() throws {
        let elements = try [PdfSemanticElement(content: .footnote(text: "Note")),
            PdfSemanticElement(content: .caption(text: "Caption")), PdfSemanticElement(content: .table(text: "Table")),
            PdfSemanticElement(content: .preservedContent(text: "Unknown"))]
        let policy = PdfReadingPolicy(includesFootnotes: true, includesCaptions: false, includesTables: false,
            overrides: [.preservedContent: .skip, .caption: .read])
        let result = try document(elements).readingResult(policy: policy)
        XCTAssertEqual(result.blocks.map { $0.element.text }, ["Note", "Caption"])
        XCTAssertEqual(result.items.map { $0.decision.reason }, [.optionalContent, .userOverride, .optionalContent, .userOverride])
        XCTAssertEqual(result.items.last?.decision.evidence, .uncertainContent)
    }

    func testUnconfirmedHeaderNeedsExplicitOverrideToSkip() throws {
        let header = try PdfSemanticElement(content: .pageHeader(text: "Important title"))
        let source = document([header])
        XCTAssertEqual(try source.readingResult().blocks.count, 1)
        let explicit = try source.readingResult(policy: .init(overrides: [.pageHeader: .skip]))
        XCTAssertEqual(explicit.omissions[0].decision, .init(disposition: .skip, evidence: .uncertainContent, reason: .userOverride))
        XCTAssertEqual(explicit.omissions[0].element, header)
    }

    func testPolicyRoundTripsAndListeningParserPresetIsAdditive() throws {
        let policy = PdfReadingPolicy(includesTables: false, overrides: [.code: .skip])
        XCTAssertEqual(try JSONDecoder().decode(PdfReadingPolicy.self, from: JSONEncoder().encode(policy)), policy)
        XCTAssertEqual(PdfParserConfiguration.listening.cleanup, .minimal)
        XCTAssertEqual(PdfParserConfiguration().cleanup, .audiobookDefault)
        XCTAssertEqual(PdfParserConfiguration.listening.ocr, PdfParserConfiguration().ocr)
        XCTAssertEqual(PdfParserConfiguration.listening.layout, PdfParserConfiguration().layout)
    }

    func testParsedBookProducesJoinedReadingParagraphAndInspectablePagination() throws {
        let book = try fixture()
        let before = book.semanticDocument
        let result = try book.readingResult()
        XCTAssertEqual(result.blocks.map { $0.element.text }, [(outgoing + incoming).joined(separator: " ")])
        XCTAssertEqual(result.omissions.map { $0.element.text }, ["Page 24", "Page 25"])
        XCTAssertTrue(result.omissions.allSatisfy { $0.decision.evidence == .confirmedPagination && $0.decision.reason == .skipRunningMatter })
        XCTAssertEqual(result.blocks[0].element.sourcePageIndexes, [0, 1])
        XCTAssertEqual(book.semanticDocument, before)
        XCTAssertEqual(book.allPlainText(), book.pages.map(\.text).joined(separator: "\n\n"))
        try assertReferences(result, book: book)
    }

    func testCanonicalJoinedParagraphUsesOneDocumentIDInsteadOfPageIDs() throws {
        let book = try fixture(margins: false)
        let canonical = book.semanticDocument.chapters.flatMap(\.elements)
        XCTAssertEqual(canonical.count, 1)
        XCTAssertNotEqual(canonical[0].id, book.pages[0].elements[0].id)
        let result = try book.readingResult()
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].sourceElementIDs, [canonical[0].id])
        XCTAssertEqual(result.items[0].element.text, canonical[0].text)
        try assertReferences(result, book: book)
    }

    func testIncludeAllPreservesSpokenSourceOrderAndStopsCrossingIncludedMargins() throws {
        let book = try fixture()
        let listening = try book.readingResult()
        let all = try book.readingResult(policy: .includeAll)
        XCTAssertTrue(all.omissions.isEmpty)
        XCTAssertEqual(all.blocks.map { $0.element.text },
            [outgoing.joined(separator: " "), "Page 24", "Page 25", incoming.joined(separator: " ")])
        XCTAssertTrue(all.blocks.allSatisfy { $0.element.sourcePageIndexes.count == 1 })
        XCTAssertEqual(all.items.filter { $0.element.kind == .pageFooter || $0.element.kind == .pageHeader }
            .map { $0.decision.evidence }, [.confirmedPagination, .confirmedPagination])
        XCTAssertEqual(try book.readingResult(), listening)
        try assertReferences(all, book: book)
    }

    func testIncludingEitherMarginKindPreventsTheCorrespondingJoin() throws {
        let book = try fixture()
        for kind in [PdfElementKind.pageHeader, .pageFooter] {
            let result = try book.readingResult(policy: .init(overrides: [kind: .read]))
            XCTAssertEqual(result.blocks.filter { $0.element.kind == .paragraph }.count, 2)
            XCTAssertEqual(result.omissions.count, 1)
            let included = try XCTUnwrap(result.blocks.first { $0.element.kind == kind })
            XCTAssertEqual(included.decision.reason, .userOverride)
            XCTAssertEqual(included.decision.evidence, .confirmedPagination)
            try assertReferences(result, book: book)
        }
    }

    func testIncludedSamePageMarginBlocksAnOtherwiseSupportedJoin() throws {
        let book = try makeBook([body(outgoing, y: 0.70) + [folio("Page 24")] + body(incoming, y: 0.775)])
        XCTAssertEqual(try book.readingResult().blocks.count, 1)
        let all = try book.readingResult(policy: .includeAll)
        XCTAssertEqual(all.blocks.map { $0.element.text },
            [outgoing.joined(separator: " "), "Page 24", incoming.joined(separator: " ")])
        try assertReferences(all, book: book)
    }

    func testRepeatedRunningTitleAndPaginationKeepDifferentEvidenceCategories() throws {
        let title = PdfSemanticLineCandidate(text: "Repeated title", rect: CGRect(x: 0.12, y: 0.03, width: 0.3, height: 0.02),
            fontSize: 12, role: .runningMatter, lane: "margin")
        let book = try makeBook([body(outgoing, y: 0.74) + [folio("Page 24")], [title] + body(incoming, y: 0.12)],
            frozen: [0: [3: .init(side: .footer, kind: .pagination)], 1: [0: .init(side: .header, kind: .repeated)]])
        let result = try book.readingResult()
        XCTAssertEqual(result.omissions.map { $0.decision.evidence }, [.confirmedPagination, .confirmedRunningMatter])
        XCTAssertEqual(result.blocks.count, 1)
        try assertReferences(result, book: book)
    }

    func testSkippingFootnoteCaptionOrTableNeverCreatesNewAdjacency() throws {
        for kind in [PdfElementKind.footnote, .caption, .table] {
            let elements = try [PdfSemanticElement(content: .paragraph(text: "The first fragment")),
                PdfSemanticElement(content: content(kind, text: "Intervening content")),
                PdfSemanticElement(content: .paragraph(text: "continues here."))]
            let result = try document(elements).readingResult(policy: .init(includesCaptions: false, includesTables: false))
            XCTAssertEqual(result.blocks.map { $0.element.text }, ["The first fragment", "continues here."])
            XCTAssertEqual(result.toPlainText(), "The first fragment\n\ncontinues here.")
            XCTAssertEqual(result.items.map(\.element), elements)
        }
    }

    func testPlainTextUsesFinalizedBlocksAndPreservesIntentionalStructure() throws {
        let elements = try [PdfSemanticElement(content: .heading(level: 1, text: "Title")),
            PdfSemanticElement(content: .code(language: "swift", text: "let x = 1\nprint(x)")),
            PdfSemanticElement(content: .poetry(text: "A line\nAnother line")),
            PdfSemanticElement(content: .footnote(text: "Optional note")),
            PdfSemanticElement(content: .preservedContent(text: "Uncertain\n  text 🐈"))]
        let result = try document(elements).readingResult()
        XCTAssertEqual(result.toPlainText(separator: " | "), "Title | let x = 1\nprint(x) | A line\nAnother line | Uncertain\n  text 🐈")
        XCTAssertEqual(try document([]).readingResult().toPlainText(), "")
    }

    func testReadingResultRoundTripRetainsDecisionsButSemanticDocumentDoesNotInventProof() throws {
        let book = try fixture()
        let result = try book.readingResult()
        XCTAssertEqual(try JSONDecoder().decode(PdfReadingResult.self, from: JSONEncoder().encode(result)), result)
        let document = try JSONDecoder().decode(PdfSemanticDocument.self, from: JSONEncoder().encode(book.semanticDocument))
        let projected = try document.readingResult()
        XCTAssertTrue(projected.omissions.isEmpty)
        XCTAssertEqual(projected.blocks.count, 4)
        XCTAssertTrue(projected.items.filter { $0.element.kind == .pageHeader || $0.element.kind == .pageFooter }
            .allSatisfy { $0.decision.evidence == .uncertainContent })
    }

    func testManualBookContentRemainsAuthoritativeEvenWithCopiedParserPages() throws {
        let parsed = try fixture()
        let edit = try PdfSemanticElement(content: .paragraph(text: "Caller-edited content"))
        let chapter = PdfChapter(title: "Edited", pageRange: 0...1, order: 0, plainText: edit.text, htmlPreview: "", elements: [edit])
        let manual = PdfBook(metadata: parsed.metadata, pages: parsed.pages, chapters: [chapter], toc: [], cover: nil, fileURL: nil)
        XCTAssertEqual(try manual.readingResult().items.map(\.element), [edit])
        XCTAssertNil(manual.readingSource)
    }

    func testLegacyBookKeepsPreservedTextAndValidLineage() throws {
        let chapter = PdfChapter(title: "Legacy", pageRange: 0...0, order: 0, plainText: "Unknown\ncontent", htmlPreview: "")
        let book = PdfBook(metadata: .init(title: "Legacy", pageCount: 1), chapters: [chapter], toc: [], cover: nil, fileURL: nil)
        let result = try book.readingResult()
        XCTAssertEqual(result.toPlainText(), chapter.plainText)
        XCTAssertEqual(result.items[0].decision.evidence, .uncertainContent)
        XCTAssertEqual(result.items[0].sourceElementIDs, [chapter.elements[0].id])
    }

    func testDuplicateOrBlankSourceIDsThrowInsteadOfEmittingAmbiguousReferences() throws {
        let first = try PdfSemanticElement(id: "duplicate", content: .paragraph(text: "First"))
        let second = try PdfSemanticElement(id: "duplicate", content: .paragraph(text: "Second"))
        let blank = try PdfSemanticElement(id: " ", content: .paragraph(text: "Blank ID"))
        for elements in [[first, second], [blank]] {
            XCTAssertThrowsError(try document(elements).readingResult()) {
                XCTAssertEqual($0 as? PdfReadingError, .invalidSourceElementIDs)
            }
        }
    }

    func testManifestRejectsUnattributableOrDuplicatedCanonicalOccurrences() throws {
        let book = try fixture()
        let bad = try PdfSemanticElement(content: .paragraph(text: "No source"))
        let chapter = PdfChapter(title: "Bad", pageRange: 0...1, order: 0, plainText: bad.text, htmlPreview: "", elements: [bad])
        XCTAssertNil(PdfReadingSource.make(pages: book.pages, chapters: [chapter], toc: []))
        XCTAssertNil(PdfReadingSource.make(pages: book.pages, chapters: book.chapters + book.chapters, toc: []))
        XCTAssertNil(PdfReadingSource.make(pages: book.pages + book.pages, chapters: book.chapters, toc: []))
        XCTAssertNil(PdfReadingSource.make(pages: [book.pages[0]], chapters: book.chapters, toc: []))
    }

    func testRealChapterBarrierKeepsTwoReadingParagraphs() throws {
        let toc = [PdfTOCItem(id: "a", title: "First", pageIndex: 0), PdfTOCItem(id: "b", title: "Second", pageIndex: 1)]
        let book = try fixture(toc: toc)
        let result = try book.readingResult()
        XCTAssertEqual(result.blocks.count, 2)
        XCTAssertTrue(result.blocks.allSatisfy { $0.element.sourcePageIndexes.count == 1 })
        try assertReferences(result, book: book)
    }

    func testArtificialGroupingUsesCanonicalDocumentLineageWithoutDuplication() throws {
        let texts = Array(repeating: outgoing[0], count: 25)
        let book = try makeBook((0..<26).map { index in
            [folio("Page \(index + 1)", header: true)] + body(texts, y: 0.12, step: 0.028) + [folio("Page \(index + 1)")]
        })
        XCTAssertEqual(book.chapters.count, 2)
        let result = try book.readingResult()
        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.blocks[0].element.sourcePageIndexes, Array(0..<26))
        XCTAssertEqual(result.blocks[0].sourceElementIDs.count, 26)
        XCTAssertEqual(result.omissions.count, 52)
        try assertReferences(result, book: book)
    }

    func testUnicodeAndDiscretionaryJoinsKeepEveryCanonicalOccurrence() throws {
        let unicode = "Café 😀 日本語 repeats with enough words for ordinary prose."
        let left = [unicode, unicode, "The design describes an impor\u{00AD}"]
        let right = ["tant result with several details for the reader.", unicode, unicode]
        let book = try makeBook([body(left, y: 0.74) + [folio("Page 24")], [folio("Page 25", header: true)] + body(right, y: 0.12)])
        let result = try book.readingResult()
        XCTAssertTrue(result.blocks[0].element.text.contains("important result"))
        XCTAssertEqual(result.blocks[0].element.sourceSpans.count, 6)
        try assertReferences(result, book: book)
    }

    func testPublicMockOCRRetainedAndCleanupRemovedMarginsHaveSameSpeech() throws {
        let retained = try mockParser(cleanup: .minimal).parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", ""]))
        let removed = try mockParser(cleanup: .audiobookDefault).parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", ""]))
        let a = try retained.readingResult(), b = try removed.readingResult()
        XCTAssertEqual(a.omissions.count, 3)
        XCTAssertTrue(b.omissions.isEmpty)
        XCTAssertEqual(a.toPlainText(), b.toPlainText())
        XCTAssertTrue(retained.pages.allSatisfy { $0.nativeText.isEmpty })
        XCTAssertEqual(try removed.readingResult(policy: .includeAll).toPlainText(), b.toPlainText())
        try assertReferences(a, book: retained)
        try assertReferences(b, book: removed)
    }

    func testSyncAndAsyncParseAndReadingAPIsAgree() async throws {
        let parser = mockParser(cleanup: .minimal)
        let data = try TestPDFBuilder.digitalPDF(pages: ["", "", ""])
        let sync = try parser.parse(data: data)
        let asynchronousBook = try await parser.parseAsync(data: data)
        let synchronous = try sync.readingResult()
        let asynchronous = try await asynchronousBook.readingResultAsync()
        XCTAssertEqual(synchronous, asynchronous)
        let projected = try sync.semanticDocument.readingResult()
        let projectedAsync = try await sync.semanticDocument.readingResultAsync()
        XCTAssertEqual(projected, projectedAsync)
        XCTAssertEqual(try sync.readingResult(policy: .includeAll), try asynchronousBook.readingResult(policy: .includeAll))
    }

    func testAsyncReadingPropagatesCancellationAndSyncCallKeepsItsContract() async throws {
        let book = try fixture()
        let expected = try book.readingResult()
        let task = Task { () async throws -> PdfReadingResult in
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertEqual(try book.readingResult(), expected)
            return try await book.readingResultAsync()
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testFactoryAndManifestCheckCancellationDuringMapping() throws {
        enum Stopped: Error { case cancelled }
        let book = try fixture()
        var calls = 0
        XCTAssertThrowsError(try PdfReadingResultFactory.make(book: book, policy: .listening, checkpoint: {
            calls += 1
            if calls == 5 { throw Stopped.cancelled }
        }))
        XCTAssertEqual(calls, 5)
        calls = 0
        XCTAssertThrowsError(try PdfReadingSource.make(pages: book.pages, chapters: book.chapters, toc: [], checkpoint: {
            calls += 1
            if calls == 5 { throw Stopped.cancelled }
        }))
        XCTAssertEqual(calls, 5)
    }

    func testPublicNativeParserListeningPresetProducesInspectableDecisions() throws {
        let inputs = [body(outgoing, y: 0.74) + [folio("Page 24")], [folio("Page 25", header: true)] + body(incoming, y: 0.12)]
        let specs = inputs.enumerated().map { page, lines in
            TestLayoutPage(boxes: lines.enumerated().map { index, line in
                TestLayoutTextBox("\(page)-\(index)", text: line.text, x: line.rect!.minX, y: line.rect!.minY,
                    width: line.rect!.width, height: line.rect!.height, fontSize: 12)
            })
        }
        let data = try TestPDFBuilder.layoutPDF(.init(name: "public-listening-result", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Public listening API with actual native extraction"))
        var configuration = PdfParserConfiguration.listening
        configuration.ocr.mode = .never
        configuration.layout.mode = .always
        configuration.extractCoverImage = false
        let book = try PdfParser(configuration: configuration).parse(data: data)
        let result = try book.readingResult()
        XCTAssertEqual(result.toPlainText(), (outgoing + incoming).joined(separator: " "))
        XCTAssertEqual(result.omissions.count, 2)
        try assertReferences(result, book: book)
    }

    private func document(_ elements: [PdfSemanticElement]) -> PdfSemanticDocument {
        .init(title: "Book", chapters: [.init(id: "chapter", title: "Chapter", order: 0, elements: elements)])
    }

    private func fixture(margins: Bool = true, toc: [PdfTOCItem] = []) throws -> PdfBook {
        try makeBook([body(outgoing, y: 0.74) + (margins ? [folio("Page 24")] : []),
            (margins ? [folio("Page 25", header: true)] : []) + body(incoming, y: 0.12)], toc: toc)
    }

    private func body(_ texts: [String], y: CGFloat, step: CGFloat = 0.025) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: 0.12, y: y + CGFloat(index) * step, width: 0.75, height: 0.02),
                fontSize: 12, role: .body, lane: "body", blockID: 0)
        }
    }

    private func folio(_ text: String, header: Bool = false) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: 0.48, y: header ? 0.03 : 0.94, width: 0.10, height: 0.015),
            fontSize: 12, role: .body, lane: "margin", blockID: 9)
    }

    private func makeBook(_ inputs: [[PdfSemanticLineCandidate]], toc: [PdfTOCItem] = [],
                          frozen: PdfDocumentRunningMatter.Decisions? = nil) throws -> PdfBook {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = try inputs.enumerated().map { index, lines -> PdfPageContent in
            let text = PdfTextCleaner.cleanPage(lines.map(\.text).joined(separator: "\n"), configuration: .minimal)
            evidence[index] = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: lines, cleanup: .minimal))
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence, runningMatter: frozen)
        let reconstructed = pages.map { page -> PdfPageContent in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text, extractionSource: .native, confidence: 1,
                elements: result.elements, continuityEdges: result.edges, semanticDiagnostics: result.diagnostics, bodyFlow: result.bodyFlow)
        }
        let chapters = PdfChapterBuilder.build(toc: toc, pages: reconstructed)
        let source = try XCTUnwrap(PdfReadingSource.make(pages: reconstructed, chapters: chapters, toc: toc))
        return .init(metadata: .init(title: "Book", pageCount: pages.count), pages: reconstructed, chapters: chapters,
            toc: toc, cover: nil, fileURL: nil, readingSource: source)
    }

    private func mockParser(cleanup: PdfCleanupConfiguration) -> PdfParser {
        let texts = [outgoing, Array(repeating: outgoing[0], count: 25), incoming]
        return PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: cleanup,
            extractCoverImage: false, retainNativeText: false, layoutConfiguration: .init(mode: .disabled),
            ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let lines = texts[index] + [String(24 + index)]
                return .init(text: lines.joined(separator: "\n"), confidence: 1, observations: lines.enumerated().map { offset, text in
                    let footer = offset == lines.count - 1
                    return .init(text: text, rect: CGRect(x: footer ? 0.48 : 0.12,
                        y: footer ? 0.94 : (index == 0 ? 0.74 : 0.12) + CGFloat(offset) * (index == 1 ? 0.028 : 0.025),
                        width: footer ? 0.10 : 0.75, height: footer ? 0.015 : 0.02), confidence: 1, sourceOrder: offset)
                })
            })
    }

    private func assertReferences(_ result: PdfReadingResult, book: PdfBook, file: StaticString = #filePath, line: UInt = #line) throws {
        let canonical = book.semanticDocument.chapters.flatMap(\.elements)
        let byID = Dictionary(uniqueKeysWithValues: canonical.map { ($0.id, $0) })
        var actual: [PdfReadingSource.Occurrence] = []
        for item in result.items {
            XCTAssertFalse(item.sourceElementIDs.isEmpty, file: file, line: line)
            XCTAssertEqual(Set(item.sourceElementIDs).count, item.sourceElementIDs.count, file: file, line: line)
            let referenced = try item.sourceElementIDs.flatMap { id in try XCTUnwrap(byID[id], file: file, line: line).sourceSpans }
            let occurrences = Set(referenced.map(PdfReadingSource.Occurrence.init))
            for span in item.element.sourceSpans {
                let key = PdfReadingSource.Occurrence(span)
                XCTAssertTrue(occurrences.contains(key), file: file, line: line)
                let page = try XCTUnwrap(book.pages.first { $0.pageIndex == span.pageIndex }, file: file, line: line)
                _ = try span.sourceText(in: page)
                _ = try span.outputRange.substring(in: item.element.text)
                actual.append(key)
            }
        }
        XCTAssertEqual(Set(actual), Set(canonical.flatMap(\.sourceSpans).map(PdfReadingSource.Occurrence.init)), file: file, line: line)
        XCTAssertEqual(actual.count, Set(actual).count, file: file, line: line)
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
}
