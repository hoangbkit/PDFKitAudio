import Foundation

/// One filtered traversal for all formats. Rendering never reparses prose or
/// mutates semantic text, classifications, identities, joins or source spans.
enum PdfSemanticConverter {
    enum Format { case plainText, markdown, html }

    private enum Block {
        case title(String)
        case element(PdfSemanticElement)
        case list([PdfSemanticElement], ordered: Bool)

        var firstElement: PdfSemanticElement? {
            switch self {
            case .title: return nil
            case let .element(element): return element
            case let .list(items, _): return items.first
            }
        }

        var lastElement: PdfSemanticElement? {
            switch self {
            case .title: return nil
            case let .element(element): return element
            case let .list(items, _): return items.last
            }
        }
    }

    private struct Section {
        let id: String
        let blocks: [Block]
    }

    private enum Marker {
        case ordered(Int)
        case bullet
        case literal(String)

        var isOrdered: Bool {
            if case .ordered = self { return true }
            return false
        }
    }

    static func convert(title: String, chapters: [PdfSemanticChapter], format: Format,
                        options: PdfConversionOptions) -> String {
        let sections = traversal(chapters, options: options)
        switch format {
        case .plainText:
            return sections.map { section in
                var result = ""
                for (index, block) in section.blocks.enumerated() {
                    if index > 0 { result += plainSeparator(section.blocks[index - 1], block) }
                    result += plain(block)
                }
                return result
            }.joined(separator: "\n\n")
        case .markdown:
            let blocks = sections.flatMap(\.blocks)
            var result = ""
            for (index, block) in blocks.enumerated() {
                if index > 0 {
                    if case let .list(_, leftOrdered) = blocks[index - 1], case let .list(_, rightOrdered) = block,
                       leftOrdered == rightOrdered {
                        // CommonMark otherwise joins lists across empty gaps.
                        result += "\n\n<!-- list boundary -->\n\n"
                    } else { result += "\n\n" }
                }
                result += markdown(block)
            }
            return result
        case .html:
            let body = sections.map {
                "<section data-chapter-id=\"\(escapeHTML($0.id))\">\n"
                    + $0.blocks.map(html).joined(separator: "\n") + "\n</section>"
            }.joined(separator: "\n")
            return htmlEnvelope(body, title: title, options: options.html)
        }
    }

    private static func traversal(_ chapters: [PdfSemanticChapter], options: PdfConversionOptions) -> [Section] {
        chapters.compactMap { chapter in
            var blocks: [Block] = []
            var items: [PdfSemanticElement] = []
            var ordered = false
            var retained: [PdfSemanticElement] = []
            func flushList() {
                if !items.isEmpty { blocks.append(.list(items, ordered: ordered)); items.removeAll() }
            }
            for element in chapter.elements {
                guard options.elementFilter.includes(element.kind),
                      !element.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    // Removed content remains a barrier between list containers.
                    flushList()
                    continue
                }
                retained.append(element)
                if case let .listItem(marker, _) = element.content {
                    let nextOrdered = classify(marker).isOrdered
                    if !items.isEmpty, ordered != nextOrdered { flushList() }
                    ordered = nextOrdered
                    items.append(element)
                } else {
                    flushList()
                    blocks.append(.element(element))
                }
            }
            flushList()
            guard !blocks.isEmpty else { return nil }
            let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if options.includeChapterTitles, !title.isEmpty, !containsTitle(title, retained: retained) {
                blocks.insert(.title(title), at: 0)
            }
            return Section(id: chapter.id, blocks: blocks)
        }
    }

    private static func containsTitle(_ title: String, retained: [PdfSemanticElement]) -> Bool {
        func key(_ value: String) -> String { value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        let expected = key(title)
        if retained.contains(where: { $0.kind == .heading && key($0.text) == expected }) { return true }
        // Suppress only generated metadata; do not classify or strip source text.
        if let first = retained.first, first.kind == .preservedContent,
           let line = first.text.split(whereSeparator: \.isNewline).first {
            return key(String(line)) == expected
        }
        return false
    }

    private static func plainSeparator(_ previous: Block, _ next: Block) -> String {
        guard let a = previous.lastElement, let b = next.firstElement else { return "\n\n" }
        // Distinct typed paragraphs remain distinct even after filtering.
        if a.kind == .paragraph && b.kind == .paragraph { return "\n\n" }
        switch b.leadingBoundary?.decision {
        case .newParagraph: return "\n\n"
        case .unresolved:
            // A supplied source blank line survives even when its semantic
            // significance is unresolved. This does not reclassify the element.
            return b.leadingBoundary?.reasons.contains(.explicitParagraph) == true ? "\n\n" : "\n"
        case .continues: return "\n"
        case nil: break
        }
        return a.kind == .preservedContent || b.kind == .preservedContent ? "\n" : "\n\n"
    }

    private static func plain(_ block: Block) -> String {
        switch block {
        case let .title(title): return title
        case let .element(element): return element.text
        case let .list(items, _):
            return items.map { item in
                guard case let .listItem(marker, text) = item.content else { return item.text }
                let prefix = marker?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (prefix?.isEmpty == false ? prefix! : "•") + " " + text
            }.joined(separator: "\n")
        }
    }

    private static func markdown(_ block: Block) -> String {
        switch block {
        case let .title(title): return "# " + markdownHeadingText(title)
        case let .list(items, _):
            return items.map { item in
                guard case let .listItem(marker, text) = item.content else { return markdownText(item.text) }
                let prefix: String
                let value: String
                switch classify(marker) {
                case let .ordered(number): prefix = "\(number)."; value = markdownText(text)
                case .bullet: prefix = "-"; value = markdownText(text)
                case let .literal(marker): prefix = "-"; value = markdownText(marker + " " + text)
                }
                let indent = String(repeating: " ", count: prefix.count + 1)
                return prefix + " " + value.replacingOccurrences(of: "\n", with: "\n" + indent)
            }.joined(separator: "\n")
        case let .element(element):
            switch element.content {
            case let .heading(level, text): return String(repeating: "#", count: min(6, level)) + " " + markdownHeadingText(text)
            case let .code(language, text): return fence(text, language: safeLanguage(language) ?? "")
            case let .poetry(text), let .table(text), let .formula(text), let .preservedContent(text):
                return fence(text, language: "text")
            default: return markdownText(element.text)
            }
        }
    }

    private static func html(_ block: Block) -> String {
        switch block {
        case let .title(title): return "<h1>\(htmlText(title))</h1>"
        case let .list(items, ordered):
            var expected = 1
            var opening = ordered ? "<ol>" : "<ul>"
            if ordered, case let .listItem(marker, _) = items[0].content, case let .ordered(number) = classify(marker) {
                expected = number
                if number != 1 { opening = "<ol start=\"\(number)\">" }
            }
            let rows = items.map { item -> String in
                guard case let .listItem(marker, text) = item.content else { return "" }
                var attributes = boundaryAttribute(item)
                var value = htmlText(text)
                switch classify(marker) {
                case let .ordered(number):
                    if number != expected { attributes += " value=\"\(number)\"" }
                    expected = number + 1
                case let .literal(marker): value = htmlText(marker) + " " + value
                case .bullet: break
                }
                return "<li\(attributes)>\(value)</li>"
            }.joined(separator: "\n")
            return opening + "\n" + rows + (ordered ? "\n</ol>" : "\n</ul>")
        case let .element(element):
            let boundary = boundaryAttribute(element)
            func text() -> String { htmlText(element.text) }
            switch element.content {
            case let .heading(level, _):
                let tag = "h\(min(6, level))"
                let original = level > 6 ? " data-heading-level=\"\(level)\"" : ""
                return "<\(tag)\(original)\(boundary)>\(text())</\(tag)>"
            case let .code(language, value):
                let hint = safeLanguage(language).map { " class=\"language-\($0)\"" } ?? ""
                return "<pre\(boundary)><code\(hint)>\(escapeHTML(value))</code></pre>"
            case .poetry, .table, .formula, .preservedContent:
                let name = element.kind == .preservedContent ? "preserved-content" : element.kind.rawValue
                // HTML ignores one newline immediately after a <pre> start tag.
                // Supply that optional authoring newline only when payload starts
                // with a line ending, preserving its first intentional break.
                let first = element.text.utf8.first
                let prefix = first == 10 || first == 13 ? "\n" : ""
                return "<pre class=\"\(name)\"\(boundary)>\(prefix)\(escapeHTML(element.text))</pre>"
            case .footnote: return "<aside class=\"footnote\"\(boundary)>\(text())</aside>"
            case .caption: return "<p class=\"caption\"\(boundary)>\(text())</p>"
            case .pageHeader: return "<div class=\"page-header\"\(boundary)>\(text())</div>"
            case .pageFooter: return "<div class=\"page-footer\"\(boundary)>\(text())</div>"
            case .paragraph: return "<p\(boundary)>\(text())</p>"
            case .listItem: return "<p\(boundary)>\(text())</p>" // Traversal groups every retained item.
            }
        }
    }

    private static func classify(_ marker: String?) -> Marker {
        guard let marker = marker?.trimmingCharacters(in: .whitespacesAndNewlines), !marker.isEmpty else { return .bullet }
        if marker.range(of: #"^[0-9]{1,9}[.)]$"#, options: .regularExpression) != nil,
           let number = Int(marker.dropLast()) { return .ordered(number) }
        if ["•", "◦", "▪", "▫", "‣", "⁃", "-", "*", "–", "—"].contains(marker) { return .bullet }
        return .literal(marker)
    }

    private static func boundaryAttribute(_ element: PdfSemanticElement) -> String {
        element.leadingBoundary.map { " data-boundary=\"\($0.decision.rawValue)\"" } ?? ""
    }

    private static func safeLanguage(_ value: String?) -> String? {
        guard let value, value.range(of: #"^[A-Za-z0-9_+.-]{1,64}\z"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    private static func fence(_ text: String, language: String) -> String {
        let text = normalizedLineEndings(text)
        var longest = 0, current = 0
        for character in text {
            if character == "`" { current += 1; longest = max(longest, current) } else { current = 0 }
        }
        let delimiter = String(repeating: "`", count: max(3, longest + 1))
        return delimiter + language + "\n" + text + (text.hasSuffix("\n") ? "" : "\n") + delimiter
    }

    private static func markdownText(_ text: String) -> String {
        normalizedLineEndings(text).components(separatedBy: "\n").map { line -> String in
            let leading = line.prefix { $0 == " " || $0 == "\t" }
            let prefix = leading.map { $0 == "\t" ? "&#9;" : "&#32;" }.joined()
            let body = String(line.dropFirst(leading.count))
            let numeric = body.range(of: #"^[0-9]{1,9}[.)](?=[ \t])"#, options: .regularExpression)
                .map { body.distance(from: body.startIndex, to: $0.upperBound) - 1 }
            var escaped = prefix
            for (index, character) in body.enumerated() {
                if "\\`*_{}[]<>&~|#".contains(character) || index == numeric
                    || index == 0 && (character == "-" || character == "+") { escaped += "\\" }
                escaped.append(character)
            }
            return escaped
        // Keep breaks inline: a standalone <br> at a paragraph's start can
        // become a CommonMark HTML block, disabling subsequent literal escapes.
        // One physical Markdown line also cannot acquire a setext underline.
        }.joined(separator: "<br>")
    }

    private static func markdownHeadingText(_ text: String) -> String {
        markdownText(text)
    }

    private static func normalizedLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func htmlText(_ text: String) -> String {
        escapeHTML(normalizedLineEndings(text)).replacingOccurrences(of: "\n", with: "<br>\n")
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func htmlEnvelope(_ body: String, title: String, options: PdfHTMLConversionOptions) -> String {
        switch options.format {
        case .fragment:
            guard !body.isEmpty else { return "" }
            if options.includesDefaultStyles {
                return "<style>\n\(defaultStyles)\n</style>\n<div class=\"pdfkit-audio\">\n\(body)\n</div>"
            }
            return body
        case .document:
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let titleTag = name.isEmpty ? "" : "\n<title>\(escapeHTML(name))</title>"
            let styles = options.includesDefaultStyles ? "\n<style>\n\(defaultStyles)\n</style>" : ""
            return "<!doctype html>\n<html>\n<head>\n<meta charset=\"utf-8\">\(titleTag)\(styles)\n</head>\n<body class=\"pdfkit-audio\">\n\(body)\n</body>\n</html>"
        }
    }

    private static let defaultStyles = """
    .pdfkit-audio{font-family:-apple-system,BlinkMacSystemFont,sans-serif;line-height:1.7;overflow-wrap:anywhere;}
    body.pdfkit-audio{padding:28px;max-width:800px;margin:auto;}
    .pdfkit-audio section{margin-bottom:2em;}
    .pdfkit-audio pre{white-space:pre-wrap;overflow-wrap:anywhere;}
    .pdfkit-audio .poetry,.pdfkit-audio .preserved-content{font:inherit;}
    .pdfkit-audio .footnote,.pdfkit-audio .caption,.pdfkit-audio .page-header,.pdfkit-audio .page-footer{font-size:.9em;}
    """
}
