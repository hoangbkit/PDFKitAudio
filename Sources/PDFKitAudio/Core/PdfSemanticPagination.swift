import Foundation

/// Classifies retained pagination. Cleanup may already have removed it; this
/// pass never deletes text or changes canonical page offsets.
enum PdfSemanticPagination {
    enum Side: Hashable {
        case header, footer

        func content(_ text: String) -> PdfSemanticContent {
            self == .header ? .pageHeader(text: text) : .pageFooter(text: text)
        }
    }

    struct Candidate {
        let pageIndex: Int
        let lineIndex: Int
        let side: Side
        let number: Int
        let template: String
        let labeled: Bool
        let rect: CGRect
        let fontSize: CGFloat?
        let separated: Bool
        let requiresSequence: Bool
        var isolated: Bool = false
        var mixed: Bool = false
        var chapterOpening: Bool = false
    }

    private struct SequenceKey: Hashable {
        let side: Side
        let template: String
        let offset: Int
    }

    static func candidates(pageIndex: Int, lines: [PdfSemanticPageEvidence.Line],
                           texts: [String], excluding runningMatter: Set<Int> = [], onRejection: ((PdfSemanticDiagnostic) -> Void)? = nil) -> [Int: Candidate] {
        guard pageIndex >= 0, lines.count == texts.count else { return [:] }
        let patterns = texts.map(PdfPaginationPattern.parse)
        // Independent prose supplies a size reference, never the number itself.
        let body = lines.indices.filter { index in
            guard !runningMatter.contains(index), patterns[index] == nil, valid(lines[index].rect) else { return false }
            let prose = texts[index].split(whereSeparator: \.isWhitespace).count >= 5
                || texts[index].unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 35
                || texts[index].unicodeScalars.filter({ (0x2E80...0x9FFF).contains($0.value) }).count >= 12
            guard prose else { return false }
            switch lines[index].role {
            case .body, .unknown: return true
            default: return false
            }
        }
        let height = median(body.compactMap { lines[$0].rect?.height })
        let font = median(body.compactMap { lines[$0].fontSize }.filter { $0.isFinite && $0 > 0 })
        // Extreme geometry is independent of source order, including mirrored folios.
        let positioned = lines.indices.filter { !runningMatter.contains($0) && valid(lines[$0].rect) }
        let firstTwo = positioned.sorted { lines[$0].rect!.minY < lines[$1].rect!.minY }.prefix(2)
        let lastTwo = positioned.sorted { lines[$0].rect!.maxY > lines[$1].rect!.maxY }.prefix(2)
        var result: [Int: Candidate] = [:]
        for index in lines.indices {
            guard !runningMatter.contains(index), let value = patterns[index] else { continue }
            func reject(_ code: PdfSemanticDiagnosticCode) {
                onRejection?(.init(code: code, sourceRange: lines[index].range))
            }
            guard valid(lines[index].rect), let rect = lines[index].rect, rect.width <= (value.mixed ? 0.80 : 0.30) else {
                reject(.paginationGeometryRejected); continue
            }
            let requiresSequence: Bool
            switch lines[index].role {
            case .body, .unknown, .runningMatter: requiresSequence = false
            // These page-local guesses compete with document-level pagination.
            // Only a corroborated sequence may override them, never a label alone.
            case .footnote, .pullQuote: requiresSequence = true
            case .listItem:
                // The classifier calls a dash-wrapped number an explicit list
                // marker. Only that exact grammar can override this known cue.
                guard value.dashDecorated, lines[index].roleSignals == ["explicit list marker"] else {
                    reject(.paginationRoleConflict); continue
                }
                requiresSequence = true
            case .heading, .caption, .sidebar:
                guard let confidence = lines[index].roleConfidence, confidence < 0.70,
                      lines[index].roleSignals.isEmpty else { reject(.paginationRoleConflict); continue }
                requiresSequence = true
            case .tableCell: reject(.paginationRoleConflict); continue
            }
            if let size = lines[index].fontSize, !size.isFinite || size <= 0 { reject(.paginationGeometryRejected); continue }
            if let font, let size = lines[index].fontSize, size > font * 1.25 { reject(.paginationGeometryRejected); continue }
            if let height, rect.height > height * 1.5 { reject(.paginationGeometryRejected); continue }
            let side: Side
            if rect.maxY <= 0.25 { side = .header }
            else if rect.minY >= 0.75 { side = .footer }
            else { reject(.paginationGeometryRejected); continue }
            let neighbors = side == .header ? firstTwo : lastTwo
            let nearest = neighbors.first { $0 != index }.flatMap { lines[$0].rect }
            let gap = nearest.map { side == .header ? $0.minY - rect.maxY : rect.minY - $0.maxY }
            let isolated = gap.map { $0 >= max(0.025, (height ?? rect.height) * 1.5) } ?? (positioned.count == 1)
            let separated = body.count >= 2 && isolated
            let conventionalEdge = side == .header ? rect.maxY <= 0.12 : rect.minY >= 0.88
            let chapterOpening = lines.contains { $0.role == .heading && ($0.roleConfidence ?? 0) >= 0.70 }
            result[index] = Candidate(pageIndex: pageIndex, lineIndex: index, side: side,
                number: value.number, template: value.template, labeled: value.labeled,
                rect: rect, fontSize: lines[index].fontSize, separated: separated,
                requiresSequence: requiresSequence || !conventionalEdge || value.mixed,
                isolated: isolated, mixed: value.mixed, chapterOpening: chapterOpening)
        }
        return result
    }

    static func confirmed(_ candidates: [Candidate], sequenceOnly: Bool = false) -> [Int: [Int: Side]] {
        var result: [Int: [Int: Side]] = [:]
        var sequences: [SequenceKey: [Candidate]] = [:]
        for candidate in candidates {
            if !sequenceOnly && candidate.separated && candidate.labeled && !candidate.requiresSequence {
                result[candidate.pageIndex, default: [:]][candidate.lineIndex] = candidate.side
            }
            let offset = candidate.number.subtractingReportingOverflow(candidate.pageIndex)
            guard !offset.overflow else { continue }
            let key = SequenceKey(side: candidate.side, template: candidate.template, offset: offset.partialValue)
            sequences[key, default: []].append(candidate)
        }
        for group in sequences.values {
            // Duplicate matches on one page never count as independent evidence.
            let counts = Dictionary(grouping: group, by: \.pageIndex)
            let ordered = group.filter { counts[$0.pageIndex]?.count == 1 }.sorted {
                $0.pageIndex == $1.pageIndex ? $0.lineIndex < $1.lineIndex : $0.pageIndex < $1.pageIndex
            }
            // Numbering offsets and templates separate Roman/decimal sections,
            // resets and unnumbered insertions. Distant islands cannot corroborate.
            var runs: [[Candidate]] = []
            for candidate in ordered {
                if let last = runs.last?.last, candidate.pageIndex - last.pageIndex <= 8 {
                    runs[runs.count - 1].append(candidate)
                } else { runs.append([candidate]) }
            }
            for run in runs {
                // Bound distinct placement hypotheses, rather than all-pairs
                // scanning a book. Only original strong candidates become seeds.
                var clusters: [[Candidate]] = []
                for candidate in run where candidate.separated {
                    if let index = clusters.firstIndex(where: { compatible($0[0], candidate) }) {
                        clusters[index].append(candidate)
                    } else if clusters.count < 32 { clusters.append([candidate]) }
                }
                let supported = clusters.filter { $0.count >= 3 }
                let seeds = supported.flatMap { $0 }
                guard !seeds.isEmpty else { continue }
                var accepted = seeds
                let seededPages = Set(seeds.map(\.pageIndex))
                for candidate in run where !seededPages.contains(candidate.pageIndex) {
                    guard candidate.isolated else { continue }
                    // A sparse member can use a known placement. A different
                    // placement needs an independently identified chapter start.
                    if supported.contains(where: { compatible($0[0], candidate)
                        || (candidate.chapterOpening && sameTypography($0[0], candidate)) }) {
                        accepted.append(candidate)
                    }
                }
                accepted.sort { $0.pageIndex < $1.pageIndex }
                // Mixed title+folio lines contain meaningful text: keep one copy.
                for candidate in accepted.dropFirst(accepted.first?.mixed == true ? 1 : 0) {
                    result[candidate.pageIndex, default: [:]][candidate.lineIndex] = candidate.side
                }
            }
        }
        return result
    }

    private static func sameTypography(_ a: Candidate, _ b: Candidate) -> Bool {
        guard max(a.rect.height, b.rect.height) <= min(a.rect.height, b.rect.height) * 1.3 else { return false }
        if let left = a.fontSize, let right = b.fontSize {
            return min(left, right) > 0 && max(left, right) <= min(left, right) * 1.2
        }
        return true
    }

    private static func compatible(_ a: Candidate, _ b: Candidate) -> Bool {
        guard abs(a.rect.midY - b.rect.midY) <= 0.025,
              max(a.rect.height, b.rect.height) <= min(a.rect.height, b.rect.height) * 1.3 else { return false }
        if let left = a.fontSize, let right = b.fontSize {
            guard left.isFinite, right.isFinite, min(left, right) > 0,
                  max(left, right) <= min(left, right) * 1.2 else { return false }
        }
        let aligned = abs(a.rect.minX - b.rect.minX) <= 0.025
            || abs(a.rect.maxX - b.rect.maxX) <= 0.025 || abs(a.rect.midX - b.rect.midX) <= 0.025
        let mirrored = a.pageIndex.isMultiple(of: 2) != b.pageIndex.isMultiple(of: 2)
            && abs(a.rect.midX + b.rect.midX - 1) <= 0.06
        return aligned || mirrored
    }

    private static func valid(_ rect: CGRect?) -> Bool {
        guard let rect else { return false }
        return !rect.isNull && rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
            && rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        let sorted = values.sorted()
        return sorted.isEmpty ? nil : sorted[(sorted.count - 1) / 2]
    }
}
