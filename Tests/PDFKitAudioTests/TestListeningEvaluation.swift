import Foundation
@testable import PDFKitAudio

/// Fixture occurrence IDs, not text matching: repeated wording on different
/// pages must not make a lost occurrence appear covered by another occurrence.
enum TestListeningEvaluation {
    struct Gold {
        let paragraphs: [[String]]
        let skipped: Set<String>
    }

    struct Block {
        let occurrences: [String]
        let isParagraph: Bool
        let skipped: Bool
    }

    struct Score: Equatable, CustomStringConvertible {
        var falseSplits = 0
        var falseMerges = 0
        var unresolvedParagraphs = 0
        var missedRunningMatter = 0
        var meaningfulSkipped = 0
        var missingOccurrences = 0
        var duplicatedOccurrences = 0

        var description: String {
            "falseSplits=\(falseSplits) falseMerges=\(falseMerges) unresolvedParagraphs=\(unresolvedParagraphs) "
                + "missedRunningMatter=\(missedRunningMatter) meaningfulSkipped=\(meaningfulSkipped) "
                + "missingOccurrences=\(missingOccurrences) duplicatedOccurrences=\(duplicatedOccurrences)"
        }
    }

    static func score(_ blocks: [Block], gold: Gold) -> Score {
        let paragraphSets = gold.paragraphs.map { Set($0) }
        let meaningful = Set(gold.paragraphs.flatMap { $0 })
        let all = meaningful.union(gold.skipped)
        let read = blocks.filter { !$0.skipped }
        let omitted = Set(blocks.filter(\.skipped).flatMap(\.occurrences))
        var result = Score()
        for paragraph in paragraphSets {
            let owners = read.filter { block in block.occurrences.contains { paragraph.contains($0) } }
            let confident = owners.filter(\.isParagraph)
            result.falseSplits += max(0, confident.count - 1)
            if owners.contains(where: { !$0.isParagraph }) { result.unresolvedParagraphs += 1 }
        }
        for block in read where block.isParagraph {
            let members = Set(block.occurrences)
            result.falseMerges += max(0, paragraphSets.filter { !$0.isDisjoint(with: members) }.count - 1)
        }
        // Missing text is reported separately, not rewarded as a correct skip.
        let spoken = Set(read.flatMap(\.occurrences))
        result.missedRunningMatter = gold.skipped.intersection(spoken).count
        result.meaningfulSkipped = meaningful.intersection(omitted).count
        let counts = Dictionary(grouping: blocks.flatMap(\.occurrences), by: { $0 }).mapValues(\.count)
        result.missingOccurrences = all.filter { counts[$0] == nil }.count
        result.duplicatedOccurrences = all.reduce(0) { $0 + max(0, (counts[$1] ?? 0) - 1) }
        return result
    }

    /// Diagnostic proxy for today's consumer: retain everything except typed
    /// headers/footers. This is NOT the future listening policy. Whole source
    /// lines must be covered, preventing partial spans from counting as success.
    static func projection(_ elements: [PdfSemanticElement], pages: [PdfPageContent]) -> [Block] {
        let lines = pages.flatMap { page in
            PdfSemanticPageEvidence.textLines(page.text).enumerated().map {
                (id: "\(page.pageIndex):\($0.offset)", page: page.pageIndex, range: $0.element.range)
            }
        }
        return elements.map { element in
            let references = lines.filter { line in
                let ranges = element.sourceSpans.filter { $0.pageIndex == line.page }
                    .map(\.sourceRange).sorted { $0.location < $1.location }
                var covered = line.range.location
                for range in ranges where range.location <= covered {
                    covered = max(covered, range.upperBound)
                }
                return covered >= line.range.upperBound
            }.map(\.id)
            return Block(occurrences: references, isParagraph: element.kind == .paragraph,
                skipped: element.kind == .pageHeader || element.kind == .pageFooter)
        }
    }
}
