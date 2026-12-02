import Foundation

/// Derived body flow, before reading policy. Canonical pages/elements and
/// generic export filtering are never mutated. Retained omissions stay anchored
/// at their own occurrence; a joined paragraph stays at its first occurrence.
enum PdfReadingFlowBuilder {
    struct Entry: Sendable {
        var element: PdfSemanticElement
        /// Page-local semantic lineage; the public reading factory maps
        /// these contributors to its input document's chapter element IDs.
        var sourceElementIDs: [String]
        let startPageIndex: Int
        let isConfirmedRunningMatter: Bool
    }

    private struct Previous {
        let page: PdfPageContent
        let element: PdfSemanticElement
        let outputIndex: Int
    }

    static func entries(from pages: [PdfPageContent], chapterStarts: Set<Int> = [],
                        crossesRunningMatter: (PdfSemanticElement, PdfReadingEvidence) -> Bool = { _, _ in true },
                        checkpoint: () throws -> Void) rethrows -> [Entry] {
        var output: [Entry] = []
        var previous: Previous?
        var openJoin: (outputIndex: Int, builder: PdfSemanticTextJoiner.Builder)?
        func flushOpenJoin() {
            guard let open = openJoin else { return }
            if let joined = try? open.builder.build() {
                output[open.outputIndex].element = joined
            }
            openJoin = nil
        }
        let duplicates = Set(Dictionary(grouping: pages, by: \.pageIndex).filter { $0.value.count > 1 }.keys)
        for page in pages.sorted(by: { $0.pageIndex < $1.pageIndex }) {
            try checkpoint()
            for element in page.elements {
                try checkpoint()
                let running = isRunning(element, on: page)
                if running && crossesRunningMatter(element,
                    page.bodyFlow.runningMatterEvidence[element.id] ?? .confirmedRunningMatter) {
                    output.append(.init(element: element, sourceElementIDs: [element.id],
                        startPageIndex: page.pageIndex, isConfirmedRunningMatter: true))
                    continue
                }
                var boundary: PdfSemanticBoundary?
                var discretionary = false
                if let previous, !duplicates.contains(page.pageIndex), !duplicates.contains(previous.page.pageIndex) {
                    if previous.page.pageIndex == page.pageIndex {
                        if let connection = page.bodyFlow.connections[element.id], connection.previousID == previous.element.id {
                            boundary = connection.boundary
                            discretionary = connection.discretionaryHyphen
                        }
                    } else {
                        boundary = pageBoundary(previous: previous, current: page, incoming: element,
                            chapterStarts: chapterStarts)
                        discretionary = (previous.page.bodyFlow.last ?? previous.page.continuityEdges?.last)?.discretionaryHyphen == true
                    }
                }
                if let prior = previous, let boundary, boundary.decision == .continues,
                   prior.element.kind == .paragraph, element.kind == .paragraph {
                    let builder = openJoin?.outputIndex == prior.outputIndex
                        ? openJoin!.builder
                        : PdfSemanticTextJoiner.Builder(output[prior.outputIndex].element)
                    if (try? builder.append(element, reasons: boundary.reasons, discretionaryJoin: discretionary)) != nil {
                        openJoin = (prior.outputIndex, builder)
                        if !output[prior.outputIndex].sourceElementIDs.contains(element.id) {
                            output[prior.outputIndex].sourceElementIDs.append(element.id)
                        }
                        previous = .init(page: page, element: element, outputIndex: prior.outputIndex)
                        continue
                    }
                }
                flushOpenJoin()
                // A failed join cannot leave a claim that a continuation exists.
                if boundary?.decision == .continues {
                    boundary = .init(decision: .unresolved, reasons: [.insufficientEvidence])
                }
                let value: PdfSemanticElement
                if let boundary, boundary != element.leadingBoundary {
                    value = (try? PdfSemanticElement(content: element.content, sourceSpans: element.sourceSpans,
                        leadingBoundary: boundary, continuations: element.continuations)) ?? element
                } else { value = element }
                output.append(.init(element: value, sourceElementIDs: [element.id],
                    startPageIndex: page.pageIndex, isConfirmedRunningMatter: running))
                previous = .init(page: page, element: element, outputIndex: output.count - 1)
            }
        }
        flushOpenJoin()
        return output
    }

    static func entries(from pages: [PdfPageContent], chapterStarts: Set<Int> = [],
                        crossesRunningMatter: (PdfSemanticElement, PdfReadingEvidence) -> Bool = { _, _ in true }) -> [Entry] {
        entries(from: pages, chapterStarts: chapterStarts, crossesRunningMatter: crossesRunningMatter, checkpoint: {})
    }

    private static func isRunning(_ element: PdfSemanticElement, on page: PdfPageContent) -> Bool {
        (element.kind == .pageHeader || element.kind == .pageFooter) && page.bodyFlow.runningMatterIDs.contains(element.id)
    }

    private static func pageBoundary(previous: Previous, current: PdfPageContent, incoming: PdfSemanticElement,
                                     chapterStarts: Set<Int>) -> PdfSemanticBoundary {
        let left = previous.element
        var reasons: [PdfBoundaryReason] = [.sourcePageBoundary]
        if previous.page.elements.last?.id != left.id || current.elements.first?.id != incoming.id {
            reasons.append(.confirmedRunningMatter)
        }
        if chapterStarts.contains(current.pageIndex) {
            return .init(decision: .newParagraph, reasons: reasons + [.structuralBoundary])
        }
        let next = previous.page.pageIndex.addingReportingOverflow(1)
        guard !next.overflow, next.partialValue == current.pageIndex else {
            return .init(decision: .unresolved, reasons: reasons + [.missingOrEmptyPage])
        }
        guard left.kind == .paragraph, incoming.kind == .paragraph else {
            let structural = (left.kind != .paragraph && left.kind != .preservedContent)
                || (incoming.kind != .paragraph && incoming.kind != .preservedContent)
            return .init(decision: structural ? .newParagraph : .unresolved,
                reasons: reasons + (structural ? [.structuralBoundary] : [.insufficientEvidence]))
        }
        // The endpoints are the first/last NON-running elements, not the first
        // and last paragraphs found by searching past arbitrary structures.
        let a = previous.page.bodyFlow.last ?? previous.page.continuityEdges?.last
        let b = current.bodyFlow.first ?? current.continuityEdges?.first
        guard let a, let b, a.elementID == left.id, b.elementID == incoming.id,
              a.y >= 0.65, b.y <= 0.35 else {
            return .init(decision: .unresolved, reasons: reasons + [.insufficientEvidence])
        }
        return PdfSemanticContinuity.boundary(previous: a, next: b,
            previousText: left.text, nextText: incoming.text, reasons: reasons)
    }
}
