import Foundation
import PDFKit
import PDFKitAudio
import SwiftUI
import XCTest
@testable import PDFKitAudioDemo

@MainActor
final class DemoTests: XCTestCase {
    func testTypedGalleryIsExplicitlyManualAndCoversEveryKind() throws {
        let book = try DemoSamples.typedGallery()
        XCTAssertEqual(Set(book.chapters.flatMap(\.elements).map(\.kind)), Set(PdfElementKind.allCases))
        XCTAssertTrue(book.pages.isEmpty)
        XCTAssertNil(book.fileURL)
        XCTAssertTrue(book.chapters.flatMap(\.elements).allSatisfy { $0.sourceSpans.isEmpty })
    }

    func testOriginalPDFSamplesHaveUsableNativeTextAndExpectedPageCounts() throws {
        let counts: [(DemoSample, Int)] = [(.paragraphs, 1), (.chapterOpening, 1), (.pages, 2), (.readingMargins, 2), (.columns, 1), (.structures, 1), (.sections, 27)]
        for (sample, count) in counts {
            let document = try XCTUnwrap(PDFDocument(url: DemoSamples.url(for: sample)))
            XCTAssertEqual(document.pageCount, count, sample.rawValue)
            for index in 0..<count {
                let page = try XCTUnwrap(document.page(at: index))
                XCTAssertFalse((page.string ?? "").isEmpty, "\(sample.rawValue) page \(index + 1)")
                XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 640, height: 800))
            }
        }
    }

    func testAllExportFormatsMatchPublicChapterConvertersWithoutChangingBook() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        let book = try XCTUnwrap(model.book)
        let chapter = try XCTUnwrap(model.selectedChapter)
        let original = chapter.elements
        for format in DemoViewModel.ExportFormat.allCases {
            model.format = format
            model.filterMode = .excluding
            model.filterKinds = [.footnote, .pageHeader, .pageFooter]
            model.includeChapterTitles = true
            model.htmlFormat = .document
            model.includesDefaultStyles = true
            try await waitUntil { !model.isConverting }
            let expected: String
            switch format {
            case .plainText: expected = chapter.toPlainText(options: model.conversionOptions)
            case .markdown: expected = chapter.toMarkdown(options: model.conversionOptions)
            case .html: expected = chapter.toHTML(options: model.conversionOptions)
            }
            XCTAssertEqual(model.generatedOutput, expected)
            XCTAssertTrue(model.book === book)
            XCTAssertEqual(model.selectedChapter?.elements, original)
            XCTAssertNil(model.sourceURL)
        }
    }

    func testRapidOptionChangesPublishOnlyTheLatestOutput() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        model.format = .html
        model.filterMode = .only
        model.filterKinds = [.paragraph]
        model.format = .markdown
        model.filterKinds = [.code]
        model.format = .plainText
        model.filterKinds = [.preservedContent]
        XCTAssertFalse(model.canExport)
        XCTAssertEqual(model.generatedOutput, "")
        try await waitUntil { !model.isConverting }
        XCTAssertTrue(model.canExport)
        XCTAssertEqual(model.generatedOutput, model.selectedChapter?.toPlainText(options: model.conversionOptions))
        XCTAssertTrue(model.generatedOutput.contains("Unknown structure"))
        XCTAssertFalse(model.generatedOutput.contains("let options"))
    }

    func testEmptySelectionCanBeExportedAndDoesNotRemoveReaderElements() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        let elements = try XCTUnwrap(model.selectedChapter).elements
        model.filterMode = .only
        model.filterKinds = []
        model.includeChapterTitles = true
        try await waitUntil { !model.isConverting }
        XCTAssertEqual(model.generatedOutput, "")
        XCTAssertTrue(model.canExport)
        XCTAssertEqual(model.scopedChapters.flatMap(\.elements), elements)
        model.format = .html
        model.htmlFormat = .document
        try await waitUntil { !model.isConverting }
        XCTAssertTrue(model.generatedOutput.hasPrefix("<!doctype html>"))
        XCTAssertFalse(model.generatedOutput.contains("<section"))
    }

    func testDocumentScopeUsesPublicDocumentConversion() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        model.scope = .document
        model.format = .html
        model.htmlFormat = .document
        try await waitUntil { !model.isConverting }
        XCTAssertEqual(model.generatedOutput, model.book?.toHTML(options: model.conversionOptions))
        XCTAssertTrue(model.exportFilename.hasSuffix(".html"))
    }

    func testCancelledImportCannotReplaceLaterGalleryOrPublishProgress() async throws {
        let model = DemoViewModel()
        model.loadSample(.sections)
        XCTAssertTrue(model.isParsing)
        model.cancelParsing()
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isConverting }
        XCTAssertFalse(model.isParsing)
        XCTAssertTrue(model.isTypedGallery)
        XCTAssertNil(model.progress)
        XCTAssertNil(model.sourceURL)
        XCTAssertEqual(model.book?.chapters.first?.id, "gallery")
    }

    func testManualInspectorDoesNotInventSourcePages() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        let element = try XCTUnwrap(model.selectedChapter?.elements.last)
        model.inspect(element)
        XCTAssertEqual(model.selectedElement, element)
        XCTAssertTrue(element.sourcePageIndexes.isEmpty)
        XCTAssertNil(model.selectedPage)
        XCTAssertEqual(element.leadingBoundary?.decision, .unresolved)
        try await waitUntil { !model.isConverting }
    }

    func testQueuedPDFScrollCannotOverrideAnExplicitPageRequest() async throws {
        var selected = 0
        let binding = Binding(get: { selected }, set: { selected = $0 })
        let coordinator = PDFCoordinator(pageIndex: binding)
        let view = coordinator.makeView()
        let url = try DemoSamples.url(for: .sections)
        coordinator.update(view, url: url, index: 0)
        let second = try XCTUnwrap(view.document?.page(at: 1))
        view.go(to: second)
        NotificationCenter.default.post(name: .PDFViewPageChanged, object: view)
        selected = 2
        coordinator.update(view, url: url, index: 2)
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(selected, 2)
        let document = try XCTUnwrap(view.document)
        XCTAssertEqual(document.index(for: try XCTUnwrap(view.currentPage)), 2)
    }

    func testOldPDFNotificationCannotUndoAPageBindingChangeBeforeViewUpdate() async throws {
        var selected = 1
        let binding = Binding(get: { selected }, set: { selected = $0 })
        let coordinator = PDFCoordinator(pageIndex: binding)
        let view = coordinator.makeView()
        let url = try DemoSamples.url(for: .pages)
        coordinator.update(view, url: url, index: 1)
        selected = 0
        NotificationCenter.default.post(name: .PDFViewPageChanged, object: view)
        await Task.yield()
        XCTAssertEqual(selected, 0)
        coordinator.update(view, url: url, index: selected)
        await Task.yield()
        let document = try XCTUnwrap(view.document)
        XCTAssertEqual(document.index(for: try XCTUnwrap(view.currentPage)), 0)
    }

    func testNativeAndVisionImportsReachDemoExportsWithoutReparsingOrStaleSpans() async throws {
        for mode in [OCROptions.never, .always] {
            let model = DemoViewModel()
            model.ocrMode = mode
            model.loadSample(.paragraphs)
            try await waitUntil(iterations: 1_500) { !model.isParsing }
            XCTAssertNil(model.errorMessage)
            let book = try XCTUnwrap(model.book)
            let page = try XCTUnwrap(book.pages.first)
            XCTAssertEqual(page.extractionSource, mode == .always ? .ocr : .native)
            for chapter in book.chapters {
                for element in chapter.elements {
                    for span in element.sourceSpans {
                        let source = try XCTUnwrap(book.pages.first { $0.pageIndex == span.pageIndex })
                        _ = try span.sourceText(in: source)
                        _ = try span.outputRange.substring(in: element.text)
                    }
                }
                XCTAssertEqual(chapter.plainText, chapter.toPlainText())
            }
            model.scope = .document
            model.filterMode = .excluding
            model.filterKinds = [.pageHeader, .pageFooter]
            for format in DemoViewModel.ExportFormat.allCases {
                model.format = format
                try await waitUntil { !model.isConverting }
                let expected: String
                switch format {
                case .plainText: expected = book.toPlainText(options: model.conversionOptions)
                case .markdown: expected = book.toMarkdown(options: model.conversionOptions)
                case .html: expected = book.toHTML(options: model.conversionOptions)
                }
                XCTAssertEqual(model.generatedOutput, expected)
                XCTAssertTrue(model.book === book)
            }
        }
    }

    func testReadingPreviewMatchesPublicListeningResultForManualGallery() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isPreparingReading }
        let book = try XCTUnwrap(model.book)
        let result = try XCTUnwrap(model.readingResult)
        XCTAssertEqual(result, try book.readingResult())
        XCTAssertEqual(model.readingText, result.toPlainText())
        XCTAssertEqual(model.scopedReadingItems, result.items)
        XCTAssertEqual(result.omissions.map { $0.element.kind }, [.footnote])
        XCTAssertTrue(model.canUseReading)
        XCTAssertTrue(model.readingExportFilename.hasSuffix("-reading.txt"))
    }

    func testReadingFiltersDistinguishIncludedSkippedAndUncertainContent() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isPreparingReading }
        let result = try XCTUnwrap(model.readingResult)
        model.readingFilter = .included
        XCTAssertEqual(model.visibleReadingItems, result.blocks)
        model.readingFilter = .skipped
        XCTAssertEqual(model.visibleReadingItems, result.omissions)
        model.readingFilter = .uncertain
        XCTAssertEqual(model.visibleReadingItems, result.items.filter { $0.decision.evidence == .uncertainContent })
        XCTAssertTrue(model.visibleReadingItems.allSatisfy { $0.decision.disposition == .read })
        model.readingFilter = .all
        XCTAssertEqual(model.visibleReadingItems, result.items)
        XCTAssertEqual(model.readingText, result.toPlainText())
    }

    func testRapidListeningOptionsPublishOnlyLatestResultWithoutReplacingBook() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isPreparingReading }
        let book = try XCTUnwrap(model.book)
        model.readingPolicy = .includeAll
        model.readingPolicy.includesTables = false
        model.readingPolicy.includesCaptions = false
        model.readingPolicy.includesFootnotes = false
        XCTAssertTrue(model.isPreparingReading)
        XCTAssertFalse(model.canUseReading)
        XCTAssertNil(model.readingResult)
        XCTAssertEqual(model.readingText, "")
        try await waitUntil { !model.isPreparingReading }
        XCTAssertEqual(model.readingResult, try book.readingResult(policy: model.readingPolicy))
        XCTAssertTrue(model.book === book)
        XCTAssertFalse(model.isParsing)
        XCTAssertNil(model.sourceURL)
        XCTAssertEqual(Set(model.readingResult?.omissions.map { $0.element.kind } ?? []), [.footnote, .caption, .table])
    }

    func testRetainedMarginSampleUsesPublicReadingResultAndInclusionOrder() async throws {
        let model = DemoViewModel()
        model.ocrMode = .never
        model.layoutMode = .always
        model.loadSample(.readingMargins)
        try await waitUntil(iterations: 1_500) { !model.isParsing && !model.isPreparingReading }
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.readingErrorMessage)
        let book = try XCTUnwrap(model.book)
        let sourceURL = try XCTUnwrap(model.sourceURL)
        let result = try XCTUnwrap(model.readingResult)
        XCTAssertEqual(result, try book.readingResult())
        XCTAssertEqual(result.omissions.map { $0.element.text }, ["Page 24", "Page 25"])
        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.blocks[0].element.sourcePageIndexes, [0, 1])
        model.readingPolicy.includesRunningMatter = true
        try await waitUntil { !model.isPreparingReading }
        XCTAssertEqual(model.readingResult, try book.readingResult(policy: model.readingPolicy))
        XCTAssertEqual(model.readingResult?.blocks.map { $0.element.kind }, [.paragraph, .pageFooter, .pageHeader, .paragraph])
        XCTAssertEqual(model.book?.allPlainText(), book.allPlainText())
        XCTAssertTrue(model.book === book)
        XCTAssertEqual(model.sourceURL, sourceURL)
        XCTAssertFalse(model.isParsing)
    }

    func testReadingInspectorNavigatesJoinedAndSkippedSourceIntervalsAndClearsStaleSelection() async throws {
        let model = DemoViewModel()
        model.ocrMode = .never
        model.layoutMode = .always
        model.loadSample(.readingMargins)
        try await waitUntil(iterations: 1_500) { !model.isParsing && !model.isPreparingReading }
        let result = try XCTUnwrap(model.readingResult)
        let paragraph = try XCTUnwrap(result.blocks.first)
        model.inspectReading(paragraph)
        XCTAssertEqual(model.selectedElement, paragraph.element)
        XCTAssertEqual(model.selectedReadingItem?.decision, paragraph.decision)
        let span = try XCTUnwrap(paragraph.element.sourceSpans.first { $0.pageIndex == 1 })
        model.showSource(pageIndex: 1, span: span)
        XCTAssertEqual(model.selectedPageIndex, 1)
        XCTAssertEqual(model.selectedSpan, span)
        XCTAssertEqual(model.sourceMode, .selectedText)
        XCTAssertEqual(model.viewMode, .source)
        let footer = try XCTUnwrap(result.omissions.first)
        model.inspectReading(footer)
        XCTAssertEqual(model.selectedReadingItem?.decision.disposition, .skip)
        XCTAssertEqual(model.selectedElement, footer.element)
        model.showSource(pageIndex: 0, span: try XCTUnwrap(footer.element.sourceSpans.first))
        model.readingPolicy = .includeAll
        XCTAssertNil(model.selectedReadingItem)
        XCTAssertNil(model.selectedElement)
        XCTAssertNil(model.selectedSpan)
        try await waitUntil { !model.isPreparingReading }
    }

    func testReplacingImportCannotPublishObsoleteReadingOrInspectorState() async throws {
        let model = DemoViewModel()
        model.ocrMode = .never
        model.loadSample(.readingMargins)
        try await waitUntil(iterations: 1_500) { !model.isParsing && !model.isPreparingReading }
        let oldBook = try XCTUnwrap(model.book)
        model.inspectReading(try XCTUnwrap(model.readingResult?.blocks.first))
        model.readingPolicy = .includeAll
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isPreparingReading }
        let book = try XCTUnwrap(model.book)
        XCTAssertFalse(book === oldBook)
        XCTAssertEqual(model.readingResult, try book.readingResult(policy: .includeAll))
        XCTAssertNil(model.selectedReadingItem)
        XCTAssertNil(model.selectedSpan)
        XCTAssertNil(model.sourceURL)
        XCTAssertTrue(model.readingResult?.items.allSatisfy { $0.element.sourcePageIndexes.isEmpty } == true)
        XCTAssertNil(model.readingErrorMessage)
    }

    func testChapterScopeOwnsCrossingReadingParagraphByItsStartingSection() async throws {
        let model = DemoViewModel()
        model.ocrMode = .never
        model.layoutMode = .always
        model.loadSample(.sections)
        try await waitUntil(iterations: 1_500) { !model.isParsing && !model.isPreparingReading }
        let book = try XCTUnwrap(model.book)
        XCTAssertEqual(book.chapters.count, 2)
        let result = try XCTUnwrap(model.readingResult)
        let crossing = try XCTUnwrap(result.items.first { $0.element.sourcePageIndexes == [24, 25] })
        model.scope = .chapter
        model.selectedChapterID = book.chapters[0].id
        XCTAssertTrue(model.scopedReadingItems.contains(crossing))
        model.selectedChapterID = book.chapters[1].id
        XCTAssertFalse(model.scopedReadingItems.contains(crossing))
        model.scope = .document
        XCTAssertEqual(model.scopedReadingItems.filter { $0 == crossing }.count, 1)
        XCTAssertEqual(model.scopedReadingItems, result.items)
    }

    func testGenericExportChangesDoNotChangeReadingPolicyOrReadingCopyText() async throws {
        let model = DemoViewModel()
        model.loadSample(.typedGallery)
        try await waitUntil { !model.isPreparingReading && !model.isConverting }
        let reading = try XCTUnwrap(model.readingResult)
        let text = model.readingText
        model.filterMode = .only
        model.filterKinds = [.code]
        model.format = .markdown
        model.includeChapterTitles = true
        try await waitUntil { !model.isConverting }
        XCTAssertEqual(model.readingResult, reading)
        XCTAssertEqual(model.readingText, text)
        XCTAssertEqual(model.readingPolicy, .listening)
        XCTAssertNotEqual(model.generatedOutput, text)
        XCTAssertTrue(model.canUseReading)
    }

    private func waitUntil(iterations: Int = 200, _ predicate: () -> Bool) async throws {
        for _ in 0..<iterations {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for demo state")
        throw WaitError.timeout
    }
    private enum WaitError: Error { case timeout }
}
