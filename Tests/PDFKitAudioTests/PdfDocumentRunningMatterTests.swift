import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfDocumentRunningMatterTests: XCTestCase {
    private let prose = [
        "This ordinary body line supplies independent narrative typography.",
        "The following physical line continues the same useful discussion.",
        "The final line completes the paragraph without losing any words."
    ]

    func testSharedGrammarCoversBothConsumersWithoutAcceptingNumericProse() {
        for text in ["17", "iv", "— 17 —", "Page 17", "p. iv", "17 / 240", "17 of 240", "Book • 17", "Book — iv"] {
            XCTAssertNotNil(PdfPaginationPattern.parse(text), text)
        }
        for text in ["17.", "[17]", "1. A list item", "The year 2026", "17 / 10", "IIII", "VX", "Figure 17"] {
            XCTAssertNil(PdfPaginationPattern.parse(text), text)
        }
        XCTAssertNotEqual(PdfPaginationPattern.parse("iv")?.template, PdfPaginationPattern.parse("4")?.template)
        XCTAssertNotEqual(PdfPaginationPattern.parse("17 / 240")?.template, PdfPaginationPattern.parse("18 / 241")?.template)
    }

    func testInsetSequenceAndSparseMemberHaveIdenticalCleanupAndRetainedDecisions() throws {
        let inputs = (0..<4).map { index in
            body(index == 3 ? 1 : 3) + [folio(String(17 + index), y: 0.85)]
        }
        let (pages, evidence) = capture(inputs)
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        let retained = reconstruct(pages, evidence: evidence, decisions: decisions)
        XCTAssertTrue(retained.allSatisfy { $0.elements.last?.kind == .pageFooter })
        let cleaned = PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault, decisions: decisions)
        for index in pages.indices {
            XCTAssertEqual(cleaned[index].text, inputs[index].dropLast().map(\.text).joined(separator: "\n"))
        }
        try assertConservation(retained)
    }

    func testInsetLabelAloneAndSparseOnlySequencesCannotSeedConfirmation() {
        for inputs in [[body() + [folio("Page 17", y: 0.85)]],
                       (0..<3).map { body(1) + [folio(String(17 + $0))] }] {
            let (pages, evidence) = capture(inputs)
            XCTAssertTrue(PdfDocumentRunningMatter.detect(pages, evidence: evidence).isEmpty)
        }
    }

    func testKnownPlacementCanConfirmAnOtherwiseEmptyPage() {
        let (pages, evidence) = capture((0..<4).map { index in
            (index == 3 ? [] : body()) + [folio(String(17 + index))]
        })
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertEqual(decisions[3]?[0]?.side, .footer)
    }

    func testChapterOpeningPlacementRequiresIndependentHeadingEvidence() {
        for chapter in [false, true] {
            let inputs = (0..<4).map { index -> [PdfSemanticLineCandidate] in
                var lines = body()
                if chapter && index == 3 {
                    lines.insert(.init(text: "Chapter Four", rect: CGRect(x: 0.12, y: 0.15, width: 0.4, height: 0.04),
                        fontSize: 24, role: .heading, roleConfidence: 0.95, roleSignals: ["larger bold title"]), at: 0)
                }
                return lines + [folio(String(index + 17), x: index == 3 ? 0.7 : 0.48)]
            }
            let (pages, evidence) = capture(inputs)
            let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
            XCTAssertEqual(decisions[3] != nil, chapter)
            XCTAssertTrue((0..<3).allSatisfy { decisions[$0] != nil })
        }
    }

    func testDashMarkerGuessCanBeOverriddenButGenuineListAndTableEvidenceCannot() {
        for role in [PdfLayoutRole.listItem, .tableCell, .heading, .caption, .sidebar] {
            let inputs = (0..<3).map { index in
                body() + [folio("— \(17 + index) —", role: role, confidence: 0.96, signals: ["explicit list marker"])]
            }
            let (pages, evidence) = capture(inputs)
            XCTAssertEqual(PdfDocumentRunningMatter.detect(pages, evidence: evidence).count, role == .listItem ? 3 : 0)
        }
        let (pages, evidence) = capture((0..<3).map {
            body() + [folio("\(17 + $0). Genuine numbered instruction", role: .listItem, confidence: 0.96, signals: ["explicit list marker"])]
        })
        XCTAssertTrue(PdfDocumentRunningMatter.detect(pages, evidence: evidence).isEmpty)
    }

    func testWeakRoleNeedsSequenceAndCannotOverrideStrongStructuralSignals() {
        for signals in [[], ["larger bold title"]] as [[String]] {
            let (pages, evidence) = capture((0..<3).map {
                body() + [folio(String(17 + $0), role: .heading, confidence: 0.5, signals: signals)]
            })
            XCTAssertEqual(PdfDocumentRunningMatter.detect(pages, evidence: evidence).count, signals.isEmpty ? 3 : 0)
        }
    }

    func testNumberingResetsAndUnnumberedInsertionsDoNotBorrowAnOffset() {
        let values = ["17", "18", "19", "", "20", "21", "22", "1", "2", "3"]
        let (pages, evidence) = capture(values.map { body() + ($0.isEmpty ? [] : [folio($0)]) })
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertEqual(decisions.count, 9)
        XCTAssertNil(decisions[3])
        let (shortPages, shortEvidence) = capture(["17", "18", "19", "", "20", "21"].map {
            body() + ($0.isEmpty ? [] : [folio($0)])
        })
        let short = PdfDocumentRunningMatter.detect(shortPages, evidence: shortEvidence)
        XCTAssertEqual(short.count, 3)
        XCTAssertNil(short[4])
        XCTAssertNil(short[5])
    }

    func testCrowdedRepeatedNumbersAndSameRowCellsStayReadable() {
        for crowded in [true, false] {
            let inputs: [[PdfSemanticLineCandidate]] = (0..<4).map { index -> [PdfSemanticLineCandidate] in
                if crowded {
                    var lines = body(y: 0.84)
                    lines.append(folio(String(17 + index), y: 0.915))
                    return lines
                }
                var lines = body()
                lines.append(folio(String(17 + index), x: 0.2))
                lines.append(folio(String(50 + index), x: 0.6))
                return lines
            }
            let (pages, evidence) = capture(inputs)
            let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
            XCTAssertTrue(decisions.isEmpty)
            XCTAssertEqual(PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault, decisions: decisions), pages)
        }
    }

    func testMixedRunningTextKeepsFirstOccurrenceAndUsesSharedDecisions() throws {
        let inputs = (0..<4).map { body() + [folio("Some Book • \(17 + $0)", width: 0.4)] }
        let (pages, evidence) = capture(inputs)
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertNil(decisions[0])
        XCTAssertEqual(decisions.count, 3)
        let retained = reconstruct(pages, evidence: evidence, decisions: decisions)
        XCTAssertEqual(retained[0].elements.last?.kind, .preservedContent)
        XCTAssertTrue(retained.dropFirst().allSatisfy { $0.elements.last?.kind == .pageFooter })
        let cleaned = PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault, decisions: decisions)
        XCTAssertTrue(cleaned[0].text.contains("Some Book"))
        XCTAssertTrue(cleaned.dropFirst().allSatisfy { !$0.text.contains("Some Book") })
        try assertConservation(retained)
    }

    func testRepeatedHeaderProtectsActualChapterOccurrenceAndRepeatedBody() throws {
        let inputs = (0..<6).map { index -> [PdfSemanticLineCandidate] in
            let chapter = index == 2
            let header = PdfSemanticLineCandidate(text: "Chapter One",
                rect: CGRect(x: 0.12, y: chapter ? 0.12 : 0.03, width: 0.5, height: chapter ? 0.04 : 0.02),
                fontSize: chapter ? 24 : 12, role: chapter ? .heading : .runningMatter,
                roleConfidence: chapter ? 0.96 : 0.7)
            return [header] + body()
        }
        let (pages, evidence) = capture(inputs)
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertNil(decisions[2])
        XCTAssertEqual(decisions.count, 5)
        XCTAssertTrue(decisions.values.allSatisfy { $0.count == 1 && $0[0]?.kind == .repeated })
        let retained = reconstruct(pages, evidence: evidence, decisions: decisions)
        XCTAssertEqual(retained[2].elements.first?.kind, .heading)
        XCTAssertTrue(retained.enumerated().filter { $0.offset != 2 }.allSatisfy { $0.element.elements.first?.kind == .pageHeader })
        try assertConservation(retained)
    }

    func testRepeatedHeaderWithoutSemanticAnchorKeepsFirstAndIsDeterministic() {
        let (pages, evidence) = capture((0..<6).map { _ in
            [PdfSemanticLineCandidate(text: "Book title", rect: CGRect(x: 0.2, y: 0.03, width: 0.5, height: 0.02), role: .runningMatter)] + body()
        })
        let first = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        let second = PdfDocumentRunningMatter.detect(pages.reversed(), evidence: evidence)
        XCTAssertNil(first[0])
        XCTAssertEqual(first.count, 5)
        XCTAssertEqual(first, second)
    }

    func testCleanupRebasesRetainedDecisionsAcrossBlankLines() {
        let old = "Header\n\nBody\n\n17", new = "Body\n\n17"
        let decisions: [Int: PdfDocumentRunningMatter.Decision] = [0: .init(side: .header, kind: .repeated), 4: .init(side: .footer, kind: .pagination)]
        let remapped = PdfDocumentRunningMatter.rebase(decisions, removing: [0], oldText: old, newText: new)
        XCTAssertEqual(remapped.count, 1)
        XCTAssertEqual(remapped[2]?.side, .footer)
        XCTAssertTrue(PdfDocumentRunningMatter.rebase(decisions, removing: [0], oldText: old, newText: "Changed\n17").isEmpty)
    }

    func testPublicMockOCRCleanupAndRetentionShareDecisions() throws {
        let prose = self.prose
        func parser(cleanup: PdfCleanupConfiguration) -> PdfParser {
            PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: cleanup,
                extractCoverImage: false, ocrRecognizer: { page, _ in
                    let index = page.document?.index(for: page) ?? 0
                    let lines = (index == 3 ? Array(prose.prefix(1)) : prose) + [String(17 + index)]
                    return .init(text: lines.joined(separator: "\n"), confidence: 1,
                        observations: lines.enumerated().map { offset, text in
                            let footer = offset == lines.count - 1
                            return .init(text: text, rect: CGRect(x: footer ? 0.48 : 0.12,
                                y: footer ? 0.85 : 0.3 + CGFloat(offset) * 0.025,
                                width: footer ? 0.08 : 0.75, height: 0.02), confidence: 1, sourceOrder: offset)
                        })
                })
        }
        let data = try TestPDFBuilder.digitalPDF(pages: ["", "", "", ""])
        let retained = try parser(cleanup: .minimal).parse(data: data)
        let cleaned = try parser(cleanup: .audiobookDefault).parse(data: data)
        for index in 0..<4 {
            XCTAssertEqual(retained.pages[index].elements.last?.kind, .pageFooter)
            XCTAssertFalse(cleaned.pages[index].text.components(separatedBy: "\n").contains(String(17 + index)))
        }
        try assertConservation(retained.pages)
    }

    func testSingleLabeledFooterIsClassifiedButLegacyCleanupStillRequiresSequence() {
        let (pages, evidence) = capture([body() + [folio("Page 17")]])
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertEqual(decisions[0]?[3]?.side, .footer)
        XCTAssertEqual(decisions[0]?[3]?.removable, false)
        XCTAssertEqual(PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault, decisions: decisions), pages)
    }

    func testMissingGeometryDoesNotReenableTextOnlyDeletionOnAnEvidencePage() {
        let (pages, evidence) = capture((0..<3).map { index in
            (prose + [String(17 + index)]).map { PdfSemanticLineCandidate(text: $0) }
        })
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertEqual(PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault, decisions: decisions), pages)
    }

    func testRepeatedNarrativeSentenceInAnIsolatedMarginRemainsContent() {
        let (pages, evidence) = capture((0..<5).map { _ in
            [PdfSemanticLineCandidate(text: "This repeated sentence is meaningful narrative.",
                rect: CGRect(x: 0.12, y: 0.03, width: 0.7, height: 0.02), fontSize: 12, role: .body)] + body()
        })
        XCTAssertTrue(PdfDocumentRunningMatter.detect(pages, evidence: evidence).isEmpty)
    }

    func testSeparateHeaderAndFolioShareMarginEvidenceWithoutDroppingFirstTitle() {
        let (pages, evidence) = capture((0..<4).map { index in
            [PdfSemanticLineCandidate(text: "Book title", rect: CGRect(x: 0.12, y: 0.03, width: 0.4, height: 0.02), role: .runningMatter),
             folio("Page \(17 + index)", y: 0.06)] + body()
        })
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertNil(decisions[0]?[0])
        for index in pages.indices { XCTAssertEqual(decisions[index]?[1]?.side, .header) }
    }

    func testDistantNumberingIslandsCannotManufactureASequence() {
        let (pages, evidence) = capture((0..<21).map { index in
            body() + ([0, 10, 20].contains(index) ? [folio(String(17 + index))] : [])
        })
        XCTAssertTrue(PdfDocumentRunningMatter.detect(pages, evidence: evidence).isEmpty)
    }

    func testAlternatingRunningTitlesRetainOneOccurrenceOfEach() {
        let (pages, evidence) = capture((0..<8).map { index in
            [PdfSemanticLineCandidate(text: index.isMultiple(of: 2) ? "Book title" : "Author name",
                rect: CGRect(x: index.isMultiple(of: 2) ? 0.12 : 0.50, y: 0.03, width: 0.3, height: 0.02), role: .runningMatter)] + body()
        })
        let decisions = PdfDocumentRunningMatter.detect(pages, evidence: evidence)
        XCTAssertNil(decisions[0])
        XCTAssertNil(decisions[1])
        XCTAssertEqual(decisions.count, 6)
    }

    private func body(_ count: Int = 3, y: CGFloat = 0.3) -> [PdfSemanticLineCandidate] {
        prose.prefix(count).enumerated().map { index, text in
            .init(text: text, rect: CGRect(x: 0.12, y: y + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                fontSize: 12, role: .body, lane: "body", blockID: 0)
        }
    }

    private func folio(_ text: String, y: CGFloat = 0.94, x: CGFloat = 0.48, width: CGFloat = 0.08,
                       role: PdfLayoutRole = .body, confidence: Double? = nil, signals: [String] = []) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: x, y: y, width: width, height: 0.02), fontSize: 12,
            role: role, lane: "body", blockID: 1, roleConfidence: confidence, roleSignals: signals)
    }

    private func capture(_ inputs: [[PdfSemanticLineCandidate]]) -> ([PdfPageContent], [Int: PdfSemanticPageEvidence]) {
        var evidence: [Int: PdfSemanticPageEvidence] = [:]
        let pages = inputs.enumerated().map { index, lines -> PdfPageContent in
            let text = lines.map(\.text).joined(separator: "\n")
            evidence[index] = PdfSemanticPageEvidence.capture(text: text, candidates: lines, cleanup: .minimal)
            return .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
        }
        return (pages, evidence)
    }

    private func reconstruct(_ pages: [PdfPageContent], evidence: [Int: PdfSemanticPageEvidence],
                             decisions: PdfDocumentRunningMatter.Decisions) -> [PdfPageContent] {
        let context = PdfSemanticParagraphReconstructor.context(pages: pages, evidence: evidence, runningMatter: decisions)
        return pages.map { page in
            let result = PdfSemanticParagraphReconstructor.reconstruct(page: page, evidence: evidence[page.pageIndex], context: context)
            return .init(pageIndex: page.pageIndex, nativeText: page.nativeText, text: page.text,
                extractionSource: page.extractionSource, confidence: page.confidence,
                elements: result.elements, continuityEdges: result.edges, semanticDiagnostics: result.diagnostics)
        }
    }

    private func assertConservation(_ pages: [PdfPageContent], file: StaticString = #filePath, line: UInt = #line) throws {
        for page in pages {
            let source = try page.elements.flatMap(\.sourceSpans).map { try $0.sourceText(in: page) }.joined()
            XCTAssertEqual(source.filter { !$0.isWhitespace }, page.text.filter { !$0.isWhitespace }, file: file, line: line)
        }
    }
}
