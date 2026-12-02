import Foundation

enum PdfChapterBuilder {
    static func build(toc: [PdfTOCItem], pages: [PdfPageContent]) -> [PdfChapter] {
        let canonicalPages = pages.sorted { $0.pageIndex < $1.pageIndex }
        guard !canonicalPages.isEmpty else { return [] }

        let tocChapters = buildFromTOC(toc: toc, pages: canonicalPages)
        if !tocChapters.isEmpty {
            return tocChapters
        }
        return buildHeuristic(pages: canonicalPages)
    }

    private struct BoundaryCandidate {
        let title: String
        let pageIndex: Int
        let level: Int
        let sourceOrder: Int
    }

    private static func buildFromTOC(
        toc: [PdfTOCItem],
        pages: [PdfPageContent]
    ) -> [PdfChapter] {
        guard !toc.isEmpty,
              let firstSourcePage = pages.first?.pageIndex,
              let lastSourcePage = pages.last?.pageIndex else {
            return []
        }

        let boundaries = selectAudiobookBoundaries(
            toc: toc,
            validPageRange: firstSourcePage...lastSourcePage
        )
        guard !boundaries.isEmpty else { return [] }

        var chapters: [PdfChapter] = []
        var nextOrder = 0

        if let firstBoundary = boundaries.first,
           firstBoundary.pageIndex > firstSourcePage {
            let frontMatterRange = firstSourcePage...(firstBoundary.pageIndex - 1)
            if let frontMatter = makeChapter(
                title: "Front Matter",
                range: frontMatterRange,
                order: nextOrder,
                pages: pages
            ) {
                chapters.append(frontMatter)
                nextOrder += 1
            }
        }

        for (index, boundary) in boundaries.enumerated() {
            let endPageIndex: Int
            if index + 1 < boundaries.count {
                endPageIndex = boundaries[index + 1].pageIndex - 1
            } else {
                endPageIndex = lastSourcePage
            }

            guard boundary.pageIndex <= endPageIndex else { continue }
            let range = boundary.pageIndex...endPageIndex
            if let chapter = makeChapter(
                title: boundary.title,
                range: range,
                order: nextOrder,
                pages: pages
            ) {
                chapters.append(chapter)
                nextOrder += 1
            }
        }

        return chapters
    }

    /// Picks one hierarchy level for audiobook boundaries instead of flattening
    /// the whole outline. This keeps navigation hierarchy intact while avoiding
    /// parent/child overlap and duplicate speech.
    private static func selectAudiobookBoundaries(
        toc: [PdfTOCItem],
        validPageRange: ClosedRange<Int>
    ) -> [BoundaryCandidate] {
        var flattened: [BoundaryCandidate] = []
        var sourceOrder = 0

        func walk(_ items: [PdfTOCItem]) {
            for item in items {
                if let pageIndex = item.pageIndex,
                   validPageRange.contains(pageIndex) {
                    flattened.append(BoundaryCandidate(
                        title: normalizedBoundaryTitle(item.title),
                        pageIndex: pageIndex,
                        level: item.level,
                        sourceOrder: sourceOrder
                    ))
                }
                sourceOrder += 1
                walk(item.children)
            }
        }
        walk(toc)

        guard !flattened.isEmpty else { return [] }

        let levels = Set(flattened.map(\.level)).sorted()
        let candidatesByLevel: [Int: [BoundaryCandidate]] = Dictionary(grouping: flattened, by: \.level)

        // First prefer a hierarchy level that is already monotonic in source
        // outline order and provides at least two distinct chapter starts.
        for level in levels {
            guard let candidates = candidatesByLevel[level],
                  distinctPageCount(candidates) >= 2,
                  isMonotonicByPage(candidates) else {
                continue
            }
            return normalizedBoundaries(candidates)
        }

        // If the source outline itself is malformed/backward, keep its navigation
        // order untouched but normalize audiobook boundaries into page order.
        for level in levels {
            guard let candidates = candidatesByLevel[level],
                  distinctPageCount(candidates) >= 2 else {
                continue
            }
            return normalizedBoundaries(candidates)
        }

        // A single resolved destination is still useful. Prefer the outermost
        // available level and preserve front matter around it.
        for level in levels {
            guard let candidates = candidatesByLevel[level], !candidates.isEmpty else { continue }
            return normalizedBoundaries(candidates)
        }

        return []
    }

    private static func normalizedBoundaries(
        _ candidates: [BoundaryCandidate]
    ) -> [BoundaryCandidate] {
        let sorted = candidates.sorted {
            if $0.pageIndex != $1.pageIndex {
                return $0.pageIndex < $1.pageIndex
            }
            if $0.level != $1.level {
                return $0.level < $1.level
            }
            return $0.sourceOrder < $1.sourceOrder
        }

        var seenPages = Set<Int>()
        var result: [BoundaryCandidate] = []
        result.reserveCapacity(sorted.count)
        for candidate in sorted where seenPages.insert(candidate.pageIndex).inserted {
            result.append(candidate)
        }
        return result
    }

    private static func distinctPageCount(_ candidates: [BoundaryCandidate]) -> Int {
        Set(candidates.map(\.pageIndex)).count
    }

    private static func isMonotonicByPage(_ candidates: [BoundaryCandidate]) -> Bool {
        let ordered = candidates.sorted { $0.sourceOrder < $1.sourceOrder }
        guard ordered.count > 1 else { return true }
        for pair in zip(ordered, ordered.dropFirst()) where pair.0.pageIndex > pair.1.pageIndex {
            return false
        }
        return true
    }

    private static func normalizedBoundaryTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    /// The same real navigation boundaries used by canonical chapter assembly.
    /// Artificial page chunks deliberately contribute no barriers.
    static func bodyFlowBarriers(toc: [PdfTOCItem], pages: [PdfPageContent],
                                 checkpoint: () throws -> Void) rethrows -> Set<Int> {
        try checkpoint()
        guard let first = pages.map(\.pageIndex).min(), let last = pages.map(\.pageIndex).max() else { return [] }
        let boundaries = selectAudiobookBoundaries(toc: toc, validPageRange: first...last)
        if !boundaries.isEmpty { return Set(boundaries.map(\.pageIndex)) }
        return try Set(heuristicStarts(pages: pages, checkpoint: checkpoint).map(\.pageIndex))
    }

    static func bodyFlowBarriers(toc: [PdfTOCItem], pages: [PdfPageContent]) -> Set<Int> {
        bodyFlowBarriers(toc: toc, pages: pages, checkpoint: {})
    }

    private static func heuristicStarts(pages: [PdfPageContent],
                                        checkpoint: () throws -> Void) rethrows -> [(pageIndex: Int, title: String)] {
        var chapterStarts: [(pageIndex: Int, title: String)] = []
        let headingRegex = try? NSRegularExpression(
            pattern: "^(?:(?:Chapter|Part|Book)\\s+(?:\\d+|[IVXLCDM]+)\\b.*|Prologue\\b.*|Epilogue\\b.*)$",
            options: [.caseInsensitive]
        )

        for page in pages where !page.text.isEmpty {
            try checkpoint()
            let runningSpans = page.elements.filter { page.bodyFlow.runningMatterIDs.contains($0.id) }
                .flatMap(\.sourceSpans).filter { $0.pageIndex == page.pageIndex }
            let candidates: [String]
            if runningSpans.isEmpty {
                // Retain legacy newline handling for manually supplied pages.
                candidates = page.text.components(separatedBy: .newlines).prefix(4)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            } else {
                // Repeated "Chapter II" headers must not manufacture real
                // chapter starts. A meaningful first heading has no such proof.
                candidates = PdfSemanticPageEvidence.textLines(page.text).prefix(while: { $0.index < 4 })
                    .filter { line in !runningSpans.contains(where: { $0.sourceRange.location <= line.range.location
                        && $0.sourceRange.upperBound >= line.range.upperBound }) }.map(\.text)
            }
            for trimmed in candidates {
                guard trimmed.count >= 4, trimmed.count < 120,
                      let headingRegex else {
                    continue
                }
                let range = NSRange(trimmed.startIndex..., in: trimmed)
                if headingRegex.firstMatch(in: trimmed, range: range) != nil {
                    chapterStarts.append((page.pageIndex, trimmed))
                    break
                }
            }
        }

        return chapterStarts
    }

    private static func buildHeuristic(pages: [PdfPageContent]) -> [PdfChapter] {
        guard let firstPage = pages.first, let lastPage = pages.last else { return [] }
        let chapterStarts = heuristicStarts(pages: pages, checkpoint: {})

        guard !chapterStarts.isEmpty else {
            return buildFallbackPageChunks(pages: pages)
        }

        var chapters: [PdfChapter] = []
        var nextOrder = 0

        if let firstStart = chapterStarts.first,
           firstStart.pageIndex > firstPage.pageIndex,
           let frontMatter = makeChapter(
                title: "Front Matter",
                range: firstPage.pageIndex...(firstStart.pageIndex - 1),
                order: nextOrder,
                pages: pages
           ) {
            chapters.append(frontMatter)
            nextOrder += 1
        }

        for (index, start) in chapterStarts.enumerated() {
            let endPageIndex = index + 1 < chapterStarts.count
                ? chapterStarts[index + 1].pageIndex - 1
                : lastPage.pageIndex
            guard start.pageIndex <= endPageIndex else { continue }

            if let chapter = makeChapter(
                title: start.title,
                range: start.pageIndex...endPageIndex,
                order: nextOrder,
                pages: pages
            ) {
                chapters.append(chapter)
                nextOrder += 1
            }
        }

        return chapters.isEmpty ? buildFallbackPageChunks(pages: pages) : chapters
    }

    private static func buildFallbackPageChunks(pages: [PdfPageContent]) -> [PdfChapter] {
        let chunkSize = 25
        var chapters: [PdfChapter] = []
        var order = 0
        var semanticOwners: [Int: Int] = [:]

        for startOffset in stride(from: 0, to: pages.count, by: chunkSize) {
            let endOffset = min(startOffset + chunkSize, pages.count)
            let sourcePages = Array(pages[startOffset..<endOffset])
            guard let firstPage = sourcePages.first,
                  let lastPage = sourcePages.last else {
                continue
            }

            let title = order == 0 ? "Beginning" : "Section \(order + 1)"
            if let chapter = makeChapter(
                title: title,
                range: firstPage.pageIndex...lastPage.pageIndex,
                order: order,
                pages: sourcePages,
                elements: [],
                convertsContent: false
            ) {
                chapters.append(chapter)
                for page in sourcePages { semanticOwners[page.pageIndex] = order }
                order += 1
            }
        }

        if chapters.isEmpty,
           let firstPage = pages.first,
           let lastPage = pages.last {
            let allText = selectedText(from: pages)
            return [convertedChapter(PdfChapter(
                title: "Full Text",
                pageRange: firstPage.pageIndex...lastPage.pageIndex,
                order: 0,
                plainText: allText,
                htmlPreview: "",
                confidence: averageConfidence(of: pages),
                isOCRSourced: pages.contains { $0.isOCRSourced },
                elements: PdfSemanticContentBuilder.elements(from: pages)
            ), pages: pages)]
        }

        // Infer continuity before synthetic navigation grouping. A logical
        // paragraph belongs to the section containing its first source page.
        // Compact any chunk whose content was fully absorbed into an earlier
        // section's continuing paragraph, expanding that section's page range.
        var assigned = Array(repeating: [PdfSemanticElement](), count: chapters.count)
        for entry in PdfSemanticContentBuilder.entries(from: pages) {
            if let owner = semanticOwners[entry.startPageIndex] { assigned[owner].append(entry.element) }
        }
        var compacted: [(chapter: PdfChapter, elements: [PdfSemanticElement], pageRange: ClosedRange<Int>)] = []
        for (index, chapter) in chapters.enumerated() {
            let elements = assigned[index]
            if elements.isEmpty {
                if !compacted.isEmpty {
                    let previous = compacted[compacted.count - 1]
                    compacted[compacted.count - 1].pageRange =
                        previous.pageRange.lowerBound...max(previous.pageRange.upperBound, chapter.pageRange.upperBound)
                }
                continue
            }
            compacted.append((chapter: chapter, elements: elements, pageRange: chapter.pageRange))
        }
        return compacted.enumerated().map { newOrder, entry in
            let target: PdfChapter
            if entry.pageRange == entry.chapter.pageRange && newOrder == entry.chapter.order {
                target = entry.chapter
            } else {
                target = PdfChapter(
                    id: entry.chapter.id,
                    title: entry.chapter.title,
                    pageRange: entry.pageRange,
                    order: newOrder,
                    plainText: entry.chapter.plainText,
                    htmlPreview: entry.chapter.htmlPreview,
                    confidence: entry.chapter.confidence,
                    isOCRSourced: entry.chapter.isOCRSourced,
                    elements: entry.elements
                )
            }
            return convertedChapter(target, elements: entry.elements, pages: pages)
        }
    }

    private static func makeChapter(
        title: String,
        range: ClosedRange<Int>,
        order: Int,
        pages: [PdfPageContent],
        elements: [PdfSemanticElement]? = nil,
        convertsContent: Bool = true
    ) -> PdfChapter? {
        let sourcePages = pages.filter { range.contains($0.pageIndex) }
        guard !sourcePages.isEmpty else { return nil }

        let text = selectedText(from: sourcePages)
        guard !text.isEmpty else { return nil }

        // Seed identity from the original canonical navigation text, keeping
        // parsed IDs stable while adopting semantic text and presentation.
        let chapter = PdfChapter(
            title: title,
            pageRange: range,
            order: order,
            plainText: text,
            htmlPreview: "",
            confidence: averageConfidence(of: sourcePages),
            isOCRSourced: sourcePages.contains { $0.isOCRSourced },
            elements: elements ?? PdfSemanticContentBuilder.elements(from: sourcePages)
        )
        // Synthetic prototypes only seed navigation identity. Their assigned
        // semantic content is converted once after global continuity assembly.
        return convertsContent ? convertedChapter(chapter, pages: pages) : chapter
    }

    private static func convertedChapter(_ chapter: PdfChapter, elements: [PdfSemanticElement]? = nil,
                                         pages: [PdfPageContent]) -> PdfChapter {
        let content = elements ?? chapter.elements
        let semantic = PdfSemanticChapter(id: chapter.id, title: chapter.title, order: chapter.order, elements: content)
        let indexes = Set(content.flatMap { $0.sourceSpans.map(\.pageIndex) })
        let contributing = pages.filter { indexes.contains($0.pageIndex) }
        let previewOptions = PdfConversionOptions(includeChapterTitles: true,
            html: .init(format: .document, includesDefaultStyles: true))
        return PdfChapter(id: chapter.id, title: chapter.title, pageRange: chapter.pageRange, order: chapter.order,
            plainText: semantic.toPlainText(), htmlPreview: semantic.toHTML(options: previewOptions),
            confidence: contributing.isEmpty ? chapter.confidence : averageConfidence(of: contributing),
            isOCRSourced: contributing.isEmpty ? chapter.isOCRSourced : contributing.contains { $0.isOCRSourced },
            elements: content)
    }

    private static func selectedText(from pages: [PdfPageContent]) -> String {
        pages
            .map(\.text)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    private static func averageConfidence(of pages: [PdfPageContent]) -> Double {
        guard !pages.isEmpty else { return 1 }
        return pages.map(\.confidence).reduce(0, +) / Double(pages.count)
    }
}
