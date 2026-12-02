import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticParagraphTests: XCTestCase {
    private let prose = [
        "This first physical line contains a complete sentence.",
        "The next sentence starts here and continues with useful detail.",
        "The final physical line completes this ordinary prose paragraph.",
        "Another paragraph begins with enough words to establish prose.",
        "Its second physical line continues the same discussion naturally.",
        "The last physical line finishes the second paragraph completely."
    ]

    func testSentenceEndsAndUppercaseStartsDoNotSplitPhysicalWraps() throws {
        let result = try reconstruct(candidates(Array(prose.prefix(3))))
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
        XCTAssertEqual(result.elements.map(\.text), [prose.prefix(3).joined(separator: " ")])
        try assertExactMapping(result)
    }

    func testRunningOutputOffsetsPreserveUnicodeSpansAcrossManyPhysicalLines() throws {
        let texts = (0..<30).map { "Ordinary prose line \($0) preserves 😀 café and 日本語 without changing source words." }
        let result = try reconstruct(candidates(texts))
        let element = try XCTUnwrap(result.elements.first)
        XCTAssertEqual(result.elements.count, 1)
        XCTAssertEqual(element.kind, .paragraph)
        XCTAssertEqual(element.text, texts.joined(separator: " "))
        XCTAssertEqual(element.sourceSpans.count, texts.count)
        var offset = 0
        for (index, span) in element.sourceSpans.enumerated() {
            XCTAssertEqual(span.outputRange.location, offset)
            XCTAssertEqual(span.outputRange.length, texts[index].utf16.count)
            offset += texts[index].utf16.count + 1
        }
        try assertExactMapping(result)
    }

    func testSparseTwoLineProseAbstainsWithoutIndependentSpacingProfile() throws {
        let texts = Array(prose.prefix(2))
        let result = try reconstruct(candidates(texts))
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .preservedContent])
        XCTAssertEqual(result.elements.map(\.text), texts)
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(result.elements[1].leadingBoundary?.reasons.contains(.insufficientEvidence) == true)
        XCTAssertEqual(PdfSemanticChapter(id: "sparse", title: "Sparse", order: 0, elements: result.elements).toPlainText(), result.page.text)
        try assertExactMapping(result)
    }

    func testExplicitBlankLinesSurviveUnresolvedStructureWithoutProseClassification() throws {
        let texts = ["// first original source comment", "// second original source comment"]
        let source = texts.joined(separator: "\n\n")
        let marked = PdfSemanticLineCandidate.markingSourceBreaks(candidates(texts), sourceText: source)
        let result = try reconstruct(marked, separator: "\n\n")
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .preservedContent])
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(result.elements[1].leadingBoundary?.reasons.contains(.explicitParagraph) == true)
        let chapter = PdfSemanticChapter(id: "unknown", title: "Unknown", order: 0, elements: result.elements)
        XCTAssertEqual(chapter.toPlainText(), source)
        try assertExactMapping(result)
    }

    func testArtificialBlockSeparatorsAndInlineHeadingHintsDoNotSplitProse() throws {
        let lines = Array(prose.prefix(3)).enumerated().map { index, text in
            candidate(text, index: index, role: index == 1 ? .heading : .body, block: index)
        }
        let result = try reconstruct(lines, separator: "\n\n")
        XCTAssertEqual(result.elements.map(\.text), [prose.prefix(3).joined(separator: " ")])
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
        XCTAssertTrue(result.page.text.contains("\n\n"))
        try assertExactMapping(result)
    }

    func testStrongGapAndSentenceEndingSeparateRealParagraphs() throws {
        let result = try reconstruct(candidates(prose, extraGap: 0.04))
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(result.elements.map(\.text), [prose.prefix(3).joined(separator: " "), prose.suffix(3).joined(separator: " ")])
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .newParagraph)
        XCTAssertEqual(result.elements[1].leadingBoundary?.reasons, [.spacing])
        try assertExactMapping(result)
    }

    func testShortEmphasizedFragmentDoesNotChangeBodyTypographyOrSplitProse() throws {
        let fragments = [
            PdfLayoutFragment(id: 0, text: "Emphasis", rect: CGRect(x: 0.12, y: 0.125, width: 0.10, height: 0.03),
                source: .native, confidence: 1, sourceOrder: 0,
                style: .init(fontSize: 20, isBold: true, isItalic: false)),
            PdfLayoutFragment(id: 1, text: "within a long ordinary body line with enough words to establish prose.",
                rect: CGRect(x: 0.22, y: 0.125, width: 0.65, height: 0.02), source: .native, confidence: 1, sourceOrder: 1,
                style: .init(fontSize: 12, isBold: false, isItalic: false))
        ]
        let line = PdfLayoutLine(id: 1, fragments: fragments, text: fragments.map(\.text).joined(separator: " "),
            rect: CGRect(x: 0.12, y: 0.125, width: 0.75, height: 0.03), writingDirection: .leftToRight, sourceOrder: 0)
        XCTAssertEqual(line.semanticFontSize, 12)
        var lines = candidates(Array(prose.prefix(3)))
        lines[1] = .init(text: line.text, rect: line.rect, fontSize: line.semanticFontSize, role: .heading, blockID: 1)
        let result = try reconstruct(lines)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
        XCTAssertEqual(result.elements[0].text, [prose[0], line.text, prose[2]].joined(separator: " "))
        try assertExactMapping(result)
    }

    func testModerateGapNeedsShortCompletedLineAndMarginReturn() throws {
        var lines = candidates(prose, extraGap: 0.01)
        lines[2] = candidate("The paragraph ends.", index: 2, width: 0.35)
        let result = try reconstruct(lines)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(result.elements[1].leadingBoundary?.reasons, [.spacing, .lineExtent])
        try assertExactMapping(result)
    }

    func testRepeatedFirstLineIndentationSplitsEvenWithoutTerminalPunctuation() throws {
        var text = prose
        text[2] = "This paragraph stops without any terminal punctuation"
        let lines = text.enumerated().map { index, value in
            candidate(value, index: index, x: index == 0 || index == 3 ? 0.145 : 0.12,
                width: index == 0 || index == 3 ? 0.725 : 0.75)
        }
        let result = try reconstruct(lines)
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(result.elements[1].leadingBoundary?.reasons, [.indentation])
        try assertExactMapping(result)
    }

    func testUniformDoubleSpacingDoesNotBecomeParagraphBoundaries() throws {
        let lines = prose.enumerated().map { candidate($0.element, index: $0.offset, step: 0.04) }
        let result = try reconstruct(lines)
        XCTAssertEqual(result.elements.map(\.text), [prose.joined(separator: " ")])
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
    }

    func testIncompleteSentenceOrHyphenConflictingWithGapIsUnresolved() throws {
        for ending in ["An incomplete sentence continues with more", "A word continues as impor-"] {
            var text = prose
            text[2] = ending
            let result = try reconstruct(candidates(text, extraGap: 0.04))
            XCTAssertEqual(result.elements.map(\.kind), [.paragraph, .paragraph])
            // The conflicting outer boundary stays uncertain; independently
            // supported wraps inside each fragment still normalize.
            XCTAssertEqual(result.elements.map(\.text), [text.prefix(3).joined(separator: " "), text.suffix(3).joined(separator: " ")])
            XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
            XCTAssertTrue(result.elements[1].leadingBoundary?.reasons.contains(.textualContinuation) == true)
            try assertExactMapping(result)
        }
    }

    func testSourceBlankLineConflictingWithGeometryRemainsUnresolved() throws {
        let source = prose.prefix(3).joined(separator: "\n\n")
        let marked = PdfSemanticLineCandidate.markingSourceBreaks(candidates(Array(prose.prefix(3))), sourceText: source)
        let result = try reconstruct(marked, separator: "\n\n")
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .preservedContent, .preservedContent])
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(result.elements[1].leadingBoundary?.reasons.contains(.explicitParagraph) == true)
    }

    func testTypographicHeadingIsSeparateFromBodyAndBoldHintAloneIsNotUsed() throws {
        let heading = PdfSemanticLineCandidate(text: "Overview", rect: CGRect(x: 0.12, y: 0.04, width: 0.3, height: 0.035),
            fontSize: 20, role: .heading, blockID: 9)
        let result = try reconstruct([heading] + candidates(prose))
        XCTAssertEqual(result.elements.map(\.kind), [.heading, .paragraph])
        XCTAssertEqual(result.elements[0].content, .heading(level: 1, text: "Overview"))
        XCTAssertEqual(result.elements[1].text, prose.joined(separator: " "))
        try assertExactMapping(result)
    }

    func testWideUnknownHeadingUsesSeparatedBodyEvidenceInNativeAndOCRGeometry() throws {
        for nativeFonts in [true, false] {
            for titleFirst in [true, false] {
                let body = prose.enumerated().map { index, text in
                    PdfSemanticLineCandidate(text: text,
                        rect: CGRect(x: 0.12, y: 0.14 + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                        fontSize: nativeFonts ? 12 : nil, role: .unknown)
                }
                let title = PdfSemanticLineCandidate(text: "Chapter 2. Understanding Reliable Document Structure",
                    rect: CGRect(x: 0.12, y: titleFirst ? 0.04 : 0.34, width: 0.75, height: 0.035),
                    fontSize: nativeFonts ? 20 : nil, role: .unknown)
                let result = try reconstruct(titleFirst ? [title] + body : body + [title])
                XCTAssertEqual(result.elements.map(\.kind), titleFirst ? [.heading, .paragraph] : [.paragraph, .heading])
                XCTAssertEqual(result.elements[titleFirst ? 0 : 1].content, .heading(level: 1, text: title.text))
                XCTAssertEqual(result.elements[titleFirst ? 1 : 0].text, prose.joined(separator: " "))
                XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .newParagraph)
                try assertExactMapping(result)
            }
        }
    }

    func testWideLargeLineWithoutSeparationOrIndependentBodyRunIsNotAHeading() throws {
        for sparse in [false, true] {
            let body = candidates(sparse ? Array(prose.prefix(2)) : prose)
            let title = PdfSemanticLineCandidate(text: "A visually large line with several ordinary source words",
                rect: CGRect(x: 0.12, y: sparse ? 0.02 : 0.06, width: 0.75, height: 0.035),
                fontSize: 20, role: .unknown)
            let result = try reconstruct([title] + body)
            XCTAssertFalse(result.elements.contains { $0.kind == .heading })
            XCTAssertEqual(result.elements[0].text, title.text)
            if sparse {
                XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .preservedContent, .preservedContent])
                XCTAssertEqual(result.elements.map(\.text), [title.text] + Array(prose.prefix(2)))
            }
            try assertExactMapping(result)
        }
    }

    func testUncertainOuterBoundariesDoNotUndoSupportedInternalWraps() throws {
        let prefix = PdfSemanticLineCandidate(text: "Unclassified opening material.")
        let suffix = PdfSemanticLineCandidate(text: "Unclassified closing material.")
        let body = candidates(Array(prose.prefix(3)))
        for leading in [true, false] {
            let result = try reconstruct(leading ? [prefix] + body : body + [suffix])
            XCTAssertEqual(result.elements.map(\.kind), leading
                ? [.preservedContent, .paragraph] : [.paragraph, .preservedContent])
            XCTAssertEqual(result.elements[leading ? 1 : 0].text, prose.prefix(3).joined(separator: " "))
            XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
            XCTAssertEqual(result.elements[leading ? 1 : 0].sourceSpans.count, 3)
            let chapter = PdfSemanticChapter(id: "uncertain", title: "Uncertain", order: 0, elements: result.elements)
            XCTAssertFalse(chapter.toPlainText().contains(prose[0] + "\n" + prose[1]))
            XCTAssertTrue(chapter.toMarkdown().contains(prose.prefix(3).joined(separator: " ")))
            XCTAssertTrue(chapter.toHTML().contains(prose.prefix(3).joined(separator: " ")))
            try assertExactMapping(result)
        }
    }

    func testSupportedBodyKeepsParagraphTypeRegardlessOfTerminalPunctuation() throws {
        for ending in ["The paragraph finishes clearly.", "The reader meets Dr.", "The thought trails off..."] {
            let title = PdfSemanticLineCandidate(text: "An unclassified opening title",
                rect: CGRect(x: 0.12, y: 0.02, width: 0.75, height: 0.02), fontSize: 20, role: .unknown)
            let text = [prose[0], prose[1], ending]
            var body = candidates(text)
            body[2] = candidate(ending, index: 2, width: 0.30)
            let result = try reconstruct([title] + body)
            XCTAssertEqual(result.elements.map(\.kind), [.preservedContent, .paragraph])
            XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
            XCTAssertEqual(result.elements[1].text, text.joined(separator: " "))
            XCTAssertFalse(result.elements[1].text.contains("\n"))
            try assertExactMapping(result)
        }
    }

    func testDotAloneDoesNotPromoteGeometryFreeCodeListsOrSparseText() throws {
        for text in [["The first line has ordinary words.", "The second line has ordinary words."],
                     ["// a source comment.", "// another source comment.", "// a final comment."],
                     ["• The first item.", "• The second item.", "• The final item."]] {
            let result = try reconstruct(candidates(text))
            XCTAssertTrue(result.elements.allSatisfy { $0.kind == .preservedContent })
        }
        let noGeometry = try reconstruct(prose.map { PdfSemanticLineCandidate(text: $0) })
        XCTAssertEqual(noGeometry.elements.map(\.kind), [.preservedContent])
        XCTAssertEqual(noGeometry.elements[0].text, noGeometry.page.text)
    }

    func testLowercaseContinuationResolvesModestSpacingOutlierAndCollapsesWraps() throws {
        var text = prose
        text[2] = "This description should continue with more"
        text[3] = "details in the following physical source line."
        let result = try reconstruct(candidates(text, extraGap: 0.007))
        XCTAssertEqual(result.elements.map(\.kind), [.paragraph])
        XCTAssertEqual(result.elements[0].text, text.joined(separator: " "))
        XCTAssertFalse(result.elements[0].text.contains("\n"))
        XCTAssertTrue(result.page.text.contains("\n"))
        let chapter = PdfSemanticChapter(id: "prose", title: "Prose", order: 0, elements: result.elements)
        XCTAssertEqual(chapter.toPlainText(), text.joined(separator: " "))
        XCTAssertEqual(chapter.toMarkdown(), text.joined(separator: " "))
        XCTAssertTrue(chapter.toHTML().contains(text.joined(separator: " ")))
        try assertExactMapping(result)
    }

    func testTextualContinuationCannotOverrideCapitalizationPunctuationBlanksOrLargeGaps() throws {
        for blocked in ["uppercase", "punctuation", "blank", "largeGap", "style", "shortLine"] {
            var text = prose
            text[2] = "This description should continue with more" + (blocked == "punctuation" ? "," : "")
            text[3] = blocked == "uppercase" ? "Details continue in the following physical source line."
                : "details continue in the following physical source line."
            var lines = candidates(text, extraGap: blocked == "largeGap" ? 0.04 : 0.007)
            if blocked == "blank" { lines[3].explicitBreakBefore = true }
            if blocked == "style" {
                let line = lines[3]
                lines[3] = .init(text: line.text, rect: line.rect, fontSize: 15, role: .body, blockID: 0)
            }
            if blocked == "shortLine" { lines[2] = candidate(text[2], index: 2, width: 0.30) }
            let result = try reconstruct(lines)
            XCTAssertFalse(result.elements.contains { $0.text.contains(text[2] + " " + text[3]) }, blocked)
            try assertExactMapping(result)
        }
        XCTAssertTrue(PdfSemanticContinuity.supportsTextualContinuation("the reader needs more", "“details follow here”"))
        XCTAssertFalse(PdfSemanticContinuity.supportsTextualContinuation("the reader needs more.", "details follow here"))
    }

    func testPublicOCRTextualFallbackProducesFlowingParagraphWithValidSpans() throws {
        var text = prose
        text[2] = "This description should continue with more"
        text[3] = "details in the following physical source line."
        let source = text.joined(separator: "\n")
        let observations = text.enumerated().map { index, value in
            PdfOCREngine.OCRObservation(text: value,
                rect: CGRect(x: 0.12, y: 0.1 + CGFloat(index) * 0.025 + (index >= 3 ? 0.007 : 0),
                             width: 0.75, height: 0.02), confidence: 1, sourceOrder: index)
        }
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { _, _ in
                .init(text: source, confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: [""]))
        let page = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(page.elements.map(\.kind), [.paragraph])
        XCTAssertEqual(book.toPlainText(), text.joined(separator: " "))
        XCTAssertEqual(book.allPlainText(), source)
        try assertExactMapping((page, page.elements))
    }

    func testUnsupportedCodePoetryListsAndFormulasKeepSourceLineStructure() throws {
        let examples = [
            ["let value = {", "    return 42", "}"],
            ["A quiet dawn", "The river sleeps", "Until the light"],
            ["1. First item with several descriptive words", "2. Second item with several descriptive words"],
            ["E = mc²", "x = y + z"],
            ["• First item with several descriptive words", "• Second item with several descriptive words"]
        ]
        for text in examples {
            let result = try reconstruct(candidates(text))
            XCTAssertTrue(result.elements.allSatisfy { $0.kind == .preservedContent })
            XCTAssertEqual(result.elements.map(\.text).joined(separator: "\n"), result.page.text)
            try assertExactMapping(result)
        }
    }

    func testColumnTransitionAndInsetQuoteRemainBarriersInPassTwo() throws {
        let columns = prose.enumerated().map { index, text in
            candidate(text, index: index, lane: index < 3 ? "left" : "right")
        }
        let result = try reconstruct(columns)
        XCTAssertEqual(result.elements.count, 2)
        XCTAssertEqual(result.elements[1].leadingBoundary?.decision, .unresolved)
        XCTAssertTrue(result.elements[1].leadingBoundary?.reasons.contains(.columnTransition) == true)
        var inset = candidates(Array(prose.prefix(3)))
        inset[1] = candidate(prose[1], index: 1, x: 0.22, width: 0.55)
        let quote = try reconstruct(inset)
        XCTAssertTrue(quote.elements.allSatisfy { $0.kind == .preservedContent })
        XCTAssertEqual(quote.elements[1].leadingBoundary?.decision, .unresolved)
    }

    func testRepeatedUnicodeTextMapsEachOccurrenceUsingUTF16() throws {
        let line = "Café 👩🏽‍💻 日本語 repeats with enough words for ordinary prose."
        let result = try reconstruct(candidates([line, line, line]))
        // Spans index cleaned page text, whose existing control cleanup removes
        // the emoji's ZWJ; raw candidate offsets are not source offsets.
        let cleanedLine = PdfTextCleaner.cleanPage(line, configuration: .minimal)
        let element = try XCTUnwrap(result.elements.first)
        XCTAssertEqual(element.kind, .paragraph)
        XCTAssertEqual(element.text, Array(repeating: cleanedLine, count: 3).joined(separator: " "))
        XCTAssertEqual(element.sourceSpans.map { $0.sourceRange.location }, [0, cleanedLine.utf16.count + 1, (cleanedLine.utf16.count + 1) * 2])
        XCTAssertEqual(element.sourceSpans.map { $0.outputRange.location }, [0, cleanedLine.utf16.count + 1, (cleanedLine.utf16.count + 1) * 2])
        try assertExactMapping(result)
        let repeatResult = try reconstruct(candidates([line, line, line]))
        XCTAssertEqual(repeatResult.elements, result.elements)
    }

    func testCJKWrapsDoNotInsertSpacesButKoreanWordsKeepSpaces() throws {
        let chinese = ["这是第一行中文正文包含足够文字", "这是第二行中文正文继续同一段落", "最后一行结束这个中文正文段落。"]
        XCTAssertEqual(try reconstruct(candidates(chinese)).elements.map(\.text), [chinese.joined()])
        let korean = ["첫 번째 문장은 여러 단어를 포함하는 일반적인 본문입니다.", "다음 문장은 같은 문단의 내용을 계속 설명합니다.", "마지막 문장은 문단의 내용을 자연스럽게 마무리합니다."]
        XCTAssertEqual(try reconstruct(candidates(korean)).elements.map(\.text), [korean.joined(separator: " ")])
    }

    func testHardHyphenIsRetainedAndDiscretionaryHyphenHasExactAttribution() throws {
        let hard = ["This ordinary paragraph describes a useful state-", "of-the-art design with enough words to continue naturally.", prose[2]]
        let result = try reconstruct(candidates(hard))
        XCTAssertEqual(result.elements.map(\.text), [hard[0] + hard[1] + " " + hard[2]])
        try assertExactMapping(result)

        // Explicitly supplied cleaned text can retain a discretionary hyphen.
        // Test the semantic transformation independently of page-local cleanup.
        let soft = ["This ordinary paragraph describes an impor\u{00AD}", "tant result with enough words to continue naturally.", prose[2]]
        let page = makePage(0, soft.joined(separator: "\n"))
        let evidence = PdfSemanticPageEvidence(lines: zip(PdfSemanticPageEvidence.textLines(page.text), candidates(soft)).map { line, candidate in
            .init(range: line.range, physicalIndex: line.index, rect: candidate.rect,
                fontSize: candidate.fontSize, role: candidate.role, lane: candidate.lane,
                blockID: candidate.blockID, explicitBreakBefore: false)
        })
        let elements = PdfSemanticParagraphReconstructor.elements(page: page, evidence: evidence)
        XCTAssertEqual(elements.map(\.text), [String(soft[0].dropLast()) + soft[1] + " " + soft[2]])
        XCTAssertEqual(elements[0].sourceSpans[0].sourceRange.length, soft[0].utf16.count)
        XCTAssertEqual(elements[0].sourceSpans[0].outputRange.length, soft[0].utf16.count - 1)
        XCTAssertEqual(try elements[0].sourceSpans[0].sourceText(in: page), soft[0])
    }

    func testMissingGeometryPreservesWholePageAndMismatchKeepsUniqueEvidence() throws {
        let lines = prose.map { PdfSemanticLineCandidate(text: $0) }
        let result = try reconstruct(lines)
        XCTAssertEqual(result.elements.map(\.kind), [.preservedContent])
        XCTAssertEqual(result.elements.map(\.text), [result.page.text])
        let partial = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: result.page.text,
            candidates: candidates(Array(prose.dropFirst())), cleanup: .minimal))
        XCTAssertEqual(partial.lines.map(\.isAligned), [false] + Array(repeating: true, count: prose.count - 1))
        XCTAssertFalse(partial.allowsPageContinuity)
        XCTAssertNil(partial.lines[0].rect)
        XCTAssertNotNil(partial.lines[1].rect)
        XCTAssertEqual(PdfSemanticParagraphReconstructor.elements(page: result.page, evidence: nil), result.page.elements)
    }

    func testPageCleanupMergedLinesRetainEdgeGeometryWithoutInventingSingleBox() throws {
        let lines = ["This is an ordinary paragraph containing an impor-", "tant result with enough words for a useful discussion.", prose[2]]
        let cleaned = PdfTextCleaner.cleanPage(lines.joined(separator: "\n"), configuration: .audiobookDefault)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: cleaned, candidates: candidates(lines), cleanup: .audiobookDefault))
        XCTAssertEqual(evidence.lines.count, 2)
        XCTAssertNil(evidence.lines[0].rect)
        XCTAssertNotNil(evidence.lines[0].leadingRect)
        XCTAssertNotNil(evidence.lines[0].trailingRect)
        let page = makePage(0, cleaned)
        let elements = PdfSemanticParagraphReconstructor.elements(page: page, evidence: evidence)
        XCTAssertEqual(elements.map(\.kind), [.paragraph])
        XCTAssertEqual(elements[0].text,
            "This is an ordinary paragraph containing an important result with enough words for a useful discussion. " + prose[2])
        try assertExactMapping((page, elements))
    }

    func testDehyphenatedWrapInsideParagraphDoesNotShatterIntoPreservedContent() throws {
        let lines = [
            "The first line introduces an ordinary paragraph with enough words.",
            "The second line continues the discussion across an inter-",
            "national boundary without breaking paragraph continuity.",
            "The final line completes the paragraph smoothly."
        ]
        let cleaned = PdfTextCleaner.cleanPage(lines.joined(separator: "\n"), configuration: .audiobookDefault)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: cleaned, candidates: candidates(lines), cleanup: .audiobookDefault))
        let page = makePage(0, cleaned)
        let elements = PdfSemanticParagraphReconstructor.elements(page: page, evidence: evidence)
        XCTAssertEqual(elements.map(\.kind), [.paragraph])
        XCTAssertTrue(elements[0].text.contains("international boundary"))
        try assertExactMapping((page, elements))
    }

    func testSemanticFontSizeIgnoresNonFiniteAndNonPositiveValues() {
        let validFragment = PdfLayoutFragment(
            id: 0, text: "Normal prose", rect: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.02),
            source: .native, confidence: 1, sourceOrder: 0,
            style: .init(fontSize: 12, isBold: false, isItalic: false)
        )
        let invalidFragments = [CGFloat.nan, .infinity, -.infinity, 0, -10].enumerated().map { offset, size in
            PdfLayoutFragment(
                id: offset + 1, text: "Bad", rect: CGRect(x: 0.5, y: 0.1, width: 0.1, height: 0.02),
                source: .native, confidence: 1, sourceOrder: offset + 1,
                style: .init(fontSize: size, isBold: false, isItalic: false)
            )
        }
        let mixedLine = PdfLayoutLine(
            id: 0, fragments: invalidFragments + [validFragment], text: "Bad Normal prose",
            rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.02), writingDirection: .leftToRight, sourceOrder: 0
        )
        XCTAssertEqual(mixedLine.semanticFontSize, 12)

        let allInvalidLine = PdfLayoutLine(
            id: 1, fragments: invalidFragments, text: "Bad",
            rect: CGRect(x: 0.5, y: 0.1, width: 0.1, height: 0.02), writingDirection: .leftToRight, sourceOrder: 1
        )
        XCTAssertNil(allInvalidLine.semanticFontSize)
    }

    func testDocumentCleanupRebasesSourceSpansAfterHeaderAndPaginationRemoval() throws {
        var evidenceByPage: [Int: PdfSemanticPageEvidence] = [:]
        let pages = try (0..<4).map { index -> PdfPageContent in
            let text = ["Running header"] + prose.map { "Page \(index) " + $0 } + ["\(index + 1)"]
            let page = makePage(index, text.joined(separator: "\n"))
            evidenceByPage[index] = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: page.text, candidates: candidates(text), cleanup: .minimal))
            return page
        }
        let cleaned = PdfDocumentTextCleaner.clean(pages, configuration: .audiobookDefault,
            onPageTextChange: { page, removed, text in
                evidenceByPage[page.pageIndex] = evidenceByPage[page.pageIndex]?.removingLines(removed, from: page.text, newText: text)
            })
        for page in cleaned.dropFirst() {
            XCTAssertFalse(page.text.contains("Running header"))
            let elements = PdfSemanticParagraphReconstructor.elements(page: page, evidence: evidenceByPage[page.pageIndex])
            XCTAssertEqual(elements.map(\.kind), [.paragraph])
            XCTAssertEqual(elements[0].sourceSpans[0].sourceRange.location, 0)
            try assertExactMapping((page, elements))
        }
        XCTAssertTrue(cleaned.allSatisfy { !$0.text.hasSuffix("\n\($0.pageIndex + 1)") })
    }

    func testPublicNativeParserReconstructsParagraphsWithoutChangingLegacyText() throws {
        let boxes = prose.enumerated().map { index, text in
            TestLayoutTextBox("line\(index)", text: text, x: 0.12,
                y: 0.12 + CGFloat(index) * 0.025 + (index >= 3 ? 0.04 : 0),
                width: 0.78, height: 0.022, fontSize: 12)
        }
        let fixture = TestLayoutFixture(name: "semantic-prose", category: "simple", support: .supported,
            pages: [.init(boxes: boxes)], expectedMarkerOrder: [], notes: "Same-page semantic paragraph recovery")
        let data = try TestPDFBuilder.layoutPDF(fixture)
        for mode in [PdfLayoutMode.auto, .always] {
            let parser = PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode), cleanup: .minimal, extractCoverImage: false))
            let book = try parser.parse(data: data)
            XCTAssertEqual(book.pages[0].elements.map(\.kind), [.paragraph, .paragraph])
            XCTAssertEqual(book.pages[0].elements.map(\.text), [prose.prefix(3).joined(separator: " "), prose.suffix(3).joined(separator: " ")])
            XCTAssertEqual(book.chapters[0].elements, book.pages[0].elements)
            XCTAssertEqual(book.chapters[0].plainText, prose.prefix(3).joined(separator: " ") + "\n\n" + prose.suffix(3).joined(separator: " "))
            XCTAssertTrue(book.allPlainText().contains("\n"))
            try assertExactMapping((book.pages[0], book.pages[0].elements))
            XCTAssertEqual(try parser.parse(data: data).semanticDocument, book.semanticDocument)
        }
        let legacy = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: .never), cleanup: .minimal, extractCoverImage: false)).parse(data: data)
        XCTAssertEqual(legacy.pages[0].elements.map(\.kind), [.preservedContent])
    }

    func testPublicNativeWideChapterHeadingAndJustifiedParagraphReachEveryExport() throws {
        let title = "Chapter 2. Understanding Reliable Document Structure"
        let paragraph = "As software grows, a team gains more choices about how to organize its work. "
            + "Those choices should be described in a way that preserves the author's meaning. "
            + "An ordinary paragraph can contain several sentences without changing its structure. "
            + "Some sentences end at a physical line boundary while others continue across it. "
            + "The reader should receive one flowing paragraph with every source word in the correct order. "
            + "Each physical line follows the same margin and the same familiar reading rhythm. "
            + "The final line may be shorter because it finishes the thought."
        let fixture = TestLayoutFixture(name: "wide-chapter-opening", category: "simple", support: .supported,
            pages: [.init(boxes: [
                .init("title", text: title, x: 0.09, y: 0.07, width: 0.82, height: 0.05, fontSize: 20),
                .init("body", text: paragraph, x: 0.09, y: 0.23, width: 0.82, height: 0.30,
                      fontSize: 12, alignment: .justified)
            ])], expectedMarkerOrder: [], notes: "Original wide chapter title above justified prose")
        let data = try TestPDFBuilder.layoutPDF(fixture)
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                cleanup: .minimal, extractCoverImage: false)).parse(data: data)
            let page = try XCTUnwrap(book.pages.first)
            let elements = page.elements
            XCTAssertEqual(elements.map(\.kind), [.heading, .paragraph], "layout \(mode)")
            guard elements.count == 2 else { continue }
            XCTAssertEqual(elements[0].text, title)
            XCTAssertEqual(elements[1].text, paragraph)
            XCTAssertEqual(elements[1].leadingBoundary?.decision, .newParagraph)
            XCTAssertGreaterThanOrEqual(elements[1].sourceSpans.count, 3)
            try assertExactMapping((page, elements))
            XCTAssertTrue(page.text.contains("\n"))
            XCTAssertEqual(book.allPlainText(), page.text)
            XCTAssertEqual(book.toPlainText(), title + "\n\n" + paragraph)
            XCTAssertEqual(book.chapters[0].plainText, book.toPlainText())
            XCTAssertEqual(book.toPlainText(options: .init(elementFilter: .only([.paragraph]))), paragraph)
            XCTAssertTrue(book.toMarkdown().hasPrefix("# " + title + "\n\n"))
            let html = book.toHTML()
            XCTAssertTrue(html.contains("<p data-boundary=\"newParagraph\">"))
            XCTAssertTrue(html.contains(paragraph.replacingOccurrences(of: "'", with: "&#39;") + "</p>"))
        }
    }

    func testPublicOCRWideHeadingNormalizesProseAndRetainsCanonicalSpacing() throws {
        let title = "Chapter 2. Understanding Reliable Document Structure"
        let texts = [title] + prose
        let observations = texts.enumerated().map { index, text in
            PdfOCREngine.OCRObservation(text: text,
                rect: CGRect(x: 0.12, y: index == 0 ? 0.04 : 0.14 + CGFloat(index - 1) * 0.025,
                    width: 0.75, height: index == 0 ? 0.035 : 0.02), confidence: 1, sourceOrder: index)
        }
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { _, _ in
                .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: [""]))
        let page = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(page.extractionSource, .ocr)
        // Canonical extraction already restores the evidenced heading gap;
        // semantic normalization keeps that source spacing and its offsets.
        XCTAssertEqual(page.text, title + "\n\n" + prose.joined(separator: "\n"))
        XCTAssertEqual(book.allPlainText(), page.text)
        XCTAssertEqual(page.elements.map(\.kind), [.heading, .paragraph])
        XCTAssertEqual(page.elements.map(\.text), [title, prose.joined(separator: " ")])
        XCTAssertEqual(book.toPlainText(), title + "\n\n" + prose.joined(separator: " "))
        try assertExactMapping((page, page.elements))
    }

    func testPublicOCRParserPreservesSemanticsWhenNativeTextRetentionIsDisabled() async throws {
        let observations = prose.enumerated().map { index, text in
            PdfOCREngine.OCRObservation(text: text,
                rect: CGRect(x: 0.12, y: 0.12 + CGFloat(index) * 0.025 + (index >= 3 ? 0.04 : 0), width: 0.75, height: 0.02),
                confidence: 1, sourceOrder: index)
        }
        let source = prose.joined(separator: "\n")
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, retainNativeText: false,
            ocrRecognizer: { _, _ in .init(text: source, confidence: 1, observations: observations) })
        let book = try await parser.parseAsync(data: TestPDFBuilder.digitalPDF(pages: ["Tiny native text"]))
        XCTAssertEqual(book.pages[0].nativeText, "")
        XCTAssertEqual(book.pages[0].extractionSource, .ocr)
        XCTAssertEqual(book.pages[0].elements.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(book.semanticDocument.chapters[0].elements, book.pages[0].elements)
        try assertExactMapping((book.pages[0], book.pages[0].elements))
    }

    func testDerivedSemanticsDoNotRedefineCanonicalPageEquality() throws {
        let result = try reconstruct(candidates(Array(prose.prefix(3))))
        let derived = PdfPageContent(pageIndex: 0, nativeText: result.page.nativeText, text: result.page.text,
            extractionSource: .native, confidence: 1, elements: result.elements)
        XCTAssertEqual(derived, result.page)
        XCTAssertEqual(Set([derived, result.page]).count, 1)
        XCTAssertNotEqual(derived.elements, result.page.elements)
    }

    func testPublicOCRCleanupMapsFinalPageTextAndKeepsPageTransitionsUnresolved() throws {
        let body = prose
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), extractCoverImage: false,
            retainNativeText: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let texts = ["Running header"] + body.map { "Page \(index) " + $0 } + ["\(index + 1)"]
                let observations = texts.enumerated().map { offset, text in
                    let footer = offset == texts.count - 1
                    let y: CGFloat = offset == 0 ? 0.03 : offset == 7 ? 0.95
                        : 0.2 + CGFloat(offset - 1) * 0.025 + (offset >= 4 ? 0.04 : 0)
                    return PdfOCREngine.OCRObservation(text: text,
                        rect: CGRect(x: footer ? 0.48 : 0.12, y: y, width: footer ? 0.10 : 0.75, height: 0.02),
                        confidence: 1, sourceOrder: offset)
                }
                return .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", "", "", ""]))
        for page in book.pages.dropFirst() {
            XCTAssertEqual(page.nativeText, "")
            XCTAssertFalse(page.text.contains("Running header"))
            XCTAssertEqual(page.elements.map(\.kind), [.paragraph, .paragraph])
            XCTAssertEqual(page.elements[0].sourceSpans[0].sourceRange.location, 0)
            try assertExactMapping((page, page.elements))
        }
        let elements = book.semanticDocument.chapters.flatMap(\.elements)
        for index in 1..<4 {
            let first = try XCTUnwrap(elements.first { $0.sourcePageIndexes == [index] })
            XCTAssertEqual(first.leadingBoundary?.decision, .unresolved)
            XCTAssertTrue(first.leadingBoundary?.reasons.contains(.sourcePageBoundary) == true)
        }
    }

    private func candidates(_ texts: [String], extraGap: CGFloat = 0) -> [PdfSemanticLineCandidate] {
        texts.enumerated().map { index, text in candidate(text, index: index, extraGap: index >= 3 ? extraGap : 0) }
    }

    private func candidate(_ text: String, index: Int, x: CGFloat = 0.12, width: CGFloat = 0.75,
                           step: CGFloat = 0.025, extraGap: CGFloat = 0, role: PdfLayoutRole = .body,
                           lane: String = "source", block: Int = 0) -> PdfSemanticLineCandidate {
        .init(text: text, rect: CGRect(x: x, y: 0.1 + CGFloat(index) * step + extraGap, width: width, height: 0.02),
            fontSize: 12, role: role, lane: lane, blockID: block)
    }

    private func makePage(_ index: Int, _ text: String) -> PdfPageContent {
        .init(pageIndex: index, nativeText: text, text: text, extractionSource: .native, confidence: 1)
    }

    private func reconstruct(_ candidates: [PdfSemanticLineCandidate], separator: String = "\n") throws
        -> (page: PdfPageContent, elements: [PdfSemanticElement]) {
        let text = PdfTextCleaner.cleanPage(candidates.map(\.text).joined(separator: separator), configuration: .minimal)
        let page = makePage(0, text)
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal))
        return (page, PdfSemanticParagraphReconstructor.elements(page: page, evidence: evidence))
    }

    private func assertExactMapping(_ result: (page: PdfPageContent, elements: [PdfSemanticElement]),
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        for element in result.elements {
            for span in element.sourceSpans {
                XCTAssertEqual(try span.sourceText(in: result.page), try span.outputRange.substring(in: element.text), file: file, line: line)
            }
        }
    }
}
