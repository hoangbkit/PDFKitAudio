import Foundation

/// Semantic decisions over accepted source order. Layout blocks remain unchanged.
/// Content type and boundary confidence are independent. Compatible context can
/// supply spacing for short passages; punctuation alone never creates paragraphs.
enum PdfSemanticParagraphReconstructor {
    fileprivate struct Profile {
        let height: CGFloat
        let fontSize: CGFloat?
        let step: CGFloat?
        let hasIndependentSpacing: Bool
        let margin: CGFloat
        let width: CGFloat
        let direction: PdfLayoutWritingDirection
        let indents: Set<Int>
        let supportsProse: Bool
        let sampleCount: Int
    }

    /// Only independently measured scalar profiles are retained between pages.
    /// Borrowed profiles never become donors, so errors cannot propagate through a book.
    struct Context {
        fileprivate let pages: [Int: [String: Profile]]
        fileprivate let pagination: [Int: [Int: PdfSemanticPagination.Side]]
        fileprivate let runningEvidence: [Int: [Int: PdfReadingEvidence]]
    }

    static func context(pages: [PdfPageContent], evidence: [Int: PdfSemanticPageEvidence],
                        runningMatter: PdfDocumentRunningMatter.Decisions? = nil) -> Context {
        context(pages: pages, evidence: evidence, runningMatter: runningMatter, checkpoint: {})
    }

    static func context(pages: [PdfPageContent], evidence: [Int: PdfSemanticPageEvidence],
                        runningMatter: PdfDocumentRunningMatter.Decisions? = nil,
                        checkpoint: () throws -> Void) rethrows -> Context {
        var result: [Int: [String: Profile]] = [:]
        let decisions = try runningMatter ?? PdfDocumentRunningMatter.detect(pages, evidence: evidence, checkpoint: checkpoint)
        var confirmed: [Int: [Int: PdfSemanticPagination.Side]] = [:]
        var runningEvidence: [Int: [Int: PdfReadingEvidence]] = [:]
        for page in pages {
            try checkpoint()
            guard let source = evidence[page.pageIndex],
                  let texts = text(for: source.lines, in: page.text) else { continue }
            let candidates = PdfSemanticPagination.candidates(pageIndex: page.pageIndex, lines: source.lines, texts: texts)
            for (index, line) in source.lines.enumerated() {
                if let decision = decisions[page.pageIndex]?[line.physicalIndex] {
                    confirmed[page.pageIndex, default: [:]][index] = decision.side
                    runningEvidence[page.pageIndex, default: [:]][index] = decision.kind == .pagination
                        ? .confirmedPagination : .confirmedRunningMatter
                }
            }
            let excluded = Set(candidates.keys).union(confirmed[page.pageIndex]?.keys.map { $0 } ?? [])
            if source.canSupplyBodyContext(excluding: excluded) {
                result[page.pageIndex] = localProfiles(lines: source.lines, texts: texts, excluding: excluded)
            }
        }
        return Context(pages: result, pagination: confirmed, runningEvidence: runningEvidence)
    }

    private static func localProfiles(lines: [PdfSemanticPageEvidence.Line], texts: [String],
                                      excluding pagination: Set<Int>) -> [String: Profile] {
        let markers = repeatedListMarkers(texts: texts, lines: lines).union(pagination)
        return Dictionary(grouping: lines.indices, by: { lines[$0].lane }).mapValues {
            profile(lines: lines, texts: texts, indexes: $0, excluding: markers)
        }
    }

    private struct Group {
        var indexes: [Int]
        let preserved: Bool
        let heading: Bool
        let boundary: PdfSemanticBoundary?
    }

    static func elements(page: PdfPageContent, evidence: PdfSemanticPageEvidence?) -> [PdfSemanticElement] {
        reconstruct(page: page, evidence: evidence).elements
    }

    static func reconstruct(page: PdfPageContent, evidence: PdfSemanticPageEvidence?,
                            context: Context? = nil) -> PdfSemanticPageResult {
        var confirmedPagination = context?.pagination[page.pageIndex] ?? [:]
        var confirmedEvidence = context?.runningEvidence[page.pageIndex] ?? [:]
        var diagnostics = evidence?.diagnostics ?? []
        func fallback() -> PdfSemanticPageResult {
            PdfSemanticReconciler.reconcile(page: page,
                provisional: .init(elements: page.elements, edges: nil,
                    diagnostics: diagnostics + [.init(code: .reconstructionFallback)]),
                evidence: evidence, confirmed: confirmedPagination, confirmedEvidence: confirmedEvidence)
        }
        guard let evidence, !evidence.lines.isEmpty else { return fallback() }
        let lines = evidence.lines
        guard lines.contains(where: \.isAligned) else { return fallback() }
        guard let texts = text(for: lines, in: page.text) else { return fallback() }
        let pagination = PdfSemanticPagination.candidates(pageIndex: page.pageIndex, lines: lines, texts: texts,
            onRejection: { diagnostics.append($0) })
        if context == nil {
            confirmedPagination = PdfSemanticPagination.confirmed(Array(pagination.values))[page.pageIndex] ?? [:]
            confirmedEvidence = confirmedPagination.mapValues { _ in .confirmedPagination }
        }
        let allPaginationIndexes = Set(pagination.keys).union(confirmedPagination.keys)
        var paginationIndexes = allPaginationIndexes
        let laneIndexes = Dictionary(grouping: lines.indices, by: { lines[$0].lane })
        let local = context?.pages[page.pageIndex]
            ?? localProfiles(lines: lines, texts: texts, excluding: paginationIndexes)
        // Deterministic donor order. Reuse only typography/spacing, never another
        // region's absolute margin, indentation indexes or reading order.
        let neighbors = [-1, 1].flatMap { offset -> [Profile] in
            let adjacent = page.pageIndex.addingReportingOverflow(offset)
            guard !adjacent.overflow, let lanes = context?.pages[adjacent.partialValue] else { return [] }
            return lanes.keys.sorted().compactMap { lanes[$0] }
        }
        var profiles = local
        for lane in local.keys.sorted() {
            guard let own = local[lane], own.step == nil else { continue }
            let samePage = local.keys.sorted().filter { $0 != lane }.compactMap { local[$0] }
            profiles[lane] = borrowingSpacing(for: own, samePage: samePage, neighbors: neighbors)
        }
        let repeatedMarkers = repeatedListMarkers(texts: texts, lines: lines)
        // A number pattern cannot override an independently established body wrap.
        // Keep it out of profile learning so it cannot manufacture its own proof.
        for (index, candidate) in pagination where !candidate.separated && !candidate.labeled && confirmedPagination[index] == nil {
            if followsBodyFlow(index: index, lines: lines, texts: texts, profiles: profiles,
                candidates: allPaginationIndexes, markers: repeatedMarkers) {
                paginationIndexes.remove(index)
            }
        }
        for index in paginationIndexes.sorted() where confirmedPagination[index] == nil {
            diagnostics.append(.init(code: pagination[index]?.separated == true
                ? .paginationSequenceUnconfirmed : .paginationInsufficientSeparation, sourceRange: lines[index].range))
        }
        let pageProfile = profile(lines: lines, texts: texts, indexes: Array(lines.indices),
            excluding: repeatedMarkers.union(allPaginationIndexes))
        let headings = Set(lines.indices.filter { index in
            guard !paginationIndexes.contains(index), let rect = lines[index].rect else { return false }
            let profile = pageProfile
            let sizeChange: Bool
            if let size = lines[index].fontSize, let body = profile.fontSize {
                sizeChange = size >= body * 1.25 && rect.height >= profile.height * 1.15
            } else {
                sizeChange = rect.height >= profile.height * 1.40
            }
            return sizeChange && texts[index].count <= 100
                && (rect.width < profile.width * 0.85 || lines[index].role == .heading
                    || hasSeparatedBodyRun(beside: index, lines: lines, texts: texts,
                        profile: profile, repeatedMarkers: repeatedMarkers.union(paginationIndexes)))
                && !looksLikeCode(texts[index])
        })

        func body(_ index: Int) -> Bool {
            guard let profile = profiles[lines[index].lane], profile.supportsProse,
                  valid(lines[index].entryRect), valid(lines[index].exitRect),
                  !headings.contains(index), !paginationIndexes.contains(index),
                  !repeatedMarkers.contains(index), !looksLikeCode(texts[index]),
                  !looksLikeFormula(texts[index]), !hasBullet(texts[index]) else { return false }
            if let size = lines[index].fontSize, let typical = profile.fontSize,
               min(size, typical) > 0, max(size, typical) / min(size, typical) >= 1.28 {
                return false
            }
            switch lines[index].role {
            case .body, .unknown, .heading: return true
            case .listItem, .sidebar, .pullQuote, .caption, .footnote, .tableCell, .runningMatter: return false
            }
        }

        func supportedProse(_ index: Int) -> Bool {
            body(index) && profiles[lines[index].lane]?.step != nil
        }

        var groups: [Group] = []
        var columnJoins: [Int: [PdfBoundaryReason]] = [:]
        var current = Group(indexes: [0], preserved: !supportedProse(0) && !headings.contains(0),
            heading: headings.contains(0), boundary: nil)
        for index in lines.indices.dropFirst() {
            let previous = index - 1
            let decision: PdfSemanticBoundary
            let sameLane = lines[previous].lane == lines[index].lane
            if lines[index].alignmentBarrierBefore && (lines[index].isAligned || lines[previous].isAligned) {
                decision = .init(decision: .unresolved, reasons: [.insufficientEvidence])
            } else if paginationIndexes.contains(previous) || paginationIndexes.contains(index) {
                let confirmed = confirmedPagination[previous] != nil || confirmedPagination[index] != nil
                decision = .init(decision: confirmed ? .newParagraph : .unresolved,
                    reasons: confirmed ? [.structuralBoundary] : [.insufficientEvidence])
            } else if headings.contains(previous) || headings.contains(index)
                || repeatedMarkers.contains(index) || hasBullet(texts[index]) {
                decision = .init(decision: .newParagraph, reasons: [.structuralBoundary])
            } else if sameLane, body(previous), body(index), let profile = profiles[lines[index].lane] {
                decision = boundary(previous: previous, current: index, lines: lines, texts: texts, profile: profile)
            } else if !sameLane, body(previous), body(index) {
                decision = columnBoundary(previous: previous, current: index, lines: lines, texts: texts,
                    profiles: profiles, laneIndexes: laneIndexes)
            } else if sameLane, !body(previous), !body(index),
                      lines[previous].blockID == lines[index].blockID,
                      !lines[index].explicitBreakBefore {
                // Preserve unsupported structures with their original line breaks.
                decision = .init(decision: .continues, reasons: [.insufficientEvidence])
            } else {
                decision = .init(decision: .unresolved,
                    reasons: sameLane
                        ? (lines[index].explicitBreakBefore ? [.explicitParagraph, .insufficientEvidence] : [.insufficientEvidence])
                        : [.columnTransition, .insufficientEvidence])
            }

            if decision.decision == .continues {
                if !sameLane { columnJoins[index] = decision.reasons }
                current.indexes.append(index)
            } else {
                groups.append(current)
                current = Group(indexes: [index],
                    preserved: !supportedProse(index) && !headings.contains(index),
                    heading: headings.contains(index), boundary: decision)
            }
        }
        groups.append(current)

        do {
            let elements = try groups.map { group in
                // Unsupported structures keep source layout. Prose classification
                // depends on its own evidence, not the boundary before/after it.
                if group.preserved && !group.indexes.allSatisfy(body) {
                    let first = lines[group.indexes[0]].range
                    let last = lines[group.indexes.last!].range
                    let range = try PdfTextRange(location: first.location, length: last.upperBound - first.location)
                    let value = try range.substring(in: page.text)
                    let output = try PdfTextRange(location: 0, length: value.utf16.count)
                    return try PdfSemanticElement(content: .preservedContent(text: value),
                        sourceSpans: [PdfSourceSpan(pageIndex: page.pageIndex, sourceRange: range,
                            outputRange: output, extractionSource: page.extractionSource)],
                        leadingBoundary: group.boundary)
                }
                var pieces = group.indexes.map { texts[$0] }
                var discretionaryJoins: Set<Int> = []
                // The existing cleaner may remove U+00AD as a format control.
                // Its explicit source cue survives without changing page text.
                for position in pieces.indices.dropFirst() {
                    if lines[group.indexes[position - 1]].trailingDiscretionaryHyphen,
                       pieces[position - 1].last?.isLetter == true, pieces[position].first?.isLetter == true {
                        discretionaryJoins.insert(position)
                    }
                }
                // Discretionary hyphens are explicit. Hard hyphens are retained.
                for index in pieces.indices.dropLast() where pieces[index].hasSuffix("\u{00AD}") {
                    if pieces[index].dropLast().last?.isLetter == true,
                       pieces[index + 1].first?.isLetter == true {
                        pieces[index].removeLast()
                        discretionaryJoins.insert(index + 1)
                    }
                }
                var value = ""
                var outputOffset = 0
                var spans: [PdfSourceSpan] = []
                var continuations: [PdfSemanticContinuation] = []
                for (position, index) in group.indexes.enumerated() {
                    if position > 0, !discretionaryJoins.contains(position) {
                        let separator = PdfSemanticTextJoiner.separator(value, pieces[position])
                        value += separator
                        outputOffset += separator.utf16.count
                    }
                    if let reasons = columnJoins[index] {
                        continuations.append(try PdfSemanticContinuation(outputOffset: outputOffset, reasons: reasons))
                    }
                    let length = pieces[position].utf16.count
                    let output = try PdfTextRange(location: outputOffset, length: length)
                    spans.append(try PdfSourceSpan(pageIndex: page.pageIndex,
                        sourceRange: lines[index].range, outputRange: output,
                        extractionSource: page.extractionSource))
                    value += pieces[position]
                    outputOffset += length
                }
                let content: PdfSemanticContent = group.heading
                    ? .heading(level: 1, text: value)
                    : group.preserved
                        ? .preservedContent(text: value) : .paragraph(text: value)
                return try PdfSemanticElement(content: content, sourceSpans: spans,
                    leadingBoundary: group.boundary, continuations: continuations)
            }
            func pageEdge(first: Bool) -> PdfSemanticProseEdge? {
                let index = first ? 0 : lines.count - 1
                let element = first ? elements.first! : elements.last!
                guard element.kind == .paragraph, body(index), let profile = profiles[lines[index].lane] else { return nil }
                return edge(index: index, elementID: element.id, lines: lines, profile: profile, first: first,
                    allowContinuity: evidence.allowsPageContinuity)
            }
            let provisional = PdfSemanticPageResult(elements: elements,
                edges: .init(first: pageEdge(first: true), last: pageEdge(first: false)), diagnostics: diagnostics)
            var result = PdfSemanticReconciler.reconcile(page: page, provisional: provisional,
                evidence: evidence, confirmed: confirmedPagination, confirmedEvidence: confirmedEvidence)
            // Derive separate reading-flow facts from FINAL identities. Generic
            // semantic assembly still uses literal endpoints and remains unchanged.
            let running = result.bodyFlow.runningMatterIDs
            let indexesByRange = Dictionary(grouping: lines.indices, by: { lines[$0].range })
            func sourceIndex(_ element: PdfSemanticElement, first: Bool) -> Int? {
                guard element.kind == .paragraph,
                      element.sourceSpans.allSatisfy({ $0.pageIndex == page.pageIndex }),
                      let span = first ? element.sourceSpans.first : element.sourceSpans.last,
                      let indexes = indexesByRange[span.sourceRange], indexes.count == 1,
                      body(indexes[0]) else { return nil }
                return indexes[0]
            }
            func readingEdge(_ element: PdfSemanticElement?, first: Bool) -> PdfSemanticProseEdge? {
                guard let element, let index = sourceIndex(element, first: first),
                      let profile = profiles[lines[index].lane] else { return nil }
                return edge(index: index, elementID: element.id, lines: lines, profile: profile,
                    first: first, allowContinuity: evidence.allowsPageContinuity)
            }
            let retained = result.elements.filter { !running.contains($0.id) }
            result.bodyFlow.first = readingEdge(retained.first, first: true)
            result.bodyFlow.last = readingEdge(retained.last, first: false)
            let bodyLaneIndexes = laneIndexes.mapValues { $0.filter { confirmedPagination[$0] == nil } }
            var previous: (position: Int, element: PdfSemanticElement)?
            for (position, element) in result.elements.enumerated() {
                if running.contains(element.id) { continue }
                defer { previous = (position, element) }
                guard let prior = previous, position > prior.position + 1,
                      let left = sourceIndex(prior.element, first: false),
                      let right = sourceIndex(element, first: true), left < right else { continue }
                let decision: PdfSemanticBoundary
                if !evidence.allowsPageContinuity
                    || lines[(left + 1)...right].contains(where: { !$0.isAligned || $0.alignmentBarrierBefore }) {
                    decision = .init(decision: .unresolved, reasons: [.insufficientEvidence])
                } else if lines[left].lane == lines[right].lane, let profile = profiles[lines[right].lane] {
                    decision = boundary(previous: left, current: right, lines: lines, texts: texts, profile: profile)
                } else {
                    decision = columnBoundary(previous: left, current: right, lines: lines, texts: texts,
                        profiles: profiles, laneIndexes: bodyLaneIndexes)
                }
                result.bodyFlow.connections[element.id] = .init(previousID: prior.element.id,
                    boundary: .init(decision: decision.decision, reasons: decision.reasons + [.confirmedRunningMatter]),
                    discretionaryHyphen: lines[left].trailingDiscretionaryHyphen)
            }
            return result
        } catch {
            // A metadata mismatch cannot drop source text or crash a PDF import.
            return fallback()
        }
    }

    private static func followsBodyFlow(index: Int, lines: [PdfSemanticPageEvidence.Line],
                                        texts: [String], profiles: [String: Profile],
                                        candidates: Set<Int>, markers: Set<Int>) -> Bool {
        guard let profile = profiles[lines[index].lane], profile.supportsProse,
              let step = profile.step else { return false }
        func ordinary(_ position: Int) -> Bool {
            guard let rect = lines[position].rect, valid(rect),
                  lines[position].lane == lines[index].lane,
                  rect.height >= profile.height * 0.8, rect.height <= profile.height * 1.25,
                  compatibleFonts(lines[position].fontSize, profile.fontSize),
                  !markers.contains(position), !hasBullet(texts[position]),
                  !looksLikeCode(texts[position]), !looksLikeFormula(texts[position]) else { return false }
            switch lines[position].role {
            case .body, .unknown: break
            default: return false
            }
            let leading = profile.direction == .rightToLeft ? -rect.maxX : rect.minX
            return abs(leading - profile.margin) <= max(0.001, profile.height * 0.20)
        }
        guard ordinary(index) else { return false }
        for neighbor in [index - 1, index + 1] where lines.indices.contains(neighbor) {
            guard !candidates.contains(neighbor), ordinary(neighbor) else { continue }
            let left = min(index, neighbor), right = max(index, neighbor)
            let distance = lines[right].rect!.minY - lines[left].rect!.minY
            guard distance >= step * 0.75, distance <= step * 1.18 else { continue }
            if boundary(previous: left, current: right, lines: lines, texts: texts,
                profile: profile).decision == .continues { return true }
        }
        return false
    }

    /// A wide title needs independent ordinary prose and spatial separation,
    /// in addition to the size/height contrast checked by the caller. Three
    /// adjacent body lines establish two spacing samples without the title gap.
    private static func hasSeparatedBodyRun(beside index: Int,
                                           lines: [PdfSemanticPageEvidence.Line], texts: [String],
                                           profile: Profile, repeatedMarkers: Set<Int>) -> Bool {
        guard profile.supportsProse, profile.height > 0, let title = lines[index].rect else { return false }
        switch lines[index].role {
        case .body, .unknown, .heading: break
        default: return false
        }
        for following in [true, false] {
            let indexes = following ? Array((index + 1)..<min(lines.count, index + 4))
                : Array(max(0, index - 3)..<index)
            guard indexes.count == 3 else { continue }
            let lane = lines[indexes[0]].lane
            let ordinary = indexes.allSatisfy { candidate in
                guard lines[candidate].lane == lane, valid(lines[candidate].rect),
                      !repeatedMarkers.contains(candidate), !hasBullet(texts[candidate]),
                      !looksLikeCode(texts[candidate]), !looksLikeFormula(texts[candidate]),
                      let rect = lines[candidate].rect,
                      rect.height >= profile.height * 0.8, rect.height <= profile.height * 1.25 else { return false }
                if let size = lines[candidate].fontSize, let body = profile.fontSize,
                   min(size, body) <= 0 || max(size, body) / min(size, body) > 1.15 { return false }
                switch lines[candidate].role {
                case .body, .unknown, .heading: return true
                default: return false
                }
            }
            guard ordinary else { continue }
            let rects = indexes.map { lines[$0].rect! }
            guard coherent(rects[0], rects[1]), coherent(rects[1], rects[2]) else { continue }
            let firstStep = rects[1].minY - rects[0].minY
            let secondStep = rects[2].minY - rects[1].minY
            let edges = rects.map { profile.direction == .rightToLeft ? -$0.maxX : $0.minX }
            guard max(firstStep, secondStep) <= min(firstStep, secondStep) * 1.18,
                  edges.max()! - edges.min()! <= max(profile.height * 0.5, profile.width * 0.035) else { continue }
            let nearest = following ? rects[0] : rects[2]
            let gap = following ? nearest.minY - title.maxY : title.minY - nearest.maxY
            let overlap = min(title.maxX, nearest.maxX) - max(title.minX, nearest.minX)
            if gap >= profile.height * 0.75, overlap >= min(title.width, nearest.width) * 0.5 { return true }
        }
        return false
    }

    private static func profile(lines: [PdfSemanticPageEvidence.Line], texts: [String], indexes: [Int],
                                excluding markers: Set<Int>) -> Profile {
        let eligible = indexes.filter {
            guard valid(lines[$0].entryRect), valid(lines[$0].exitRect), !markers.contains($0), !looksLikeCode(texts[$0]),
                  !looksLikeFormula(texts[$0]), !hasBullet(texts[$0]) else { return false }
            switch lines[$0].role {
            case .body, .unknown, .heading: return true
            default: return false
            }
        }
        let sampleRects: [CGRect] = eligible.flatMap { index -> [CGRect] in
            let line = lines[index]
            if let rect = line.rect { return [rect] }
            return [line.leadingRect, line.trailingRect].compactMap { $0 }
        }
        let height = median(sampleRects.map(\.height)) ?? 0
        let font = median(eligible.compactMap { lines[$0].fontSize })
        let direction = PdfLayoutLineBuilder.writingDirection(for: indexes.map { texts[$0] })
        func leading(_ rect: CGRect) -> CGFloat { direction == .rightToLeft ? -rect.maxX : rect.minX }
        let edges = sampleRects.map(leading)
        let tolerance = max(0.001, height * 0.20)
        let margin = dominant(edges, tolerance: tolerance)
        let widths = sampleRects.map(\.width).sorted()
        let width = widths.isEmpty ? 0 : widths[min(widths.count - 1, widths.count * 4 / 5)]
        func ordinaryTypography(_ index: Int) -> Bool {
            if let size = lines[index].fontSize, let font {
                return min(size, font) > 0 && max(size, font) / min(size, font) < 1.28
            }
            guard let entry = lines[index].entryRect, let exit = lines[index].exitRect else { return false }
            return entry.height >= height * 0.8 && entry.height <= height * 1.25
                && exit.height >= height * 0.8 && exit.height <= height * 1.25
        }
        var steps: [CGFloat] = []
        for index in eligible where ordinaryTypography(index) && !lines[index].mergedInternalSteps.isEmpty {
            steps.append(contentsOf: lines[index].mergedInternalSteps.filter { $0 <= height * 3 })
        }
        for (left, right) in zip(eligible, eligible.dropFirst()) where right == left + 1 {
            if let a = lines[left].exitRect, let b = lines[right].entryRect,
               ordinaryTypography(left), ordinaryTypography(right),
               compatibleFonts(lines[left].fontSize, lines[right].fontSize),
               coherent(a, b), lines[left].lane == lines[right].lane,
               !lines[right].explicitBreakBefore, !lines[right].alignmentBarrierBefore, b.minY - a.minY <= height * 3,
               abs(leading(a) - leading(b)) <= max(height * 0.5, width * 0.035) {
                steps.append(b.minY - a.minY)
            }
        }
        // Repeated spacing is required. Isolated gaps, explicit blanks, titles and
        // inset regions cannot manufacture a baseline for a two-line passage.
        let step = repeatedSpacing(steps)
        let supports = eligible.contains { index in
            texts[index].split(whereSeparator: \.isWhitespace).count >= 5
                || texts[index].unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 35
                || texts[index].unicodeScalars.filter({ (0x2E80...0x9FFF).contains($0.value) }).count >= 12
        }
        var indentCandidates: [Int] = []
        if sampleRects.count >= 5, width > 0 {
            for (position, index) in eligible.enumerated() {
                guard let rect = lines[index].entryRect else { continue }
                let nextRect = lines[index].trailingRect
                    ?? (position + 1 < eligible.count ? lines[eligible[position + 1]].entryRect : nil)
                guard let next = nextRect else { continue }
                let indent = leading(rect) - margin
                if indent >= max(height * 0.5, width * 0.018),
                   indent <= max(height * 2.5, width * 0.12),
                   abs(leading(next) - margin) <= tolerance,
                   position == 0 || abs(leading(lines[eligible[position - 1]].exitRect!) - margin) <= tolerance {
                    indentCandidates.append(index)
                }
            }
        }
        let typicalIndent = median(indentCandidates.map { leading(lines[$0].entryRect!) - margin }) ?? 0
        let matching = indentCandidates.filter { abs(leading(lines[$0].entryRect!) - margin - typicalIndent) <= tolerance * 2 }
        let sampleCount = eligible.reduce(0) { $0 + lines[$1].physicalLineCount }
        return Profile(height: height, fontSize: font, step: step, hasIndependentSpacing: step != nil,
            margin: margin, width: width,
            direction: direction, indents: matching.count >= 2 ? Set(matching) : [], supportsProse: supports,
            sampleCount: sampleCount)
    }

    /// Densest relative-spacing cluster, with ties favoring the smaller step.
    /// O(n log n) sorting plus a linear window; no pairwise clustering.
    private static func repeatedSpacing(_ values: [CGFloat]) -> CGFloat? {
        let sorted = values.filter { $0.isFinite && $0 > 0 }.sorted()
        var start = 0, bestStart = 0, bestCount = 0
        for end in sorted.indices {
            while sorted[end] > sorted[start] * 1.18 { start += 1 }
            if end - start + 1 > bestCount {
                bestStart = start
                bestCount = end - start + 1
            }
        }
        guard bestCount >= 2 else { return nil }
        return sorted[bestStart + (bestCount - 1) / 2]
    }

    private static func borrowingSpacing(for own: Profile, samePage: [Profile], neighbors: [Profile]) -> Profile {
        guard own.supportsProse, own.height > 0, own.width > 0 else { return own }
        func compatible(_ donor: Profile) -> Bool {
            guard donor.supportsProse, donor.sampleCount >= 3, donor.hasIndependentSpacing,
                  donor.direction == own.direction, donor.height > 0, donor.width > 0,
                  own.height / donor.height >= 0.8, own.height / donor.height <= 1.25,
                  own.width / donor.width >= 0.85, own.width / donor.width <= 1.15 else { return false }
            switch (own.fontSize, donor.fontSize) {
            case let (.some(a), .some(b)): return compatibleFonts(a, b)
            case (.none, .none): return true
            default: return false // Do not mix native and geometry-only typography.
            }
        }
        let localMatches = samePage.filter(compatible)
        let donors = localMatches.isEmpty ? neighbors.filter(compatible) : localMatches
        let steps = donors.compactMap { donor in donor.step.map { $0 * own.height / donor.height } }
        guard let smallest = steps.min(), let largest = steps.max(),
              largest <= smallest * 1.18, let step = median(steps) else { return own }
        // Keep local geometry and sample count. Borrowing cannot independently
        // authorize a cross-page/column join or invent a first-line indentation.
        return Profile(height: own.height, fontSize: own.fontSize, step: step, hasIndependentSpacing: false,
            margin: own.margin, width: own.width, direction: own.direction,
            indents: own.indents, supportsProse: own.supportsProse, sampleCount: own.sampleCount)
    }

    private static func edge(index: Int, elementID: String, lines: [PdfSemanticPageEvidence.Line],
                             profile: Profile, first: Bool, allowContinuity: Bool = true) -> PdfSemanticProseEdge {
        let rect = (first ? lines[index].entryRect : lines[index].exitRect)!
        let leading = profile.direction == .rightToLeft ? -rect.maxX : rect.minX
        let atMargin = abs(leading - profile.margin) <= max(0.001, profile.height * 0.20)
        let indent = profile.indents.contains(index)
        return .init(elementID: elementID, hasReliableProfile: allowContinuity && profile.supportsProse && profile.sampleCount >= 3 && profile.hasIndependentSpacing,
            atMargin: atMargin, paragraphIndent: indent, unexplainedIndent: !atMargin && !indent,
            fullLine: rect.width >= profile.width * 0.88,
            nearFullLine: rect.width >= profile.width * 0.75,
            ordinaryHeight: rect.height >= profile.height * 0.8 && rect.height <= profile.height * 1.25,
            fontSize: profile.fontSize.map { Double($0) }, rightToLeft: profile.direction == .rightToLeft,
            y: Double(first ? rect.minY : rect.maxY), explicitBreak: first && lines[index].explicitBreakBefore,
            discretionaryHyphen: lines[index].trailingDiscretionaryHyphen)
    }

    private static func columnBoundary(previous: Int, current: Int, lines: [PdfSemanticPageEvidence.Line],
                                       texts: [String], profiles: [String: Profile], laneIndexes: [String: [Int]]) -> PdfSemanticBoundary {
        let reasons: [PdfBoundaryReason] = [.columnTransition, .acceptedReadingOrder]
        guard let transition = lines[current].transitionBefore, transition.confidence >= 0.80,
              transition.previousBlockID == lines[previous].blockID, transition.fromLane == lines[previous].lane,
              laneIndexes[lines[previous].lane]?.last == previous,
              laneIndexes[lines[current].lane]?.first == current,
              let a = profiles[lines[previous].lane], let b = profiles[lines[current].lane],
              let firstPrevious = laneIndexes[lines[previous].lane]?.first,
              let start = lines[firstPrevious].entryRect,
              let end = lines[previous].exitRect, let incoming = lines[current].entryRect,
              abs(start.minY - incoming.minY) <= max(a.height, b.height) * 2,
              end.minY - incoming.minY >= max(a.height, b.height) * 2 else {
            return .init(decision: .unresolved, reasons: [.columnTransition, .insufficientEvidence])
        }
        return PdfSemanticContinuity.boundary(
            previous: edge(index: previous, elementID: "", lines: lines, profile: a, first: false),
            next: edge(index: current, elementID: "", lines: lines, profile: b, first: true),
            previousText: texts[previous], nextText: texts[current], reasons: reasons)
    }

    private static func boundary(previous: Int, current: Int, lines: [PdfSemanticPageEvidence.Line],
                                 texts: [String], profile: Profile) -> PdfSemanticBoundary {
        let a = lines[previous].exitRect!, b = lines[current].entryRect!
        guard coherent(a, b), compatibleFonts(lines[previous].fontSize, lines[current].fontSize) else {
            return .init(decision: .unresolved, reasons: [.insufficientEvidence])
        }
        guard let typical = profile.step else {
            // Two plausible prose lines cannot establish their own normal
            // spacing. Keep the source break instead of guessing a paragraph.
            return .init(decision: .unresolved, reasons: lines[current].explicitBreakBefore
                ? [.explicitParagraph, .insufficientEvidence] : [.insufficientEvidence])
        }
        let hyphen = lines[previous].trailingDiscretionaryHyphen || continuationHyphen(texts[previous])
        let step = b.minY - a.minY
        guard step >= typical * 0.75 else {
            return .init(decision: .unresolved, reasons: [.spacing, .insufficientEvidence])
        }
        var reasons: [PdfBoundaryReason] = [.physicalLineWrap]
        if lines[previous].blockID != lines[current].blockID { reasons.append(.layoutBlockBoundary) }
        if profile.indents.contains(current) {
            return .init(decision: hyphen ? .unresolved : .newParagraph,
                reasons: hyphen ? [.indentation, .textualContinuation] : [.indentation])
        }
        let previousEdge = profile.direction == .rightToLeft ? -a.maxX : a.minX
        let currentEdge = profile.direction == .rightToLeft ? -b.maxX : b.minX
        if abs(currentEdge - previousEdge) > max(profile.height * 0.5, profile.width * 0.035),
           !profile.indents.contains(previous) {
            return .init(decision: .unresolved, reasons: [.indentation, .insufficientEvidence])
        }
        let strongGap = step > typical * 1.5 && step - typical > profile.height * 0.5
        if strongGap {
            if hyphen || !endsSentence(texts[previous]) {
                return .init(decision: .unresolved, reasons: [.spacing, .textualContinuation])
            }
            return .init(decision: .newParagraph, reasons: [.spacing])
        }
        if a.width < profile.width * 0.80, endsSentence(texts[previous]),
           abs(currentEdge - profile.margin) <= max(0.001, profile.height * 0.20),
           step > typical * 1.18, step - typical > profile.height * 0.20 {
            return .init(decision: .newParagraph, reasons: [.spacing, .lineExtent])
        }
        if lines[current].explicitBreakBefore {
            // Source blank lines conflicting with normal spacing remain uncertain.
            return .init(decision: .unresolved, reasons: [.explicitParagraph, .insufficientEvidence])
        }
        if step > typical * 1.18, !hyphen, step <= typical * 1.45,
           a.width >= profile.width * 0.88,
           a.height >= profile.height * 0.8, a.height <= profile.height * 1.25,
           b.height >= profile.height * 0.8, b.height <= profile.height * 1.25,
           abs(previousEdge - profile.margin) <= max(0.001, profile.height * 0.20),
           abs(currentEdge - profile.margin) <= max(0.001, profile.height * 0.20),
           compatibleFonts(lines[previous].fontSize, lines[current].fontSize),
           PdfSemanticContinuity.supportsTextualContinuation(texts[previous], texts[current]) {
            return .init(decision: .continues, reasons: reasons + [.spacing, .textualContinuation])
        }
        guard step <= typical * 1.18 || hyphen else {
            return .init(decision: .unresolved, reasons: [.spacing, .insufficientEvidence])
        }
        return .init(decision: .continues, reasons: reasons)
    }

    private static func compatibleFonts(_ a: CGFloat?, _ b: CGFloat?) -> Bool {
        guard let a, let b else { return true }
        return min(a, b) > 0 && max(a, b) / min(a, b) <= 1.15
    }

    private static func text(for lines: [PdfSemanticPageEvidence.Line], in value: String) -> [String]? {
        let strings = lines.map { try? $0.range.substring(in: value) }
        guard strings.allSatisfy({ $0 != nil }) else { return nil }
        return strings.map { $0! }
    }

    private static func valid(_ rect: CGRect?) -> Bool {
        guard let rect else { return false }
        return !rect.isNull && rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }

    private static func coherent(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        // A short emphasized run can expand the selection box above/below the
        // body baseline. Allow modest overlap, but never a same-row/backtrack.
        return b.minY >= a.maxY - min(a.height, b.height) * 0.35
            && b.minY > a.minY && overlap >= min(a.width, b.width) * 0.5
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[(sorted.count - 1) / 2]
    }

    private static func dominant(_ values: [CGFloat], tolerance: CGFloat) -> CGFloat {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        var first = 0, bestStart = 0, bestLength = 0
        for end in sorted.indices {
            while sorted[end] - sorted[first] > tolerance { first += 1 }
            if end - first + 1 > bestLength { bestStart = first; bestLength = end - first + 1 }
        }
        return sorted[bestStart]
    }

    private static func hasBullet(_ text: String) -> Bool {
        text.range(of: #"^(?:[•◦▪▫‣⁃]|[-*–—]\s)"#, options: .regularExpression) != nil
    }

    private static func repeatedListMarkers(texts: [String], lines: [PdfSemanticPageEvidence.Line]) -> Set<Int> {
        let markers = texts.indices.filter {
            texts[$0].range(of: #"^(?:\d{1,4}[.)]|[A-Za-z][.)])\s+"#, options: .regularExpression) != nil
        }
        let byLane = Dictionary(grouping: markers, by: { lines[$0].lane })
        return Set(byLane.values.filter { $0.count >= 2 }.flatMap { $0 })
    }

    private static func looksLikeCode(_ text: String) -> Bool {
        text.contains("{") || text.contains("}") || text.hasPrefix("//")
            || text.hasPrefix("```") || (text.hasSuffix(";") && text.contains("="))
    }

    private static func looksLikeFormula(_ text: String) -> Bool {
        guard text.count <= 120, text.split(whereSeparator: \.isWhitespace).count <= 6 else { return false }
        return text.contains("=") || text.unicodeScalars.contains { "∫∑√∏".unicodeScalars.contains($0) }
    }

    private static func continuationHyphen(_ text: String) -> Bool {
        PdfSemanticTextJoiner.continuationHyphen(text)
    }

    private static func endsSentence(_ text: String) -> Bool {
        PdfSemanticContinuity.endsSentence(text)
    }
}
