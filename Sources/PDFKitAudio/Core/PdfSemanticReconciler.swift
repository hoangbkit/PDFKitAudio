import Foundation

/// One bounded pass over parser-owned provisional elements. Only frozen document
/// decisions may change content identity; this pass never learns from its output.
enum PdfSemanticReconciler {
    private struct Target {
        let lineIndex: Int
        let range: PdfTextRange
        let side: PdfSemanticPagination.Side
    }

    private struct Piece {
        var range: PdfTextRange
        let side: PdfSemanticPagination.Side?
    }

    static func reconcile(page: PdfPageContent, provisional: PdfSemanticPageResult,
                          evidence: PdfSemanticPageEvidence?,
                          confirmed: [Int: PdfSemanticPagination.Side],
                          confirmedEvidence: [Int: PdfReadingEvidence] = [:]) -> PdfSemanticPageResult {
        guard !confirmed.isEmpty else { return provisional }
        var diagnostics = provisional.diagnostics
        var reported = Set(diagnostics)
        func report(_ code: PdfSemanticDiagnosticCode, _ range: PdfTextRange? = nil) {
            let diagnostic = PdfSemanticDiagnostic(code: code, sourceRange: range)
            if reported.insert(diagnostic).inserted { diagnostics.append(diagnostic) }
        }
        guard let evidence else {
            report(.reconciliationRejectedMapping)
            return .init(elements: provisional.elements, edges: provisional.edges, diagnostics: diagnostics)
        }
        let actual = Dictionary(grouping: PdfSemanticPageEvidence.textLines(page.text), by: \.index)
        var targets: [Target] = []
        for index in confirmed.keys.sorted() {
            guard evidence.lines.indices.contains(index) else { report(.reconciliationRejectedMapping); continue }
            let line = evidence.lines[index]
            guard line.isAligned, let rect = line.rect, valid(rect),
                  actual[line.physicalIndex]?.count == 1, actual[line.physicalIndex]?.first?.range == line.range else {
                // A stale range must not be exposed as a valid cleaned-page range.
                report(.reconciliationRejectedMapping)
                continue
            }
            targets.append(.init(lineIndex: index, range: line.range, side: confirmed[index]!))
        }
        targets.sort { $0.range.location == $1.range.location ? $0.lineIndex < $1.lineIndex : $0.range.location < $1.range.location }
        var invalid: Set<Int> = []
        for index in targets.indices.dropFirst() where targets[index - 1].range.upperBound > targets[index].range.location {
            invalid.insert(index - 1); invalid.insert(index)
        }
        var owners = Array(repeating: Set<Int>(), count: targets.count)
        var byElement = Array(repeating: Set<Int>(), count: provisional.elements.count)
        // Inspect source spans for every element kind. Binary search avoids an
        // element-by-line Cartesian scan; ownership must be unique before edits.
        for (elementIndex, element) in provisional.elements.enumerated() {
            for span in element.sourceSpans where span.pageIndex == page.pageIndex && span.sourceRange.length > 0 {
                var lower = 0, upper = targets.count
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if targets[middle].range.upperBound <= span.sourceRange.location { lower = middle + 1 }
                    else { upper = middle }
                }
                while lower < targets.count && targets[lower].range.location < span.sourceRange.upperBound {
                    owners[lower].insert(elementIndex)
                    byElement[elementIndex].insert(lower)
                    lower += 1
                }
            }
        }
        for index in targets.indices where invalid.contains(index) || owners[index].count != 1 {
            invalid.insert(index)
            report(.reconciliationRejectedMapping, targets[index].range)
        }
        var output: [PdfSemanticElement] = []
        var acceptedIndexes: Set<Int> = []
        var acceptedEvidence: [Int: PdfReadingEvidence] = [:]
        for (index, element) in provisional.elements.enumerated() {
            let relevant = byElement[index].sorted()
            let usable = relevant.filter { !invalid.contains($0) }
            guard !usable.isEmpty else { output.append(element); continue }
            let protected = usable.filter {
                protects(element, line: evidence.lines[targets[$0].lineIndex],
                    sourceText: (try? targets[$0].range.substring(in: page.text)) ?? "")
            }
            for target in protected { report(.reconciliationProtectedStructure, targets[target].range) }
            let accepted = usable.filter { !protected.contains($0) }
            guard !accepted.isEmpty else { output.append(element); continue }
            do {
                // Atomic per element: malformed or many-to-one maps keep the
                // original text/type/ID and cannot partially corrupt attribution.
                try validate(element, page: page)
                let mapped = try accepted.map { target -> Piece in
                    Piece(range: try outputRange(for: targets[target].range, in: element), side: targets[target].side)
                }.sorted { $0.range.location < $1.range.location }
                let pieces = try partition(element.text, targets: mapped)
                let replacements = try pieces.enumerated().map { offset, piece -> PdfSemanticElement in
                    let text = try piece.range.substring(in: element.text)
                    let content: PdfSemanticContent
                    if let side = piece.side { content = side.content(text) }
                    else { content = residualContent(element.content, text: text, atStart: piece.range.location == 0) }
                    let boundary: PdfSemanticBoundary? = offset == 0 && piece.side == nil
                        ? element.leadingBoundary : structuralBoundary
                    let spans = try clippedSpans(element.sourceSpans, to: piece.range)
                    let firstTextOffset = piece.range.location + text.prefix(while: \.isWhitespace).utf16.count
                    let continuations = try element.continuations.compactMap { continuation -> PdfSemanticContinuation? in
                        guard piece.side == nil, continuation.outputOffset > firstTextOffset,
                              continuation.outputOffset < piece.range.upperBound else { return nil }
                        return try .init(outputOffset: continuation.outputOffset - piece.range.location, reasons: continuation.reasons)
                    }
                    return try replacing(element, content: content, spans: spans, boundary: boundary, continuations: continuations)
                }
                guard replacements.map(\.text).joined() == element.text else { throw PdfSemanticError.invalidTextRange }
                let base = output.count
                output.append(contentsOf: replacements)
                var nextTarget = 0
                for (offset, piece) in pieces.enumerated() where piece.side != nil {
                    acceptedIndexes.insert(base + offset)
                    // Validated spans are monotonic in source and output, so
                    // partition retains the sorted target order even when it
                    // attaches surrounding whitespace. No text search is needed.
                    acceptedEvidence[base + offset] = confirmedEvidence[targets[accepted[nextTarget]].lineIndex]
                        ?? .confirmedRunningMatter
                    nextTarget += 1
                }
                for target in accepted {
                    report(.reconciliationConfirmedRunningMatter, targets[target].range)
                    if replacements.count > 1 { report(.reconciliationSplit, targets[target].range) }
                }
            } catch {
                output.append(element)
                for target in accepted { report(.reconciliationRejectedMapping, targets[target].range) }
            }
        }
        // Splitting invalidates a continuation across the removed body adjacency.
        // Normalize the next outer boundary once; never join across running matter
        // here. Eligible body-flow joins are a separate pass.
        var finalized: [PdfSemanticElement] = []
        for (index, element) in output.enumerated() {
            if index > 0, acceptedIndexes.contains(index - 1),
               let adjusted = try? replacing(element, content: element.content, spans: element.sourceSpans,
                    boundary: structuralBoundary, continuations: element.continuations.filter {
                        $0.outputOffset > element.text.prefix(while: \.isWhitespace).utf16.count
                    }) {
                finalized.append(adjusted)
            } else { finalized.append(element) }
        }
        func retainedEdge(_ edge: PdfSemanticProseEdge?, element: PdfSemanticElement?) -> PdfSemanticProseEdge? {
            guard let edge, let element, element.kind == .paragraph, element.id == edge.elementID else { return nil }
            return edge
        }
        let edges = provisional.edges.map {
            PdfSemanticPageEdges(first: retainedEdge($0.first, element: finalized.first),
                last: retainedEdge($0.last, element: finalized.last))
        }
        var result = PdfSemanticPageResult(elements: finalized, edges: edges, diagnostics: diagnostics)
        result.bodyFlow.runningMatterIDs = Set(acceptedIndexes.map { finalized[$0].id })
        for index in acceptedIndexes {
            result.bodyFlow.runningMatterEvidence[finalized[index].id] = acceptedEvidence[index] ?? .confirmedRunningMatter
        }
        return result
    }

    private static let structuralBoundary = PdfSemanticBoundary(decision: .newParagraph, reasons: [.structuralBoundary])

    private static func protects(_ element: PdfSemanticElement, line: PdfSemanticPageEvidence.Line, sourceText: String) -> Bool {
        switch element.content {
        case .code, .poetry, .table, .formula: return true
        case let .listItem(marker, _):
            if let marker, !["-", "–", "—"].contains(marker.trimmingCharacters(in: .whitespaces)) { return true }
        default: break
        }
        switch line.role {
        case .tableCell: return true
        case .heading, .caption, .sidebar: return (line.roleConfidence ?? 1) >= 0.70 || !line.roleSignals.isEmpty
        case .listItem:
            return line.roleSignals != ["explicit list marker"]
                || PdfPaginationPattern.parse(sourceText)?.dashDecorated != true
        default: return false
        }
    }

    private static func residualContent(_ original: PdfSemanticContent, text: String, atStart: Bool) -> PdfSemanticContent {
        switch original {
        case .paragraph: return .paragraph(text: text)
        case let .heading(level, _): return .heading(level: level, text: text)
        case let .listItem(marker, _): return .listItem(marker: atStart ? marker : nil, text: text)
        case .caption: return .caption(text: text)
        case .footnote: return .footnote(text: text)
        // Hard structures are protected before splitting. Residual text from an
        // over-broad running-matter label must not inherit that label.
        default: return .preservedContent(text: text)
        }
    }

    private static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0 && rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1
    }

    private static func validate(_ element: PdfSemanticElement, page: PdfPageContent) throws {
        guard !element.sourceSpans.isEmpty else { throw PdfSemanticError.invalidTextRange }
        var sourceEnd = 0, outputEnd = 0
        for span in element.sourceSpans {
            guard span.pageIndex == page.pageIndex, span.sourceRange.length > 0,
                  span.sourceRange.length == span.outputRange.length,
                  span.sourceRange.location >= sourceEnd, span.outputRange.location >= outputEnd,
                  try span.sourceText(in: page) == span.outputRange.substring(in: element.text) else {
                throw PdfSemanticError.invalidTextRange
            }
            let gap = try PdfTextRange(location: outputEnd, length: span.outputRange.location - outputEnd)
            guard try gap.substring(in: element.text).allSatisfy(\.isWhitespace) else { throw PdfSemanticError.invalidTextRange }
            sourceEnd = span.sourceRange.upperBound
            outputEnd = span.outputRange.upperBound
        }
        let tail = try PdfTextRange(location: outputEnd, length: element.text.utf16.count - outputEnd)
        guard try tail.substring(in: element.text).allSatisfy(\.isWhitespace) else { throw PdfSemanticError.invalidTextRange }
    }

    private static func outputRange(for source: PdfTextRange, in element: PdfSemanticElement) throws -> PdfTextRange {
        var sourceEnd = source.location
        var start: Int?, end: Int?
        let first = firstIntersecting(element.sourceSpans, offset: source.location, source: true)
        for span in element.sourceSpans.dropFirst(first) {
            if span.sourceRange.location >= source.upperBound { break }
            let lower = max(source.location, span.sourceRange.location), upper = min(source.upperBound, span.sourceRange.upperBound)
            guard lower < upper else { continue }
            let mappedStart = span.outputRange.location + lower - span.sourceRange.location
            guard lower == sourceEnd, end == nil || end == mappedStart else { throw PdfSemanticError.invalidTextRange }
            if start == nil { start = mappedStart }
            end = mappedStart + upper - lower
            sourceEnd = upper
        }
        guard sourceEnd == source.upperBound, let start, let end else { throw PdfSemanticError.invalidTextRange }
        return try .init(location: start, length: end - start)
    }

    private static func partition(_ text: String, targets: [Piece]) throws -> [Piece] {
        var result: [Piece] = []
        var offset = 0
        for target in targets {
            guard target.range.location >= offset else { throw PdfSemanticError.invalidTextRange }
            if target.range.location > offset {
                let gap = try PdfTextRange(location: offset, length: target.range.location - offset)
                if try gap.substring(in: text).allSatisfy(\.isWhitespace) {
                    if let last = result.indices.last {
                        result[last].range = try .init(location: result[last].range.location,
                            length: target.range.location - result[last].range.location)
                    } else {
                        // Leading unmapped whitespace belongs to the first piece.
                        result.append(Piece(range: try .init(location: 0, length: target.range.upperBound), side: target.side))
                        offset = target.range.upperBound
                        continue
                    }
                } else { result.append(Piece(range: gap, side: nil)) }
            }
            result.append(target)
            offset = target.range.upperBound
        }
        if offset < text.utf16.count {
            let tail = try PdfTextRange(location: offset, length: text.utf16.count - offset)
            if try tail.substring(in: text).allSatisfy(\.isWhitespace), let last = result.indices.last {
                result[last].range = try .init(location: result[last].range.location, length: text.utf16.count - result[last].range.location)
            } else { result.append(Piece(range: tail, side: nil)) }
        }
        return result
    }

    private static func firstIntersecting(_ spans: [PdfSourceSpan], offset: Int, source: Bool) -> Int {
        var lower = 0, upper = spans.count
        while lower < upper {
            let middle = (lower + upper) / 2
            let range = source ? spans[middle].sourceRange : spans[middle].outputRange
            if range.upperBound <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }

    private static func clippedSpans(_ spans: [PdfSourceSpan], to range: PdfTextRange) throws -> [PdfSourceSpan] {
        var result: [PdfSourceSpan] = []
        for span in spans.dropFirst(firstIntersecting(spans, offset: range.location, source: false)) {
            if span.outputRange.location >= range.upperBound { break }
            let lower = max(range.location, span.outputRange.location), upper = min(range.upperBound, span.outputRange.upperBound)
            guard lower < upper else { continue }
            result.append(try .init(pageIndex: span.pageIndex,
                sourceRange: .init(location: span.sourceRange.location + lower - span.outputRange.location, length: upper - lower),
                outputRange: .init(location: lower - range.location, length: upper - lower), extractionSource: span.extractionSource))
        }
        return result
    }

    private static func replacing(_ original: PdfSemanticElement, content: PdfSemanticContent, spans: [PdfSourceSpan],
                                  boundary: PdfSemanticBoundary?, continuations: [PdfSemanticContinuation]) throws -> PdfSemanticElement {
        if original.content == content, original.sourceSpans == spans, original.leadingBoundary == boundary,
           original.continuations == continuations { return original }
        return try .init(content: content, sourceSpans: spans, leadingBoundary: boundary, continuations: continuations)
    }
}
