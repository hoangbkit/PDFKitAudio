import CoreGraphics
import CoreText
import Foundation
import PDFKitAudio

enum DemoSample: String, CaseIterable, Identifiable {
    case bundled = "Bundled PDF"
    case paragraphs = "Wraps & Paragraphs"
    case chapterOpening = "Wide Chapter Heading"
    case contextualParagraphs = "Short & Uncertain Paragraphs"
    case pages = "Across Two Pages"
    case readingMargins = "Paragraphs & Page Numbers"
    case columns = "Two Columns"
    case structures = "Lists & Uncertain Content"
    case sections = "Pages 25–26"
    case typedGallery = "Typed Content Gallery"
    var id: String { rawValue }
    var description: String {
        switch self {
        case .bundled: return "The existing sample, parsed using the current OCR and layout settings."
        case .paragraphs: return "Original PDF with physical wraps, inline font changes, paragraph spacing and indentation. Inspect actual decisions and compare Page Text with Read."
        case .chapterOpening: return "Original wide chapter title above ordinary prose. Compare Source with Read: the title should be a heading and the physical body wraps should form one paragraph."
        case .contextualParagraphs: return "A two-line introduction uses body spacing from the following page. Middle-page prose stays readable beside uncertain content; inspect boundaries separately from content type."
        case .pages: return "Original two-page PDF with prose near the first page bottom and the next page top. Inspect whether the parser supports the join, and all contributing pages."
        case .readingMargins: return "Body prose interrupted by labeled page numbers. Compare Included and Skipped, inspect the contributing pages, then include headers and footers to see the reading order change."
        case .columns: return "Original two-column PDF. Try Layout Always and inspect accepted order and continuation reasons; a column transition is not automatically a supported join."
        case .structures: return "Original PDF with a list, code-like lines and a small text table. Uncertain content should remain visible; these examples do not imply confident role detection."
        case .sections: return "Optional 27-page fixture. Inspect the pages 25–26 boundary between synthetic navigation sections for missing, duplicated or split content."
        case .typedGallery: return "Manually authored public Swift elements, not a parser result. Demonstrates every supported renderer/export kind. No PDF or source spans are fabricated."
        }
    }
}

/// Small, original fixtures generated locally. No downloads or binary resources.
enum DemoSamples {
    private struct Line {
        let text: String
        let x: CGFloat
        let top: CGFloat
        var size: CGFloat = 13
        var emphasis: Bool = false
    }

    static func url(for sample: DemoSample) throws -> URL {
        if sample == .bundled {
            guard let url = Bundle.main.url(forResource: "sample", withExtension: "pdf") else {
                throw SampleError.missingBundledPDF
            }
            return url
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PDFKitAudioDemoSamples", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Never overwrite a fixture still being read by a cancelled import/PDFView.
        let url = directory.appendingPathComponent(UUID().uuidString + ".pdf")
        try writePDF(pages: lines(for: sample), title: sample.rawValue, to: url)
        return url
    }

    private static func lines(for sample: DemoSample) -> [[Line]] {
        switch sample {
        case .chapterOpening:
            return [[Line(text: "Chapter 2. Understanding Reliable Document Structure", x: 48, top: 50, size: 20)]
                + body(["As software grows, a team gains more choices about how to organize its work.",
                        "Those choices should be described in a way that preserves the author's meaning.",
                        "An ordinary paragraph can contain several sentences without changing its structure.",
                        "Each physical line follows the same margin and the same familiar reading rhythm.",
                        "The final line may be shorter because it finishes the thought."], top: 150, x: 48, size: 12)]
        case .contextualParagraphs:
            return [
                [Line(text: "Small services", x: 48, top: 50, size: 22)]
                    + body(["Small independent services work together to deliver useful behavior and",
                            "keep their responsibilities clear while preserving the complete discussion."],
                           top: 150, x: 48, size: 12),
                [Line(text: "// Unclassified opening material", x: 48, top: 50, size: 12)]
                    + body(["An ordinary body paragraph establishes the document's reading rhythm.",
                            "Its physical lines use consistent spacing and familiar body typography.",
                            "The final line completes the discussion with enough context for readers."],
                           top: 150, x: 48, size: 12)
                    + body(["This is a complete one-line paragraph in the middle of the page."],
                           top: 260, x: 48, size: 12)
                    + [Line(text: "// Unclassified closing material", x: 48, top: 320, size: 12)]
            ]
        case .paragraphs:
            return [[
                Line(text: "Physical wraps, logical paragraphs", x: 48, top: 50, size: 22),
                Line(text: "This ordinary physical line establishes the body profile.", x: 48, top: 120),
                Line(text: "Another line has emphasized words within the same paragraph.", x: 48, top: 140, emphasis: true),
                Line(text: "A final line completes the first paragraph.", x: 48, top: 160),
                Line(text: "A genuine paragraph begins after additional vertical space.", x: 48, top: 205),
                Line(text: "Its second line continues at the normal physical spacing.", x: 48, top: 225),
                Line(text: "Its last line ends here.", x: 48, top: 245),
                Line(text: "An indented paragraph starts at a different first-line margin.", x: 72, top: 290),
                Line(text: "The continuation returns to the regular margin of the body.", x: 48, top: 310),
                Line(text: "There is no speech-size limit on a semantic paragraph.", x: 48, top: 330)
            ]]
        case .pages:
            return [
                body(["Larger documents require careful reading order.",
                      "Every physical line preserves the source wording.",
                      "This ordinary prose explains why the program should continue"], top: 592, x: 48),
                body(["to work correctly while preserving sentence continuity.",
                      "The following line still belongs to this paragraph.",
                      "All contributing source ranges remain available."], top: 80, x: 110)
            ]
        case .readingMargins:
            return [
                body(["Larger documents require careful reading order.",
                      "Every physical line preserves the source wording.",
                      "This ordinary prose explains why the program should continue"], top: 592, x: 48)
                    + [Line(text: "Page 24", x: 290, top: 752)],
                [Line(text: "Page 25", x: 290, top: 24)]
                    + body(["to work correctly while preserving sentence continuity.",
                            "The following line still belongs to this paragraph.",
                            "All contributing source ranges remain available."], top: 80, x: 110)
            ]
        case .columns:
            let left = ["The left column establishes a body profile.", "Its lines follow a regular physical rhythm.",
                        "Each line carries meaningful source words.", "Reading order travels down this column.",
                        "A sentence ending alone cannot split prose.", "Layout confidence matters for continuation.",
                        "Sparse evidence should remain unresolved.", "The last line should continue directly into"]
            let right = ["the next column when the order is supported.", "An incoming line shares the body font size.",
                         "The reader can inspect the exact source text.", "Each span refers to a cleaned page interval.",
                         "The package does not create audio chunks.", "Applications own their reading scheduler.",
                         "Exports share the same immutable elements.", "This final line completes the passage."]
            return [body(left, top: 110, x: 40, step: 20, size: 11)
                    + body(right, top: 110, x: 330, step: 20, size: 11)]
        case .structures:
            return [[
                Line(text: "Preserve uncertain structure", x: 48, top: 50, size: 22),
                Line(text: "• First original list item", x: 48, top: 115),
                Line(text: "• Second item with an intentional continuation", x: 48, top: 140),
                Line(text: "  rather than an invented paragraph classification", x: 48, top: 160),
                Line(text: "let value = \"<literal markup>\"", x: 48, top: 230, size: 12),
                Line(text: "if value.isEmpty { return }", x: 48, top: 250, size: 12),
                Line(text: "Name                 Count", x: 48, top: 330, size: 12),
                Line(text: "Alpha                   12", x: 48, top: 350, size: 12),
                Line(text: "Beta                     7", x: 48, top: 370, size: 12),
                Line(text: "A short ambiguous fragment", x: 48, top: 460)
            ]]
        case .sections:
            return (0..<27).map { index in
                if index == 24 {
                    return body(["Section boundaries should not interrupt supported reading.",
                                 "The original source still establishes a body profile.",
                                 "This ordinary prose explains why the program should continue"], top: 592, x: 48)
                }
                if index == 25 {
                    return body(["to work correctly across the synthetic section boundary.",
                                 "The logical paragraph belongs to its starting section.",
                                 "The next section must not repeat any of this text."], top: 80, x: 110)
                }
                return body(["Source page \(index + 1) contains an original passage for navigation.",
                             "This numbered example supplies ordinary physical prose lines.",
                             "Its short conclusion ends here."], top: 240, x: 48)
            }
        case .bundled, .typedGallery: return []
        }
    }

    private static func body(_ texts: [String], top: CGFloat, x: CGFloat, step: CGFloat = 20,
                             size: CGFloat = 13) -> [Line] {
        texts.enumerated().map { Line(text: $0.element, x: x, top: top + CGFloat($0.offset) * step, size: size) }
    }

    private static func writePDF(pages: [[Line]], title: String, to url: URL) throws {
        var bounds = CGRect(x: 0, y: 0, width: 640, height: 800)
        let metadata = [kCGPDFContextTitle as String: title, kCGPDFContextAuthor as String: "PDFKitAudio original demo fixtures"]
        guard let context = CGContext(url as CFURL, mediaBox: &bounds, metadata as CFDictionary) else {
            throw SampleError.cannotCreatePDF
        }
        for lines in pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.textMatrix = .identity
            for line in lines {
                let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
                let text = NSMutableAttributedString(string: line.text,
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                if line.emphasis, let range = line.text.range(of: "emphasized words") {
                    let bold = CTFontCreateWithName("Helvetica-Bold" as CFString, line.size, nil)
                    text.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: bold,
                                      range: NSRange(range, in: line.text))
                }
                context.textPosition = CGPoint(x: line.x, y: bounds.height - line.top - line.size)
                CTLineDraw(CTLineCreateWithAttributedString(text as CFAttributedString), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    static func typedGallery() throws -> PdfBook {
        let contents: [PdfSemanticContent] = [
            .heading(level: 1, text: "Typed Content Gallery"),
            .paragraph(text: "These are manually authored Swift values. The parser did not infer these classifications, and this gallery has no fabricated source attribution."),
            .heading(level: 2, text: "Readable structure"),
            .listItem(marker: "1.", text: "A numbered item"),
            .listItem(marker: "2.", text: "A second item with\nan intentional line break"),
            .listItem(marker: "•", text: "A bullet item"),
            .code(language: "swift", text: "let options = PdfConversionOptions(\n    elementFilter: .only([.paragraph])\n)"),
            .table(text: "Element\tExport\nParagraph\tReadable prose\nUnknown\tPreserved text"),
            .formula(text: "energy = mass × speed²"),
            .poetry(text: "A physical line\nAn intentional pause\nA line kept whole"),
            .caption(text: "Caption: original illustrative content"),
            .footnote(text: "A separate note, configurable in export filters."),
            .pageHeader(text: "An illustrative running header"),
            .pageFooter(text: "An illustrative running footer"),
            .preservedContent(text: "Unknown structure\n  retains its spacing\n<literal text> & Unicode: Việt Nam")
        ]
        let elements = try contents.enumerated().map { index, content in
            try PdfSemanticElement(id: "gallery-\(index)", content: content,
                leadingBoundary: content.kind == .preservedContent
                    ? .init(decision: .unresolved, reasons: [.insufficientEvidence]) : nil)
        }
        let semantic = PdfSemanticChapter(id: "gallery", title: "Typed Content Gallery", order: 0, elements: elements)
        let chapter = PdfChapter(id: semantic.id, title: semantic.title, pageRange: 0...0, order: 0,
            plainText: semantic.toPlainText(), htmlPreview: semantic.toHTML(), elements: elements)
        return PdfBook(metadata: .init(title: semantic.title), chapters: [chapter], toc: [], cover: nil, fileURL: nil)
    }

    private enum SampleError: LocalizedError {
        case missingBundledPDF, cannotCreatePDF
        var errorDescription: String? {
            switch self {
            case .missingBundledPDF: return "The bundled sample PDF is missing."
            case .cannotCreatePDF: return "The demo could not create its original PDF fixture."
            }
        }
    }
}
