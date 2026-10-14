import Combine
import Foundation
import PDFKitAudio

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor
final class DemoViewModel: ObservableObject {
    @Published private(set) var sourceURL: URL?
    @Published private(set) var book: PdfBook?
    @Published var selectedChapterID: String? {
        didSet {
            guard selectedChapterID != oldValue else { return }
            selectedElementID = nil
            selectedReadingItem = nil
            selectedSpan = nil
            selectedPageIndex = selectedChapter?.elements.first?.sourcePageIndexes.first
                ?? selectedChapter?.pageRange.lowerBound ?? 0
            scheduleConversion()
            scheduleLegacyPreview()
        }
    }
    @Published var selectedElementID: String?
    @Published var selectedPageIndex = 0
    @Published var selectedSpan: PdfSourceSpan?
    @Published private(set) var selectedReadingItem: PdfReadingItem?
    @Published private(set) var readingResult: PdfReadingResult?
    @Published private(set) var isPreparingReading = false
    @Published private(set) var readingErrorMessage: String?
    @Published var readingPolicy: PdfReadingPolicy = .listening {
        didSet { if readingPolicy != oldValue { scheduleReading() } }
    }
    @Published var readingFilter: ReadingFilter = .included
    @Published private(set) var isParsing = false
    @Published private(set) var progress: PdfParseProgress?
    @Published var errorMessage: String?
    @Published var viewMode: ViewMode = .read { didSet { scheduleLegacyPreview() } }
    @Published var sourceMode: SourceMode = .pdf
    @Published var ocrMode: OCROptions = .auto
    @Published var layoutMode: PdfLayoutMode = .auto
    @Published private(set) var exampleDescription: String?
    @Published private(set) var isTypedGallery = false
    @Published var scope: Scope = .chapter { didSet { scheduleConversion() } }
    @Published var format: ExportFormat = .plainText { didSet { scheduleConversion() } }
    @Published var filterMode: FilterMode = .all { didSet { scheduleConversion() } }
    @Published var filterKinds: Set<PdfElementKind> = [.paragraph] { didSet { scheduleConversion() } }
    @Published var includeChapterTitles = false { didSet { scheduleConversion() } }
    @Published var htmlFormat: PdfHTMLFormat = .fragment { didSet { scheduleConversion() } }
    @Published var includesDefaultStyles = false { didSet { scheduleConversion() } }
    @Published private(set) var generatedOutput = ""
    @Published private(set) var isConverting = false
    @Published var showsHTMLPreview = true
    @Published private(set) var copyNotice: String?
    @Published private(set) var legacyChunks: [String] = []
    @Published private(set) var isPreparingLegacy = false

    private var readingTask: Task<Void, Never>?
    private var readingGeneration = UUID()
    private var readingChapterOwners: [String: String] = [:]
    private var loadTask: Task<Void, Never>?
    private var conversionTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var legacyTask: Task<Void, Never>?
    private var legacyGeneration = UUID()
    private var loadGeneration = UUID()
    private var conversionGeneration = UUID()
    private var sourceAccess: DemoSourceAccess?
    private let converter = DemoConversionWorker()

    enum ReadingFilter: String, CaseIterable, Identifiable {
        case included = "Included", skipped = "Skipped", uncertain = "Uncertain", all = "All"
        var id: String { rawValue }
    }
    enum ViewMode: String, CaseIterable, Identifiable {
        case read = "Read", inspect = "Inspect", source = "Source", export = "Export", legacy = "Audio Script"
        var id: String { rawValue }
    }
    enum SourceMode: String, CaseIterable, Identifiable {
        case pdf = "PDF", selectedText = "Page Text", nativeText = "Raw Native"
        var id: String { rawValue }
    }
    enum Scope: String, CaseIterable, Identifiable {
        case chapter = "Chapter", document = "Document"
        var id: String { rawValue }
    }
    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "All", only = "Only", excluding = "Exclude"
        var id: String { rawValue }
    }
    enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
        case plainText = "Text", markdown = "Markdown", html = "HTML"
        var id: String { rawValue }
        var fileExtension: String {
            switch self { case .plainText: return "txt"; case .markdown: return "md"; case .html: return "html" }
        }
    }

    var selectedChapter: PdfChapter? {
        guard let selectedChapterID else { return book?.chapters.first }
        return book?.chapters.first { $0.id == selectedChapterID }
    }
    var selectedElement: PdfSemanticElement? {
        if let selectedReadingItem { return selectedReadingItem.element }
        guard let selectedElementID else { return nil }
        return scopedChapters.lazy.flatMap(\.elements).first { $0.id == selectedElementID }
    }
    var selectedPage: PdfPageContent? { book?.pages.first { $0.pageIndex == selectedPageIndex } }
    var scopedChapters: [PdfChapter] {
        if scope == .document { return book?.chapters ?? [] }
        return selectedChapter.map { [$0] } ?? []
    }
    var scopedReadingItems: [PdfReadingItem] {
        let items = readingResult?.items ?? []
        guard scope == .chapter else { return items }
        guard let chapterID = selectedChapter?.id else { return [] }
        // A spanning paragraph belongs to its first canonical contributor's
        // chapter, even beyond an artificial section's navigation page range.
        return items.filter { readingChapterOwners[$0.element.id] == chapterID }
    }
    var visibleReadingItems: [PdfReadingItem] {
        scopedReadingItems.filter { item in
            switch readingFilter {
            case .included: return item.decision.disposition == .read
            case .skipped: return item.decision.disposition == .skip
            case .uncertain: return item.decision.evidence == .uncertainContent
            case .all: return true
            }
        }
    }
    var readingText: String {
        PdfReadingResult(title: title, items: scopedReadingItems).toPlainText()
    }
    var canUseReading: Bool { book != nil && readingResult != nil && !isParsing && !isPreparingReading }
    var readingExportFilename: String {
        let name = scope == .chapter ? selectedChapter?.title ?? title : title
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r")).joined(separator: "-")
        return String(safe.prefix(100)) + "-reading.txt"
    }
    var title: String {
        book?.metadata.title ?? sourceURL?.deletingPathExtension().lastPathComponent ?? "PDFKitAudio"
    }
    var conversionOptions: PdfConversionOptions {
        let filter: PdfElementFilter
        switch filterMode {
        case .all: filter = .all
        case .only: filter = .only(filterKinds)
        case .excluding: filter = .excluding(filterKinds)
        }
        return .init(elementFilter: filter, includeChapterTitles: includeChapterTitles,
                     html: .init(format: htmlFormat, includesDefaultStyles: includesDefaultStyles))
    }
    var canExport: Bool { book != nil && !isParsing && !isConverting }
    var exportFilename: String {
        let name = scope == .chapter ? selectedChapter?.title ?? title : title
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r")).joined(separator: "-")
        return String(safe.prefix(100)) + "." + format.fileExtension
    }
    var progressLabel: String {
        guard let progress else { return "Preparing…" }
        switch progress.stage {
        case .loading: return "Loading PDF…"
        case .extracting: return "Extracting page \(progress.completedPages) of \(progress.totalPages)…"
        case .cleaning: return "Cleaning document text…"
        case .buildingChapters: return "Building chapters…"
        case .finishing: return "Finishing…"
        case .finished: return "Finished"
        }
    }

#if os(macOS)
    func openPDFPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open PDF"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url: url)
    }
#endif

    func loadSample(_ sample: DemoSample) {
        do {
            if sample == .typedGallery {
                cancelParsing()
                sourceAccess = nil
                sourceURL = nil
                book = try DemoSamples.typedGallery()
                selectedElementID = nil
                selectedReadingItem = nil
                selectedSpan = nil
                legacyChunks = []
                isTypedGallery = true
                exampleDescription = sample.description
                selectedChapterID = book?.chapters.first?.id
                viewMode = .read
                errorMessage = nil
                scheduleConversion()
                scheduleReading()
            } else {
                let url = try DemoSamples.url(for: sample)
                load(url: url, description: sample.description)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func load(url: URL, description: String? = nil) {
        loadTask?.cancel()
        let access = DemoSourceAccess(url: url)
        sourceAccess = access
        let generation = UUID()
        var configuration = PdfParserConfiguration.listening
        configuration.ocr.mode = ocrMode
        configuration.layout.mode = layoutMode
        let parserConfiguration = configuration
        loadGeneration = generation
        sourceURL = url
        isTypedGallery = false
        exampleDescription = description
        resetReading()
        book = nil
        selectedReadingItem = nil
        selectedChapterID = nil
        selectedElementID = nil
        selectedSpan = nil
        selectedPageIndex = 0
        isParsing = true
        progress = nil
        errorMessage = nil
        scheduleConversion()

        loadTask = Task { [weak self, access] in
            // Each import owns its access until parsing ends. Replacing/cancelling
            // an import must not revoke access underneath the previous parser.
            defer { withExtendedLifetime(access) {} }
            do {
                let result = try await PdfParser(configuration: parserConfiguration).parse(at: url, progress: { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, self.loadGeneration == generation, self.isParsing else { return }
                        self.progress = update
                    }
                })
                try Task.checkCancellation()
                guard let self, self.loadGeneration == generation else { return }
                self.book = result
                self.selectedChapterID = result.chapters.first?.id
                self.isParsing = false
                self.scheduleConversion()
                self.scheduleReading()
                self.scheduleLegacyPreview()
            } catch is CancellationError {
                guard let self, self.loadGeneration == generation else { return }
                self.isParsing = false
            } catch {
                guard let self, self.loadGeneration == generation else { return }
                self.errorMessage = error.localizedDescription
                self.isParsing = false
                self.sourceAccess = nil
            }
        }
    }

    func cancelParsing() {
        loadGeneration = UUID()
        loadTask?.cancel()
        loadTask = nil
        isParsing = false
        progress = nil
    }

    func reparse() {
        guard let sourceURL, !isTypedGallery else { return }
        load(url: sourceURL, description: exampleDescription)
    }

    func selectOutlineItem(_ item: PdfTOCItem) {
        guard let page = item.pageIndex else { return }
        if let chapter = book?.chapters.first(where: { $0.pageRange.contains(page) }) {
            selectedChapterID = chapter.id
        }
        selectedPageIndex = page
        selectedSpan = nil
        viewMode = .source
    }

    func inspect(_ element: PdfSemanticElement) {
        selectedReadingItem = nil
        selectedElementID = element.id
        if let page = element.sourcePageIndexes.first { selectedPageIndex = page }
        selectedSpan = nil
    }

    func inspectReading(_ item: PdfReadingItem) {
        selectedReadingItem = item
        selectedElementID = item.element.id
        if let page = item.element.sourcePageIndexes.first { selectedPageIndex = page }
        selectedSpan = nil
    }

    func copyReadingText() {
        guard canUseReading else { return }
        copy(readingText)
    }

    func refreshReading() { scheduleReading() }

    func showSource(pageIndex: Int, span: PdfSourceSpan? = nil) {
        selectedPageIndex = pageIndex
        selectedSpan = span
        sourceMode = span == nil ? .pdf : .selectedText
        viewMode = .source
    }

    func copyOutput() {
        guard canExport else { return }
        copy(generatedOutput)
    }

    func copyCanonicalText() { if let book { copy(book.allPlainText()) } }

    func reportFileError(_ error: Error) {
        let error = error as NSError
        guard error.domain != NSCocoaErrorDomain || error.code != NSUserCancelledError else { return }
        errorMessage = error.localizedDescription
    }

    func copy(_ text: String) {
#if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
#elseif os(iOS)
        UIPasteboard.general.string = text
#endif
        copyNotice = "Copied"
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.copyNotice = nil
        }
    }

    private func resetReading() {
        readingGeneration = UUID()
        readingTask?.cancel()
        readingTask = nil
        readingResult = nil
        readingChapterOwners = [:]
        readingErrorMessage = nil
        isPreparingReading = false
        if selectedReadingItem != nil {
            selectedReadingItem = nil
            selectedElementID = nil
            selectedSpan = nil
        }
    }

    private func scheduleReading() {
        resetReading()
        guard let book else { return }
        let generation = readingGeneration
        let bookIdentity = ObjectIdentifier(book)
        let policy = readingPolicy
        let converter = converter
        isPreparingReading = true
        readingTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
                let result = try await converter.readingResult(book, policy: policy)
                try Task.checkCancellation()
                guard let self, self.readingGeneration == generation,
                      self.book.map({ ObjectIdentifier($0) }) == bookIdentity else { return }
                var canonicalOwners: [String: String] = [:]
                for chapter in book.chapters {
                    for element in chapter.elements { canonicalOwners[element.id] = chapter.id }
                }
                var owners: [String: String] = [:]
                for item in result.items {
                    if let first = item.sourceElementIDs.first, let owner = canonicalOwners[first] {
                        owners[item.element.id] = owner
                    }
                }
                self.readingChapterOwners = owners
                self.readingResult = result
                self.isPreparingReading = false
            } catch is CancellationError {
                // The newest reading request owns the displayed state.
            } catch {
                guard let self, self.readingGeneration == generation,
                      self.book.map({ ObjectIdentifier($0) }) == bookIdentity else { return }
                self.readingErrorMessage = error.localizedDescription
                self.isPreparingReading = false
            }
        }
    }

    private func scheduleConversion() {
        conversionTask?.cancel()
        let generation = UUID()
        conversionGeneration = generation
        generatedOutput = "" // Never copy/export a stale preview during conversion.
        guard let book else { isConverting = false; return }
        let bookIdentity = ObjectIdentifier(book)
        let outputTitle = scope == .chapter ? selectedChapter?.title ?? title : title
        let document = PdfSemanticDocument(title: outputTitle, chapters: scopedChapters.map(\.semanticContent))
        let options = conversionOptions
        let format = format
        let converter = converter
        isConverting = true
        conversionTask = Task { [weak self] in
            do {
                // Debounce rapid switches; the worker serializes expensive conversions.
                try await Task.sleep(nanoseconds: 150_000_000)
                let output = try await converter.convert(document, format: format, options: options)
                try Task.checkCancellation()
                guard let self, self.conversionGeneration == generation,
                      self.book.map({ ObjectIdentifier($0) }) == bookIdentity else { return }
                self.generatedOutput = output
                self.isConverting = false
            } catch is CancellationError {
                // The newest request owns the displayed conversion state.
            } catch {
                guard let self, self.conversionGeneration == generation else { return }
                self.isConverting = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func scheduleLegacyPreview() {
        legacyTask?.cancel()
        let generation = UUID()
        legacyGeneration = generation
        legacyChunks = []
        isPreparingLegacy = false
        guard viewMode == .legacy, let chapter = selectedChapter else { return }
        let converter = converter
        isPreparingLegacy = true
        legacyTask = Task { [weak self] in
            do {
                let chunks = try await converter.legacyChunks(chapter)
                try Task.checkCancellation()
                guard let self, self.legacyGeneration == generation else { return }
                self.legacyChunks = chunks
                self.isPreparingLegacy = false
            } catch {
                guard let self, self.legacyGeneration == generation else { return }
                self.isPreparingLegacy = false
            }
        }
    }

    deinit {
        loadTask?.cancel()
        readingTask?.cancel()
        conversionTask?.cancel()
        noticeTask?.cancel()
        legacyTask?.cancel()
    }
}

/// A serial non-main executor; obsolete queued jobs check cancellation before
/// rendering. Conversion reads immutable public values and never reparses PDFs.
private actor DemoConversionWorker {
    func readingResult(_ book: PdfBook, policy: PdfReadingPolicy) async throws -> PdfReadingResult {
        try await book.readingResultAsync(policy: policy)
    }
    func legacyChunks(_ chapter: PdfChapter) throws -> [String] {
        try Task.checkCancellation()
        let result = chapter.ttsChunks()
        try Task.checkCancellation()
        return result
    }
    func convert(_ document: PdfSemanticDocument, format: DemoViewModel.ExportFormat,
                 options: PdfConversionOptions) throws -> String {
        try Task.checkCancellation()
        let result: String
        switch format {
        case .plainText: result = document.toPlainText(options: options)
        case .markdown: result = document.toMarkdown(options: options)
        case .html: result = document.toHTML(options: options)
        }
        try Task.checkCancellation()
        return result
    }
}

/// URL security-scope operations are thread safe. The lease is immutable and can
/// be retained by an asynchronous parser independently of the current UI source.
final class DemoSourceAccess: @unchecked Sendable {
    private let url: URL
    private let acquired: Bool
    init(url: URL) { self.url = url; acquired = url.startAccessingSecurityScopedResource() }
    deinit { if acquired { url.stopAccessingSecurityScopedResource() } }
}
