import Foundation

public extension PdfSemanticChapter {
    func toPlainText(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: [self], format: .plainText, options: options)
    }

    func toMarkdown(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: [self], format: .markdown, options: options)
    }

    func toHTML(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: [self], format: .html, options: options)
    }
}

public extension PdfSemanticDocument {
    func toPlainText(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: chapters, format: .plainText, options: options)
    }

    func toMarkdown(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: chapters, format: .markdown, options: options)
    }

    func toHTML(options: PdfConversionOptions = .init()) -> String {
        PdfSemanticConverter.convert(title: title, chapters: chapters, format: .html, options: options)
    }
}

public extension PdfChapter {
    func toPlainText(options: PdfConversionOptions = .init()) -> String { semanticContent.toPlainText(options: options) }
    func toMarkdown(options: PdfConversionOptions = .init()) -> String { semanticContent.toMarkdown(options: options) }
    func toHTML(options: PdfConversionOptions = .init()) -> String { semanticContent.toHTML(options: options) }
}

public extension PdfBook {
    /// Semantic conversion. `allPlainText(separator:)` remains canonical page text.
    func toPlainText(options: PdfConversionOptions = .init()) -> String { semanticDocument.toPlainText(options: options) }
    func toMarkdown(options: PdfConversionOptions = .init()) -> String { semanticDocument.toMarkdown(options: options) }
    func toHTML(options: PdfConversionOptions = .init()) -> String { semanticDocument.toHTML(options: options) }
}
