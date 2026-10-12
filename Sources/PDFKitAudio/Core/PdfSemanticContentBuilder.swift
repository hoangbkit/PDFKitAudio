import Foundation

/// Collects reconstructed same-page content or the conservative legacy
/// projection. Cross-page joins require compatible, reliable edge evidence.
enum PdfSemanticContentBuilder {
    struct Entry {
        var element: PdfSemanticElement
        let startPageIndex: Int
    }

    static func elements(from pages: [PdfPageContent]) -> [PdfSemanticElement] {
        entries(from: pages).map(\.element)
    }

    static func entries(from pages: [PdfPageContent]) -> [Entry] {
        var result: [Entry] = []
        var previousPage: PdfPageContent?
        for page in pages.sorted(by: { $0.pageIndex < $1.pageIndex }) {
            // Match the chapter builder's selected-text policy without changing
            // whitespace inside any retained page's cleaned text.
            guard !page.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let local = page.reconstructedElements ?? [preserved(text: page.text, page: page,
                boundary: .init(decision: .unresolved, reasons: [.legacyLayout]))]
            for (index, element) in local.enumerated() {
                guard index == 0, let previousPage, !result.isEmpty else {
                    result.append(.init(element: element, startPageIndex: page.pageIndex))
                    continue
                }
                var boundary = pageBoundary(previous: previousPage, current: page)
                if boundary.decision == .continues {
                    if result[result.count - 1].element.kind == .paragraph,
                       let joined = try? PdfSemanticTextJoiner.join(result[result.count - 1].element, element,
                        reasons: boundary.reasons, discretionaryJoin: previousPage.continuityEdges?.last?.discretionaryHyphen == true) {
                        result[result.count - 1].element = joined
                        continue
                    }
                    boundary = .init(decision: .unresolved, reasons: [.sourcePageBoundary, .insufficientEvidence])
                }
                if boundary.decision == .unresolved, result[result.count - 1].element.kind == .paragraph {
                    result[result.count - 1].element = preserving(result[result.count - 1].element)
                }
                let incoming = boundary.decision == .unresolved && element.kind == .paragraph ? preserving(element) : element
                result.append(.init(element: try! PdfSemanticElement(id: incoming.id, content: incoming.content,
                    sourceSpans: incoming.sourceSpans, leadingBoundary: boundary, continuations: incoming.continuations),
                    startPageIndex: page.pageIndex))
            }
            previousPage = page
        }
        return result
    }

    private static func pageBoundary(previous: PdfPageContent, current: PdfPageContent) -> PdfSemanticBoundary {
        let reasons: [PdfBoundaryReason] = [.sourcePageBoundary]
        let nextIndex = previous.pageIndex.addingReportingOverflow(1)
        guard !nextIndex.overflow, current.pageIndex == nextIndex.partialValue else {
            return .init(decision: .unresolved, reasons: reasons + [.missingOrEmptyPage])
        }
        let left = previous.reconstructedElements?.last, right = current.reconstructedElements?.first
        if let left, let right,
           ((left.kind != .paragraph && left.kind != .preservedContent)
            || (right.kind != .paragraph && right.kind != .preservedContent)) {
            return .init(decision: .newParagraph, reasons: reasons + [.structuralBoundary])
        }
        guard let left, let right, left.kind == .paragraph, right.kind == .paragraph,
              let a = previous.continuityEdges?.last, let b = current.continuityEdges?.first,
              a.elementID == left.id, b.elementID == right.id,
              a.y >= 0.65, b.y <= 0.35 else {
            return .init(decision: .unresolved, reasons: reasons + [.insufficientEvidence])
        }
        return PdfSemanticContinuity.boundary(previous: a, next: b, previousText: left.text,
            nextText: right.text, reasons: reasons)
    }

    private static func preserving(_ element: PdfSemanticElement) -> PdfSemanticElement {
        // Page-local wrap normalization is already established. Preserve that
        // text and attribution while withdrawing the complete-paragraph claim.
        try! PdfSemanticElement(content: .preservedContent(text: element.text), sourceSpans: element.sourceSpans,
            leadingBoundary: element.leadingBoundary, continuations: element.continuations)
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
