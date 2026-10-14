import PDFKitAudio
import SwiftUI

extension PdfReadingEvidence {
    var demoTitle: String {
        switch self {
        case .supportedContent: return "Supported content"
        case .confirmedPagination: return "Confirmed page number"
        case .confirmedRunningMatter: return "Confirmed running header or footer"
        case .uncertainContent: return "Uncertain structure"
        }
    }
}

extension PdfReadingPolicyReason {
    var demoTitle: String {
        switch self {
        case .includeByDefault: return "Included by default"
        case .skipRunningMatter: return "Skipped as running matter"
        case .optionalContent: return "Optional content preference"
        case .userOverride: return "Explicit reading preference"
        }
    }
}

struct DemoReadingPreview: View {
    @ObservedObject var model: DemoViewModel
    let inspect: (PdfReadingItem) -> Void
    let export: () -> Void
    @State private var showsOptions = false

    var body: some View {
        VStack(spacing: 0) {
#if os(macOS)
            controls.padding(16)
            Divider()
#endif
            if model.isPreparingReading {
                ProgressView("Preparing listening output…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.readingErrorMessage {
                ContentUnavailableView {
                    Label("Reading Output Unavailable", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: {
                    Button("Retry") { model.refreshReading() }
                }
            } else if model.visibleReadingItems.isEmpty {
                ContentUnavailableView("No \(model.readingFilter.rawValue) Content", systemImage: "doc.text",
                    description: Text(emptyDescription))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(Array(model.visibleReadingItems.enumerated()), id: \.offset) { _, item in
                            row(item)
                        }
                    }.padding(24).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $showsOptions) { DemoReadingControls(model: model) }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { showsOptions = true } label: { Label("Listening Options", systemImage: "slider.horizontal.3") }
                Spacer()
                Menu {
                    Button("Copy Included Text") { model.copyReadingText() }
                    Button("Export Included Text…", action: export)
                } label: { Label("Text", systemImage: "square.and.arrow.up") }
                    .disabled(!model.canUseReading)
            }
            Picker("Reading Content", selection: $model.readingFilter) {
                ForEach(DemoViewModel.ReadingFilter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Text(summary).font(.caption).foregroundStyle(.secondary)
            Text("Uncertain text stays readable. Skipped items remain available for inspection.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var summary: String {
        let items = model.scopedReadingItems
        let included = items.filter { $0.decision.disposition == .read }.count
        let skipped = items.filter { $0.decision.disposition == .skip }.count
        let uncertain = items.filter { $0.decision.evidence == .uncertainContent }.count
        return "\(included) included · \(skipped) skipped · \(uncertain) uncertain · \(model.scope.rawValue.lowercased())"
    }

    private var emptyDescription: String {
        if model.readingFilter == .skipped { return "No retained content is skipped with these listening options." }
        if model.readingFilter == .uncertain { return "No retained items have uncertain structure in this scope." }
        return "Try Document scope. A paragraph spanning sections appears once in the section where it begins."
    }

    private func row(_ item: PdfReadingItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(item.decision.disposition == .read ? "Included" : "Skipped",
                    systemImage: item.decision.disposition == .read ? "checkmark.circle" : "minus.circle")
                    .font(.caption.bold())
                Text(item.element.kind.demoTitle).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { inspect(item) } label: {
                    Label(sourceLabel(item), systemImage: "info.circle").font(.caption)
                }.buttonStyle(.borderless).accessibilityLabel("Inspect \(item.element.kind.demoTitle) and reading decision")
            }
            Text(item.decision.evidence.demoTitle + " · " + item.decision.reason.demoTitle)
                .font(.caption).foregroundStyle(item.decision.evidence == .uncertainContent ? Color.orange : Color.secondary)
            DemoElementBody(element: item.element).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sourceLabel(_ item: PdfReadingItem) -> String {
        let pages = item.element.sourcePageIndexes
        if pages.isEmpty { return "No source" }
        if pages.count == 1 { return "p. \(pages[0] + 1)" }
        return "\(pages.count) pages"
    }
}

struct DemoReadingControls: View {
    @ObservedObject var model: DemoViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Include in Reading") {
                    Toggle("Footnotes", isOn: $model.readingPolicy.includesFootnotes)
                    Toggle("Captions", isOn: $model.readingPolicy.includesCaptions)
                    Toggle("Tables", isOn: $model.readingPolicy.includesTables)
                    Toggle("Confirmed Headers and Footers", isOn: $model.readingPolicy.includesRunningMatter)
                }
                Section {
                    Text("Including a header or footer keeps it in reading order and prevents joining across it. Excluding optional content does not join the surrounding paragraphs.")
                    Text("These options update the reading result from the current import. Uncertain content is included by default; header or footer labels without confirmation stay readable.")
                    Button("Reset to Listening Defaults") { model.readingPolicy = .listening }
                    Button("Include All Content") { model.readingPolicy = .includeAll }
                }.font(.callout)
                Section {
                    Text("Read keeps headers and footers available for inspection. Export has separate format and filter options; Source shows canonical page text and the original PDF.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Listening Options")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
        }
#if os(macOS)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 440)
#endif
    }
}
