import Foundation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct DemoExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .html, UTType(filenameExtension: "md") ?? .plainText] }
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension DemoViewModel.ExportFormat {
    var contentType: UTType {
        switch self {
        case .plainText: return .plainText
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .html: return .html
        }
    }
}

/// Avoid reloading documents/HTML on unrelated SwiftUI updates. PDF page changes
/// flow back into the page selector; semantic spans are not PDF glyph coordinates.
#if os(macOS)
struct DemoPDFView: NSViewRepresentable {
    let url: URL
    @Binding var pageIndex: Int
    func makeCoordinator() -> PDFCoordinator { PDFCoordinator(pageIndex: $pageIndex) }
    func makeNSView(context: Context) -> PDFView { context.coordinator.makeView() }
    func updateNSView(_ view: PDFView, context: Context) {
        context.coordinator.pageIndex = $pageIndex
        context.coordinator.update(view, url: url, index: pageIndex)
    }
}
struct DemoHTMLView: NSViewRepresentable {
    let html: String
    func makeCoordinator() -> HTMLCoordinator { HTMLCoordinator() }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.update(view, html: html) }
}
#elseif os(iOS)
struct DemoPDFView: UIViewRepresentable {
    let url: URL
    @Binding var pageIndex: Int
    func makeCoordinator() -> PDFCoordinator { PDFCoordinator(pageIndex: $pageIndex) }
    func makeUIView(context: Context) -> PDFView { context.coordinator.makeView() }
    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.pageIndex = $pageIndex
        context.coordinator.update(view, url: url, index: pageIndex)
    }
}
struct DemoHTMLView: UIViewRepresentable {
    let html: String
    func makeCoordinator() -> HTMLCoordinator { HTMLCoordinator() }
    func makeUIView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.update(view, html: html) }
}
#endif

@MainActor
final class PDFCoordinator {
    var pageIndex: Binding<Int>
    private var url: URL?
    private var requestedIndex: Int?
    private var observation: DemoPDFObservation?
    private var sourceAccess: DemoSourceAccess?
    private weak var view: PDFView?
    private var isNavigating = false
    private var navigationGeneration = UUID()
    init(pageIndex: Binding<Int>) { self.pageIndex = pageIndex }

    func makeView() -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        self.view = view
        let token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            // This observer explicitly delivers on OperationQueue.main.
            MainActor.assumeIsolated { self?.pageChanged() }
        }
        observation = DemoPDFObservation(token: token)
        return view
    }

    func update(_ view: PDFView, url: URL, index: Int) {
        let changed = self.url != url
        isNavigating = true
        defer { isNavigating = false }
        if changed {
            let access = DemoSourceAccess(url: url)
            self.url = url
            view.document = PDFDocument(url: url)
            sourceAccess = access
        }
        if changed || requestedIndex != index, let page = view.document?.page(at: index) {
            navigationGeneration = UUID()
            requestedIndex = index
            view.go(to: page)
        }
    }

    private func pageChanged() {
        let expected = pageIndex.wrappedValue
        guard !isNavigating, requestedIndex == expected, let view,
              let page = view.currentPage, let document = view.document else { return }
        let index = document.index(for: page)
        guard index != NSNotFound, index != expected else { return }
        let generation = navigationGeneration
        Task { @MainActor [weak self] in
            // A new element/page request must win over a previously queued scroll.
            guard let self, self.navigationGeneration == generation,
                  self.pageIndex.wrappedValue == expected else { return }
            self.requestedIndex = index
            self.pageIndex.wrappedValue = index
        }
    }
}

/// Immutable registration owner. NotificationCenter removal is thread safe;
/// teardown does not access a PDFView or a main-actor Binding.
private final class DemoPDFObservation: @unchecked Sendable {
    private let token: NSObjectProtocol
    init(token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}

@MainActor
final class HTMLCoordinator: NSObject, WKNavigationDelegate {
    private var lastHTML: String?
    func makeView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        return view
    }
    func update(_ view: WKWebView, html: String) {
        guard html != lastHTML else { return }
        lastHTML = html
        view.loadHTMLString(html, baseURL: nil)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
    }
}
