import Foundation

/// Collects reconstructed same-page content or the conservative legacy
/// projection. Page transitions remain unresolved until continuity is supported.
enum PdfSemanticContentBuilder {
    static func elements(from pages: [PdfPageContent]) -> [PdfSemanticElement] {
        var elements: [PdfSemanticElement] = []
        var previousPageIndex: Int?
        for page in pages.sorted(by: { $0.pageIndex < $1.pageIndex }) {
            // Match the chapter builder's selected-text policy without changing
            // whitespace inside any retained page's cleaned text.
            guard !page.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var reasons: [PdfBoundaryReason] = [.legacyLayout]
            if let previousPageIndex {
                reasons.append(.sourcePageBoundary)
                let nextIndex = previousPageIndex.addingReportingOverflow(1)
                if nextIndex.overflow || page.pageIndex != nextIndex.partialValue {
                    reasons.append(.missingOrEmptyPage)
                }
            }
            if let reconstructed = page.reconstructedElements {
                for (index, element) in reconstructed.enumerated() {
                    if index == 0, previousPageIndex != nil {
                        elements.append(try! PdfSemanticElement(id: element.id, content: element.content,
                            sourceSpans: element.sourceSpans,
                            leadingBoundary: .init(decision: .unresolved, reasons: reasons)))
                    } else {
                        elements.append(element)
                    }
                }
            } else {
                elements.append(preserved(text: page.text, page: page,
                    boundary: .init(decision: .unresolved, reasons: reasons)))
            }
            previousPageIndex = page.pageIndex
        }
        return elements
    }

    static func elements(fromLegacyText text: String) -> [PdfSemanticElement] {
        guard !text.isEmpty else { return [] }
        // A chapter pageRange is not enough to attribute characters to pages.
        return [preserved(text: text, page: nil,
            boundary: .init(decision: .unresolved, reasons: [.legacyLayout, .insufficientEvidence]))]
    }

    static func preserved(
        text: String, page: PdfPageContent?, boundary: PdfSemanticBoundary
    ) -> PdfSemanticElement {
        // These ranges span a complete String, so they cannot overflow or split
        // Unicode. Legacy manually-created negative page indexes remain usable,
        // but are not presented as valid source attribution.
        let spans: [PdfSourceSpan]
        if let page, page.pageIndex >= 0 {
            let range = try! PdfTextRange(location: 0, length: text.utf16.count)
            spans = [try! PdfSourceSpan(pageIndex: page.pageIndex,
                sourceRange: range, outputRange: range, extractionSource: page.extractionSource)]
        } else {
            spans = []
        }
        return try! PdfSemanticElement(content: .preservedContent(text: text),
            sourceSpans: spans, leadingBoundary: boundary)
    }
}
