import Foundation

/// Supplied only for a direct transition in an accepted column sequence.
struct PdfSemanticColumnTransition {
    let previousBlockID: Int
    let fromLane: String
    let confidence: Double
}

/// Transient page-local text plus geometry. Never stored in the public book.
struct PdfSemanticLineCandidate {
    let text: String
    let rect: CGRect?
    let fontSize: CGFloat?
    let role: PdfLayoutRole
    let lane: String
    let blockID: Int?
    let transitionBefore: PdfSemanticColumnTransition?
    let roleConfidence: Double?
    let roleSignals: [String]
    var explicitBreakBefore: Bool = false

    init(text: String, rect: CGRect? = nil, fontSize: CGFloat? = nil,
         role: PdfLayoutRole = .unknown, lane: String = "source", blockID: Int? = nil,
         transitionBefore: PdfSemanticColumnTransition? = nil,
         roleConfidence: Double? = nil, roleSignals: [String] = []) {
        self.text = text
        self.rect = rect
        self.fontSize = fontSize
        self.role = role
        self.lane = lane
        self.blockID = blockID
        self.transitionBefore = transitionBefore
        self.roleConfidence = roleConfidence.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.roleSignals = roleSignals
    }

    /// Source blank lines are evidence only when the complete line sequence fits.
    /// Materializer-inserted block separators must not become explicit paragraphs.
    static func markingSourceBreaks(_ candidates: [Self], sourceText: String) -> [Self] {
        let normalized = sourceText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = PdfSemanticPageEvidence.textLines(normalized)
        guard lines.count == candidates.count,
              zip(lines, candidates).allSatisfy({ pair in pair.0.text == pair.1.text.trimmingCharacters(in: .whitespacesAndNewlines) }) else {
            return candidates
        }
        return candidates.enumerated().map { index, candidate in
            var result = candidate
            result.explicitBreakBefore = index > 0 && lines[index].index > lines[index - 1].index + 1
            return result
        }
    }
}

/// Compact offsets/geometry survive only until document cleanup and reconstruction.
/// No PDFSelection, fragment/block graph, page rendering or duplicate line text.
struct PdfSemanticPageEvidence {
    struct Line {
        let range: PdfTextRange
        let physicalIndex: Int
        let rect: CGRect?
        let fontSize: CGFloat?
        let role: PdfLayoutRole
        let lane: String
        let blockID: Int?
        let explicitBreakBefore: Bool
        var transitionBefore: PdfSemanticColumnTransition? = nil
        var trailingDiscretionaryHyphen: Bool = false
        var roleConfidence: Double? = nil
        var roleSignals: [String] = []
        var isAligned: Bool = true
        var alignmentBarrierBefore: Bool = false
        /// Real entry/exit geometry for physical lines merged by page cleanup
        /// (such as dehyphenation), kept without inventing a fake single `rect`.
        var leadingRect: CGRect? = nil
        var trailingRect: CGRect? = nil
        var mergedInternalSteps: [CGFloat] = []
        var physicalLineCount: Int = 1

        var entryRect: CGRect? { rect ?? leadingRect }
        var exitRect: CGRect? { rect ?? trailingRect }
    }

    struct TextLine {
        let text: String
        let range: PdfTextRange
        let index: Int
    }

    let lines: [Line]
    var allowsPageContinuity: Bool = true
    // Only source-order fallback geometry can be independently revalidated after
    // excluding/cleaning folios. Rejected layout evidence retains its veto.
    var usesSourceOrder: Bool = false
    var diagnostics: [PdfSemanticDiagnostic] = []

    func canSupplyBodyContext(excluding indexes: Set<Int>) -> Bool {
        guard lines.allSatisfy({ $0.isAligned && !$0.alignmentBarrierBefore }) else { return false }
        if allowsPageContinuity { return true }
        guard usesSourceOrder else { return false }
        let rects: [CGRect?] = lines.indices
            .filter { !indexes.contains($0) }
            .flatMap { index -> [CGRect?] in
                let line = lines[index]
                if let rect = line.rect { return [rect] }
                if let first = line.leadingRect, let last = line.trailingRect { return [first, last] }
                return [nil]
            }
        return Self.hasMonotonicRects(rects)
    }

    /// Single-lane fallback order must progress vertically with overlapping
    /// horizontal coverage. A rejected complex layout cannot authorize a join.
    static func hasMonotonicSourceOrder(_ candidates: [PdfSemanticLineCandidate]) -> Bool {
        hasMonotonicRects(candidates.map(\.rect))
    }

    private static func hasMonotonicRects(_ values: [CGRect?]) -> Bool {
        guard values.count >= 3 else { return false }
        let rects = values.compactMap { $0 }
        guard rects.count == values.count, rects.allSatisfy({ !$0.isNull && $0.minX.isFinite && $0.minY.isFinite && $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0 }) else { return false }
        return zip(rects, rects.dropFirst()).allSatisfy { a, b in
            let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
            return b.minY > a.minY && b.minY >= a.maxY - min(a.height, b.height) * 0.35
                && overlap >= min(a.width, b.width) * 0.5
        }
    }

    static func textLines(_ text: String) -> [TextLine] {
        // CR/CRLF have already been normalized by the page cleaner.
        var offset = 0
        return text.components(separatedBy: "\n").enumerated().compactMap { index, raw in
            defer { offset += raw.utf16.count + 1 }
            guard let start = raw.firstIndex(where: { !$0.isWhitespace }),
                  let last = raw.lastIndex(where: { !$0.isWhitespace }) else { return nil }
            let trimmed = String(raw[start...last])
            let leading = raw[..<start].utf16.count
            return TextLine(text: trimmed,
                range: try! PdfTextRange(location: offset + leading, length: trimmed.utf16.count), index: index)
        }
    }

    static func capture(text: String, candidates: [PdfSemanticLineCandidate],
                        cleanup: PdfCleanupConfiguration, allowsPageContinuity: Bool = true,
                        usesSourceOrder: Bool = false) -> Self? {
        let actual = textLines(text)
        guard !actual.isEmpty else { return nil }
        // Preserve the fully aligned fast path, including repeated text and
        // bounded dehyphenation groups. Partial recovery never guesses which
        // occurrence of repeated wording supplied a box.
        var groups: [Range<Int>] = []
        var nextCandidate = 0
        for line in actual {
            guard nextCandidate < candidates.count else { break }
            let first = candidates[nextCandidate]
            var match: Range<Int>?
            let maximumGroup = min(16, candidates.count - nextCandidate)
            for count in 1...maximumGroup {
                if count > 1 {
                    let previousTrimmed = candidates[nextCandidate + count - 2].text
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard previousTrimmed.hasSuffix("-") || previousTrimmed.hasSuffix("\u{00AD}") else { break }
                }
                let range = nextCandidate..<(nextCandidate + count)
                let group = candidates[range]
                guard group.allSatisfy({ $0.lane == first.lane && $0.role == first.role }) else { break }
                if PdfTextCleaner.cleanPage(group.map(\.text).joined(separator: "\n"), configuration: cleanup) == line.text {
                    match = range
                    break
                }
            }
            guard let match else { break }
            groups.append(match)
            nextCandidate = match.upperBound
        }
        let complete = groups.count == actual.count && nextCandidate == candidates.count
        var result: [Line] = []
        var diagnostics: [PdfSemanticDiagnostic] = []
        if !allowsPageContinuity { diagnostics.append(.init(code: .unreliableReadingOrder)) }
        if complete {
            for (line, group) in zip(actual, groups) {
                result.append(captured(line, candidates: candidates, group: group, diagnostics: &diagnostics))
            }
        } else {
            let normalized = candidates.map { Optional(PdfTextCleaner.cleanPage($0.text, configuration: cleanup)) }
            let alignment = uniqueOrderedMatches(actual: actual.map(\.text), source: normalized)
            for (index, line) in actual.enumerated() {
                guard let source = alignment.matches[index] else {
                    let code: PdfSemanticDiagnosticCode = alignment.ambiguous.contains(index) ? .ambiguousText
                        : alignment.conflicting.contains(index) ? .conflictingSourceOrder : .unmatchedText
                    result.append(unmatched(line))
                    diagnostics.append(.init(code: code, sourceRange: line.range))
                    continue
                }
                var mapped = captured(line, candidates: candidates, group: source..<(source + 1), diagnostics: &diagnostics)
                // Recovered equality does not revalidate an accepted column edge.
                mapped.transitionBefore = nil
                mapped.alignmentBarrierBefore = index > 0 && alignment.matches[index - 1] != source - 1
                result.append(mapped)
            }
            if alignment.matches.count < candidates.count {
                diagnostics.append(.init(code: .unusedSourceCandidates))
            }
        }
        return Self(lines: result, allowsPageContinuity: allowsPageContinuity && complete,
            usesSourceOrder: usesSourceOrder, diagnostics: diagnostics)
    }

    private static func captured(_ line: TextLine, candidates: [PdfSemanticLineCandidate],
                                 group: Range<Int>, diagnostics: inout [PdfSemanticDiagnostic]) -> Line {
        let first = candidates[group.lowerBound]
        var rect = group.count == 1 ? first.rect : nil
        var leadingRect: CGRect? = nil
        var trailingRect: CGRect? = nil
        var mergedInternalSteps: [CGFloat] = []
        if group.count > 1 {
            diagnostics.append(.init(code: .mergedPhysicalLines, sourceRange: line.range))
            let groupSlice = Array(candidates[group])
            let groupRects = groupSlice.compactMap(\.rect)
            let allValid = groupRects.count == groupSlice.count && groupRects.allSatisfy(validGeometry)
            let noInternalBreaks = groupSlice.dropFirst().allSatisfy { !$0.explicitBreakBefore }
            let coherentChain = allValid && zip(groupRects, groupRects.dropFirst()).allSatisfy { a, b in
                let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                return b.minY > a.minY && b.minY >= a.maxY - min(a.height, b.height) * 0.35
                    && overlap >= min(a.width, b.width) * 0.5
            }
            let compatibleFontChain = zip(groupSlice, groupSlice.dropFirst()).allSatisfy { a, b in
                guard let fa = a.fontSize, let fb = b.fontSize else { return true }
                return min(fa, fb) > 0 && max(fa, fb) / min(fa, fb) <= 1.15
            }
            if coherentChain && noInternalBreaks && compatibleFontChain {
                leadingRect = groupRects.first
                trailingRect = groupRects.last
                mergedInternalSteps = zip(groupRects, groupRects.dropFirst()).map { $1.minY - $0.minY }
            }
        } else if let value = rect {
            if !validGeometry(value) {
                diagnostics.append(.init(code: .invalidGeometry, sourceRange: line.range))
                rect = nil
            }
        } else {
            diagnostics.append(.init(code: .missingGeometry, sourceRange: line.range))
        }
        let confidences = candidates[group].compactMap(\.roleConfidence)
        var signals: [String] = []
        for candidate in candidates[group] {
            for signal in candidate.roleSignals where !signals.contains(signal) { signals.append(signal) }
        }
        return Line(range: line.range, physicalIndex: line.index, rect: rect,
            fontSize: first.fontSize, role: first.role, lane: first.lane, blockID: first.blockID,
            explicitBreakBefore: first.explicitBreakBefore,
            transitionBefore: group.count == 1 ? first.transitionBefore : nil,
            trailingDiscretionaryHyphen: candidates[group.upperBound - 1].text
                .trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("\u{00AD}"),
            roleConfidence: confidences.count == group.count ? confidences.min() : nil, roleSignals: signals,
            leadingRect: leadingRect, trailingRect: trailingRect,
            mergedInternalSteps: mergedInternalSteps, physicalLineCount: group.count)
    }

    private static func unmatched(_ line: TextLine) -> Line {
        Line(range: line.range, physicalIndex: line.index, rect: nil, fontSize: nil,
            role: .unknown, lane: "unmapped", blockID: nil, explicitBreakBefore: false,
            isAligned: false, alignmentBarrierBefore: true)
    }

    private static func validGeometry(_ rect: CGRect) -> Bool {
        !rect.isNull && rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
            && rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1
    }

    private struct Alignment {
        var matches: [Int: Int] = [:]
        var ambiguous: Set<Int> = []
        var conflicting: Set<Int> = []
    }

    /// Linear indexing plus two monotonic scans. An anchor must be unique in
    /// both streams AND ordered relative to every other unique anchor. Choosing
    /// one arbitrary longest subsequence could assign a reordered line a false
    /// geometry; both members of any crossing are therefore rejected.
    private static func uniqueOrderedMatches(actual: [String], source: [String?]) -> Alignment {
        let actualIndexes = Dictionary(grouping: actual.indices, by: { actual[$0] })
        let sourceIndexes = Dictionary(grouping: source.indices.filter { source[$0] != nil }, by: { source[$0]! })
        var result = Alignment()
        var anchors: [(actual: Int, source: Int)] = []
        for index in actual.indices {
            guard let positions = sourceIndexes[actual[index]] else { continue }
            guard positions.count == 1, actualIndexes[actual[index]]?.count == 1 else {
                result.ambiguous.insert(index)
                continue
            }
            anchors.append((index, positions[0]))
        }
        var suffixMin = Array(repeating: Int.max, count: anchors.count + 1)
        for index in anchors.indices.reversed() {
            suffixMin[index] = min(suffixMin[index + 1], anchors[index].source)
        }
        var prefixMax = -1
        for (index, anchor) in anchors.enumerated() {
            if anchor.source > prefixMax && anchor.source < suffixMin[index + 1] {
                result.matches[anchor.actual] = anchor.source
            } else {
                result.conflicting.insert(anchor.actual)
            }
            prefixMax = max(prefixMax, anchor.source)
        }
        return result
    }

    func removingLines(_ removed: Set<Int>, from oldText: String, newText: String) -> Self? {
        let retained = lines.filter { !removed.contains($0.physicalIndex) }
        let actual = Self.textLines(newText)
        guard !actual.isEmpty else { return nil }
        let source = retained.map { try? $0.range.substring(in: oldText) }
        let complete = retained.count == actual.count && zip(source, actual).allSatisfy { old, new in old == new.text }
        let matching = complete ? Dictionary(uniqueKeysWithValues: actual.indices.map { ($0, $0) })
            : Self.uniqueOrderedMatches(actual: actual.map(\.text), source: source).matches
        var remapped: [Line] = []
        var rangeMap: [PdfTextRange: PdfTextRange] = [:]
        var additions: [PdfSemanticDiagnostic] = []
        for (index, line) in actual.enumerated() {
            guard let oldIndex = matching[index] else {
                remapped.append(Self.unmatched(line))
                additions.append(.init(code: .cleanupAlignmentFailure, sourceRange: line.range))
                continue
            }
            let old = retained[oldIndex]
            rangeMap[old.range] = line.range
            let adjacent = index > 0 && oldIndex > 0 && matching[index - 1] == oldIndex - 1
                && retained[oldIndex - 1].physicalIndex + 1 == old.physicalIndex
            remapped.append(Line(range: line.range, physicalIndex: line.index, rect: old.rect,
                fontSize: old.fontSize, role: old.role, lane: old.lane, blockID: old.blockID,
                explicitBreakBefore: index == 0 ? false : old.explicitBreakBefore,
                transitionBefore: complete && adjacent ? old.transitionBefore : nil,
                trailingDiscretionaryHyphen: old.trailingDiscretionaryHyphen,
                roleConfidence: old.roleConfidence, roleSignals: old.roleSignals, isAligned: old.isAligned,
                alignmentBarrierBefore: old.alignmentBarrierBefore || (!complete && index > 0 && !adjacent),
                leadingRect: old.leadingRect, trailingRect: old.trailingRect,
                mergedInternalSteps: old.mergedInternalSteps, physicalLineCount: old.physicalLineCount))
        }
        let remappedDiagnostics = diagnostics.compactMap { diagnostic -> PdfSemanticDiagnostic? in
            guard let oldRange = diagnostic.sourceRange else { return diagnostic }
            guard let newRange = rangeMap[oldRange] else { return nil }
            return .init(code: diagnostic.code, sourceRange: newRange)
        }
        if !complete { additions.append(.init(code: .cleanupAlignmentFailure)) }
        return Self(lines: remapped, allowsPageContinuity: allowsPageContinuity && complete,
            usesSourceOrder: usesSourceOrder, diagnostics: remappedDiagnostics + additions)
    }
}
