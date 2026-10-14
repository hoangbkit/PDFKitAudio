import Foundation

enum PdfDocumentRunningMatter {
    private enum EdgeSide: Hashable {
        case top
        case bottom
    }

    private struct EdgeCandidate {
        let pageOffset: Int
        let pageIndex: Int
        let lineIndex: Int
        let side: EdgeSide
        let text: String
        let normalized: String
        let rect: CGRect?
        let role: PdfLayoutRole?
        let roleConfidence: Double
        let styleBucket: PdfDocumentLayoutStyleBucket?

        var hasGeometry: Bool { rect != nil }
    }

    private struct CandidateKey: Hashable {
        let pageOffset: Int
        let lineIndex: Int
        let side: EdgeSide
        let normalized: String
    }

    private struct RepetitionKey: Hashable {
        let side: EdgeSide
        let normalized: String
    }

    private struct SequenceKey: Hashable {
        let side: EdgeSide
        let template: String
        let offset: Int
    }

    private typealias NumberPattern = PdfPaginationPattern.Pattern

    enum Kind: Equatable { case pagination, repeated }
    struct Decision: Equatable {
        let side: PdfSemanticPagination.Side
        let kind: Kind
        // Legacy cleanup promises sequence-backed numeric removal. An isolated
        // explicit label can be classified without authorizing its deletion.
        var removable: Bool = true
    }
    // Keys are page indexes and physical newline indexes, never array offsets.
    typealias Decisions = [Int: [Int: Decision]]

    static func detect(_ pages: [PdfPageContent],
                       evidence: [Int: PdfSemanticPageEvidence] = [:],
                       layoutFingerprints: [PdfDocumentLayoutFingerprint] = []) -> Decisions {
        detect(pages, evidence: evidence, layoutFingerprints: layoutFingerprints, checkpoint: {})
    }

    static func detect(_ pages: [PdfPageContent],
                       evidence: [Int: PdfSemanticPageEvidence] = [:],
                       layoutFingerprints: [PdfDocumentLayoutFingerprint] = [],
                       checkpoint: () throws -> Void) rethrows -> Decisions {
        var candidates = edgeCandidates(from: pages, layoutFingerprints: layoutFingerprints, excluding: Set(evidence.keys))
        var pagination: [PdfSemanticPagination.Candidate] = []
        for (offset, page) in pages.enumerated() {
            try checkpoint()
            guard let source = evidence[page.pageIndex] else { continue }
            let texts = source.lines.compactMap { try? $0.range.substring(in: page.text) }
            guard texts.count == source.lines.count else { continue }
            let positioned = source.lines.indices.filter {
                source.lines[$0].rect != nil && PdfPaginationPattern.parse(texts[$0]) == nil
                    && (source.lines[$0].role == .body || source.lines[$0].role == .unknown)
                    && texts[$0].split(whereSeparator: \.isWhitespace).count >= 5
            }
            let top = positioned.sorted { source.lines[$0].rect!.minY < source.lines[$1].rect!.minY }.prefix(2)
            let bottom = positioned.sorted { source.lines[$0].rect!.maxY > source.lines[$1].rect!.maxY }.prefix(2)
            for (index, line) in source.lines.enumerated() {
                // Repeated narrative sentences stay content, even in an inset
                // margin. Recurrence alone cannot override body prose.
                if (line.role == .body || line.role == .unknown) && (texts[index].count > 70 || texts[index].last.map { ".!?。！？".contains($0) } == true) { continue }
                guard line.isAligned, let rect = line.rect, let side = edgeSide(for: rect),
                      isShortEdgeText(texts[index]) else { continue }
                // Independently isolated margins only. A repeated sentence in
                // the body is not running matter just because it repeats.
                let nearest = (side == .top ? top : bottom).first { $0 != index }.flatMap { source.lines[$0].rect }
                let gap = nearest.map { side == .top ? $0.minY - rect.maxY : rect.minY - $0.maxY }
                let isolated = gap.map { $0 >= max(0.025, rect.height * 1.5) } == true
                let protectedHeading = line.role == .heading && (line.roleConfidence ?? 0) >= 0.70
                guard protectedHeading || isolated else { continue }
                switch line.role {
                case .listItem, .tableCell, .caption, .sidebar: continue
                default: break
                }
                candidates.append(EdgeCandidate(pageOffset: offset, pageIndex: page.pageIndex,
                    lineIndex: line.physicalIndex, side: side, text: texts[index],
                    normalized: PdfDocumentTextSignature.normalize(texts[index]), rect: rect,
                    role: line.role, roleConfidence: line.roleConfidence ?? 0, styleBucket: nil))
            }
        }
        var repeated: [Int: Set<Int>] = [:]
        collectRepeatedRunningMatter(candidates: candidates, pageCount: pages.count, removals: &repeated)
        protectSemanticOccurrences(candidates: candidates, removals: &repeated)
        // A retained first title is still useful margin evidence. Only copies
        // in the proven geometric cluster are excluded from folio separation;
        // a differently placed genuine chapter heading supplies no such hint.
        let repeatedSeeds = candidates.filter { repeated[$0.pageOffset]?.contains($0.lineIndex) == true }.sorted(by: stableCandidateOrder)
        let repeatedGroups = Dictionary(grouping: repeatedSeeds) { RepetitionKey(side: $0.side, normalized: $0.normalized) }
        var knownMargins: [Int: Set<Int>] = [:]
        for candidate in candidates where candidate.rect != nil {
            let key = RepetitionKey(side: candidate.side, normalized: candidate.normalized)
            guard let seed = repeatedGroups[key]?.first, let rect = seed.rect,
                  abs(candidate.rect!.midY - rect.midY) <= 0.025,
                  max(candidate.rect!.height, rect.height) <= min(candidate.rect!.height, rect.height) * 1.3 else { continue }
            knownMargins[candidate.pageIndex, default: []].insert(candidate.lineIndex)
        }
        for page in pages {
            try checkpoint()
            guard let source = evidence[page.pageIndex] else { continue }
            let texts = source.lines.compactMap { try? $0.range.substring(in: page.text) }
            guard texts.count == source.lines.count else { continue }
            let excluded = Set(source.lines.indices.filter { knownMargins[page.pageIndex]?.contains(source.lines[$0].physicalIndex) == true })
            pagination += PdfSemanticPagination.candidates(pageIndex: page.pageIndex, lines: source.lines,
                texts: texts, excluding: excluded).values
        }
        var legacyNumbers: [Int: Set<Int>] = [:]
        // Compatibility adapter only for pages without line evidence (.never and
        // text-only callers). Geometry-backed pages never fall back to deletion
        // based on first/last text lines after a rejected semantic candidate.
        collectSequentialPagination(candidates: candidates.filter { evidence[$0.pageIndex] == nil },
            pageCount: pages.count, removals: &legacyNumbers)
        var result: Decisions = [:]
        for candidate in candidates.sorted(by: stableCandidateOrder) {
            let kind: Kind
            if legacyNumbers[candidate.pageOffset]?.contains(candidate.lineIndex) == true { kind = .pagination }
            else if repeated[candidate.pageOffset]?.contains(candidate.lineIndex) == true { kind = .repeated }
            else { continue }
            result[candidate.pageIndex, default: [:]][candidate.lineIndex] = Decision(
                side: candidate.side == .top ? .header : .footer, kind: kind)
        }
        let removable = PdfSemanticPagination.confirmed(pagination, sequenceOnly: true)
        for (page, confirmed) in PdfSemanticPagination.confirmed(pagination) {
            guard let source = evidence[page] else { continue }
            for (index, side) in confirmed {
                result[page, default: [:]][source.lines[index].physicalIndex] = .init(side: side, kind: .pagination,
                    removable: removable[page]?[index] != nil)
            }
        }
        return result
    }

    static func rebase(_ decisions: [Int: Decision], removing removed: Set<Int>,
                       oldText: String, newText: String) -> [Int: Decision] {
        let old = PdfSemanticPageEvidence.textLines(oldText).filter { !removed.contains($0.index) }
        let new = PdfSemanticPageEvidence.textLines(newText)
        guard old.count == new.count, zip(old, new).allSatisfy({ before, after in before.text == after.text }) else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(old, new).compactMap { before, after in
            decisions[before.index].map { (after.index, $0) }
        })
    }

    private static func edgeCandidates(
        from pages: [PdfPageContent],
        layoutFingerprints: [PdfDocumentLayoutFingerprint],
        excluding pageIndexes: Set<Int>
    ) -> [EdgeCandidate] {
        var candidates: [EdgeCandidate] = []

        for (pageOffset, page) in pages.enumerated() {
            guard !pageIndexes.contains(page.pageIndex) else { continue }
            let lines = page.text.components(separatedBy: "\n")
            let nonEmptyIndexes = lines.indices.filter {
                !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !nonEmptyIndexes.isEmpty else { continue }

            for lineIndex in nonEmptyIndexes.prefix(2) {
                if let candidate = makeCandidate(
                    pageOffset: pageOffset,
                    pageIndex: page.pageIndex,
                    lineIndex: lineIndex,
                    side: .top,
                    line: lines[lineIndex]
                ) {
                    candidates.append(candidate)
                }
            }

            for lineIndex in nonEmptyIndexes.suffix(2) {
                if let candidate = makeCandidate(
                    pageOffset: pageOffset,
                    pageIndex: page.pageIndex,
                    lineIndex: lineIndex,
                    side: .bottom,
                    line: lines[lineIndex]
                ) {
                    candidates.append(candidate)
                }
            }
        }

        if !layoutFingerprints.isEmpty {
            candidates.append(contentsOf: geometryCandidates(
                from: pages,
                fingerprints: layoutFingerprints.filter { !pageIndexes.contains($0.pageIndex) }
            ))
        }

        return deduplicated(candidates)
    }

    private static func geometryCandidates(
        from pages: [PdfPageContent],
        fingerprints: [PdfDocumentLayoutFingerprint]
    ) -> [EdgeCandidate] {
        let pageOffsets = Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($0.element.pageIndex, $0.offset) })
        var result: [EdgeCandidate] = []

        for fingerprint in fingerprints.sorted(by: fingerprintOrder) {
            guard let pageOffset = pageOffsets[fingerprint.pageIndex],
                  let side = edgeSide(for: fingerprint.rect) else {
                continue
            }

            let page = pages[pageOffset]
            let lines = page.text.components(separatedBy: "\n")

            for signature in fingerprint.lineSignatures {
                guard let lineIndex = matchingLineIndex(
                    forSignature: signature,
                    in: lines,
                    side: side
                ) else {
                    continue
                }
                let actualLine = lines[lineIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                guard isShortEdgeText(actualLine) else { continue }

                result.append(EdgeCandidate(
                    pageOffset: pageOffset,
                    pageIndex: page.pageIndex,
                    lineIndex: lineIndex,
                    side: side,
                    text: actualLine,
                    normalized: signature,
                    rect: fingerprint.rect,
                    role: fingerprint.role,
                    roleConfidence: fingerprint.roleConfidence,
                    styleBucket: fingerprint.styleBucket
                ))
            }
        }

        return result
    }

    private static func matchingLineIndex(
        forSignature signature: String,
        in pageLines: [String],
        side: EdgeSide
    ) -> Int? {
        let matches = pageLines.indices.filter {
            PdfDocumentTextSignature.normalize(pageLines[$0]) == signature
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func makeCandidate(
        pageOffset: Int,
        pageIndex: Int,
        lineIndex: Int,
        side: EdgeSide,
        line: String
    ) -> EdgeCandidate? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isShortEdgeText(trimmed) else { return nil }

        return EdgeCandidate(
            pageOffset: pageOffset,
            pageIndex: pageIndex,
            lineIndex: lineIndex,
            side: side,
            text: trimmed,
            normalized: PdfDocumentTextSignature.normalize(trimmed),
            rect: nil,
            role: nil,
            roleConfidence: 0,
            styleBucket: nil
        )
    }

    private static func deduplicated(_ candidates: [EdgeCandidate]) -> [EdgeCandidate] {
        var byKey: [CandidateKey: EdgeCandidate] = [:]
        for candidate in candidates {
            let key = CandidateKey(
                pageOffset: candidate.pageOffset,
                lineIndex: candidate.lineIndex,
                side: candidate.side,
                normalized: candidate.normalized
            )
            guard let existing = byKey[key] else {
                byKey[key] = candidate
                continue
            }

            if shouldPrefer(candidate, over: existing) {
                byKey[key] = candidate
            }
        }

        return byKey.values.sorted(by: stableCandidateOrder)
    }

    private static func shouldPrefer(_ lhs: EdgeCandidate, over rhs: EdgeCandidate) -> Bool {
        if lhs.hasGeometry != rhs.hasGeometry { return lhs.hasGeometry }
        if lhs.roleConfidence != rhs.roleConfidence { return lhs.roleConfidence > rhs.roleConfidence }
        return lhs.text < rhs.text
    }

    private static func collectRepeatedRunningMatter(
        candidates: [EdgeCandidate],
        pageCount: Int,
        removals: inout [Int: Set<Int>]
    ) {
        // Three-page documents are too small for repeated-edge statistics to be
        // trustworthy. Sequential pagination has its own stronger detector.
        guard pageCount >= 4 else { return }
        let required = requiredOccurrences(pageCount: pageCount)

        let eligible = candidates.filter { candidate in
            candidate.text.contains(where: \.isLetter)
                && pageNumberPattern(for: candidate.text) == nil
        }
        let grouped = Dictionary(grouping: eligible) {
            RepetitionKey(side: $0.side, normalized: $0.normalized)
        }

        for group in grouped.values {
            let uniquePages = Set(group.map(\.pageOffset))
            guard uniquePages.count >= required else { continue }

            let runningCandidates: [EdgeCandidate]
            let geometryPages = Set(group.filter(\.hasGeometry).map(\.pageOffset))
            if geometryPages.count >= required {
                guard let cluster = dominantGeometryCluster(
                    candidates: group,
                    requiredOccurrences: required
                ) else {
                    // Enough layout metadata exists to judge geometry, so a lack
                    // of a stable edge cluster is evidence against removal.
                    continue
                }
                runningCandidates = cluster
            } else {
                // Mixed analyzed/fast-path documents deliberately keep the
                // existing text-only behavior until enough geometry exists.
                runningCandidates = group
            }

            guard Set(runningCandidates.map(\.pageOffset)).count >= required else { continue }
            let sortedRunning = runningCandidates.sorted(by: stableCandidateOrder)

            if let semanticAnchor = semanticAnchor(in: group) {
                // A chapter heading or other confidently classified semantic
                // occurrence wins over geometrically repetitive running matter.
                for candidate in sortedRunning where !sameOccurrence(candidate, semanticAnchor) {
                    removals[candidate.pageOffset, default: []].insert(candidate.lineIndex)
                }
            } else {
                // Preserve the existing conservative principle: repeated text is
                // spoken once unless it is proven non-semantic pagination.
                for candidate in sortedRunning.dropFirst() {
                    removals[candidate.pageOffset, default: []].insert(candidate.lineIndex)
                }
            }
        }
    }

    private static func collectSequentialPagination(
        candidates: [EdgeCandidate],
        pageCount: Int,
        removals: inout [Int: Set<Int>]
    ) {
        let patterned = candidates.compactMap { candidate -> (EdgeCandidate, NumberPattern)? in
            guard let pattern = pageNumberPattern(for: candidate.text) else { return nil }
            return (candidate, pattern)
        }
        let grouped = Dictionary(grouping: patterned) { pair in
            SequenceKey(
                side: pair.0.side,
                template: pair.1.template,
                offset: pair.1.number - pair.0.pageIndex
            )
        }

        for group in grouped.values {
            guard let firstPattern = group.first?.1 else { continue }
            let required = firstPattern.isPurePagination
                ? 3
                : requiredOccurrences(pageCount: pageCount)
            let uniquePages = Set(group.map { $0.0.pageOffset })
            guard uniquePages.count >= required else { continue }

            let candidatesOnly = group.map(\.0)
            let effectiveCandidates: [EdgeCandidate]
            let geometryPages = Set(candidatesOnly.filter(\.hasGeometry).map(\.pageOffset))
            if geometryPages.count >= required {
                guard let cluster = dominantGeometryCluster(
                    candidates: candidatesOnly,
                    requiredOccurrences: required
                ) else {
                    continue
                }
                effectiveCandidates = cluster
            } else {
                effectiveCandidates = candidatesOnly
            }

            guard Set(effectiveCandidates.map(\.pageOffset)).count >= required else { continue }
            let sorted = effectiveCandidates.sorted(by: stableCandidateOrder)

            if firstPattern.isPurePagination {
                // A proven numeric pagination sequence is not semantic content.
                for candidate in sorted {
                    removals[candidate.pageOffset, default: []].insert(candidate.lineIndex)
                }
            } else if let anchor = semanticAnchor(in: candidatesOnly) {
                for candidate in sorted where !sameOccurrence(candidate, anchor) {
                    removals[candidate.pageOffset, default: []].insert(candidate.lineIndex)
                }
            } else {
                // Decorated running matter retains one occurrence for the same
                // conservative reason as exact repeated headers.
                for candidate in sorted.dropFirst() {
                    removals[candidate.pageOffset, default: []].insert(candidate.lineIndex)
                }
            }
        }
    }

    private static func protectSemanticOccurrences(
        candidates: [EdgeCandidate],
        removals: inout [Int: Set<Int>]
    ) {
        // Legacy first/last-line windows can classify the same line as both top
        // and bottom on very short pages. A confident semantic layout role must
        // protect that exact occurrence across edge-side ambiguity. Proven page
        // number patterns remain removable regardless of role hints.
        let protected = candidates.filter { candidate in
            candidate.role == .heading
                && candidate.roleConfidence >= 0.70
                && pageNumberPattern(for: candidate.text) == nil
        }

        for candidate in protected {
            removals[candidate.pageOffset]?.remove(candidate.lineIndex)
            if removals[candidate.pageOffset]?.isEmpty == true {
                removals.removeValue(forKey: candidate.pageOffset)
            }
        }
    }

    private static func dominantGeometryCluster(
        candidates: [EdgeCandidate],
        requiredOccurrences: Int
    ) -> [EdgeCandidate]? {
        let geometric = candidates.filter(\.hasGeometry)
        guard !geometric.isEmpty else { return nil }

        let heights = geometric.compactMap { $0.rect?.height }.filter { $0.isFinite && $0 > 0 }
        let medianHeight = median(heights) ?? 0.015
        let tolerance = max(0.022, min(0.060, medianHeight * 1.8))

        let sorted = geometric.sorted {
            if $0.rect!.midY != $1.rect!.midY { return $0.rect!.midY < $1.rect!.midY }
            return stableCandidateOrder($0, $1)
        }
        var lower = 0, upper = 0, bestCount = 0
        var counts: [Int: Int] = [:]
        var best = 0..<0
        // A centered sliding window keeps legacy vertical clustering linear
        // after sorting, including documents with thousands of repeated headers.
        for seed in sorted {
            let y = seed.rect!.midY
            while upper < sorted.count && sorted[upper].rect!.midY <= y + tolerance {
                counts[sorted[upper].pageOffset, default: 0] += 1
                upper += 1
            }
            while lower < upper && sorted[lower].rect!.midY < y - tolerance {
                let page = sorted[lower].pageOffset
                counts[page, default: 0] -= 1
                if counts[page] == 0 { counts.removeValue(forKey: page) }
                lower += 1
            }
            if counts.count > bestCount {
                bestCount = counts.count
                best = lower..<upper
            }
        }
        guard bestCount >= requiredOccurrences else { return nil }
        return sorted[best].sorted(by: stableCandidateOrder)
    }

    private static func semanticAnchor(in candidates: [EdgeCandidate]) -> EdgeCandidate? {
        candidates
            .filter { candidate in
                guard candidate.roleConfidence >= 0.70, let role = candidate.role else { return false }
                switch role {
                case .heading:
                    return true
                case .body, .listItem, .sidebar, .pullQuote, .caption, .footnote, .tableCell, .runningMatter, .unknown:
                    return false
                }
            }
            .sorted(by: stableCandidateOrder)
            .first
    }

    private static func edgeSide(for rect: CGRect) -> EdgeSide? {
        guard rect.minY.isFinite, rect.maxY.isFinite else { return nil }
        if rect.maxY <= 0.30 { return .top }
        if rect.minY >= 0.70 { return .bottom }
        return nil
    }

    private static func pageNumberPattern(for text: String) -> NumberPattern? {
        PdfPaginationPattern.parse(text)
    }

    private static func requiredOccurrences(pageCount: Int) -> Int {
        max(3, Int(ceil(Double(pageCount) * 0.4)))
    }

    private static func isShortEdgeText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed.count <= 100
            && trimmed.split(whereSeparator: \.isWhitespace).count <= 14
    }

    private static func sameOccurrence(_ lhs: EdgeCandidate, _ rhs: EdgeCandidate) -> Bool {
        lhs.pageOffset == rhs.pageOffset
            && lhs.lineIndex == rhs.lineIndex
            && lhs.side == rhs.side
            && lhs.normalized == rhs.normalized
    }

    private static func stableCandidateOrder(_ lhs: EdgeCandidate, _ rhs: EdgeCandidate) -> Bool {
        if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
        if lhs.lineIndex != rhs.lineIndex { return lhs.lineIndex < rhs.lineIndex }
        if lhs.side != rhs.side { return sideRank(lhs.side) < sideRank(rhs.side) }
        return lhs.normalized < rhs.normalized
    }

    private static func fingerprintOrder(
        _ lhs: PdfDocumentLayoutFingerprint,
        _ rhs: PdfDocumentLayoutFingerprint
    ) -> Bool {
        if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
        if lhs.rect.minY != rhs.rect.minY { return lhs.rect.minY < rhs.rect.minY }
        if lhs.rect.minX != rhs.rect.minX { return lhs.rect.minX < rhs.rect.minX }
        return lhs.blockID < rhs.blockID
    }

    private static func sideRank(_ side: EdgeSide) -> Int {
        switch side {
        case .top: return 0
        case .bottom: return 1
        }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

}
