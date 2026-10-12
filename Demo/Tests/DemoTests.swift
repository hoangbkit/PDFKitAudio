import Foundation
import PDFKit
import PDFKitAudio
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
        let counts: [(DemoSample, Int)] = [(.paragraphs, 1), (.pages, 2), (.columns, 1), (.structures, 1), (.sections, 27)]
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

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for demo state")
        throw WaitError.timeout
    }
    private enum WaitError: Error { case timeout }
}
