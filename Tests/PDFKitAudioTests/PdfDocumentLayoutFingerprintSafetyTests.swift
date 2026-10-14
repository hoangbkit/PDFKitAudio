import Foundation
import XCTest
@testable import PDFKitAudio

/// Exercises the real fingerprint builder; no private test-only bucketing path.
final class PdfDocumentLayoutFingerprintSafetyTests: XCTestCase {
    func testOrdinaryFontSizesKeepTheirExistingBands() throws {
        for (size, band): (CGFloat, Int) in [(10, 5), (11, 6), (12, 6), (14, 7)] {
            let fingerprint = try XCTUnwrap(makeFingerprints(lines: [[size]]).first)
            XCTAssertEqual(fingerprint.styleBucket?.fontSizeBand, band, "font size \(size)")
            XCTAssertEqual(fingerprint.textSignature, "font line 0")
        }
    }

    func testNaNInfinityAndNonpositiveSizesBecomeMissingEvidence() throws {
        let badSizes: [CGFloat] = [.nan, .infinity, -.infinity, 0, -1, -12]
        for size in badSizes {
            let fingerprint = try XCTUnwrap(makeFingerprints(lines: [[size]]).first)
            XCTAssertNil(fingerprint.styleBucket, "invalid font size \(size)")
            XCTAssertEqual(fingerprint.textSignature, "font line 0")
        }
    }

    func testInvalidSizesPreserveIndependentBoldEvidence() throws {
        for size: CGFloat in [.nan, .infinity, -.infinity, 0, -12] {
            let fingerprint = try XCTUnwrap(makeFingerprints(lines: [[size]], bold: true).first)
            XCTAssertNil(fingerprint.styleBucket?.fontSizeBand)
            XCTAssertEqual(fingerprint.styleBucket?.isPredominantlyBold, true)
        }
    }

    func testMixedValidAndInvalidFragmentsUseOnlyValidSizes() throws {
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[.nan, 10, .infinity, -4, 14, 0]]
        ).first)
        // Median of 10 and 14 is 12, so band 6. Invalid hints are ignored.
        XCTAssertEqual(fingerprint.styleBucket?.fontSizeBand, 6)
    }

    func testMixedValidAndInvalidLinesUseOnlyValidLineMedians() throws {
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[.nan], [12], [.infinity], [20], [-3], [0]]
        ).first)
        XCTAssertEqual(fingerprint.styleBucket?.fontSizeBand, 8)
    }

    func testEvenMediansOfMaxFiniteSizesDoNotOverflow() throws {
        let maximum = CGFloat.greatestFiniteMagnitude
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[maximum, maximum], [maximum, maximum]], bold: false
        ).first)
        XCTAssertNil(fingerprint.styleBucket?.fontSizeBand)
        XCTAssertEqual(fingerprint.styleBucket?.isPredominantlyBold, false)
    }

    func testFiniteOutOfRangeValueDoesNotProduceAnEmptyBucket() throws {
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[.greatestFiniteMagnitude]]
        ).first)
        XCTAssertNil(fingerprint.styleBucket)
    }

    func testVerySmallPositiveFontIsSafelyBucketed() throws {
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[.leastNonzeroMagnitude]]
        ).first)
        XCTAssertEqual(fingerprint.styleBucket?.fontSizeBand, 0)
    }

    func testFiniteMixedMagnitudeMedianPreservesUsableBand() throws {
        // A huge, finite outlier must not overflow the median calculation.
        let fingerprint = try XCTUnwrap(makeFingerprints(
            lines: [[12], [CGFloat.greatestFiniteMagnitude]], bold: true
        ).first)
        XCTAssertNil(fingerprint.styleBucket?.fontSizeBand)
        XCTAssertEqual(fingerprint.styleBucket?.isPredominantlyBold, true)
    }

    private func makeFingerprints(
        lines fontSizesByLine: [[CGFloat?]],
        bold: Bool? = nil
    ) -> [PdfDocumentLayoutFingerprint] {
        let bounds = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.2)
        let lines = fontSizesByLine.enumerated().map { row, sizes in
            let fragments = sizes.enumerated().map { column, size in
                PdfLayoutFragment(
                    id: row * 100 + column,
                    text: "Part \(column)",
                    rect: bounds,
                    source: .native,
                    confidence: 1,
                    sourceOrder: row * 100 + column,
                    style: PdfLayoutStyleHints(
                        fontSize: size,
                        isBold: bold,
                        isItalic: false
                    )
                )
            }
            return PdfLayoutLine(
                id: row,
                fragments: fragments,
                text: "Font line \(row)",
                rect: bounds,
                writingDirection: .leftToRight,
                sourceOrder: row
            )
        }
        let block = PdfLayoutBlock(
            id: 1,
            lines: lines,
            text: lines.map(\.text).joined(separator: "\n"),
            rect: bounds,
            sourceOrder: 0
        )
        return PdfDocumentLayoutFingerprintBuilder.make(
            pageIndex: 0,
            blocks: [block],
            analysis: PdfSpecialStructureAnalysis(
                assignments: [],
                tables: [],
                readingOrderHints: PdfReadingOrderHints()
            )
        )
    }
}
