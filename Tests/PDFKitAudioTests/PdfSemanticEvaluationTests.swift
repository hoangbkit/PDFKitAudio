import Foundation
import XCTest
@testable import PDFKitAudio

/// Original known paragraph memberships. Abstention is reported separately from
/// successful detection; exact native/OCR regressions remain in the other suites.
final class PdfSemanticEvaluationTests: XCTestCase {
    private let first = ["This first physical line contains a complete sentence.",
                         "The next sentence starts here and continues with useful detail.",
                         "The final physical line completes this ordinary prose paragraph."]
    private let second = ["Another paragraph begins with enough words to establish prose.",
                          "Its second physical line continues the same discussion naturally.",
                          "The last physical line finishes the second paragraph completely."]

    func testPublicNativeGoldenCasesReportSplitsMergesAndAbstentionsSeparately() throws {
        let cases: [(name: String, pages: [[String]], gold: [[(Int, Int)]], gap: Bool, heading: Bool, abstains: Bool)] = [
            ("physical-wraps", [first], [[(0, 0), (0, 1), (0, 2)]], false, false, false),
            ("genuine-paragraph-gap", [first + second], [[(0, 0), (0, 1), (0, 2)], [(0, 3), (0, 4), (0, 5)]], true, false, false),
            ("heading-barrier", [["Overview"] + first], [[(0, 1), (0, 2), (0, 3)]], false, true, false),
            ("page-wrap", [first, second], [[(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2)]], false, false, false),
            ("sparse-two-lines", [Array(first.prefix(2))], [[(0, 0), (0, 1)]], false, false, true),
            ("uncertain-equation-barrier", [first + ["x = y"] + second], [[(0, 0), (0, 1), (0, 2)], [(0, 4), (0, 5), (0, 6)]], false, false, false)
        ]
        for input in cases {
            let specs = input.pages.enumerated().map { pageIndex, texts in
                TestLayoutPage(boxes: texts.enumerated().map { index, text in
                    let isHeading = input.heading && index == 0
                    let bodyIndex = input.heading ? index - 1 : index
                    let top: CGFloat = isHeading ? 0.04
                        : (input.pages.count > 1 && pageIndex == 0 ? 0.74 : 0.12)
                            + CGFloat(bodyIndex) * 0.025 + (input.gap && index >= 3 ? 0.04 : 0)
                    return TestLayoutTextBox("line-\(pageIndex)-\(index)", text: text,
                        x: pageIndex == 0 ? 0.12 : 0.20, y: top, width: 0.78,
                        height: isHeading ? 0.04 : 0.022, fontSize: isHeading ? 21 : 12)
                })
            }
            let fixture = TestLayoutFixture(name: input.name, category: "simple", support: .supported,
                pages: specs, expectedMarkerOrder: [], notes: "Original declared paragraph membership")
            let data = try TestPDFBuilder.layoutPDF(fixture)
            for mode in [PdfLayoutMode.auto, .always, .never] {
                let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                    cleanup: .minimal, extractCoverImage: false)).parse(data: data)
                let lines = book.pages.map { PdfSemanticPageEvidence.textLines($0.text) }
                guard lines.count == input.pages.count, zip(lines, input.pages).allSatisfy({ actual, expected in actual.map(\.text) == expected }) else {
                    XCTFail("Canonical physical lines differ in \(input.name), layout \(mode)")
                    continue
                }
                for (index, actual) in lines.enumerated() { XCTAssertEqual(actual.map(\.text), input.pages[index]) }
                let gold = input.gold.map { references in
                    Gold(text: references.map { input.pages[$0.0][$0.1] }.joined(separator: " "),
                        sources: references.map { (page: $0.0, range: lines[$0.0][$0.1].range) })
                }
                let elements = book.chapters.flatMap(\.elements)
                let score = evaluate(elements, gold: gold)
                let preserved = input.pages.flatMap { $0 }.joined(separator: " ").split(whereSeparator: \.isWhitespace)
                    == elements.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace)
                print("SEMANTIC_EVALUATION case=\(input.name) layout=\(mode) expected=\(gold.count) correct=\(score.correct) falseSplits=\(score.splits) falseMerges=\(score.merges) falsePositiveParagraphs=\(score.falsePositives) unresolvedParagraphs=\(score.unresolved) unresolvedElements=\(elements.filter { $0.kind == .preservedContent }.count) textPreserved=\(preserved)")
                XCTAssertTrue(preserved)
                XCTAssertEqual(score.splits, 0)
                XCTAssertEqual(score.merges, 0)
                XCTAssertEqual(score.falsePositives, 0)
                if input.abstains || mode == .never {
                    XCTAssertEqual(score.correct, 0)
                    XCTAssertEqual(score.unresolved, gold.count)
                } else {
                    XCTAssertEqual(score.correct, gold.count)
                    XCTAssertEqual(score.unresolved, 0)
                }
            }
        }
    }

    func testEvaluationDoesNotRewardAnAbstentionOrHideAMergeAsASplit() throws {
        let a = try PdfTextRange(location: 0, length: 3), b = try PdfTextRange(location: 4, length: 3)
        let gold = [Gold(text: "One", sources: [(0, a)]), Gold(text: "Two", sources: [(0, b)])]
        let whole = try PdfTextRange(location: 0, length: 7)
        let span = try PdfSourceSpan(pageIndex: 0, sourceRange: whole, outputRange: whole)
        let merged = try PdfSemanticElement(content: .paragraph(text: "One Two"), sourceSpans: [span])
        let merge = evaluate([merged], gold: gold)
        XCTAssertEqual(merge.merges, 1)
        XCTAssertEqual(merge.splits, 0)
        XCTAssertEqual(merge.correct, 0)
        let unknown = try PdfSemanticElement(content: .preservedContent(text: "One Two"), sourceSpans: [span])
        let abstention = evaluate([unknown], gold: gold)
        XCTAssertEqual(abstention.correct, 0)
        XCTAssertEqual(abstention.unresolved, 2)
        let pieces = try [(a, "One"), (b, "Two")].map { range, text in
            try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: [PdfSourceSpan(pageIndex: 0,
                sourceRange: range, outputRange: PdfTextRange(location: 0, length: 3))])
        }
        let split = evaluate(pieces, gold: [Gold(text: "One Two", sources: [(0, a), (0, b)])])
        XCTAssertEqual(split.splits, 1)
        XCTAssertEqual(split.merges, 0)
        XCTAssertEqual(split.correct, 0)
        XCTAssertEqual(evaluate([pieces[1]], gold: [gold[0]]).falsePositives, 1)
    }

    private struct Gold {
        let text: String
        let sources: [(page: Int, range: PdfTextRange)]
    }
    private struct Score { var correct = 0, splits = 0, merges = 0, falsePositives = 0, unresolved = 0 }
    private func evaluate(_ elements: [PdfSemanticElement], gold: [Gold]) -> Score {
        func touches(_ element: PdfSemanticElement, _ expected: Gold) -> Bool {
            element.sourceSpans.contains { span in expected.sources.contains { source in
                span.pageIndex == source.page && span.sourceRange.location < source.range.upperBound
                    && source.range.location < span.sourceRange.upperBound
            } }
        }
        let memberships = elements.map { element in gold.indices.filter { touches(element, gold[$0]) } }
        var score = Score()
        for index in elements.indices where elements[index].kind == .paragraph {
            score.merges += max(0, memberships[index].count - 1)
            if memberships[index].isEmpty { score.falsePositives += 1 }
        }
        for index in gold.indices {
            let claimed = elements.indices.filter { elements[$0].kind == .paragraph && memberships[$0].contains(index) }
            score.splits += max(0, claimed.count - 1)
            if elements.contains(where: { $0.kind == .preservedContent && touches($0, gold[index]) }) { score.unresolved += 1 }
            if claimed.count == 1, let owner = claimed.first, memberships[owner] == [index],
               elements[owner].text == gold[index].text,
               gold[index].sources.allSatisfy({ source in elements[owner].sourceSpans.contains { span in
                   span.pageIndex == source.page && span.sourceRange.location <= source.range.location
                       && span.sourceRange.upperBound >= source.range.upperBound
               } }) { score.correct += 1 }
        }
        return score
    }
}
