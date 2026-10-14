import Foundation

/// Only scalar edge facts survive page reconstruction; no layout graph or text.
struct PdfSemanticProseEdge: Sendable {
    let elementID: String
    let hasReliableProfile: Bool
    let atMargin: Bool
    let paragraphIndent: Bool
    let unexplainedIndent: Bool
    let fullLine: Bool
    let nearFullLine: Bool
    let ordinaryHeight: Bool
    let fontSize: Double?
    let rightToLeft: Bool
    let y: Double
    let explicitBreak: Bool
    let discretionaryHyphen: Bool
}

struct PdfSemanticPageEdges: Sendable {
    let first: PdfSemanticProseEdge?
    let last: PdfSemanticProseEdge?
}

struct PdfSemanticPageResult {
    let elements: [PdfSemanticElement]
    let edges: PdfSemanticPageEdges?
    var diagnostics: [PdfSemanticDiagnostic] = []
    var bodyFlow = PdfSemanticBodyFlow()
}

/// Parser-owned proof, independent of public element kinds and reading policy.
/// Only compact identities, boundaries and scalar edge facts outlive evidence.
struct PdfSemanticBodyFlow: Sendable {
    struct Connection: Sendable {
        let previousID: String
        let boundary: PdfSemanticBoundary
        let discretionaryHyphen: Bool
    }
    var runningMatterIDs: Set<String> = []
    var runningMatterEvidence: [String: PdfReadingEvidence] = [:]
    var first: PdfSemanticProseEdge?
    var last: PdfSemanticProseEdge?
    var connections: [String: Connection] = [:]
}

enum PdfSemanticContinuity {
    static func boundary(previous: PdfSemanticProseEdge?, next: PdfSemanticProseEdge?,
                         previousText: String, nextText: String, reasons: [PdfBoundaryReason]) -> PdfSemanticBoundary {
        guard let previous, let next,
              previous.hasReliableProfile, next.hasReliableProfile,
              previous.ordinaryHeight, next.ordinaryHeight,
              previous.rightToLeft == next.rightToLeft else {
            return .init(decision: .unresolved, reasons: reasons + [.insufficientEvidence])
        }
        if let a = previous.fontSize, let b = next.fontSize,
           min(a, b) <= 0 || max(a, b) / min(a, b) > 1.15 {
            return .init(decision: .unresolved, reasons: reasons + [.style])
        }
        let hyphen = previous.discretionaryHyphen || PdfSemanticTextJoiner.continuationHyphen(previousText)
        if next.paragraphIndent {
            return .init(decision: hyphen ? .unresolved : .newParagraph,
                reasons: reasons + (hyphen ? [.indentation, .textualContinuation] : [.indentation]))
        }
        if next.explicitBreak {
            return .init(decision: .unresolved, reasons: reasons + [.explicitParagraph, .insufficientEvidence])
        }
        guard previous.atMargin || previous.paragraphIndent,
              next.atMargin, !next.unexplainedIndent else {
            return .init(decision: .unresolved, reasons: reasons + [.indentation, .insufficientEvidence])
        }
        guard previous.fullLine else {
            if !hyphen, endsSentence(previousText) {
                return .init(decision: .newParagraph, reasons: reasons + [.lineExtent])
            }
            if previous.nearFullLine, supportsTextualContinuation(previousText, nextText) {
                return .init(decision: .continues,
                    reasons: reasons + [.lineExtent, .physicalLineWrap, .textualContinuation])
            }
            return .init(decision: .unresolved, reasons: reasons + [.lineExtent, .insufficientEvidence])
        }
        // Fullness, independent local profiles and a margin return establish a
        // wrap. A period/uppercase start neither prevents nor establishes it.
        return .init(decision: .continues, reasons: reasons + [.lineExtent, .physicalLineWrap]
            + (hyphen ? [.textualContinuation] : []))
    }

    /// These cues strengthen otherwise compatible layout; they never authorize
    /// a join across a structural barrier, explicit blank, indent or bad order.
    static func supportsTextualContinuation(_ previous: String, _ next: String) -> Bool {
        let left = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = left.last, last.isLetter || last.isNumber else { return false }
        let opening = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'‘“«([{「『"))
        return next.trimmingCharacters(in: opening).first?.isLowercase == true
    }

    static func endsCleanSentence(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”»)]}"))
        return endsSentence(value) && !value.hasSuffix("..") && !value.hasSuffix("…")
    }

    static func endsSentence(_ text: String) -> Bool {
        let stripped = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”»)]}"))
        guard let last = stripped.last, ".!?…。！？".contains(last) else { return false }
        if stripped.range(of: #"(?i)\b(?:mr|mrs|ms|dr|prof|sr|jr|vs|etc|e\.g|i\.e)\.$"#, options: .regularExpression) != nil { return false }
        if stripped.range(of: #"(?:\b[A-Za-z]\.)+$"#, options: .regularExpression) != nil { return false }
        return true
    }
}

enum PdfSemanticTextJoiner {
    static func continuationHyphen(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return "-‐‑\u{00AD}".contains(last)
    }

    static func separator(_ left: String, _ right: String) -> String {
        guard let last = left.last, let first = right.first else { return "" }
        if last.isWhitespace || first.isWhitespace { return "" }
        if continuationHyphen(left), first.isLetter,
           left.dropLast().last?.isLetter == true { return "" }
        func cjk(_ character: Character) -> Bool {
            character.unicodeScalars.contains { (0x2E80...0x9FFF).contains($0.value)
                || (0xF900...0xFAFF).contains($0.value) }
        }
        if cjk(last) && cjk(first) || "。！？、，".contains(last) && cjk(first) { return "" }
        return " "
    }

    static func join(_ left: PdfSemanticElement, _ right: PdfSemanticElement,
                     reasons: [PdfBoundaryReason], discretionaryJoin: Bool = false) throws -> PdfSemanticElement {
        var prefix = left.text
        if prefix.hasSuffix("\u{00AD}"), prefix.dropLast().last?.isLetter == true,
           right.text.first?.isLetter == true { prefix.removeLast() }
        let prefixLength = prefix.utf16.count
        let wordJoin = discretionaryJoin && prefix.last?.isLetter == true && right.text.first?.isLetter == true
        let gap = prefixLength < left.text.utf16.count || wordJoin ? "" : separator(prefix, right.text)
        let offset = prefixLength + gap.utf16.count
        let leftSpans = try left.sourceSpans.map { span -> PdfSourceSpan in
            let location = min(span.outputRange.location, prefixLength)
            let length = max(0, min(span.outputRange.upperBound, prefixLength) - location)
            return try PdfSourceSpan(pageIndex: span.pageIndex, sourceRange: span.sourceRange,
                outputRange: PdfTextRange(location: location, length: length), extractionSource: span.extractionSource)
        }
        let rightSpans = try right.sourceSpans.map { span in
            try PdfSourceSpan(pageIndex: span.pageIndex, sourceRange: span.sourceRange,
                outputRange: PdfTextRange(location: span.outputRange.location + offset, length: span.outputRange.length),
                extractionSource: span.extractionSource)
        }
        let leftContinuations = try left.continuations.map {
            try PdfSemanticContinuation(outputOffset: min($0.outputOffset, prefixLength), reasons: $0.reasons)
        }
        let transition = try PdfSemanticContinuation(outputOffset: offset, reasons: reasons)
        let rightContinuations = try right.continuations.map {
            try PdfSemanticContinuation(outputOffset: $0.outputOffset + offset, reasons: $0.reasons)
        }
        return try PdfSemanticElement(content: .paragraph(text: prefix + gap + right.text),
            sourceSpans: leftSpans + rightSpans, leadingBoundary: left.leadingBoundary,
            continuations: leftContinuations + [transition] + rightContinuations)
    }
}
