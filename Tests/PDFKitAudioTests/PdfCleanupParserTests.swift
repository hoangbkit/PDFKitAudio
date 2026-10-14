import Foundation
import XCTest
@testable import PDFKitAudio

final class PdfCleanupParserTests: XCTestCase {
    func testDefaultParserAppliesDocumentCleanupWithoutMutatingNativeText() throws {
        let specs: [TestLayoutPage] = (0..<5).map { index -> TestLayoutPage in
            let header = TestLayoutTextBox("header", text: "The Great Book",
                x: 0.12, y: 0.03, width: 0.5, height: 0.022, fontSize: 12)
            let body: [TestLayoutTextBox] = (0..<3).map { row -> TestLayoutTextBox in
                let y: CGFloat = 0.30 + CGFloat(row) * 0.025
                return TestLayoutTextBox("body-\(row)",
                    text: "BODY_\(index)_\(row) contains unique source content for this page.",
                    x: 0.12, y: y, width: 0.75, height: 0.022, fontSize: 12)
            }
            let number = TestLayoutTextBox("number", text: String(index + 1),
                x: 0.48, y: 0.94, width: 0.08, height: 0.022, fontSize: 12)
            var boxes: [TestLayoutTextBox] = [header]
            boxes.append(contentsOf: body)
            boxes.append(number)
            return TestLayoutPage(boxes: boxes)
        }
        let data = try TestPDFBuilder.layoutPDF(.init(name: "cleanup-margins", category: "simple", support: .supported,
            pages: specs, expectedMarkerOrder: [], notes: "Physically separated running matter"))

        let book = try PdfParser(ocrMode: .never).parse(data: data)
        let spokenText = book.allPlainText()

        XCTAssertEqual(occurrences(of: "The Great Book", in: spokenText), 1)
        for index in 0..<5 {
            XCTAssertEqual(occurrences(of: "BODY_\(index)", in: spokenText), 3)
            XCTAssertTrue(book.pages[index].nativeText.contains("The Great Book"))
            XCTAssertFalse(
                book.pages[index].text.components(separatedBy: .newlines).contains(String(index + 1))
            )
        }
    }

    func testDefaultParserDoesNotDeleteInlineNumbersByTextPositionAlone() throws {
        let texts = (0..<5).map { "The Great Book\nBODY_\($0) unique source content.\n\($0 + 1)" }
        let book = try PdfParser(ocrMode: .never).parse(data: TestPDFBuilder.digitalPDF(pages: texts))
        XCTAssertEqual(occurrences(of: "The Great Book", in: book.allPlainText()), 5)
        for index in texts.indices {
            XCTAssertTrue(book.pages[index].text.components(separatedBy: .newlines).contains(String(index + 1)))
        }
    }

    func testDisabledLayoutRetainsLegacyTextOnlyCleanup() throws {
        let texts = (0..<5).map { "The Great Book\nBODY_\($0) unique source content.\n\($0 + 1)" }
        let parser = PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: .never),
            cleanup: .audiobookDefault, extractCoverImage: false))
        let book = try parser.parse(data: TestPDFBuilder.digitalPDF(pages: texts))
        XCTAssertEqual(occurrences(of: "The Great Book", in: book.allPlainText()), 1)
        for index in texts.indices {
            XCTAssertFalse(book.pages[index].text.components(separatedBy: .newlines).contains(String(index + 1)))
        }
    }

    func testMinimalParserCleanupPreservesRunningMatter() throws {
        let pages = (0..<4).map { index in
            "Repeated Header\nBODY_\(index) source content.\n\(index + 1)"
        }
        let data = try TestPDFBuilder.digitalPDF(pages: pages)

        let book = try PdfParser(
            ocrMode: .never,
            cleanupConfiguration: .minimal
        ).parse(data: data)
        let text = book.allPlainText()

        XCTAssertEqual(occurrences(of: "Repeated Header", in: text), 4)
        for index in 0..<4 {
            XCTAssertTrue(book.pages[index].text.contains(String(index + 1)))
        }
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let range = haystack.range(of: needle, range: searchRange) {
            count += 1
            searchRange = range.upperBound..<haystack.endIndex
        }
        return count
    }
}
