import Foundation

/// Frozen lineage into the canonical chapter document. Built only by the parser;
/// public/manual book construction cannot confer running-matter proof on labels.
struct PdfReadingSource: Sendable {
    struct Occurrence: Hashable, Sendable {
        let pageIndex: Int
        let range: PdfTextRange
        let extractionSource: PdfExtractionSource?

        init(_ span: PdfSourceSpan) {
            pageIndex = span.pageIndex
            range = span.sourceRange
            extractionSource = span.extractionSource
        }
    }

    let lineage: [String: [String]]
    let evidence: [String: PdfReadingEvidence]
    let occurrences: Set<Occurrence>
    let chapterStarts: Set<Int>

    /// Reject inconsistent/ambiguous attribution conservatively. This cannot
    /// turn an otherwise usable legacy parse into a reading-specific failure.
    static func make(pages: [PdfPageContent], chapters: [PdfChapter], toc: [PdfTOCItem],
                     checkpoint: () throws -> Void) rethrows -> Self? {
        var pagesByIndex: [Int: PdfPageContent] = [:]
        for page in pages {
            try checkpoint()
            guard pagesByIndex.updateValue(page, forKey: page.pageIndex) == nil else { return nil }
        }
        var owners: [Occurrence: String] = [:]
        var ids: Set<String> = []
        for chapter in chapters {
            try checkpoint()
            for element in chapter.elements {
                try checkpoint()
                guard !element.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      ids.insert(element.id).inserted, !element.sourceSpans.isEmpty else { return nil }
                for span in element.sourceSpans {
                    try checkpoint()
                    guard let page = pagesByIndex[span.pageIndex], (try? span.sourceText(in: page)) != nil,
                          owners.updateValue(element.id, forKey: Occurrence(span)) == nil else { return nil }
                }
            }
        }
        var lineage: [String: [String]] = [:]
        var evidence: [String: PdfReadingEvidence] = [:]
        var covered: Set<Occurrence> = []
        for page in pages {
            try checkpoint()
            for element in page.elements {
                try checkpoint()
                guard lineage[element.id] == nil, !element.sourceSpans.isEmpty else { return nil }
                var contributing: [String] = []
                var seen: Set<String> = []
                for span in element.sourceSpans {
                    try checkpoint()
                    let occurrence = Occurrence(span)
                    guard span.pageIndex == page.pageIndex, let owner = owners[occurrence],
                          covered.insert(occurrence).inserted else { return nil }
                    if seen.insert(owner).inserted { contributing.append(owner) }
                }
                guard !contributing.isEmpty else { return nil }
                lineage[element.id] = contributing
                if (element.kind == .pageHeader || element.kind == .pageFooter),
                   page.bodyFlow.runningMatterIDs.contains(element.id) {
                    evidence[element.id] = page.bodyFlow.runningMatterEvidence[element.id] ?? .confirmedRunningMatter
                } else {
                    evidence[element.id] = PdfReadingResultFactory.evidence(for: element)
                }
            }
        }
        guard covered == Set(owners.keys) else { return nil }
        try checkpoint()
        let barriers = try PdfChapterBuilder.bodyFlowBarriers(toc: toc, pages: pages, checkpoint: checkpoint)
        try checkpoint()
        return .init(lineage: lineage, evidence: evidence, occurrences: covered, chapterStarts: barriers)
    }

    static func make(pages: [PdfPageContent], chapters: [PdfChapter], toc: [PdfTOCItem]) -> Self? {
        make(pages: pages, chapters: chapters, toc: toc, checkpoint: {})
    }
}

enum PdfReadingResultFactory {
    static func evidence(for element: PdfSemanticElement) -> PdfReadingEvidence {
        switch element.kind {
        case .preservedContent, .pageHeader, .pageFooter: return .uncertainContent
        default: return .supportedContent
        }
    }

    static func make(book: PdfBook, policy: PdfReadingPolicy,
                     checkpoint: () throws -> Void = {}) throws -> PdfReadingResult {
        try checkpoint()
        guard let source = book.readingSource else {
            // Caller-authored chapters are authoritative, even when the caller
            // copied parser pages into a new book or changed the semantic text.
            return try make(document: book.semanticDocument, policy: policy, checkpoint: checkpoint)
        }
        let entries = try PdfReadingFlowBuilder.entries(from: book.pages, chapterStarts: source.chapterStarts,
            crossesRunningMatter: { element, evidence in
                policy.decision(kind: element.kind, evidence: evidence).disposition == .skip
            }, checkpoint: checkpoint)
        var items: [PdfReadingItem] = []
        var covered: Set<PdfReadingSource.Occurrence> = []
        var consumed: Set<String> = []
        for entry in entries {
            try checkpoint()
            var ids: [String] = []
            var seen: Set<String> = []
            for id in entry.sourceElementIDs {
                guard let owners = source.lineage[id], consumed.insert(id).inserted else {
                    throw PdfReadingError.invalidSourceMapping
                }
                for owner in owners where seen.insert(owner).inserted { ids.append(owner) }
            }
            for span in entry.element.sourceSpans {
                try checkpoint()
                guard covered.insert(.init(span)).inserted else { throw PdfReadingError.invalidSourceMapping }
            }
            let classification: PdfReadingEvidence
            if entry.isConfirmedRunningMatter, let id = entry.sourceElementIDs.first,
               let confirmed = source.evidence[id] {
                classification = confirmed
            } else { classification = evidence(for: entry.element) }
            items.append(try .init(element: entry.element, sourceElementIDs: ids,
                decision: policy.decision(kind: entry.element.kind, evidence: classification)))
        }
        guard covered == source.occurrences, consumed == Set(source.lineage.keys) else {
            throw PdfReadingError.invalidSourceMapping
        }
        try checkpoint()
        return .init(title: book.metadata.title, items: items)
    }

    static func make(document: PdfSemanticDocument, policy: PdfReadingPolicy,
                     checkpoint: () throws -> Void = {}) throws -> PdfReadingResult {
        var ids: Set<String> = []
        var items: [PdfReadingItem] = []
        try checkpoint()
        for chapter in document.chapters {
            try checkpoint()
            for element in chapter.elements {
                try checkpoint()
                guard ids.insert(element.id).inserted else { throw PdfReadingError.invalidSourceElementIDs }
                items.append(try .init(element: element, sourceElementIDs: [element.id],
                    decision: policy.decision(kind: element.kind, evidence: evidence(for: element))))
            }
        }
        try checkpoint()
        return .init(title: document.title, items: items)
    }
}
