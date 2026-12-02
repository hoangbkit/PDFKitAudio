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

    /// Amortized-linear paragraph accumulator for multi-page/column joins.
    /// Reference-backed so repeated appends mutate buffers in place without
    /// copy-on-write reallocation, re-validation, or re-hashing on each hop.
    final class Builder {
        private let initialElement: PdfSemanticElement
        private var text: String
        private var textUTF16Count: Int
        private var sourceSpans: [PdfSourceSpan]
        private var continuations: [PdfSemanticContinuation]
        private var hasJoined = false

        init(_ first: PdfSemanticElement) {
            self.initialElement = first
            self.text = first.text
            self.textUTF16Count = first.text.utf16.count
            self.sourceSpans = first.sourceSpans
            self.continuations = first.continuations
        }

        func append(
            _ right: PdfSemanticElement,
            reasons: [PdfBoundaryReason],
            discretionaryJoin: Bool = false
        ) throws {
            let stripsSoftHyphen = text.hasSuffix("\u{00AD}")
                && text.dropLast().last?.isLetter == true
                && right.text.first?.isLetter == true
            let prefixLength = stripsSoftHyphen ? textUTF16Count - 1 : textUTF16Count
            let lastCharacter = stripsSoftHyphen ? text.dropLast().last : text.last
            let wordJoin = discretionaryJoin && lastCharacter?.isLetter == true && right.text.first?.isLetter == true
            let gap = stripsSoftHyphen || wordJoin
                ? ""
                : PdfSemanticTextJoiner.separator(String(text.suffix(2)), right.text)
            let offset = prefixLength + gap.utf16.count

            // Prepare incoming spans/continuations before mutating self so a
            // failure leaves the accumulated paragraph unchanged.
            let rightSpans = try right.sourceSpans.map { span in
                try PdfSourceSpan(pageIndex: span.pageIndex, sourceRange: span.sourceRange,
                    outputRange: PdfTextRange(location: span.outputRange.location + offset, length: span.outputRange.length),
                    extractionSource: span.extractionSource)
            }
            let transition = try PdfSemanticContinuation(outputOffset: offset, reasons: reasons)
            let rightContinuations = try right.continuations.map {
                try PdfSemanticContinuation(outputOffset: $0.outputOffset + offset, reasons: $0.reasons)
            }

            if stripsSoftHyphen {
                text.removeLast()
                for index in sourceSpans.indices where sourceSpans[index].outputRange.upperBound > prefixLength {
                    let span = sourceSpans[index]
                    let location = min(span.outputRange.location, prefixLength)
                    let length = max(0, min(span.outputRange.upperBound, prefixLength) - location)
                    sourceSpans[index] = try PdfSourceSpan(pageIndex: span.pageIndex, sourceRange: span.sourceRange,
                        outputRange: PdfTextRange(location: location, length: length), extractionSource: span.extractionSource)
                }
                for index in continuations.indices where continuations[index].outputOffset > prefixLength {
                    continuations[index] = try PdfSemanticContinuation(
                        outputOffset: prefixLength, reasons: continuations[index].reasons)
                }
            }

            if !gap.isEmpty { text.append(gap) }
            text.append(right.text)
            textUTF16Count = offset + right.text.utf16.count
            sourceSpans.append(contentsOf: rightSpans)
            continuations.append(transition)
            continuations.append(contentsOf: rightContinuations)
            hasJoined = true
        }

        func build() throws -> PdfSemanticElement {
            guard hasJoined else { return initialElement }
            return try PdfSemanticElement(
                content: .paragraph(text: text),
                sourceSpans: sourceSpans,
                leadingBoundary: initialElement.leadingBoundary,
                continuations: continuations
            )
        }
    }

    static func join(_ left: PdfSemanticElement, _ right: PdfSemanticElement,
                     reasons: [PdfBoundaryReason], discretionaryJoin: Bool = false) throws -> PdfSemanticElement {
        let builder = Builder(left)
        try builder.append(right, reasons: reasons, discretionaryJoin: discretionaryJoin)
        return try builder.build()
    }
}
