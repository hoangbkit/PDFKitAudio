import Foundation

/// Applies cleanup policy to shared document decisions; it does not classify.
enum PdfDocumentTextCleaner {
    static func clean(
        _ pages: [PdfPageContent],
        configuration: PdfCleanupConfiguration,
        layoutFingerprints: [PdfDocumentLayoutFingerprint] = [],
        decisions: PdfDocumentRunningMatter.Decisions? = nil,
        onPageTextChange: ((PdfPageContent, Set<Int>, String) -> Void)? = nil
    ) -> [PdfPageContent] {
        guard !pages.isEmpty, configuration.removesRepeatedHeadersAndFooters
            || configuration.removesSequentialPageNumbers else { return pages }
        let resolved = decisions ?? PdfDocumentRunningMatter.detect(pages, layoutFingerprints: layoutFingerprints)
        return pages.map { page in
            let removed = Set((resolved[page.pageIndex] ?? [:]).compactMap { index, decision -> Int? in
                let enabled = decision.kind == .pagination ? configuration.removesSequentialPageNumbers
                    : configuration.removesRepeatedHeadersAndFooters
                return enabled && decision.removable ? index : nil
            })
            guard !removed.isEmpty else { return page }
            let lines = page.text.components(separatedBy: "\n")
            let remaining = lines.enumerated().compactMap { removed.contains($0.offset) ? nil : $0.element }
            let cleaned = PdfTextCleaner.finalizeWhitespace(remaining.joined(separator: "\n"))
            onPageTextChange?(page, removed, cleaned)
            return PdfPageContent(pageIndex: page.pageIndex, nativeText: page.nativeText, text: cleaned,
                extractionSource: cleaned.isEmpty ? .empty : page.extractionSource,
                confidence: cleaned.isEmpty ? 0 : page.confidence)
        }
    }
}
