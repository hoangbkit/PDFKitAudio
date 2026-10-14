import Foundation
import PDFKitAudio
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct ContentView: View {
    @StateObject private var model = DemoViewModel()
    @State private var isImporting = false
    @State private var showsInspector = false
    @State private var showsOptions = false
    @State private var isExporting = false
    @State private var exportDocument = DemoExportDocument(text: "")
    @State private var exportType = UTType.plainText
    @State private var exportName = "Output.txt"
    @State private var showsDocumentDetails = false
#if os(iOS)
    @State private var showsChapterSettings = false
    @State private var pendingChapterAction: ChapterAction?
    @State private var chapterPath: [String] = []

    private enum ChapterAction {
        case exportReading, exportOutput, importPDF
    }
#endif

    var body: some View {
        platformBody
            .sheet(isPresented: $showsInspector) {
                DemoElementInspector(model: model) { showsInspector = false }
            }
            .sheet(isPresented: $showsOptions) { DemoConversionControls(model: model) }
            .sheet(isPresented: $showsDocumentDetails) { documentDetailsSheet }
#if os(iOS)
            .sheet(isPresented: $showsChapterSettings, onDismiss: runPendingChapterAction) { chapterSettingsSheet }
#endif
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf], allowsMultipleSelection: false) { result in
                switch result {
                case let .success(urls): if let url = urls.first { model.load(url: url) }
                case let .failure(error): model.reportFileError(error)
                }
            }
            .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: exportType,
                          defaultFilename: exportName) { result in
                if case let .failure(error) = result { model.reportFileError(error) }
            }
            .alert("Error", isPresented: Binding(get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
            .overlay(alignment: .bottom) {
                if let notice = model.copyNotice {
                    Text(notice).font(.callout.bold()).padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule()).padding().allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private var platformBody: some View {
#if os(macOS)
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 400)
        } detail: { detail }
        .toolbar { ToolbarItemGroup { importActions; parseSettings } }
#elseif os(iOS)
        NavigationStack(path: $chapterPath) {
            chaptersHome
                .navigationTitle(model.book == nil ? "PDFKitAudio" : "Chapters")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItemGroup(placement: .topBarTrailing) { homeActions } }
                .navigationDestination(for: String.self) { chapterID in
                    if let chapter = model.book?.chapters.first(where: { $0.id == chapterID }) {
                        detail
                            .navigationTitle(chapter.title)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button { showsChapterSettings = true } label: {
                                        Label("Chapter Settings", systemImage: "gearshape")
                                    }
                                }
                            }
                    } else {
                        ContentUnavailableView("Chapter Unavailable", systemImage: "book.closed")
                    }
                }
                // An import, reparse, or sample replacement invalidates every old chapter route.
                .onChange(of: model.book.map { ObjectIdentifier($0) }) { _, _ in
                    chapterPath.removeAll()
                    showsDocumentDetails = false
                    showsChapterSettings = false
                    pendingChapterAction = nil
                }
        }
#endif
    }

    private var importActions: some View {
        Group {
            Menu {
                ForEach(DemoSample.allCases) { sample in
                    Button(sample.rawValue) { model.loadSample(sample) }
                }
            } label: { Label("Samples", systemImage: "doc.text") }
            Button(action: openPDF) { Label("Open PDF", systemImage: "folder") }
        }
    }

    private var parseSettings: some View {
        Menu {
            Picker("OCR", selection: $model.ocrMode) {
                Text("Auto").tag(OCROptions.auto)
                Text("Always").tag(OCROptions.always)
                Text("Never").tag(OCROptions.never)
            }
            Picker("Layout", selection: $model.layoutMode) {
                Text("Auto").tag(PdfLayoutMode.auto)
                Text("Always").tag(PdfLayoutMode.always)
                Text("Never").tag(PdfLayoutMode.never)
            }
            Button("Reparse Current PDF") { model.reparse() }
                .disabled(model.sourceURL == nil || model.isParsing || model.isTypedGallery)
        } label: { Label("Parse Settings", systemImage: "slider.horizontal.3") }
    }

#if os(iOS)
    @ViewBuilder private var chaptersHome: some View {
        if model.isParsing {
            parsingView
        } else if let book = model.book {
            if book.chapters.isEmpty {
                ContentUnavailableView("No Chapters", systemImage: "text.book.closed",
                    description: Text("No navigable chapters were found in this document."))
            } else {
                List(book.chapters) { chapter in
                    Button {
                        openChapter(chapter.id)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(chapter.title).font(.headline).lineLimit(2)
                                Text(model.isTypedGallery
                                    ? "\(chapter.elements.count) manually authored elements"
                                    : "p. \(chapter.pageRange.lowerBound + 1)–\(chapter.pageRange.upperBound + 1) · \(chapter.elements.count) elements")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(chapter.title)")
                }
                .listStyle(.plain)
            }
        } else {
            emptyState
        }
    }

    private var homeActions: some View {
        Group {
            if model.book != nil {
                Button { showsDocumentDetails = true } label: {
                    Label("Document Details", systemImage: "info.circle")
                }
            }
            Menu {
                importActions
                Divider()
                parseSettings
            } label: {
                Label("More Actions", systemImage: "ellipsis.circle")
            }
        }
    }

    private func openChapter(_ id: String) {
        guard model.book?.chapters.contains(where: { $0.id == id }) == true else { return }
        model.selectedChapterID = id
        model.scope = .chapter
        model.viewMode = .read
        showsChapterSettings = false
        chapterPath = [id]
    }
#endif

    @ViewBuilder private var documentDetailsSheet: some View {
#if os(iOS)
        NavigationStack {
            documentDetailsPage
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showsDocumentDetails = false }
                    }
                }
        }
#else
        EmptyView()
#endif
    }

#if os(iOS)
    private var documentDetailsPage: some View {
        ScrollView {
            if let book = model.book {
                VStack(alignment: .leading, spacing: 16) {
                    documentSummary(book)
                    if let description = model.exampleDescription {
                        Text(description).font(.callout).foregroundStyle(.secondary)
                    }
                    if !book.tableOfContents.isEmpty {
                        Divider()
                        Text("Outline").font(.headline)
                        DemoOutlineRows(items: book.tableOfContents, model: model) {
                            showsChapterSettings = false
                            showsDocumentDetails = false
                            if let id = model.selectedChapterID { chapterPath = [id] }
                        }
                    }
                    Divider()
                    Button("Copy Canonical Page Text") { model.copyCanonicalText() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }
        .navigationTitle("Document Details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func closeSettings(then action: ChapterAction) {
        pendingChapterAction = action
        showsChapterSettings = false
    }

    private func runPendingChapterAction() {
        guard let action = pendingChapterAction else { return }
        pendingChapterAction = nil
        switch action {
        case .exportReading: exportReading()
        case .exportOutput: export()
        case .importPDF: isImporting = true
        }
    }

    private var chapterSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("View") {
                    Picker("Content View", selection: $model.viewMode) {
                        ForEach(DemoViewModel.ViewMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Content Scope", selection: $model.scope) {
                        ForEach(DemoViewModel.Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                }

                if model.viewMode == .read {
                    Section("Reading Filter") {
                        Picker("Show", selection: $model.readingFilter) {
                            ForEach(DemoViewModel.ReadingFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Text("Uncertain content remains readable. Skipped content can still be inspected.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Listening Options") {
                        Toggle("Footnotes", isOn: $model.readingPolicy.includesFootnotes)
                        Toggle("Captions", isOn: $model.readingPolicy.includesCaptions)
                        Toggle("Tables", isOn: $model.readingPolicy.includesTables)
                        Toggle("Confirmed Headers and Footers", isOn: $model.readingPolicy.includesRunningMatter)
                        Button("Reset to Listening Defaults") { model.readingPolicy = .listening }
                        Button("Include All Content") { model.readingPolicy = .includeAll }
                    }
                    Section("Reading Actions") {
                        Button("Copy Included Text") { model.copyReadingText() }
                            .disabled(!model.canUseReading)
                        Button("Export Included Text…") {
                            closeSettings(then: .exportReading)
                        }.disabled(!model.canUseReading)
                    }
                }

                if model.viewMode == .source, let book = model.book, !book.pages.isEmpty {
                    Section("Source Options") {
                        Picker("Page", selection: $model.selectedPageIndex) {
                            ForEach(book.pages, id: \.pageIndex) { page in
                                Text("Page \(page.pageIndex + 1)").tag(page.pageIndex)
                            }
                        }
                        Picker("Source", selection: $model.sourceMode) {
                            ForEach(DemoViewModel.SourceMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if let page = model.selectedPage {
                            Button("Copy Page Text") { model.copy(page.text) }
                        }
                    }
                }

                if model.viewMode == .export {
                    Section("Export Options") {
                        Picker("Format", selection: $model.format) {
                            ForEach(DemoViewModel.ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Toggle("Include Chapter Titles", isOn: $model.includeChapterTitles)
                        Picker("Element Filter", selection: $model.filterMode) {
                            ForEach(DemoViewModel.FilterMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if model.filterMode != .all {
                            HStack {
                                Button("Select All") { model.filterKinds = Set(PdfElementKind.allCases) }
                                Spacer()
                                Button("Clear") { model.filterKinds = [] }
                            }
                            ForEach(PdfElementKind.allCases, id: \.self) { kind in
                                Toggle(kind.demoTitle, isOn: Binding(
                                    get: { model.filterKinds.contains(kind) },
                                    set: { if $0 { model.filterKinds.insert(kind) }
                                           else { model.filterKinds.remove(kind) } }
                                ))
                            }
                        }
                        if model.format == .html {
                            Picker("HTML Container", selection: $model.htmlFormat) {
                                Text("Fragment").tag(PdfHTMLFormat.fragment)
                                Text("Full Document").tag(PdfHTMLFormat.document)
                            }
                            Toggle("Include Default Styles", isOn: $model.includesDefaultStyles)
                            Toggle("HTML Preview", isOn: $model.showsHTMLPreview)
                        }
                    }
                    Section("Export Actions") {
                        Button("Copy Output") { model.copyOutput() }.disabled(!model.canExport)
                        Button("Export…") {
                            closeSettings(then: .exportOutput)
                        }.disabled(!model.canExport)
                    }
                }

                Section("Document") {
                    NavigationLink {
                        documentDetailsPage
                    } label: {
                        Label("Document Details", systemImage: "info.circle")
                    }
                    Picker("OCR", selection: $model.ocrMode) {
                        Text("Auto").tag(OCROptions.auto)
                        Text("Always").tag(OCROptions.always)
                        Text("Never").tag(OCROptions.never)
                    }
                    Picker("Layout", selection: $model.layoutMode) {
                        Text("Auto").tag(PdfLayoutMode.auto)
                        Text("Always").tag(PdfLayoutMode.always)
                        Text("Never").tag(PdfLayoutMode.never)
                    }
                    Button("Reparse Current PDF") {
                        showsChapterSettings = false
                        model.reparse()
                    }
                    .disabled(model.sourceURL == nil || model.isParsing || model.isTypedGallery)
                    Button("Open PDF…") {
                        closeSettings(then: .importPDF)
                    }
                    Menu("Load Sample") {
                        ForEach(DemoSample.allCases) { sample in
                            Button(sample.rawValue) {
                                showsChapterSettings = false
                                model.loadSample(sample)
                            }
                        }
                    }
                    Text("OCR and layout changes take effect on the next import or reparse.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Chapter Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showsChapterSettings = false }
                }
            }
        }
    }
#endif

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let book = model.book {
                documentSummary(book).padding(16)
                Divider()
                List(selection: $model.selectedChapterID) {
                    Section("Chapters") {
                        ForEach(book.chapters) { chapter in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(chapter.title).font(.headline).lineLimit(2)
                                Text(model.isTypedGallery ? "\(chapter.elements.count) manually authored elements"
                                    : "Navigation p. \(chapter.pageRange.lowerBound + 1)–\(chapter.pageRange.upperBound + 1) · \(chapter.elements.count) elements")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4).tag(chapter.id)
                        }
                    }
                    if !book.tableOfContents.isEmpty {
                        Section("Outline") { DemoOutlineRows(items: book.tableOfContents, model: model) }
                    }
                }
                Button("Copy Canonical Page Text") { model.copyCanonicalText() }
                    .font(.caption).padding(16)
            } else {
                Text("PDFKitAudio").font(.title2.bold()).padding(20)
                Text("Listening paragraphs, skip decisions and source inspection.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20)
                Spacer()
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if model.isParsing {
            parsingView
        } else if let book = model.book {
#if os(macOS)
            VStack(spacing: 0) {
                workspaceHeader(book)
                Divider()
                workspaceContent
            }
#else
            workspaceContent
#endif
        } else {
            emptyState
        }
    }

    private func workspaceHeader(_ book: PdfBook) -> some View {
        VStack(alignment: .leading, spacing: 12) {
#if os(macOS)
            HStack {
                Menu {
                    ForEach(book.chapters) { chapter in
                        Button(chapter.title) { model.selectedChapterID = chapter.id }
                    }
                } label: {
                    HStack {
                        Text(model.selectedChapter?.title ?? "No Chapter").font(.headline).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                }.disabled(book.chapters.isEmpty)
                Spacer()
                scopePicker
            }
            Picker("View", selection: $model.viewMode) {
                ForEach(DemoViewModel.ViewMode.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if let description = model.exampleDescription {
                Text(description).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
#else
            HStack {
                Picker("View", selection: $model.viewMode) {
                    ForEach(DemoViewModel.ViewMode.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                Spacer()
                scopePicker
            }
#endif
        }.padding(16)
    }

    @ViewBuilder private var scopePicker: some View {
        if model.viewMode == .read || model.viewMode == .inspect || model.viewMode == .export {
            Picker("Scope", selection: $model.scope) {
                ForEach(DemoViewModel.Scope.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).labelsHidden().accessibilityLabel("Content Scope")
        }
    }

    @ViewBuilder private var workspaceContent: some View {
        switch model.viewMode {
        case .read: reader
        case .inspect: elementList
        case .source: sourceView
        case .export: exportView
        case .legacy: legacyView
        }
    }

    private var reader: some View {
        DemoReadingPreview(model: model, inspect: { item in
            model.inspectReading(item)
            showsInspector = true
        }, export: exportReading)
    }

    private var elementList: some View {
        List {
            Section {
                Text("Tap an element to inspect its text, boundary evidence and every source span. Source navigation follows actual contributing pages, including pages outside synthetic navigation ranges.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(model.scopedChapters) { chapter in
                Section(chapter.title) {
                    if chapter.elements.isEmpty { Text("No owned elements. Try Document scope.").foregroundStyle(.secondary) }
                    ForEach(Array(chapter.elements.enumerated()), id: \.element.id) { index, element in
                        Button { inspect(element) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(index + 1). \(element.kind.demoTitle)").font(.headline)
                                    Spacer()
                                    Text(sourceLabel(element)).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(element.text).font(.callout).lineLimit(3)
                                if let boundary = element.leadingBoundary {
                                    Text("Leading: \(boundary.decision.rawValue) · \(element.continuations.count) internal joins")
                                        .font(.caption).foregroundStyle(boundary.decision == .unresolved ? Color.orange : Color.secondary)
                                } else {
                                    Text("Leading: unspecified · \(element.continuations.count) internal joins")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.listStyle(.plain)
    }

    private var sourceView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let book = model.book, !book.pages.isEmpty {
#if os(macOS)
                HStack {
                    Picker("Page", selection: $model.selectedPageIndex) {
                        ForEach(book.pages, id: \.pageIndex) { page in Text("Page \(page.pageIndex + 1)").tag(page.pageIndex) }
                    }.pickerStyle(.menu)
                    Spacer()
                    Picker("Source", selection: $model.sourceMode) {
                        ForEach(DemoViewModel.SourceMode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                }.padding(.horizontal, 16).padding(.top, 12)
#endif
                if let page = model.selectedPage {
#if os(macOS)
                    Text("Page \(page.pageIndex + 1) · selected \(page.extractionSource.rawValue) · extraction confidence \(Int(page.confidence * 100))%")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
#endif
                    switch model.sourceMode {
                    case .pdf:
                        if let url = model.sourceURL {
                            DemoPDFView(url: url, pageIndex: $model.selectedPageIndex)
                        } else {
                            ContentUnavailableView("No Source PDF", systemImage: "doc")
                        }
                    case .selectedText:
                        sourceText(page)
                    case .nativeText:
                        rawText(page.nativeText.isEmpty ? "Raw native text is empty (or retention was disabled)." : page.nativeText,
                                note: "Raw PDFKit text before source selection and document cleanup. It can differ from the selected OCR/layout text.")
                    }
                } else {
                    ContentUnavailableView("Page Unavailable", systemImage: "doc")
                }
            } else {
                ContentUnavailableView("No Source Pages", systemImage: "doc",
                    description: Text("The typed gallery is manually authored and has no PDF provenance."))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func sourceText(_ page: PdfPageContent) -> some View {
        let span = model.selectedSpan.flatMap { $0.pageIndex == page.pageIndex ? $0 : nil }
        let highlighted: Text
        if let span, (try? span.sourceText(in: page)) != nil, let range = Range(span.sourceRange.nsRange, in: page.text) {
            highlighted = Text(String(page.text[..<range.lowerBound]))
                + Text(String(page.text[range])).foregroundColor(.orange)
                + Text(String(page.text[range.upperBound...]))
        } else { highlighted = Text(page.text) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Canonical selected page text after extraction and cleanup. Physical wraps can remain here; Read shows the listening output.")
                    .font(.caption).foregroundStyle(.secondary)
                if let span {
                    Text("Selected UTF-16 interval [\(span.sourceRange.location), \(span.sourceRange.upperBound)) is orange.")
                        .font(.caption).foregroundStyle(.orange)
                }
#if os(macOS)
                Button("Copy Page Text") { model.copy(page.text) }
#endif
                highlighted.font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(20)
        }
    }

    private var exportView: some View {
        VStack(alignment: .leading, spacing: 12) {
#if os(macOS)
            VStack(alignment: .leading, spacing: 10) {
                Picker("Format", selection: $model.format) {
                    ForEach(DemoViewModel.ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                HStack {
                    Button { showsOptions = true } label: { Label("Options", systemImage: "line.3.horizontal.decrease") }
                    Spacer()
                    Button("Copy") { model.copyOutput() }.disabled(!model.canExport)
                    Button("Export…", action: export).disabled(!model.canExport)
                }
                Text("\(model.scope.rawValue) · \(model.filterMode.rawValue)\(model.filterMode == .all ? " kinds" : " \(model.filterKinds.count) kinds") · chapter titles \(model.includeChapterTitles ? "on" : "off")")
                    .font(.caption).foregroundStyle(.secondary)
                if model.format == .html {
                    Picker("HTML View", selection: $model.showsHTMLPreview) {
                        Text("Preview").tag(true)
                        Text("Source").tag(false)
                    }.pickerStyle(.segmented)
                }
            }.padding(16)
            Divider()
#endif
            if model.isConverting {
                VStack(spacing: 8) { ProgressView(); Text("Converting…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.generatedOutput.isEmpty {
                ContentUnavailableView("Empty Output", systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("No content remains with these options. Copy and export will produce an empty file."))
            } else if model.format == .html && model.showsHTMLPreview {
                DemoHTMLView(html: model.generatedOutput)
            } else {
                rawText(model.generatedOutput, note: "Exact generated \(model.format.rawValue) output. Copy and Export use this same string and current options.")
            }
        }
    }

    private var legacyView: some View {
        List {
            Section {
                Text("Legacy TTS helper preview. These chunks do not define semantic paragraph boundaries or conversion output; apps own speech chunking.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if model.isPreparingLegacy {
                ProgressView("Preparing legacy chunks…")
            } else {
                Section("\(model.legacyChunks.count) chunks · selected chapter") {
                    ForEach(Array(model.legacyChunks.enumerated()), id: \.offset) { index, chunk in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Segment \(index + 1) · \(chunk.count) characters").font(.caption).foregroundStyle(.secondary)
                            Text(chunk).textSelection(.enabled)
                        }.padding(.vertical, 6)
                    }
                }
            }
        }.listStyle(.plain)
    }

    private func rawText(_ text: String, note: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(note).font(.caption).foregroundStyle(.secondary)
                Text(text).font(.body.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(20)
        }
    }

    private func documentSummary(_ book: PdfBook) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let data = book.coverImageData { DemoCoverImage(data: data).frame(maxHeight: 130) }
            Text(model.title).font(.title2.bold()).lineLimit(3)
            Text(book.metadata.authorString).font(.callout).foregroundStyle(.secondary)
            Text("\(book.pages.count) source pages · \(book.chapters.count) chapters · \(book.totalWords) words")
                .font(.caption).foregroundStyle(.secondary)
            Text("Native \(book.pages.filter { $0.extractionSource == .native }.count) · OCR \(book.ocrPageCount) · Empty \(book.emptyPageCount)")
                .font(.caption).foregroundStyle(.secondary)
            if model.isTypedGallery { Label("Manually Authored Elements", systemImage: "square.and.pencil").font(.caption.bold()) }
        }
    }

    private var parsingView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text(model.title).font(.headline)
            Text(model.progressLabel).foregroundStyle(.secondary)
            if let fraction = model.progress?.pageFractionCompleted { ProgressView(value: fraction).frame(maxWidth: 280) }
            Button("Cancel") { model.cancelParsing() }.buttonStyle(.bordered)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("Read the paragraph, inspect its source").font(.title2.bold()).multilineTextAlignment(.center)
            Text("Open a PDF to review listening paragraphs, inspect skipped content and compare everything with the original pages.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            Button("Use Sample PDF") { model.loadSample(.bundled) }.buttonStyle(.borderedProminent)
            HStack {
                importActions
            }.buttonStyle(.bordered)
            Text("OCR and layout settings apply on the next import or Reparse.").font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sourceLabel(_ element: PdfSemanticElement) -> String {
        let pages = element.sourcePageIndexes
        if pages.isEmpty { return "No source" }
        if pages.count == 1 { return "p. \(pages[0] + 1)" }
        return "\(pages.count) pages"
    }
    private func inspect(_ element: PdfSemanticElement) { model.inspect(element); showsInspector = true }
    private func exportReading() {
        guard model.canUseReading else { return }
        exportDocument = DemoExportDocument(text: model.readingText)
        exportType = .plainText
        exportName = model.readingExportFilename
        isExporting = true
    }
    private func export() {
        guard model.canExport else { return }
        // Snapshot preview bytes/type/name before presenting the platform exporter.
        exportDocument = DemoExportDocument(text: model.generatedOutput)
        exportType = model.format.contentType
        exportName = model.exportFilename
        isExporting = true
    }
    private func openPDF() {
#if os(macOS)
        model.openPDFPanel()
#else
        isImporting = true
#endif
    }
}

private struct DemoCoverImage: View {
    let data: Data
    var body: some View {
#if os(macOS)
        if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) }
#elseif os(iOS)
        if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) }
#endif
    }
}

private struct DemoOutlineRows: View {
    let items: [PdfTOCItem]
    @ObservedObject var model: DemoViewModel
    let onSelect: (() -> Void)?

    init(items: [PdfTOCItem], model: DemoViewModel, onSelect: (() -> Void)? = nil) {
        self.items = items
        self.model = model
        self.onSelect = onSelect
    }

    var body: some View {
        ForEach(items) { item in
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    model.selectOutlineItem(item)
                    onSelect?()
                } label: {
                    HStack {
                        Text(item.title).lineLimit(2)
                        Spacer()
                        if let page = item.pageIndex { Text("\(page + 1)").foregroundStyle(.secondary) }
                    }
                }.buttonStyle(.plain).disabled(item.pageIndex == nil)
                if !item.children.isEmpty {
                    DisclosureGroup("Subsections") {
                        DemoOutlineRows(items: item.children, model: model, onSelect: onSelect)
                    }
                }
            }
        }
    }
}

#Preview { ContentView() }
