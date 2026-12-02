import Foundation

enum PdfLayoutRegionDetector {
    static func segment(blocks: [PdfLayoutBlock]) -> PdfPageRegionLayout {
        let valid = blocks.filter(isValid).sorted(by: stableBlockOrder)
        guard !valid.isEmpty else {
            return PdfPageRegionLayout(
                regions: [],
                primaryColumnCount: 0,
                sidebarBlockIDs: [],
                spanningBlockIDs: []
            )
        }

        let sidebarIDs = detectSidebarBlockIDs(in: valid)
        let nonSidebar = valid.filter { !sidebarIDs.contains($0.id) }
        let globalColumns = detectPrimaryColumns(in: nonSidebar).columns
        let spanningIDs = detectSpanningBlockIDs(
            in: nonSidebar,
            primaryColumns: globalColumns
        )

        let regions = buildRegions(
            blocks: valid,
            sidebarIDs: sidebarIDs,
            spanningIDs: spanningIDs
        )
        let maximumColumns = regions.map { $0.columns.count }.max() ?? 0

        return PdfPageRegionLayout(
            regions: regions,
            primaryColumnCount: maximumColumns,
            sidebarBlockIDs: sidebarIDs.sorted(),
            spanningBlockIDs: spanningIDs.sorted()
        )
    }

    private struct ColumnDetection {
        let columns: [PdfLayoutColumn]
        let kind: PdfLayoutRegionKind
        let confidence: Double
    }

    private struct LaneCluster {
        var blocks: [PdfLayoutBlock]
        var centerX: CGFloat

        var rect: CGRect {
            unionRect(blocks.map(\.rect))
        }

        var medianWidth: CGFloat {
            PdfLayoutRegionDetector.median(blocks.map { $0.rect.width })
        }

        var medianFontSize: CGFloat? {
            let values = blocks.flatMap { block in
                block.lines.compactMap(\.medianFontSize)
            }
            guard !values.isEmpty else { return nil }
            return PdfLayoutRegionDetector.median(values)
        }

        mutating func append(_ block: PdfLayoutBlock) {
            let count = CGFloat(blocks.count)
            centerX = ((centerX * count) + block.rect.minX) / (count + 1)
            blocks.append(block)
        }
    }

    private static func buildRegions(
        blocks: [PdfLayoutBlock],
        sidebarIDs: Set<Int>,
        spanningIDs: Set<Int>
    ) -> [PdfLayoutRegion] {
        let spanning = blocks
            .filter { spanningIDs.contains($0.id) }
            .sorted(by: stableBlockOrder)

        guard !spanning.isEmpty else {
            return regionForBlocks(
                id: 0,
                members: blocks,
                sidebarIDs: sidebarIDs
            ).map { [$0] } ?? []
        }

        let nonSpanning = blocks.filter { !spanningIDs.contains($0.id) }
        var bandSlots = Array(repeating: [PdfLayoutBlock](), count: spanning.count + 1)
        var spanCompanionIDs = Array(repeating: [Int](), count: spanning.count)

        // Partition every non-spanning block into exactly one band or spanning
        // region so blocks sharing a baseline or overlapping a spanning element
        // can never fall into a vertical dead zone and force a page fallback.
        for block in nonSpanning {
            if sidebarIDs.contains(block.id) {
                if let bestSpanIndex = spanning.indices
                    .filter({ verticalOverlap(block.rect, spanning[$0].rect) > 0 })
                    .max(by: {
                        let lhsOverlap = verticalOverlap(block.rect, spanning[$0].rect)
                        let rhsOverlap = verticalOverlap(block.rect, spanning[$1].rect)
                        if lhsOverlap != rhsOverlap { return lhsOverlap < rhsOverlap }
                        return $0 > $1
                    }) {
                    spanCompanionIDs[bestSpanIndex].append(block.id)
                    continue
                }
            }

            var slotIndex = spanning.count
            var attachedToSpan = false
            for (index, span) in spanning.enumerated() {
                if block.rect.midY < span.rect.minY {
                    slotIndex = index
                    break
                }
                if block.rect.midY <= span.rect.maxY {
                    if verticalOverlap(block.rect, span.rect) >= block.rect.height * 0.5 {
                        spanCompanionIDs[index].append(block.id)
                        attachedToSpan = true
                    } else {
                        let above = max(0, span.rect.minY - block.rect.minY)
                        let below = max(0, block.rect.maxY - span.rect.maxY)
                        slotIndex = above >= below ? index : index + 1
                    }
                    break
                }
            }
            if !attachedToSpan {
                bandSlots[slotIndex].append(block)
            }
        }

        var regions: [PdfLayoutRegion] = []
        for (index, span) in spanning.enumerated() {
            if let region = regionForBlocks(
                id: regions.count,
                members: bandSlots[index],
                sidebarIDs: sidebarIDs
            ) {
                regions.append(region)
            }

            regions.append(PdfLayoutRegion(
                id: regions.count,
                rect: span.rect,
                kind: .spanning,
                columns: [],
                primaryBlockIDs: [],
                sidebarBlockIDs: spanCompanionIDs[index].sorted(),
                spanningBlockIDs: [span.id],
                confidence: 0.92
            ))
        }

        if let trailing = regionForBlocks(
            id: regions.count,
            members: bandSlots[spanning.count],
            sidebarIDs: sidebarIDs
        ) {
            regions.append(trailing)
        }

        return regions.enumerated().map { index, region in
            PdfLayoutRegion(
                id: index,
                rect: region.rect,
                kind: region.kind,
                columns: region.columns,
                primaryBlockIDs: region.primaryBlockIDs,
                sidebarBlockIDs: region.sidebarBlockIDs,
                spanningBlockIDs: region.spanningBlockIDs,
                confidence: region.confidence
            )
        }
    }

    private static func regionForBlocks(
        id: Int,
        members: [PdfLayoutBlock],
        sidebarIDs: Set<Int>
    ) -> PdfLayoutRegion? {
        guard !members.isEmpty else { return nil }

        let sidebarBlocks = members.filter { sidebarIDs.contains($0.id) }
        let primaryBlocks = members.filter { !sidebarIDs.contains($0.id) }
        let detection = detectPrimaryColumns(in: primaryBlocks)
        let rect = unionRect(members.map(\.rect))

        return PdfLayoutRegion(
            id: id,
            rect: rect,
            kind: detection.kind,
            columns: detection.columns,
            primaryBlockIDs: primaryBlocks.map(\.id).sorted(),
            sidebarBlockIDs: sidebarBlocks.map(\.id).sorted(),
            spanningBlockIDs: [],
            confidence: detection.confidence
        )
    }

    private static func detectPrimaryColumns(
        in blocks: [PdfLayoutBlock]
    ) -> ColumnDetection {
        guard !blocks.isEmpty else {
            return ColumnDetection(columns: [], kind: .singleColumn, confidence: 1)
        }

        let ordered = blocks.sorted(by: stableBlockOrder)
        let laneEligible = ordered.filter { $0.rect.width <= 0.55 }
        let clusters = clusterLanes(laneEligible)
        let candidateSets = sideBySideCandidateSets(clusters)

        if let best = candidateSets.max(by: { candidateScore($0) < candidateScore($1) }) {
            let sorted = best.sorted { $0.rect.minX < $1.rect.minX }
            let columns = sorted.enumerated().map { index, cluster in
                PdfLayoutColumn(
                    id: index,
                    rect: cluster.rect,
                    blockIDs: cluster.blocks.map(\.id).sorted(),
                    confidence: columnConfidence(cluster, peers: sorted)
                )
            }
            return ColumnDetection(
                columns: columns,
                kind: .columnar,
                confidence: min(0.98, max(0.72, candidateScore(sorted)))
            )
        }

        let allRect = unionRect(ordered.map(\.rect))
        let singleColumn = PdfLayoutColumn(
            id: 0,
            rect: allRect,
            blockIDs: ordered.map(\.id).sorted(),
            confidence: 0.88
        )
        return ColumnDetection(
            columns: [singleColumn],
            kind: .singleColumn,
            confidence: 0.88
        )
    }

    private static func clusterLanes(_ blocks: [PdfLayoutBlock]) -> [LaneCluster] {
        guard !blocks.isEmpty else { return [] }
        let ordered = blocks.sorted {
            let lhsX = ($0.rect.minX * 1_000_000).rounded()
            let rhsX = ($1.rect.minX * 1_000_000).rounded()
            if lhsX != rhsX { return lhsX < rhsX }
            return stableBlockOrder($0, $1)
        }
        let medianWidth = median(ordered.map { $0.rect.width })
        let tolerance = max(0.040, min(0.070, medianWidth * 0.18))
        var clusters: [LaneCluster] = []

        for block in ordered {
            if let index = clusters.indices.min(by: {
                abs(clusters[$0].centerX - block.rect.minX)
                    < abs(clusters[$1].centerX - block.rect.minX)
            }), abs(clusters[index].centerX - block.rect.minX) <= tolerance {
                clusters[index].append(block)
            } else {
                clusters.append(LaneCluster(blocks: [block], centerX: block.rect.minX))
            }
        }

        return clusters.sorted { $0.rect.minX < $1.rect.minX }
    }

    private static func sideBySideCandidateSets(
        _ clusters: [LaneCluster]
    ) -> [[LaneCluster]] {
        guard clusters.count >= 2 else { return [] }
        var candidates: [[LaneCluster]] = []

        for left in 0..<(clusters.count - 1) {
            for right in (left + 1)..<clusters.count {
                let pair = [clusters[left], clusters[right]]
                if validPrimaryLaneSet(pair) {
                    candidates.append(pair)
                }
            }
        }

        if clusters.count >= 3 {
            for first in 0..<(clusters.count - 2) {
                for second in (first + 1)..<(clusters.count - 1) {
                    for third in (second + 1)..<clusters.count {
                        let triple = [clusters[first], clusters[second], clusters[third]]
                        if validPrimaryLaneSet(triple) {
                            candidates.append(triple)
                        }
                    }
                }
            }
        }

        return candidates
    }

    private static func validPrimaryLaneSet(_ lanes: [LaneCluster]) -> Bool {
        guard lanes.count >= 2 && lanes.count <= 3 else { return false }
        let ordered = lanes.sorted { $0.rect.minX < $1.rect.minX }

        for index in 0..<(ordered.count - 1) {
            let lhs = ordered[index]
            let rhs = ordered[index + 1]
            let gap = rhs.rect.minX - lhs.rect.maxX
            guard gap >= 0.012 else { return false }

            let overlap = verticalOverlap(lhs.rect, rhs.rect)
            let denominator = max(0.000_001, min(lhs.rect.height, rhs.rect.height))
            let overlapRatio = overlap / denominator
            let bothSubstantial = lhs.rect.height >= 0.09 && rhs.rect.height >= 0.09
            guard overlapRatio >= 0.18 || bothSubstantial else { return false }

            let widthRatio = min(lhs.medianWidth, rhs.medianWidth)
                / max(0.000_001, max(lhs.medianWidth, rhs.medianWidth))
            let heightRatio = min(lhs.rect.height, rhs.rect.height)
                / max(0.000_001, max(lhs.rect.height, rhs.rect.height))
            guard widthRatio >= 0.42 || heightRatio >= 0.72 else { return false }
        }

        return true
    }

    private static func candidateScore(_ lanes: [LaneCluster]) -> Double {
        guard lanes.count >= 2 else { return 0 }
        let ordered = lanes.sorted { $0.rect.minX < $1.rect.minX }
        var gutterScore: CGFloat = 0
        var overlapScore: CGFloat = 0

        for index in 0..<(ordered.count - 1) {
            let lhs = ordered[index].rect
            let rhs = ordered[index + 1].rect
            gutterScore += min(0.20, max(0, rhs.minX - lhs.maxX))
            let denominator = max(0.000_001, min(lhs.height, rhs.height))
            overlapScore += min(1, verticalOverlap(lhs, rhs) / denominator)
        }

        let pairCount = CGFloat(ordered.count - 1)
        let normalizedGutter = min(1, (gutterScore / pairCount) / 0.08)
        let normalizedOverlap = overlapScore / pairCount
        let countBonus: Double = ordered.count == 3 ? 0.05 : 0
        return min(
            0.98,
            0.62
                + Double(normalizedGutter) * 0.16
                + Double(normalizedOverlap) * 0.15
                + countBonus
        )
    }

    private static func columnConfidence(
        _ lane: LaneCluster,
        peers: [LaneCluster]
    ) -> Double {
        let verticalContinuity = min(1, max(0, lane.rect.height / 0.35))
        let width = lane.medianWidth
        let peerMedianWidth = median(peers.map { $0.medianWidth })
        let widthSimilarity = peerMedianWidth > 0
            ? min(1, min(width, peerMedianWidth) / max(width, peerMedianWidth))
            : 1
        return min(0.99, 0.70 + Double(verticalContinuity) * 0.17 + Double(widthSimilarity) * 0.10)
    }

    private static func detectSpanningBlockIDs(
        in blocks: [PdfLayoutBlock],
        primaryColumns: [PdfLayoutColumn]
    ) -> Set<Int> {
        guard primaryColumns.count >= 2 else { return [] }
        let orderedColumns = primaryColumns.sorted { $0.rect.minX < $1.rect.minX }
        let medianColumnWidth = median(primaryColumns.map { $0.rect.width })
        var gutterCenters: [CGFloat] = []

        for index in 0..<(orderedColumns.count - 1) {
            let lhs = orderedColumns[index].rect
            let rhs = orderedColumns[index + 1].rect
            if rhs.minX > lhs.maxX {
                gutterCenters.append((lhs.maxX + rhs.minX) / 2)
            }
        }

        guard !gutterCenters.isEmpty else { return [] }
        var result: Set<Int> = []

        // Glyph-bound PDFKit rectangles are often much narrower than the text
        // box in which the line was drawn. Crossing an established primary
        // gutter is therefore the strongest signal; width only needs to be
        // clearly larger than a normal column line, not an absolute full page.
        for block in blocks {
            let crossesGutter = gutterCenters.contains { center in
                block.rect.minX <= center - 0.006 && block.rect.maxX >= center + 0.006
            }
            let wideEnough = block.rect.width >= max(0.38, medianColumnWidth * 1.24)
            if crossesGutter && wideEnough {
                result.insert(block.id)
            }
        }

        return result
    }

    private static func detectSidebarBlockIDs(
        in blocks: [PdfLayoutBlock]
    ) -> Set<Int> {
        let eligible = blocks.filter { $0.rect.width <= 0.55 }
        let lanes = clusterLanes(eligible)
        guard lanes.count >= 2 else { return [] }
        var result: Set<Int> = []

        for candidateIndex in lanes.indices {
            let candidate = lanes[candidateIndex]

            for bodyIndex in lanes.indices where bodyIndex != candidateIndex {
                let body = lanes[bodyIndex]
                guard body.blocks.count >= 2,
                      candidate.blocks.count < body.blocks.count else {
                    continue
                }

                let horizontalGap: CGFloat
                if candidate.rect.maxX < body.rect.minX {
                    horizontalGap = body.rect.minX - candidate.rect.maxX
                } else if body.rect.maxX < candidate.rect.minX {
                    horizontalGap = candidate.rect.minX - body.rect.maxX
                } else {
                    horizontalGap = 0
                }
                guard horizontalGap >= 0.018 else { continue }

                let withinBodySpan = candidate.rect.midY >= body.rect.minY - 0.035
                    && candidate.rect.midY <= body.rect.maxY + 0.035
                guard withinBodySpan else { continue }

                let widthRatio = candidate.medianWidth / max(0.000_001, body.medianWidth)
                let smallerStyle: Bool
                if let candidateFont = candidate.medianFontSize,
                   let bodyFont = body.medianFontSize,
                   bodyFont > 0 {
                    smallerStyle = candidateFont <= bodyFont * 0.92
                } else {
                    smallerStyle = false
                }

                let sparseGeometry = candidate.blocks.count * 2 <= body.blocks.count
                let strongStyledSidebar = smallerStyle && widthRatio <= 0.85
                let strongGeometrySidebar = sparseGeometry && widthRatio <= 0.62

                if strongStyledSidebar || strongGeometrySidebar {
                    result.formUnion(candidate.blocks.map(\.id))
                    break
                }
            }
        }

        return result
    }

    private static func isValid(_ block: PdfLayoutBlock) -> Bool {
        !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && block.rect.minX.isFinite
            && block.rect.minY.isFinite
            && block.rect.width.isFinite
            && block.rect.height.isFinite
            && block.rect.width > 0
            && block.rect.height > 0
    }

    private static func stableBlockOrder(_ lhs: PdfLayoutBlock, _ rhs: PdfLayoutBlock) -> Bool {
        let lhsY = (lhs.rect.minY * 1_000_000).rounded()
        let rhsY = (rhs.rect.minY * 1_000_000).rounded()
        if lhsY != rhsY { return lhsY < rhsY }
        let lhsX = (lhs.rect.minX * 1_000_000).rounded()
        let rhsX = (rhs.rect.minX * 1_000_000).rounded()
        if lhsX != rhsX { return lhsX < rhsX }
        return lhs.sourceOrder < rhs.sourceOrder
    }

    private static func verticalOverlap(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        max(0, min(lhs.maxY, rhs.maxY) - max(lhs.minY, rhs.minY))
    }

    private static func unionRect(_ rects: [CGRect]) -> CGRect {
        guard let first = rects.first else { return .zero }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}
