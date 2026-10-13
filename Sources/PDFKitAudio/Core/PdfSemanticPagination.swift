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
    }

    private struct Pattern {
        let number: Int
        let template: String
        let labeled: Bool
    }

    private struct SequenceKey: Hashable {
        let side: Side
        let template: String
        let offset: Int
    }

    // Restrict tokens to decimal or canonical Roman numerals. Do not accept list
    // markers (17.), footnote references ([17]), years within prose or arbitrary text.
    private static let pattern = try! NSRegularExpression(
        pattern: #"^(?:(page|p\.)\s+)?(?:[-–—]\s*)?([0-9]{1,6}|[ivxlcdm]{1,15})(?:\s*[-–—])?(?:\s*(/|of)\s*([0-9]{1,6}))?$"#,
        options: [.caseInsensitive])

    static func candidates(pageIndex: Int, lines: [PdfSemanticPageEvidence.Line],
                           texts: [String], onRejection: ((PdfSemanticDiagnostic) -> Void)? = nil) -> [Int: Candidate] {
        guard pageIndex >= 0, lines.count == texts.count else { return [:] }
        let patterns = texts.map(parse)
        // Independent prose supplies a size reference, never the number itself.
        let body = lines.indices.filter { index in
            guard patterns[index] == nil, valid(lines[index].rect) else { return false }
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
        let positioned = lines.indices.filter { valid(lines[$0].rect) }
        let firstTwo = positioned.sorted { lines[$0].rect!.minY < lines[$1].rect!.minY }.prefix(2)
        let lastTwo = positioned.sorted { lines[$0].rect!.maxY > lines[$1].rect!.maxY }.prefix(2)
        var result: [Int: Candidate] = [:]
        for index in lines.indices {
            guard let value = patterns[index] else { continue }
            func reject(_ code: PdfSemanticDiagnosticCode) {
                onRejection?(.init(code: code, sourceRange: lines[index].range))
            }
            guard valid(lines[index].rect), let rect = lines[index].rect, rect.width <= 0.30 else {
                reject(.paginationGeometryRejected); continue
            }
            let requiresSequence: Bool
            switch lines[index].role {
            case .body, .unknown, .runningMatter: requiresSequence = false
            // These page-local guesses compete with document-level pagination.
            // Only a corroborated sequence may override them, never a label alone.
            case .footnote, .pullQuote: requiresSequence = true
            default: reject(.paginationRoleConflict); continue // Policy is unchanged in pass 2.
            }
            if let size = lines[index].fontSize, !size.isFinite || size <= 0 { reject(.paginationGeometryRejected); continue }
            if let font, let size = lines[index].fontSize, size > font * 1.25 { reject(.paginationGeometryRejected); continue }
            if let height, rect.height > height * 1.5 { reject(.paginationGeometryRejected); continue }
            let side: Side
            if rect.maxY <= 0.12 { side = .header }
            else if rect.minY >= 0.88 { side = .footer }
            else { reject(.paginationGeometryRejected); continue }
            let neighbors = side == .header ? firstTwo : lastTwo
            let nearest = neighbors.first { $0 != index }.flatMap { lines[$0].rect }
            let gap = nearest.map { side == .header ? $0.minY - rect.maxY : rect.minY - $0.maxY }
            let separated = body.count >= 2 && gap.map { $0 >= max(0.025, (height ?? rect.height) * 1.5) } == true
            result[index] = Candidate(pageIndex: pageIndex, lineIndex: index, side: side,
                number: value.number, template: value.template, labeled: value.labeled,
                rect: rect, fontSize: lines[index].fontSize, separated: separated,
                requiresSequence: requiresSequence)
        }
        return result
    }

    static func confirmed(_ candidates: [Candidate]) -> [Int: [Int: Side]] {
        var result: [Int: [Int: Side]] = [:]
        var sequences: [SequenceKey: [Candidate]] = [:]
        for candidate in candidates where candidate.separated {
            // "Page 17" is explicit, but still needs isolated edge placement and
            // compatible size. Bare digits/Romans/fractions need document evidence.
            if candidate.labeled && !candidate.requiresSequence {
                result[candidate.pageIndex, default: [:]][candidate.lineIndex] = candidate.side
            }
            let offset = candidate.number.subtractingReportingOverflow(candidate.pageIndex)
            guard !offset.overflow else { continue }
            let key = SequenceKey(side: candidate.side, template: candidate.template, offset: offset.partialValue)
            sequences[key, default: []].append(candidate)
        }
        for group in sequences.values {
            // A chapter-opening folio can move to another margin. Confirm each
            // supported placement independently; an outlier cannot poison a book.
            var clusters: [[Candidate]] = []
            for candidate in group.sorted(by: { $0.pageIndex < $1.pageIndex }) {
                if let index = clusters.firstIndex(where: { compatible($0[0], candidate) }) {
                    clusters[index].append(candidate)
                } else { clusters.append([candidate]) }
            }
            for cluster in clusters {
                let pages = Set(cluster.map(\.pageIndex))
                // Never count duplicate numbers on one page as independent evidence.
                guard pages.count >= 3, pages.count == cluster.count else { continue }
                for candidate in cluster {
                    result[candidate.pageIndex, default: [:]][candidate.lineIndex] = candidate.side
                }
            }
        }
        return result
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

    private static func parse(_ text: String) -> Pattern? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf16.count <= 40,
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.range.length == text.utf16.count,
              let range = Range(match.range(at: 2), in: text) else { return nil }
        let token = String(text[range]).uppercased()
        let decimal = Int(token)
        guard let number = decimal ?? romanValue(token) else { return nil }
        let label = Range(match.range(at: 1), in: text).map { String(text[$0]).lowercased() } ?? ""
        let total = Range(match.range(at: 4), in: text).flatMap { Int(text[$0]) }
        if let total, total < number || total == 0 { return nil }
        let template = (decimal == nil ? "roman" : "decimal") + ":" + label + ":" + (total.map { String($0) } ?? "")
        return Pattern(number: number, template: template, labeled: !label.isEmpty)
    }

    private static let romanDigits: [(String, Int)] = [
        ("M", 1000), ("CM", 900), ("D", 500), ("CD", 400), ("C", 100), ("XC", 90),
        ("L", 50), ("XL", 40), ("X", 10), ("IX", 9), ("V", 5), ("IV", 4), ("I", 1)
    ]

    private static func romanValue(_ token: String) -> Int? {
        var remainder = token[...], value = 0
        for (symbol, amount) in romanDigits {
            while remainder.hasPrefix(symbol) {
                value += amount
                remainder = remainder.dropFirst(symbol.count)
            }
        }
        guard remainder.isEmpty, (1...3999).contains(value) else { return nil }
        var number = value, canonical = ""
        for (symbol, amount) in romanDigits {
            while number >= amount { canonical += symbol; number -= amount }
        }
        return canonical == token ? value : nil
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
