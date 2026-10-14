import PDFKitAudio
import SwiftUI

extension PdfElementKind {
    var demoTitle: String {
        switch self {
        case .paragraph: return "Paragraph"
        case .heading: return "Heading"
        case .listItem: return "List Item"
        case .code: return "Code"
        case .poetry: return "Poetry"
        case .table: return "Table Text"
        case .formula: return "Formula Text"
        case .caption: return "Caption"
        case .footnote: return "Footnote"
        case .pageHeader: return "Page Header"
        case .pageFooter: return "Page Footer"
        case .preservedContent: return "Preserved Content"
        }
    }
}

private extension PdfBoundaryReason {
    var demoTitle: String {
        switch self {
        case .legacyLayout: return "Legacy layout path"
        case .insufficientEvidence: return "Insufficient evidence"
        case .physicalLineWrap: return "Physical line wrap"
        case .layoutBlockBoundary: return "Layout block edge"
        case .sourcePageBoundary: return "Source page edge"
        case .columnTransition: return "Column transition"
        case .missingOrEmptyPage: return "Missing or empty page"
        case .indentation: return "Paragraph indentation"
        case .spacing: return "Line or paragraph spacing"
        case .style: return "Typography or style"
        case .structuralBoundary: return "Structural content boundary"
        case .explicitParagraph: return "Explicit paragraph break"
        case .textualContinuation: return "Text continuation cue"
        case .lineExtent: return "Outgoing line extent"
        case .acceptedReadingOrder: return "Accepted reading order"
        case .confirmedRunningMatter: return "Confirmed header or footer"
        }
    }
}

private extension PdfBoundaryDecision {
    var demoTitle: String {
        switch self {
        case .continues: return "Continues"
        case .newParagraph: return "New paragraph"
        case .unresolved: return "Unresolved"
        }
    }
}

struct DemoElementBody: View {
    let element: PdfSemanticElement
    @ViewBuilder var body: some View {
        switch element.content {
        case let .heading(level, text):
            Text(text).font(headingFont(level)).accessibilityAddTraits(.isHeader)
        case let .paragraph(text):
            Text(text).font(.system(.body, design: .serif)).lineSpacing(5)
        case let .listItem(marker, text):
            HStack(alignment: .top, spacing: 10) {
                Text(marker ?? "•").foregroundStyle(.secondary)
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .code, .table, .formula:
            Text(element.text).font(.system(.callout, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        case .poetry:
            Text(element.text).font(.system(.body, design: .serif)).italic().lineSpacing(5)
        case .caption, .footnote, .pageHeader, .pageFooter:
            Text(element.text).font(.callout).foregroundStyle(.secondary)
        case .preservedContent:
            VStack(alignment: .leading, spacing: 8) {
                Label("Structure uncertain · source text preserved", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                Text(element.text).font(.system(.body, design: .monospaced))
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }
    private func headingFont(_ level: Int) -> Font {
        switch level { case 1: return .largeTitle.bold(); case 2: return .title2.bold(); case 3: return .title3.bold(); default: return .headline }
    }
}

struct DemoElementInspector: View {
    @ObservedObject var model: DemoViewModel
    let onShowSource: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let element = model.selectedElement {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            if let item = model.selectedReadingItem { readingDetails(item) }
                            if !element.sourcePageIndexes.isEmpty { sourcePageButtons(element) }
                            DemoElementBody(element: element).textSelection(.enabled)
                            boundaryDetails(element)
                            continuationDetails(element)
                            sourceDetails(element)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Element ID").font(.headline)
                                Text(element.id).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }.padding(20).frame(maxWidth: 800, alignment: .leading).frame(maxWidth: .infinity)
                    }
                    .navigationTitle(element.kind.demoTitle)
                    .toolbar {
                        ToolbarItem { Button("Copy Text") { model.copy(element.text) } }
                    }
                } else {
                    ContentUnavailableView("No Element Selected", systemImage: "list.bullet.rectangle")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
        }
#if os(macOS)
        .frame(minWidth: 520, idealWidth: 680, minHeight: 500, idealHeight: 700)
#endif
    }

    private func readingDetails(_ item: PdfReadingItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Listening decision").font(.headline)
            Text(item.decision.disposition == .read ? "Included" : "Skipped").font(.subheadline.bold())
            Text(item.decision.evidence.demoTitle)
            Text(item.decision.reason.demoTitle).font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("Original semantic elements (\(item.sourceElementIDs.count))") {
                ForEach(item.sourceElementIDs, id: \.self) { id in
                    Text(id).font(.caption.monospaced()).textSelection(.enabled)
                }
            }.padding(.top, 6)
        }
    }

    private func boundaryDetails(_ element: PdfSemanticElement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Leading boundary").font(.headline)
            if let boundary = element.leadingBoundary {
                Text(boundary.decision.demoTitle).font(.subheadline.bold())
                    .foregroundStyle(boundary.decision == .unresolved ? Color.orange : Color.primary)
                reasons(boundary.reasons)
            } else {
                Text("No leading boundary metadata supplied.").foregroundStyle(.secondary)
            }
        }
    }

    private func continuationDetails(_ element: PdfSemanticElement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Internal continuations").font(.headline)
            if element.continuations.isEmpty {
                Text("No internal join metadata supplied.").foregroundStyle(.secondary)
            }
            ForEach(Array(element.continuations.enumerated()), id: \.offset) { _, continuation in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Continues at UTF-16 offset \(continuation.outputOffset)").font(.subheadline.bold())
                    reasons(continuation.reasons)
                }
            }
        }
    }

    private func reasons(_ values: [PdfBoundaryReason]) -> some View {
        Text(values.isEmpty ? "No reasons supplied." : values.map(\.demoTitle).joined(separator: " · "))
            .font(.callout).foregroundStyle(.secondary)
    }

    private func sourcePageButtons(_ element: PdfSemanticElement) -> some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(element.sourcePageIndexes, id: \.self) { page in
                    Button("Page \(page + 1)") {
                        model.showSource(pageIndex: page)
                        onShowSource()
                    }.buttonStyle(.bordered)
                }
            }
        }
    }

    private func sourceDetails(_ element: PdfSemanticElement) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Contributing source pages").font(.headline)
            if element.sourcePageIndexes.isEmpty {
                Text("No source attribution supplied. This element cannot navigate to a PDF page.")
                    .foregroundStyle(.secondary)
            } else {
                sourcePageButtons(element)
            }
            if let url = model.sourceURL, !element.sourcePageIndexes.isEmpty {
                Text("Source PDF · Page \(model.selectedPageIndex + 1)").font(.caption).foregroundStyle(.secondary)
                DemoPDFView(url: url, pageIndex: $model.selectedPageIndex)
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Text("Spans use UTF-16 offsets in cleaned page text and this element's text. Lengths may differ after normalization; they are not PDF glyph coordinates or exported-string offsets.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(element.sourceSpans.enumerated()), id: \.offset) { index, span in
                DisclosureGroup("Span \(index + 1) · Page \(span.pageIndex + 1) · \(span.extractionSource?.rawValue ?? "unknown source")") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Page [\(span.sourceRange.location), \(span.sourceRange.upperBound)) → Element [\(span.outputRange.location), \(span.outputRange.upperBound))")
                            .font(.caption.monospaced())
                        if let page = model.book?.pages.first(where: { $0.pageIndex == span.pageIndex }),
                           let source = try? span.sourceText(in: page) {
                            Text(source.isEmpty ? "Empty source interval" : source)
                                .font(.callout.monospaced()).textSelection(.enabled)
                            Button("Show This Page Interval") {
                                model.showSource(pageIndex: span.pageIndex, span: span)
                                onShowSource()
                            }.buttonStyle(.bordered)
                        } else {
                            Text("Source page or valid interval unavailable.").foregroundStyle(.secondary)
                        }
                        if let output = try? span.outputRange.substring(in: element.text) {
                            Text("Element interval: " + (output.isEmpty ? "removed during normalization" : output))
                                .font(.callout).textSelection(.enabled)
                        }
                    }.padding(.top, 6)
                }
            }
        }
    }
}

struct DemoConversionControls: View {
    @ObservedObject var model: DemoViewModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Conversion") {
                    Picker("Scope", selection: $model.scope) {
                        ForEach(DemoViewModel.Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Format", selection: $model.format) {
                        ForEach(DemoViewModel.ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Include Chapter Titles", isOn: $model.includeChapterTitles)
                }
                Section {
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
                                set: { if $0 { model.filterKinds.insert(kind) } else { model.filterKinds.remove(kind) } }
                            ))
                        }
                    }
                } header: { Text("Element Kinds") } footer: {
                    Text("Filters affect Export only. Read and Inspect always retain all parsed elements. No PDF is reparsed when these controls change.")
                }
                if model.format == .html {
                    Section("HTML") {
                        Picker("Container", selection: $model.htmlFormat) {
                            Text("Fragment").tag(PdfHTMLFormat.fragment)
                            Text("Full Document").tag(PdfHTMLFormat.document)
                        }
                        Toggle("Include Default Styles", isOn: $model.includesDefaultStyles)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Output Options")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
        }
#if os(macOS)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 550)
#endif
    }
}
