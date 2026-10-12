import Foundation

/// Transient page-local text plus geometry. Never stored in the public book.
struct PdfSemanticLineCandidate {
    let text: String
    let rect: CGRect?
    let fontSize: CGFloat?
    let role: PdfLayoutRole
    let lane: String
    let blockID: Int?
    var explicitBreakBefore: Bool = false

    init(text: String, rect: CGRect? = nil, fontSize: CGFloat? = nil,
         role: PdfLayoutRole = .unknown, lane: String = "source", blockID: Int? = nil) {
        self.text = text
        self.rect = rect
        self.fontSize = fontSize
        self.role = role
        self.lane = lane
        self.blockID = blockID
    }

    /// Source blank lines are evidence only when the complete line sequence fits.
    /// Materializer-inserted block separators must not become explicit paragraphs.
    static func markingSourceBreaks(_ candidates: [Self], sourceText: String) -> [Self] {
        let lines = PdfSemanticPageEvidence.textLines(sourceText)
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
    }

    struct TextLine {
        let text: String
        let range: PdfTextRange
        let index: Int
    }

    let lines: [Line]

    static func textLines(_ text: String) -> [TextLine] {
        // CR/CRLF have already been normalized by the page cleaner.
        var offset = 0
        return text.components(separatedBy: "\n").enumerated().compactMap { index, raw in
            defer { offset += raw.utf16.count + 1 }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let leading = raw.prefix { $0.isWhitespace }.utf16.count
            return TextLine(text: trimmed,
                range: try! PdfTextRange(location: offset + leading, length: trimmed.utf16.count), index: index)
        }
    }

    static func capture(text: String, candidates: [PdfSemanticLineCandidate],
                        cleanup: PdfCleanupConfiguration) -> Self? {
        let actual = textLines(text)
        guard !actual.isEmpty, !candidates.isEmpty else { return nil }
        var result: [Line] = []
        var nextCandidate = 0
        for line in actual {
            guard nextCandidate < candidates.count else { return nil }
            let first = candidates[nextCandidate]
            var matchedCount: Int?
            // Page cleanup can join hyphenated physical lines. Accept only exact
            // sequential normalization, never search for a repeated text occurrence.
            for count in 1...min(4, candidates.count - nextCandidate) {
                let group = Array(candidates[nextCandidate..<(nextCandidate + count)])
                guard group.allSatisfy({ $0.lane == first.lane && $0.role == first.role }) else { break }
                let cleaned = PdfTextCleaner.cleanPage(group.map(\.text).joined(separator: "\n"), configuration: cleanup)
                if cleaned == line.text { matchedCount = count; break }
            }
            guard let count = matchedCount else { return nil }
            result.append(Line(range: line.range, physicalIndex: line.index,
                // A merged selection lacks a dependable one-line spacing box.
                // It remains readable preserved content rather than a fake baseline.
                rect: count == 1 ? first.rect : nil, fontSize: first.fontSize,
                role: first.role, lane: first.lane, blockID: first.blockID,
                explicitBreakBefore: first.explicitBreakBefore))
            nextCandidate += count
        }
        guard nextCandidate == candidates.count else { return nil }
        return Self(lines: result)
    }

    func removingLines(_ removed: Set<Int>, from oldText: String, newText: String) -> Self? {
        let retained = lines.filter { !removed.contains($0.physicalIndex) }
        let actual = Self.textLines(newText)
        guard retained.count == actual.count else { return nil }
        var remapped: [Line] = []
        for (old, new) in zip(retained, actual) {
            guard (try? old.range.substring(in: oldText)) == new.text else { return nil }
            remapped.append(Line(range: new.range, physicalIndex: new.index,
                rect: old.rect, fontSize: old.fontSize, role: old.role, lane: old.lane,
                blockID: old.blockID, explicitBreakBefore: old.explicitBreakBefore))
        }
        return Self(lines: remapped)
    }
}
