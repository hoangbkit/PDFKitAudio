import Darwin
import Foundation
import XCTest
@testable import PDFKitAudio

/// Opt-in reports, without timing thresholds or automatic CI cost. These are
/// measurements only when actually executed on an Apple host, never predictions.
final class PdfSemanticResourceTests: XCTestCase {
    func testPublicParserAndConversionResourceReport() async throws {
        try requireOptIn()
        let boxes = (0..<16).map { index in
            TestLayoutTextBox("line-\(index)", text: "Line \(index) is ordinary physical prose with several source words.",
                x: 0.12, y: 0.10 + CGFloat(index) * 0.025, width: 0.78, height: 0.022, fontSize: 12)
        }
        let prose = TestLayoutFixture(name: "semantic-resource-prose", category: "simple", support: .supported,
            pages: [.init(boxes: boxes)], expectedMarkerOrder: boxes.map(\.marker), notes: "Original resource input")
        let columns = try XCTUnwrap(TestLayoutFixtureCatalog.byName["two-column-symmetric"])
        var inputs: [(name: String, data: Data)] = [
            ("prose-100", try TestPDFBuilder.repeatedLayoutPDF(prose, pageCount: 100)),
            ("columns-100", try TestPDFBuilder.repeatedLayoutPDF(columns, pageCount: 100))
        ]
        if let path = ProcessInfo.processInfo.environment["PDFKIT_AUDIO_BENCHMARK_PDF"] {
            inputs.append((URL(fileURLWithPath: path).lastPathComponent, try Data(contentsOf: URL(fileURLWithPath: path))))
        }
        for input in inputs {
            for round in 0..<4 {
                let modes: [PdfLayoutMode] = round.isMultiple(of: 2) ? [.never, .auto, .always] : [.always, .auto, .never]
                for mode in modes {
                    let trace = SemanticMemoryTrace()
                    let before = trace.record(stage: "beforeParse", page: 0)
                    let parser = PdfParser(configuration: .init(ocr: .init(mode: .never), layout: .init(mode: mode),
                        cleanup: .minimal, extractCoverImage: false, retainNativeText: true))
                    let start = ProcessInfo.processInfo.systemUptime
                    var book: PdfBook? = try await parser.parse(data: input.data) { progress in
                        if progress.stage != .extracting || progress.completedPages.isMultiple(of: 25) {
                            trace.record(stage: String(describing: progress.stage), page: progress.completedPages)
                        }
                    }
                    let parseSeconds = ProcessInfo.processInfo.systemUptime - start
                    var result: [String: Any] = [:]
                    do {
                        let parsed = try XCTUnwrap(book)
                        XCTAssertEqual(parsed.ocrPageCount, 0)
                        let afterParse = trace.record(stage: "retainedBook", page: parsed.pages.count)
                        result = ["input": input.name, "round": round, "warmup": round == 0,
                            "layout": String(describing: mode), "pages": parsed.pages.count,
                            "parseSeconds": parseSeconds, "rssBefore": semanticRSSValue(before),
                            "rssRetainedBook": semanticRSSValue(afterParse), "canonicalHash": canonicalHash(parsed.allPlainText()),
                            "os": ProcessInfo.processInfo.operatingSystemVersionString,
                            "processors": ProcessInfo.processInfo.processorCount]
#if PDFKIT_AUDIO_BASELINE
                        // Copy just this file to the pre-semantic checkout to
                        // compare parser/RSS measurements using the same inputs.
                        result["semanticExportsAvailable"] = false
#else
                        result["semanticExportsAvailable"] = true
                        result["elements"] = parsed.chapters.reduce(0) { $0 + $1.elements.count }
                        result["spans"] = parsed.chapters.flatMap(\.elements).reduce(0) { $0 + $1.sourceSpans.count }
                        result["conversions"] = conversionReport(parsed)
#endif
                    }
                    book = nil
                    trace.record(stage: "bookReleased", page: 0)
                    result["rssSamples"] = trace.snapshots
                    // RSS samples are not allocator/object-retention assertions.
                    report(result)
                }
            }
        }
    }

#if !PDFKIT_AUDIO_BASELINE
    func testLargeUnicodeElementValidationAndConversionReport() throws {
        try requireOptIn()
        let fragment = "A😀 Việt Nam 日本語. "
        let count = 5_000
        let text = String(repeating: fragment, count: count)
        let length = fragment.utf16.count
        let spans = try (0..<count).map { index -> PdfSourceSpan in
            let range = try PdfTextRange(location: index * length, length: length)
            return try PdfSourceSpan(pageIndex: 0, sourceRange: range, outputRange: range)
        }
        let trace = SemanticMemoryTrace()
        trace.record(stage: "beforeModel", page: 0)
        let start = ProcessInfo.processInfo.systemUptime
        let element = try PdfSemanticElement(content: .paragraph(text: text), sourceSpans: spans)
        let modelSeconds = ProcessInfo.processInfo.systemUptime - start
        trace.record(stage: "retainedModel", page: 0)
        let chapter = PdfSemanticChapter(id: "resource", title: "Resource", order: 0, elements: [element])
        XCTAssertEqual(chapter.toPlainText(), text)
        XCTAssertEqual(element.sourceSpans.count, count)
        let conversionStart = ProcessInfo.processInfo.systemUptime
        let markdownBytes = autoreleasepool { chapter.toMarkdown().utf8.count }
        let markdownSeconds = ProcessInfo.processInfo.systemUptime - conversionStart
        let htmlStart = ProcessInfo.processInfo.systemUptime
        let htmlBytes = autoreleasepool { chapter.toHTML().utf8.count }
        let htmlSeconds = ProcessInfo.processInfo.systemUptime - htmlStart
        trace.record(stage: "afterConversions", page: 0)
        report(["input": "synthetic-unicode-model", "sourceSpans": count, "utf16Count": text.utf16.count,
            "modelSeconds": modelSeconds, "markdownSeconds": markdownSeconds,
            "htmlSeconds": htmlSeconds,
            "markdownBytes": markdownBytes, "htmlBytes": htmlBytes, "rssSamples": trace.snapshots,
            "os": ProcessInfo.processInfo.operatingSystemVersionString])
    }

    private func conversionReport(_ book: PdfBook) -> [[String: Any]] {
        let conversions: [(String, () -> String)] = [
            ("text-all", { book.toPlainText() }),
            ("text-paragraphs", { book.toPlainText(options: .init(elementFilter: .only([.paragraph]))) }),
            ("markdown-all", { book.toMarkdown() }),
            ("html-all", { book.toHTML(options: .init(html: .init(format: .document))) })
        ]
        return conversions.map { name, render in
            autoreleasepool {
                let before = SemanticMemoryTrace.residentBytes()
                let start = ProcessInfo.processInfo.systemUptime
                let output = render()
                let seconds = ProcessInfo.processInfo.systemUptime - start
                let bytes = output.utf8.count
                let withOutput = withExtendedLifetime(output) { SemanticMemoryTrace.residentBytes() }
                return ["format": name, "seconds": seconds, "utf8Bytes": bytes,
                    "rssBefore": semanticRSSValue(before), "rssWithOutput": semanticRSSValue(withOutput)]
            }
        }
    }
#endif

    private func requireOptIn() throws {
        guard ProcessInfo.processInfo.environment["PDFKIT_AUDIO_SEMANTIC_BENCHMARKS"] == "1" else {
            throw XCTSkip("Set PDFKIT_AUDIO_SEMANTIC_BENCHMARKS=1 to run semantic resource measurements")
        }
    }

    private func canonicalHash(_ text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 { hash ^= UInt64(byte); hash &*= 1_099_511_628_211 }
        return String(hash, radix: 16)
    }

    private func report(_ values: [String: Any]) {
        // Optional failed RSS reads are encoded explicitly as null.
        let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .fragmentsAllowed])
        if let data { print("SEMANTIC_RESOURCE " + String(decoding: data, as: UTF8.self)) }
        else { XCTFail("Could not encode semantic resource report") }
    }
}

private final class SemanticMemoryTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [[String: Any]] = []
    var snapshots: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return values }
    @discardableResult func record(stage: String, page: Int) -> Int64? {
        let bytes = Self.residentBytes()
        lock.lock()
        values.append(["stage": stage, "page": page, "bytes": semanticRSSValue(bytes)])
        lock.unlock()
        return bytes
    }
    static func residentBytes() -> Int64? {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.resident_size) : nil
    }
}

private func semanticRSSValue(_ bytes: Int64?) -> Any {
    if let bytes { return bytes }
    return NSNull()
}
