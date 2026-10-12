import Foundation
import PDFKit
import XCTest
@testable import PDFKitAudio

final class PdfSemanticConversionTests: XCTestCase {
    func testEveryKindHasExactDefaultAndFilteredOutputsInAllFormats() throws {
        let rows: [(PdfSemanticContent, String, String, String)] = [
            (.paragraph(text: "Body"), "Body", "Body", "<p>Body</p>"),
            (.heading(level: 2, text: "Heading"), "Heading", "## Heading", "<h2>Heading</h2>"),
            (.listItem(marker: "2)", text: "Item"), "2) Item", "2. Item", "<ol start=\"2\">\n<li>Item</li>\n</ol>"),
            (.code(language: "swift", text: "let x = 1"), "let x = 1", "```swift\nlet x = 1\n```", "<pre><code class=\"language-swift\">let x = 1</code></pre>"),
            (.poetry(text: "One\nTwo"), "One\nTwo", "```text\nOne\nTwo\n```", "<pre class=\"poetry\">One\nTwo</pre>"),
            (.table(text: "A\tB\n1\t2"), "A\tB\n1\t2", "```text\nA\tB\n1\t2\n```", "<pre class=\"table\">A\tB\n1\t2</pre>"),
            (.formula(text: "x = y"), "x = y", "```text\nx = y\n```", "<pre class=\"formula\">x = y</pre>"),
            (.caption(text: "Caption"), "Caption", "Caption", "<p class=\"caption\">Caption</p>"),
            (.footnote(text: "Note"), "Note", "Note", "<aside class=\"footnote\">Note</aside>"),
            (.pageHeader(text: "Header"), "Header", "Header", "<div class=\"page-header\">Header</div>"),
            (.pageFooter(text: "Footer"), "Footer", "Footer", "<div class=\"page-footer\">Footer</div>"),
            (.preservedContent(text: "Raw\ncontent"), "Raw\ncontent", "```text\nRaw\ncontent\n```", "<pre class=\"preserved-content\">Raw\ncontent</pre>")
        ]
        XCTAssertEqual(Set(rows.map { $0.0.kind }), Set(PdfElementKind.allCases))
        let all = try chapter(rows.map { try PdfSemanticElement(content: $0.0) })
        for row in rows {
            let single = try chapter([PdfSemanticElement(content: row.0)])
            XCTAssertEqual(single.toPlainText(), row.1)
            XCTAssertEqual(single.toMarkdown(), row.2)
            XCTAssertEqual(single.toHTML(), section(row.3))
            for filter in [PdfElementFilter.only([row.0.kind]), .excluding(Set(PdfElementKind.allCases).subtracting([row.0.kind]))] {
                let options = PdfConversionOptions(elementFilter: filter)
                XCTAssertEqual(all.toPlainText(options: options), row.1)
                XCTAssertEqual(all.toMarkdown(options: options), row.2)
                XCTAssertEqual(all.toHTML(options: options), section(row.3))
            }
        }
    }

    func testDefaultConversionKeepsParagraphsAndOmitsMetadataTitles() throws {
        let value = try chapter([PdfSemanticElement(content: .heading(level: 2, text: "Intro")),
                                 PdfSemanticElement(content: .paragraph(text: "First.")),
                                 PdfSemanticElement(content: .paragraph(text: "Second."))])
        XCTAssertEqual(value.toPlainText(), "Intro\n\nFirst.\n\nSecond.")
        XCTAssertEqual(value.toMarkdown(), "## Intro\n\nFirst.\n\nSecond.")
        XCTAssertEqual(value.toHTML(), section("<h2>Intro</h2>\n<p>First.</p>\n<p>Second.</p>"))
    }

    func testFilteringInterveningElementsNeverJoinsTwoParagraphs() throws {
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: "First.")),
                                 PdfSemanticElement(content: .heading(level: 1, text: "Break")),
                                 PdfSemanticElement(content: .footnote(text: "Note")),
                                 PdfSemanticElement(content: .paragraph(text: "Second."))])
        let options = PdfConversionOptions(elementFilter: .excluding([.heading, .footnote]))
        XCTAssertEqual(value.toPlainText(options: options), "First.\n\nSecond.")
        XCTAssertEqual(value.toMarkdown(options: options), "First.\n\nSecond.")
        XCTAssertEqual(value.toHTML(options: options), section("<p>First.</p>\n<p>Second.</p>"))
    }

    func testExcludedEquationDoesNotTurnRetainedParagraphsIntoOne() throws {
        let continuation = PdfSemanticBoundary(decision: .continues, reasons: [.textualContinuation])
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: "Before")),
                                 PdfSemanticElement(content: .formula(text: "x = y"), leadingBoundary: continuation),
                                 PdfSemanticElement(content: .paragraph(text: "After"), leadingBoundary: continuation)])
        XCTAssertEqual(value.toPlainText(), "Before\nx = y\nAfter")
        XCTAssertEqual(value.toPlainText(options: .init(elementFilter: .only([.paragraph]))), "Before\n\nAfter")
        XCTAssertEqual(value.elements[2].leadingBoundary?.decision, .continues)
    }

    func testUnresolvedFragmentsUseSourceBreaksFencesAndPreformattedHTML() throws {
        let boundary = PdfSemanticBoundary(decision: .unresolved, reasons: [.sourcePageBoundary])
        let value = try chapter([PdfSemanticElement(content: .preservedContent(text: "Half\nline")),
                                 PdfSemanticElement(content: .preservedContent(text: "Other"), leadingBoundary: boundary)])
        XCTAssertEqual(value.toPlainText(), "Half\nline\nOther")
        XCTAssertEqual(value.toMarkdown(), "```text\nHalf\nline\n```\n\n```text\nOther\n```")
        XCTAssertEqual(value.toHTML(), section("<pre class=\"preserved-content\">Half\nline</pre>\n<pre class=\"preserved-content\" data-boundary=\"unresolved\">Other</pre>"))
        XCTAssertEqual(value.toPlainText(options: .init(elementFilter: .only([.paragraph]))), "")
    }

    func testEmptyFiltersAndWhitespaceOnlyContentEmitNoContainersOrTitles() throws {
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: "Body")),
                                 PdfSemanticElement(content: .listItem(marker: nil, text: "  \n\t"))])
        for filter in [PdfElementFilter.only([]), .excluding(Set(PdfElementKind.allCases))] {
            let options = PdfConversionOptions(elementFilter: filter, includeChapterTitles: true)
            XCTAssertEqual(value.toPlainText(options: options), "")
            XCTAssertEqual(value.toMarkdown(options: options), "")
            XCTAssertEqual(value.toHTML(options: options), "")
            var styled = options
            styled.html.includesDefaultStyles = true
            XCTAssertEqual(value.toHTML(options: styled), "")
        }
        XCTAssertEqual(value.toHTML(), section("<p>Body</p>"))
        let empty = PdfSemanticChapter(id: "empty", title: "Empty", order: 0, elements: [])
        let full = PdfConversionOptions(includeChapterTitles: true, html: .init(format: .document))
        XCTAssertEqual(empty.toHTML(options: full), "<!doctype html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>Empty</title>\n</head>\n<body class=\"pdfkit-audio\">\n\n</body>\n</html>")
    }

    func testTitlesAreIndependentOfFiltersAndDuplicateHeadingsAreSuppressed() throws {
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: "Preface.")),
                                 PdfSemanticElement(content: .heading(level: 2, text: "INTRO"))], title: "  Intro  ")
        XCTAssertEqual(value.toPlainText(options: .init(includeChapterTitles: true)), "Preface.\n\nINTRO")
        let onlyBody = PdfConversionOptions(elementFilter: .only([.paragraph]), includeChapterTitles: true)
        XCTAssertEqual(value.toPlainText(options: onlyBody), "Intro\n\nPreface.")
        XCTAssertEqual(value.toMarkdown(options: onlyBody), "# Intro\n\nPreface.")
        XCTAssertEqual(value.toHTML(options: onlyBody), section("<h1>Intro</h1>\n<p>Preface.</p>"))
        XCTAssertEqual(value.toPlainText(options: .init(elementFilter: .only([.paragraph]))), "Preface.")
    }

    func testTitleAlreadyVisibleInPreservedSourceIsNotDuplicated() throws {
        let value = try chapter([PdfSemanticElement(content: .preservedContent(text: "Intro\nRaw source."))], title: "Intro")
        XCTAssertEqual(value.toPlainText(options: .init(includeChapterTitles: true)), "Intro\nRaw source.")
        XCTAssertEqual(value.toMarkdown(options: .init(includeChapterTitles: true)), "```text\nIntro\nRaw source.\n```")
    }

    func testDocumentKeepsArrayOrderAndOmitsEmptyFilteredSections() throws {
        let first = try chapter([PdfSemanticElement(content: .paragraph(text: "First"))], title: "One", order: 9)
        let middle = PdfSemanticChapter(id: "empty", title: "Empty", order: 1, elements: [])
        let last = try chapter([PdfSemanticElement(content: .paragraph(text: "Last"))], id: "last", title: "Two", order: 0)
        let value = PdfSemanticDocument(title: "Document", chapters: [first, middle, last])
        XCTAssertEqual(value.toPlainText(), "First\n\nLast")
        XCTAssertEqual(value.toMarkdown(options: .init(includeChapterTitles: true)), "# One\n\nFirst\n\n# Two\n\nLast")
        XCTAssertEqual(value.toHTML(), section("<p>First</p>") + "\n" + section("<p>Last</p>", id: "last"))
    }

    func testOrderedBulletAndLiteralMarkersKeepFlatListOrder() throws {
        let value = try chapter([PdfSemanticElement(content: .listItem(marker: "2)", text: "Two")),
                                 PdfSemanticElement(content: .listItem(marker: "4.", text: "Four")),
                                 PdfSemanticElement(content: .listItem(marker: "•", text: "Bullet")),
                                 PdfSemanticElement(content: .listItem(marker: "a)", text: "Letter"))])
        XCTAssertEqual(value.toPlainText(), "2) Two\n4. Four\n\n• Bullet\na) Letter")
        XCTAssertEqual(value.toMarkdown(), "2. Two\n4. Four\n\n- Bullet\n- a) Letter")
        XCTAssertEqual(value.toHTML(), section("<ol start=\"2\">\n<li>Two</li>\n<li value=\"4\">Four</li>\n</ol>\n<ul>\n<li>Bullet</li>\n<li>a) Letter</li>\n</ul>"))
    }

    func testRemovedBarriersKeepSeparateListContainersIncludingAcrossChapters() throws {
        let value = try chapter([PdfSemanticElement(content: .listItem(marker: nil, text: "One")),
                                 PdfSemanticElement(content: .heading(level: 1, text: "Barrier")),
                                 PdfSemanticElement(content: .listItem(marker: nil, text: "Two"))])
        let options = PdfConversionOptions(elementFilter: .only([.listItem]))
        XCTAssertEqual(value.toPlainText(options: options), "• One\n\n• Two")
        XCTAssertEqual(value.toMarkdown(options: options), "- One\n\n<!-- list boundary -->\n\n- Two")
        XCTAssertEqual(value.toHTML(options: options), section("<ul>\n<li>One</li>\n</ul>\n<ul>\n<li>Two</li>\n</ul>"))
        let other = try chapter([PdfSemanticElement(content: .listItem(marker: nil, text: "Three"))], id: "other")
        let document = PdfSemanticDocument(title: "Book", chapters: [value, other])
        XCTAssertEqual(document.toMarkdown(options: options), "- One\n\n<!-- list boundary -->\n\n- Two\n\n<!-- list boundary -->\n\n- Three")
    }

    func testListItemLineBreaksAndIndentationRemainInsideTheItem() throws {
        let value = try chapter([PdfSemanticElement(content: .listItem(marker: nil, text: "One\n  Two"))])
        XCTAssertEqual(value.toPlainText(), "• One\n  Two")
        XCTAssertEqual(value.toMarkdown(), "- One<br>\n  &#32;&#32;Two")
        XCTAssertEqual(value.toHTML(), section("<ul>\n<li>One<br>\n  Two</li>\n</ul>"))
    }

    func testMarkdownEscapesLiteralMarkupAndBlockIntroducers() throws {
        let source = "1. item\n    # title\n- bullet\n> quote\n<hr>\n&copy;\n**bold** [link](url) ~strike~ |cell|"
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: source))])
        XCTAssertEqual(value.toPlainText(), source)
        XCTAssertEqual(value.toMarkdown(), "1\\. item<br>\n&#32;&#32;&#32;&#32;\\# title<br>\n\\- bullet<br>\n\\> quote<br>\n\\<hr\\><br>\n\\&copy;<br>\n\\*\\*bold\\*\\* \\[link\\](url) \\~strike\\~ \\|cell\\|")
    }

    func testCodeFencesCannotBeClosedBySourceAndLanguageHintsAreStrict() throws {
        let source = "let x = `value`\n```\n</code><script>bad</script>"
        let value = try chapter([PdfSemanticElement(content: .code(language: "swift", text: source))])
        XCTAssertEqual(value.toMarkdown(), "````swift\n" + source + "\n````")
        XCTAssertEqual(value.toHTML(), section("<pre><code class=\"language-swift\">let x = `value`\n```\n&lt;/code&gt;&lt;script&gt;bad&lt;/script&gt;</code></pre>"))
        for language in ["swift\n", "x\" onclick=\"bad", "```", String(repeating: "s", count: 65)] {
            let invalid = try chapter([PdfSemanticElement(content: .code(language: language, text: "x"))])
            XCTAssertEqual(invalid.toMarkdown(), "```\nx\n```")
            XCTAssertEqual(invalid.toHTML(), section("<pre><code>x</code></pre>"))
        }
    }

    func testHTMLTextAttributesAndDocumentTitleAreEscaped() throws {
        let source = "<script>alert('x')</script> & \"quoted\""
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: source))], id: "c\"<>&'", title: "<Title>")
        XCTAssertEqual(value.toHTML(), "<section data-chapter-id=\"c&quot;&lt;&gt;&amp;&#39;\">\n<p>&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; &quot;quoted&quot;</p>\n</section>")
        let full = value.toHTML(options: .init(includeChapterTitles: true, html: .init(format: .document)))
        XCTAssertTrue(full.contains("<title>&lt;Title&gt;</title>"))
        XCTAssertTrue(full.contains("<h1>&lt;Title&gt;</h1>"))
        XCTAssertFalse(full.contains("<script>"))
    }

    func testExplicitLineBreaksAndDeepHeadingsHaveDocumentedPresentation() throws {
        let value = try chapter([PdfSemanticElement(content: .heading(level: 9, text: "Title\nContinued")),
                                 PdfSemanticElement(content: .paragraph(text: "A\r\nB\rC"))])
        XCTAssertEqual(value.toPlainText(), "Title\nContinued\n\nA\r\nB\rC")
        XCTAssertEqual(value.toMarkdown(), "###### Title<br>Continued\n\nA<br>\nB<br>\nC")
        XCTAssertEqual(value.toHTML(), section("<h6 data-heading-level=\"9\">Title<br>\nContinued</h6>\n<p>A<br>\nB<br>\nC</p>"))
    }

    func testHTMLStylesAreOptInAndScoped() throws {
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: "Body"))])
        XCTAssertFalse(value.toHTML().contains("<style>"))
        let styled = value.toHTML(options: .init(html: .init(includesDefaultStyles: true)))
        XCTAssertTrue(styled.hasPrefix("<style>\n.pdfkit-audio"))
        XCTAssertTrue(styled.contains("<div class=\"pdfkit-audio\">\n" + section("<p>Body</p>")))
        XCTAssertFalse(styled.contains("<script"))
    }

    func testOptionsRoundTripAndRepeatedConversionsLeaveSemanticValuesUnchanged() throws {
        let text = "Café 👩🏽‍💻 日本語 & <literal>"
        let range = try PdfTextRange(location: 0, length: text.utf16.count)
        let span = try PdfSourceSpan(pageIndex: 3, sourceRange: range, outputRange: range, extractionSource: .ocr)
        let element = try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: [span])
        let value = try chapter([element])
        let before = value
        let options = PdfConversionOptions(elementFilter: .only([.paragraph]), includeChapterTitles: true,
            html: .init(format: .document, includesDefaultStyles: true))
        XCTAssertEqual(try JSONDecoder().decode(PdfConversionOptions.self, from: JSONEncoder().encode(options)), options)
        for _ in 0..<3 {
            XCTAssertEqual(value.toPlainText(), text)
            XCTAssertEqual(value.toMarkdown(), "Café 👩🏽‍💻 日本語 \\& \\<literal\\>")
            _ = value.toHTML(options: options)
            _ = value.toPlainText(options: .init(elementFilter: .excluding([.paragraph])))
        }
        XCTAssertEqual(value, before)
        XCTAssertEqual(value.elements[0].sourceSpans, [span])
        XCTAssertEqual(value.elements[0].sourceSpans[0].outputRange.length, text.utf16.count)
        requireSendable(options)
    }

    func testLongParagraphRemainsOneElementAndOneHTMLParagraph() throws {
        let text = String(repeating: "word ", count: 2_000)
        let value = try chapter([PdfSemanticElement(content: .paragraph(text: text))])
        XCTAssertEqual(value.toPlainText(), text)
        XCTAssertEqual(value.toMarkdown(), text)
        XCTAssertEqual(value.toHTML(), section("<p>" + text + "</p>"))
        XCTAssertEqual(value.elements.count, 1)
    }

    func testBookAndLegacyChapterConveniencesUseSemanticAuthorityWithoutRewritingManualFields() throws {
        let elements = [try PdfSemanticElement(content: .paragraph(text: "Actual"))]
        let manual = PdfChapter(id: "c", title: "Meta", pageRange: 0...0, order: 0, plainText: "Manual value",
            htmlPreview: "<b>Manual preview</b>", elements: elements)
        let page = PdfPageContent(pageIndex: 0, nativeText: "Canonical", text: "Canonical", extractionSource: .native, confidence: 1)
        let book = PdfBook(metadata: .init(title: "Book", pageCount: 1), pages: [page], chapters: [manual], toc: [], cover: nil, fileURL: nil)
        XCTAssertEqual(book.toPlainText(), "Actual")
        XCTAssertEqual(book.toMarkdown(), manual.toMarkdown())
        XCTAssertEqual(book.toHTML(), manual.toHTML())
        XCTAssertEqual(book.allPlainText(separator: " / "), "Canonical")
        XCTAssertEqual(manual.plainText, "Manual value")
        XCTAssertEqual(manual.htmlPreview, "<b>Manual preview</b>")
    }

    func testPublicNativeParserStoresSemanticChapterTextAndPreviewWithStableNavigationID() throws {
        let paragraphs = [["This first physical line contains a complete sentence.",
                           "The next sentence starts here and continues with useful detail.",
                           "The final physical line completes this ordinary prose paragraph."],
                          ["Another paragraph begins with enough words to establish prose.",
                           "Its second physical line continues the same discussion naturally.",
                           "The last physical line finishes the second paragraph completely."]]
        let boxes = paragraphs.enumerated().flatMap { paragraph, texts in
            texts.enumerated().map { offset, text in
                TestLayoutTextBox("p\(paragraph)l\(offset)", text: text, x: 0.12,
                    y: 0.12 + CGFloat(paragraph) * 0.15 + CGFloat(offset) * 0.025,
                    width: 0.78, height: 0.022, fontSize: 12)
            }
        }
        let data = try TestPDFBuilder.layoutPDF(.init(name: "semantic-conversion", category: "simple", support: .supported,
            pages: [.init(boxes: boxes)], expectedMarkerOrder: [], notes: "Two complete converted paragraphs"))
        let expected = paragraphs.map { $0.joined(separator: " ") }.joined(separator: "\n\n")
        for mode in [PdfLayoutMode.auto, .always] {
            let book = try PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode), cleanup: .minimal,
                extractCoverImage: false)).parse(data: data)
            let chapter = try XCTUnwrap(book.chapters.first)
            XCTAssertEqual(chapter.plainText, expected)
            XCTAssertEqual(book.toPlainText(), expected)
            XCTAssertEqual(book.toMarkdown(), expected)
            XCTAssertEqual(chapter.id, PdfChapter(title: "Beginning", pageRange: 0...0, order: 0,
                plainText: book.pages[0].text, htmlPreview: "").id)
            XCTAssertEqual(book.allPlainText(), paragraphs.map { $0.joined(separator: "\n") }.joined(separator: "\n\n"))
            XCTAssertTrue(chapter.htmlPreview.hasPrefix("<!doctype html>"))
            XCTAssertTrue(chapter.htmlPreview.contains("<h1>Beginning</h1>"))
            XCTAssertTrue(chapter.htmlPreview.contains("<p>" + paragraphs[0].joined(separator: " ") + "</p>"))
            XCTAssertTrue(chapter.htmlPreview.contains("<p data-boundary=\"newParagraph\">" + paragraphs[1].joined(separator: " ") + "</p>"))
        }
    }

    func testPublicOCRGeometryAndLegacyLayoutEscapeUseTheSameConversionPolicies() throws {
        let lines = ["This ordinary physical line establishes the body profile.",
                     "Another line contains enough words for the same paragraph.",
                     "A final line completes the ordinary paragraph on this page."]
        let observations = lines.enumerated().map { index, text in
            PdfOCREngine.OCRObservation(text: text, rect: CGRect(x: 0.12, y: 0.12 + CGFloat(index) * 0.025, width: 0.75, height: 0.02),
                confidence: 1, sourceOrder: index)
        }
        let data = try TestPDFBuilder.digitalPDF(pages: [""])
        for mode in [PdfLayoutMode.auto, .always, .never] {
            let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal, extractCoverImage: false,
                layoutConfiguration: .init(mode: mode), ocrRecognizer: { _, _ in .init(text: lines.joined(separator: "\n"), confidence: 1, observations: observations) })
            let book = try parser.parse(data: data)
            let chapter = try XCTUnwrap(book.chapters.first)
            XCTAssertEqual(book.allPlainText(), lines.joined(separator: "\n"))
            if mode == .never {
                XCTAssertEqual(chapter.plainText, lines.joined(separator: "\n"))
                XCTAssertEqual(chapter.toMarkdown(), "```text\n" + lines.joined(separator: "\n") + "\n```")
                XCTAssertTrue(chapter.htmlPreview.contains("<pre class=\"preserved-content\" data-boundary=\"unresolved\">"))
            } else {
                XCTAssertEqual(chapter.plainText, lines.joined(separator: " "))
                XCTAssertEqual(chapter.toMarkdown(), lines.joined(separator: " "))
                XCTAssertTrue(chapter.htmlPreview.contains("<p>" + lines.joined(separator: " ") + "</p>"))
            }
        }
    }

    func testPublicOCRCrossPageParagraphReachesStoredTextAndAllConverters() throws {
        let sources = [["Larger documents require careful reading order.",
                        "Every physical line preserves the source wording.",
                        "This ordinary prose explains why the program should continue"],
                       ["to work correctly while preserving sentence continuity.",
                        "The following line still belongs to this paragraph.",
                        "All contributing source ranges remain available."]]
        let parser = PdfParser(ocrConfiguration: .init(mode: .always), cleanupConfiguration: .minimal,
            extractCoverImage: false, ocrRecognizer: { page, _ in
                let index = page.document?.index(for: page) ?? 0
                let texts = sources[index]
                let observations = texts.enumerated().map { offset, text in
                    PdfOCREngine.OCRObservation(text: text, rect: CGRect(x: index == 0 ? 0.08 : 0.20,
                        y: (index == 0 ? 0.74 : 0.12) + CGFloat(offset) * 0.025, width: 0.75, height: 0.02),
                        confidence: 1, sourceOrder: offset)
                }
                return .init(text: texts.joined(separator: "\n"), confidence: 1, observations: observations)
            })
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: ["", ""]))
        let expected = sources.flatMap { $0 }.joined(separator: " ")
        let chapter = try XCTUnwrap(book.chapters.first)
        XCTAssertEqual(chapter.plainText, expected)
        XCTAssertEqual(book.toPlainText(), expected)
        XCTAssertEqual(book.toMarkdown(), expected)
        XCTAssertEqual(chapter.elements.count, 1)
        XCTAssertEqual(chapter.elements[0].sourcePageIndexes, [0, 1])
        XCTAssertTrue(chapter.htmlPreview.contains("<p>" + expected + "</p>"))
        XCTAssertEqual(book.allPlainText(), sources.map { $0.joined(separator: "\n") }.joined(separator: "\n\n"))
        XCTAssertEqual(chapter.id, PdfChapter(title: "Beginning", pageRange: 0...1, order: 0,
            plainText: book.allPlainText(), htmlPreview: "").id)
    }

    func testSyntheticOwnershipCorrectsStoredTextAndQualityWithoutMovingNavigation() throws {
        let first = ["This first line establishes an ordinary prose profile.",
                     "A second physical line continues the same discussion.",
                     "The final sentence completes this earlier paragraph."]
        let ending = ["Larger documents require careful reading order.",
                      "Every physical line preserves the source wording.",
                      "This ordinary prose explains why the program should continue"]
        var pages = (0..<24).map { PdfPageContent(pageIndex: $0, nativeText: "Earlier page \($0).", text: "Earlier page \($0).", extractionSource: .native, confidence: 1) }
        pages.append(try semanticPage(24, first + ending, y: 0.62, gapAfterThree: 0.06))
        pages.append(try semanticPage(25, first + first, y: 0.12, gapAfterThree: 0.06, source: .ocr, confidence: 0.5))
        pages.append(try semanticPage(26, first, y: 0.12))
        let chapters = PdfChapterBuilder.build(toc: [], pages: pages)
        XCTAssertEqual(chapters.map(\.pageRange), [0...24, 25...26])
        let prefix = pages.prefix(24).map(\.text).joined(separator: "\n") + "\n" + first.joined(separator: " ")
        XCTAssertEqual(chapters[0].plainText, prefix + "\n\n" + (ending + first).joined(separator: " "))
        XCTAssertEqual(chapters[1].plainText, first.joined(separator: " ") + "\n" + first.joined(separator: " "))
        XCTAssertTrue(chapters[0].isOCRSourced)
        XCTAssertEqual(chapters[0].confidence, 25.5 / 26, accuracy: 0.000001)
        XCTAssertEqual(chapters[1].confidence, 0.75, accuracy: 0.000001)
        XCTAssertEqual(chapters[0].id, PdfChapter(title: "Beginning", pageRange: 0...24, order: 0,
            plainText: pages.prefix(25).map(\.text).joined(separator: "\n\n"), htmlPreview: "").id)
        let book = PdfBook(metadata: .init(title: "Book", pageCount: 27), pages: pages, chapters: chapters, toc: [], cover: nil, fileURL: nil)
        XCTAssertEqual(book.allPlainText(separator: " / "), pages.map(\.text).joined(separator: " / "))
        XCTAssertEqual(book.ocrPageCount, 1)
    }

    private func semanticPage(_ index: Int, _ texts: [String], y: CGFloat, gapAfterThree: CGFloat = 0,
                              source: PdfExtractionSource = .native, confidence: Double = 1) throws -> PdfPageContent {
        let text = texts.joined(separator: "\n")
        let original = PdfPageContent(pageIndex: index, nativeText: source == .native ? text : "", text: text,
            extractionSource: source, confidence: confidence)
        let candidates = texts.enumerated().map { offset, text in
            PdfSemanticLineCandidate(text: text, rect: CGRect(x: 0.12,
                y: y + CGFloat(offset) * 0.025 + (offset >= 3 ? gapAfterThree : 0), width: 0.75, height: 0.02),
                fontSize: 12, role: .body, blockID: 0)
        }
        let evidence = try XCTUnwrap(PdfSemanticPageEvidence.capture(text: text, candidates: candidates, cleanup: .minimal))
        let result = PdfSemanticParagraphReconstructor.reconstruct(page: original, evidence: evidence)
        return .init(pageIndex: index, nativeText: original.nativeText, text: text, extractionSource: source, confidence: confidence,
            elements: result.elements, continuityEdges: result.edges)
    }

    private func chapter(_ elements: [PdfSemanticElement], id: String = "c", title: String = "Meta", order: Int = 0) throws -> PdfSemanticChapter {
        .init(id: id, title: title, order: order, elements: elements)
    }

    private func section(_ body: String, id: String = "c") -> String { "<section data-chapter-id=\"\(id)\">\n\(body)\n</section>" }
    private func requireSendable<T: Sendable>(_ value: T) {}
}
