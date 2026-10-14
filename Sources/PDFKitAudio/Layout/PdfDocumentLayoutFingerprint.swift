import Foundation

/// Small document-level metadata retained after page-local layout analysis.
///
/// Phase 7 intentionally does not retain full fragment/line/block graphs or raw
/// block text across the whole document. Normalized line signatures are enough
/// to match back to canonical page text during recurring-matter cleanup while
/// keeping memory bounded and parser integration decoupled until Phase 8.
struct PdfDocumentLayoutFingerprint: Equatable {
    let pageIndex: Int
    let blockID: Int
    let lineSignatures: [String]
    let rect: CGRect
    let role: PdfLayoutRole
    let roleConfidence: Double
    let styleBucket: PdfDocumentLayoutStyleBucket?

    var textSignature: String {
        lineSignatures.joined(separator: "\n")
    }

    init(
        pageIndex: Int,
        blockID: Int,
        text: String,
        rect: CGRect,
        role: PdfLayoutRole = .unknown,
        roleConfidence: Double = 0,
        styleBucket: PdfDocumentLayoutStyleBucket? = nil
    ) {
        self.pageIndex = pageIndex
        self.blockID = blockID
        self.lineSignatures = text
            .components(separatedBy: "\n")
            .map(PdfDocumentTextSignature.normalize)
            .filter { !$0.isEmpty }
        self.rect = rect
        self.role = role
        self.roleConfidence = min(1, max(0, roleConfidence))
        self.styleBucket = styleBucket
    }
}

/// Coarse style information is diagnostic/supporting evidence only. Cleanup
/// never removes content based on font size or emphasis alone.
struct PdfDocumentLayoutStyleBucket: Equatable {
    let fontSizeBand: Int?
    let isPredominantlyBold: Bool?
}

enum PdfDocumentLayoutFingerprintBuilder {
    static func make(
        pageIndex: Int,
        blocks: [PdfLayoutBlock],
        analysis: PdfSpecialStructureAnalysis
    ) -> [PdfDocumentLayoutFingerprint] {
        let assignments = Dictionary(uniqueKeysWithValues: analysis.assignments.map { ($0.blockID, $0) })

        return blocks
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.sourceOrder != rhs.sourceOrder { return lhs.sourceOrder < rhs.sourceOrder }
                return lhs.id < rhs.id
            }
            .map { block in
                let assignment = assignments[block.id]
                return PdfDocumentLayoutFingerprint(
                    pageIndex: pageIndex,
                    blockID: block.id,
                    text: block.text,
                    rect: block.rect,
                    role: assignment?.role ?? .unknown,
                    roleConfidence: assignment?.confidence ?? 0,
                    styleBucket: styleBucket(for: block)
                )
            }
    }

    private static func styleBucket(for block: PdfLayoutBlock) -> PdfDocumentLayoutStyleBucket? {
        let fontSizes = block.lines.compactMap(\.medianFontSize)
            .filter { $0.isFinite && $0 > 0 }
            .sorted()
        let fontSize: CGFloat?
        if fontSizes.isEmpty {
            fontSize = nil
        } else {
            let middle = fontSizes.count / 2
            if fontSizes.count.isMultiple(of: 2) {
                let lower = fontSizes[middle - 1]
                fontSize = lower + (fontSizes[middle] - lower) / 2
            } else {
                fontSize = fontSizes[middle]
            }
        }

        let boldValues = block.lines.compactMap(\.isPredominantlyBold)
        let bold: Bool? = boldValues.isEmpty
            ? nil
            : boldValues.filter { $0 }.count * 2 >= boldValues.count

        // An out-of-range value cannot be converted to Int without trapping.
        // Retain independent bold evidence if no usable font band exists.
        let fontBand = fontSize.flatMap { Int(exactly: ($0 / 2).rounded()) }
        guard fontBand != nil || bold != nil else { return nil }
        return PdfDocumentLayoutStyleBucket(
            fontSizeBand: fontBand,
            isPredominantlyBold: bold
        )
    }
}

enum PdfDocumentTextSignature {
    static func normalize(_ text: String) -> String {
        collapseSpaces(text)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
    }

    static func collapseSpaces(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
    }
}
