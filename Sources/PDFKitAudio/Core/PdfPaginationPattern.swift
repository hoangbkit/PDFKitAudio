import Foundation

/// Shared parsing for retained classification and legacy cleanup adapters.
enum PdfPaginationPattern {
    struct Pattern {
        let number: Int
        let template: String
        let labeled: Bool
        let mixed: Bool
        let dashDecorated: Bool
        var isPurePagination: Bool { !mixed }
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(?:(page|p\.)\s+)?(?:[-–—]\s*)?([0-9]{1,6}|[ivxlcdm]{1,15})(?:\s*[-–—])?(?:\s*(/|of)\s*([0-9]{1,6}))?$"#,
        options: [.caseInsensitive])

    // Mixed running text requires an explicit separator, never a trailing year
    // in ordinary prose. Keep its first meaningful occurrence.
    private static let mixed = try! NSRegularExpression(pattern: #"^(.+?)[•·|—–-]\s*([0-9]{1,6}|[ivxlcdm]{1,15})$"#, options: [.caseInsensitive])

    private static func mixedPattern(_ text: String) -> Pattern? {
        guard let match = mixed.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let prefixRange = Range(match.range(at: 1), in: text),
              let tokenRange = Range(match.range(at: 2), in: text) else { return nil }
        let prefix = PdfDocumentTextSignature.normalize(String(text[prefixRange]))
        guard prefix.contains(where: \.isLetter) else { return nil }
        let token = String(text[tokenRange]).uppercased()
        let decimal = Int(token)
        guard let number = decimal ?? romanValue(token) else { return nil }
        return Pattern(number: number, template: "mixed:" + prefix + ":" + (decimal == nil ? "roman" : "decimal"),
            labeled: false, mixed: true, dashDecorated: false)
    }

    static func parse(_ text: String) -> Pattern? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf16.count <= 100 else { return nil }
        if let mixed = mixedPattern(text) { return mixed }
        guard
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
        return Pattern(number: number, template: template, labeled: !label.isEmpty, mixed: false, dashDecorated: text.first.map { "-–—".contains($0) } == true)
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

}
