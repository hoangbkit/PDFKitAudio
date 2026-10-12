import Foundation

/// Semantic decisions over accepted source order. Layout blocks remain unchanged.
/// Profiles are local to a lane; punctuation/style alone never create paragraphs.
enum PdfSemanticParagraphReconstructor {
    private struct Profile {
        let height: CGFloat
        let fontSize: CGFloat?
        let step: CGFloat?
        let margin: CGFloat
        let width: CGFloat
        let direction: PdfLayoutWritingDirection
        let indents: Set<Int>
        let supportsProse: Bool
    }

    private struct Group {
        var indexes: [Int]
        var preserved: Bool
        let heading: Bool
        let boundary: PdfSemanticBoundary?
    }

    static func elements(page: PdfPageContent, evidence: PdfSemanticPageEvidence?) -> [PdfSemanticElement] {
        guard let evidence, !evidence.lines.isEmpty else { return page.elements }
        let lines = evidence.lines
        guard let texts = text(for: lines, in: page.text) else { return page.elements }
        let laneIndexes = Dictionary(grouping: lines.indices, by: { lines[$0].lane })
        var profiles: [String: Profile] = [:]
        for (lane, indexes) in laneIndexes {
            profiles[lane] = profile(lines: lines, texts: texts, indexes: indexes)
        }
        let repeatedMarkers = repeatedListMarkers(texts: texts, lines: lines)
        let pageProfile = profile(lines: lines, texts: texts, indexes: Array(lines.indices))
        let headings = Set(lines.indices.filter { index in
            guard let rect = lines[index].rect else { return false }
            let profile = pageProfile
            let sizeChange: Bool
            if let size = lines[index].fontSize, let body = profile.fontSize {
                sizeChange = size >= body * 1.25 && rect.height >= profile.height * 1.15
            } else {
                sizeChange = rect.height >= profile.height * 1.40
            }
            return sizeChange && texts[index].count <= 100
                && (rect.width < profile.width * 0.85 || lines[index].role == .heading)
                && !looksLikeCode(texts[index])
        })

        func body(_ index: Int) -> Bool {
            guard let profile = profiles[lines[index].lane], profile.supportsProse,
                  valid(lines[index].rect), !headings.contains(index),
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

        var groups: [Group] = []
        var current = Group(indexes: [0], preserved: !body(0) && !headings.contains(0),
            heading: headings.contains(0), boundary: nil)
        for index in lines.indices.dropFirst() {
            let previous = index - 1
            let decision: PdfSemanticBoundary
            let sameLane = lines[previous].lane == lines[index].lane
            if headings.contains(previous) || headings.contains(index)
                || repeatedMarkers.contains(index) || hasBullet(texts[index]) {
                decision = .init(decision: .newParagraph, reasons: [.structuralBoundary])
            } else if sameLane, body(previous), body(index), let profile = profiles[lines[index].lane] {
                decision = boundary(previous: previous, current: index, lines: lines, texts: texts, profile: profile)
            } else if sameLane, !body(previous), !body(index),
                      lines[previous].blockID == lines[index].blockID,
                      !lines[index].explicitBreakBefore {
                // Preserve unsupported structures with their original line breaks.
                decision = .init(decision: .continues, reasons: [.insufficientEvidence])
            } else {
                decision = .init(decision: .unresolved,
                    reasons: sameLane ? [.insufficientEvidence] : [.columnTransition, .insufficientEvidence])
            }

            if decision.decision == .continues {
                current.indexes.append(index)
            } else {
                if decision.decision == .unresolved, !current.heading { current.preserved = true }
                groups.append(current)
                current = Group(indexes: [index],
                    preserved: (!body(index) && !headings.contains(index)) || decision.decision == .unresolved,
                    heading: headings.contains(index), boundary: decision)
            }
        }
        groups.append(current)

        do {
            return try groups.map { group in
                if group.preserved {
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
                // Discretionary hyphens are explicit. Hard hyphens are retained.
                for index in pieces.indices.dropLast() where pieces[index].hasSuffix("\u{00AD}") {
                    if pieces[index].dropLast().last?.isLetter == true,
                       pieces[index + 1].first?.isLetter == true {
                        pieces[index].removeLast()
                        discretionaryJoins.insert(index + 1)
                    }
                }
                var value = ""
                var spans: [PdfSourceSpan] = []
                for (position, index) in group.indexes.enumerated() {
                    if position > 0, !discretionaryJoins.contains(position) { value += separator(value, pieces[position]) }
                    let output = try PdfTextRange(location: value.utf16.count, length: pieces[position].utf16.count)
                    spans.append(try PdfSourceSpan(pageIndex: page.pageIndex,
                        sourceRange: lines[index].range, outputRange: output,
                        extractionSource: page.extractionSource))
                    value += pieces[position]
                }
                let content: PdfSemanticContent = group.heading
                    ? .heading(level: 1, text: value) : .paragraph(text: value)
                return try PdfSemanticElement(content: content, sourceSpans: spans, leadingBoundary: group.boundary)
            }
        } catch {
            // A metadata mismatch cannot drop source text or crash a PDF import.
            return page.elements
        }
    }

    private static func profile(lines: [PdfSemanticPageEvidence.Line], texts: [String], indexes: [Int]) -> Profile {
        let eligible = indexes.filter {
            guard valid(lines[$0].rect), !looksLikeCode(texts[$0]),
                  !looksLikeFormula(texts[$0]), !hasBullet(texts[$0]) else { return false }
            switch lines[$0].role {
            case .body, .unknown, .heading: return true
            default: return false
            }
        }
        let height = median(eligible.compactMap { lines[$0].rect?.height }) ?? 0
        let font = median(eligible.compactMap { lines[$0].fontSize })
        let direction = PdfLayoutLineBuilder.writingDirection(for: indexes.map { texts[$0] })
        func leading(_ rect: CGRect) -> CGFloat { direction == .rightToLeft ? -rect.maxX : rect.minX }
        let edges = eligible.compactMap { lines[$0].rect }.map(leading)
        let tolerance = max(0.001, height * 0.20)
        let margin = dominant(edges, tolerance: tolerance)
        let widths = eligible.compactMap { lines[$0].rect?.width }.sorted()
        let width = widths.isEmpty ? 0 : widths[min(widths.count - 1, widths.count * 4 / 5)]
        var steps: [CGFloat] = []
        for (left, right) in zip(eligible, eligible.dropFirst()) where right == left + 1 {
            if let a = lines[left].rect, let b = lines[right].rect,
               coherent(a, b), lines[left].lane == lines[right].lane {
                steps.append(b.minY - a.minY)
            }
        }
        // Two lines do not provide an independent spacing baseline.
        let step = steps.count >= 2 ? median(steps) : nil
        let supports = eligible.count >= 2 && eligible.contains { index in
            texts[index].split(whereSeparator: \.isWhitespace).count >= 5
                || texts[index].unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 35
                || texts[index].unicodeScalars.filter({ (0x2E80...0x9FFF).contains($0.value) }).count >= 12
        }
        var indentCandidates: [Int] = []
        if eligible.count >= 5, width > 0 {
            for (position, index) in eligible.enumerated() where position + 1 < eligible.count {
                guard let rect = lines[index].rect, let next = lines[eligible[position + 1]].rect else { continue }
                let indent = leading(rect) - margin
                if indent >= max(height * 0.5, width * 0.018),
                   indent <= max(height * 2.5, width * 0.12),
                   abs(leading(next) - margin) <= tolerance,
                   position == 0 || abs(leading(lines[eligible[position - 1]].rect!) - margin) <= tolerance {
                    indentCandidates.append(index)
                }
            }
        }
        let typicalIndent = median(indentCandidates.map { leading(lines[$0].rect!) - margin }) ?? 0
        let matching = indentCandidates.filter { abs(leading(lines[$0].rect!) - margin - typicalIndent) <= tolerance * 2 }
        return Profile(height: height, fontSize: font, step: step, margin: margin, width: width,
            direction: direction, indents: matching.count >= 2 ? Set(matching) : [], supportsProse: supports)
    }

    private static func boundary(previous: Int, current: Int, lines: [PdfSemanticPageEvidence.Line],
                                 texts: [String], profile: Profile) -> PdfSemanticBoundary {
        let a = lines[previous].rect!, b = lines[current].rect!
        guard coherent(a, b) else {
            return .init(decision: .unresolved, reasons: [.insufficientEvidence])
        }
        let hyphen = continuationHyphen(texts[previous])
        let step = b.minY - a.minY
        let gap = b.minY - a.maxY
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
        let strongGap = profile.step.map { step > $0 * 1.5 && step - $0 > profile.height * 0.5 } ?? false
        if strongGap {
            if hyphen || !endsSentence(texts[previous]) {
                return .init(decision: .unresolved, reasons: [.spacing, .textualContinuation])
            }
            return .init(decision: .newParagraph, reasons: [.spacing])
        }
        if let typical = profile.step,
           a.width < profile.width * 0.80, endsSentence(texts[previous]),
           abs(currentEdge - profile.margin) <= max(0.001, profile.height * 0.20),
           step > typical * 1.18, step - typical > profile.height * 0.20 {
            return .init(decision: .newParagraph, reasons: [.spacing, .lineExtent])
        }
        if lines[current].explicitBreakBefore {
            // Source blank lines conflicting with normal spacing remain uncertain.
            return .init(decision: .unresolved, reasons: [.explicitParagraph, .insufficientEvidence])
        }
        if let typical = profile.step {
            guard step <= typical * 1.18 || hyphen else {
                return .init(decision: .unresolved, reasons: [.spacing, .insufficientEvidence])
            }
        } else if gap > profile.height * 1.25 {
            return .init(decision: .unresolved, reasons: [.spacing, .insufficientEvidence])
        }
        return .init(decision: .continues, reasons: reasons)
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
        guard let last = text.last else { return false }
        return "-‐‑\u{00AD}".contains(last)
    }

    private static func endsSentence(_ text: String) -> Bool {
        let stripped = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”»)]}"))
        guard let last = stripped.last, ".!?…。！？".contains(last) else { return false }
        if stripped.range(of: #"(?i)\b(?:mr|mrs|ms|dr|prof|sr|jr|vs|etc|e\.g|i\.e)\.$"#, options: .regularExpression) != nil { return false }
        if stripped.range(of: #"(?:\b[A-Za-z]\.)+$"#, options: .regularExpression) != nil { return false }
        return true
    }

    private static func separator(_ left: String, _ right: String) -> String {
        guard let last = left.last, let first = right.first else { return "" }
        if last.isWhitespace || first.isWhitespace { return "" }
        if continuationHyphen(left), first.isLetter,
           left.dropLast().last?.isLetter == true { return "" }
        func cjk(_ character: Character) -> Bool {
            character.unicodeScalars.contains { (0x2E80...0x9FFF).contains($0.value)
                || (0xF900...0xFAFF).contains($0.value) }
        }
        if cjk(last) && cjk(first) || "。！？、，".contains(last) && cjk(first) { return "" }
        return " "
    }
}
