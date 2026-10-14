# PDFKitAudio

Lightweight PDF extraction and audiobook-oriented text preparation for macOS 15+ and iOS 26+.

PDFKitAudio is a standalone Swift package for Apple-platform document-to-audio workflows. It supports macOS 15+ and iOS 26+, with one shared parser implementation across both platforms.

The parser uses PDFKit native text first, selectively falls back to Vision OCR, and can reconstruct spoken reading order for layout-heavy pages with a lightweight geometry-first analyzer. It intentionally avoids heavyweight document-understanding models.

> [!WARNING]
> **Public, but not maintained as a full OSS project.** This repository is public so the code can be reused, inspected, and referenced, but it is primarily maintained for the author's own projects. There is no guarantee of community support, issue/PR response times, semantic-versioning stability, or long-term API compatibility. If you depend on it in another project, pin a known-good commit or tag and review upgrades before adopting them.

## Installation

### Xcode

In Xcode, choose **File → Add Package Dependencies…** and add:

```text
https://github.com/hoangbkit/PDFKitAudio.git
```

Add the `PDFKitAudio` product to your macOS or iOS target.

### Package.swift

You can also add the package directly to a SwiftPM manifest. Until you choose a release/tag to pin, a branch dependency is the simplest way to follow the repository:

```swift
let package = Package(
    dependencies: [
        .package(
            url: "https://github.com/hoangbkit/PDFKitAudio.git",
            branch: "master"
        )
    ],
    targets: [
        .target(
            name: "YourTarget",
            dependencies: ["PDFKitAudio"]
        )
    ]
)
```

For production use, prefer pinning a known-good tag or commit instead of automatically following `master`.

## Basic usage

Import the package and parse a PDF URL:

```swift
import PDFKitAudio

let parser = PdfParser()
let book = try await parser.parseAsync(at: pdfURL)

print(book.metadata.title ?? "Untitled")
print("Pages: \(book.pages.count)")
print("Chapters: \(book.chapters.count)")

for chapter in book.chapters {
    print(chapter.title)
    print(chapter.plainText)
}
```

`PdfBook.pages` is the canonical ordered page output. Each `PdfPageContent` records its source page index and whether the selected text came from native PDF text, Vision OCR, or an empty page.

For new code that needs explicit behavior, configure the parser through `PdfParserConfiguration`:

```swift
let parser = PdfParser(configuration: PdfParserConfiguration(
    ocr: PdfOCRConfiguration(mode: .auto),
    layout: PdfLayoutConfiguration(mode: .auto),
    cleanup: .audiobookDefault,
    extractCoverImage: false,
    retainNativeText: false
))

let book = try await parser.parseAsync(at: pdfURL)
```

`PdfParser()`, `PdfParser(ocrMode:)`, the OCR-specific initializer, and the synchronous `parse(at:)` / `parse(data:)` methods remain available for existing and simple callers.

`retainNativeText` controls whether raw PDFKit extraction is retained in `PdfPageContent.nativeText` after parsing. Set it to `false` for large or bulk imports when downstream diagnostics do not need the rejected native source. Selected text, extraction provenance, page indexes, and scanned-document metadata remain intact.

## OCR

Default parsing keeps healthy digital PDFs on the native fast path. Pages with missing, very short, or suspicious native text become OCR candidates.

Vision automatic language detection is enabled by default; PDFKitAudio does not hard-code English. Callers that need tighter control can provide explicit recognition languages and behavior:

```swift
let parser = PdfParser(configuration: PdfParserConfiguration(
    ocr: PdfOCRConfiguration(
        mode: .auto,
        recognitionLanguages: ["vi-VN", "en-US"],
        automaticallyDetectsLanguage: false,
        recognitionLevel: .accurate
    )
))
```

OCR modes are:

- `.auto` — use PDFKit first and run Vision only for pages whose native extraction is missing or looks unreliable.
- `.never` — never invoke Vision OCR.
- `.always` — attempt Vision OCR on every page, while still keeping native text when it is the better result.

Running OCR does not automatically replace native PDF text. PDFKitAudio keeps the native result when OCR is empty, low-confidence, or does not provide enough information gain.

## Layout analysis and spoken reading order

PDFKit text streams do not guarantee semantic reading order. PDFKitAudio therefore has a lightweight geometry-first layout layer designed specifically for document-to-audio output.

The analyzer works from positioned native PDFKit fragments or retained Vision OCR observations after the parser has already selected the extraction source. It reconstructs lines and paragraph-like blocks, detects page regions/columns and common side content, assigns lightweight roles, resolves a deterministic reading-order graph, and only then materializes spoken page text.

Layout modes are:

- `.auto` — default. Ordinary single-column pages keep their selected text order, with a lightweight spacing check to restore clearly separated paragraphs. Only pages with conservative evidence of columns, mixed regions, tables, sidebars, or irregular positioning undergo full layout analysis. A narrow high-confidence repair is also allowed for clearly reversed source order on otherwise simple pages.
- `.never` — permanent escape hatch. Skip positioned layout work and preserve the legacy selected-text path.
- `.always` — attempt reconstruction on every page with usable positioned text. This does **not** disable safety checks; low-confidence or structurally invalid output still falls back to selected text.

```swift
let parser = PdfParser(configuration: PdfParserConfiguration(
    layout: PdfLayoutConfiguration(mode: .never)
))
```

The analyzer must earn the right to replace selected text. Accepted output requires exact fragment/block conservation, complete role coverage, a complete non-fallback reading order, sufficient reading-order confidence, non-empty meaningful output, and bounded information ratios. Failure at any gate permanently degrades to the existing selected-text path rather than dropping content.

### Plain text and paragraph boundaries

For apps that own chunking or paragraph-level caching, use `book.pages[i].text`,
`chapter.plainText`, or `book.allPlainText()` directly; calling `audiobookScript`
is not required. Paragraph boundaries use `\n\n`, and physical line breaks within
a paragraph remain `\n` (except obvious hyphenated wraps joined by default cleanup).

Existing blank lines survive cleanup. On simple ordered pages, `.auto` also
restores blank lines when a vertical gap clearly exceeds the usual line spacing.
Uniform spacing is ambiguous and is not split into separate paragraphs merely
because the document is double-spaced. PDFs do not always encode paragraph
semantics, so missing or ambiguous geometry cannot guarantee recovery of every
original paragraph. `.never` retains the legacy text without this spacing repair.
Whole-book and chapter text also separate pages with `\n\n`; those separators do
not prove that a sentence spanning two pages starts a new paragraph.

### Supported layout families

The geometry-first path is intended to improve common document layouts such as:

- one-, two-, and three-column pages
- asymmetric or unequal-height columns
- full-width headings/abstracts/conclusions around column regions
- pages that switch between single-column and multi-column regions
- narrow sidebars, pull quotes, captions, and footnotes when geometry is sufficiently clear
- simple and borderless tables with repeated row/column alignment
- mixed native/scanned documents, because native and OCR fragments use the same normalized coordinate system
- rotated/cropped pages and mixed portrait/landscape documents when PDFKit/Vision expose stable geometry

### Tables

Table handling is deliberately conservative. The analyzer detects repeated row/column geometry, recovers positioned cells, and emits a deterministic row-major spoken form. When the first row is clearly a header, cells may be spoken as `Header: value` pairs. It does not attempt to reproduce arbitrary visual formatting or infer deep table semantics.

### Interaction with OCR

OCR selection and layout analysis are separate decisions. The parser first decides whether native PDFKit text or Vision OCR is the better source. Layout reconstruction then operates on geometry from that selected source. Layout analysis never becomes a new `PdfExtractionSource`; provenance remains `.native`, `.ocr`, or `.empty`.

### Debug diagnostics

The core contains an internal page-local `PdfLayoutDiagnostics` capture used by tests and maintenance tooling. When explicitly enabled internally it can report:

- complexity category, confidence, and reasons
- positioned fragments and normalized boxes
- reconstructed lines
- blocks and assigned roles
- regions, columns, and derived gutters
- effective reading-order edges
- removed low-confidence cycle edges
- reading-order confidence/diagnostics
- the final `accepted`, `fastPath`, or `fallback` decision and reason

Diagnostics can be rendered as stable text or pretty JSON. They are intentionally not part of the public parser API, and normal parsing does not retain page layout graphs or pay serialization cost.

## Audiobook cleanup

The default parser applies lightweight cleanup before chapter construction:

- page-local control/ligature/whitespace normalization
- conservative line-wrap dehyphenation
- document-level suppression of short recurring header/footer lines
- geometry-aware recurrence evidence for analyzed pages
- sequential page-number removal only after a pattern is proven across multiple pages

Repeated running text keeps its first semantic occurrence rather than disappearing everywhere. Standalone years, quantities, scores, and other numeric lines are not removed simply because they look like page numbers.

Cleanup can be configured independently:

```swift
let parser = PdfParser(configuration: PdfParserConfiguration(
    cleanup: .minimal
))
```

`.minimal` keeps safe page-local normalization while disabling document-level running-matter suppression and automatic line-wrap dehyphenation.

## Output model

`PdfBook` is the immutable parsed result. Its canonical source is ordered `PdfPageContent` values with zero-based source page indexes and `.native`, `.ocr`, or `.empty` extraction provenance.

Parsed output models are immutable and Sendable. Generated page, TOC, chapter, and audiobook-segment identities are deterministic for equivalent parsed content. `PdfChapter` derives word count and reading time from immutable `plainText`, so metrics cannot become stale after construction.

`PdfMetadata.detectedLanguage` is optional. `nil` means the parser does not have a reliable document-language result; PDFKitAudio never reports English merely as a default.

`PdfError` is reserved for fatal whole-document failures such as a missing file, invalid PDF, or password-protected PDF. Recoverable page-level OCR/layout misses keep selected text when possible or produce an empty page instead of aborting a long import.

`PdfChapter.htmlPreview` remains an escaped, immutable convenience representation derived during chapter construction. Canonical selected text and page provenance remain the source of truth.

### Listening output contracts and evidence (issue #12, passes 1–7)

`PdfReadingResult` and related typed values define logical reading blocks and
inspectable omission decisions, independently of semantic type and app-owned
TTS chunking. Pass 6 exposes `book.readingResult(policy:)` and its cancellation-aware
`readingResultAsync` counterpart. Pass 1 establishes the contract and regression baseline. Pass 2 preserves uniquely aligned line
evidence after local mismatches and exposes `page.semanticDiagnostics` for
alignment, geometry, and pagination rejection reasons. Uncertain regions stay
readable and block speculative joins. Pass 3 shares pagination/running-matter
decisions between cleanup and retained semantics, including sequence-backed
recovery of sparse, inset, and dash-decorated folios. With line evidence, rejected
candidates are no longer deleted by a separate text-position fallback.
Pass 4 reviews every provisional element against those frozen decisions,
splits exactly mapped mixed blocks, and reports accepted or rejected corrections.
Pass 5 adds internal body-flow assembly across confirmed margins with exact source
attribution and real chapter barriers. Canonical text and generic export filtering
keep their existing behavior. The listening policy skips confirmed margins and typed
footnotes, retains uncertain content, and supports explicit inclusion choices. See [the listening contract and acceptance cases](docs/LISTENING_OUTPUT.md).

```swift
let book = try await PdfParser(configuration: .listening).parseAsync(at: url)
let reading = try await book.readingResultAsync()
let blocks = reading.blocks       // Feed logical blocks to app-owned TTS chunking.
let skipped = reading.omissions   // Inspect evidence, reasons, and source spans.
let text = reading.toPlainText()
```

Use `PdfReadingPolicy.includeAll` or customize optional content without reparsing.
Including a margin prevents joins across it; filtering arbitrary content never
creates a new join. The listening parser preset retains margins for inspection;
text already removed by legacy cleanup cannot appear in `omissions`.

The shared macOS/iOS demo now uses this API in Read, with included/skipped/uncertain
inspection, listening options, source navigation, and reading text copy/export.
Choose **Paragraphs & Page Numbers** to inspect body flow across retained margins.
See [the demo guide](Demo/README.md) and [consumer adoption examples](docs/LISTENING_OUTPUT.md).

### Typed semantic output (issue #9, passes 1–6)

Swift apps can access `page.elements`, `chapter.elements`,
`chapter.semanticContent`, and `book.semanticDocument` directly. The new value
models are immutable, `Codable` and `Sendable`, and support typed content,
continuation/new-paragraph/unresolved boundary decisions, and UTF-16 source spans.

**Pass 2 adds same-page semantic paragraph recovery.** Compatible physical lines
are joined using local spacing, margins and typography within an accepted reading
lane. Layout block separators and inline emphasis alone do not split prose. Real
paragraph spacing or repeated first-line indentation can establish a boundary;
conflicting boundaries remain `unresolved` while supported prose keeps its paragraph
type and normalized wraps. Short passages can reuse independently measured body
spacing from compatible same-page lanes or immediately adjacent pages.
Clear typography can identify a heading at level 1. Unsupported regions and
missing/mismatched geometry fall back to `preservedContent`.

**Pass 3 adds supported page and column continuity.** Full outgoing prose and a
compatible incoming margin can form one logical paragraph across adjacent pages.
Column joins additionally require a validated direct reading-order transition.
Real chapters, learned paragraph indents, missing pages and unsupported content
remain barriers. Join offsets/reasons and all contributing source spans are kept.

Use chapter/document elements for logical paragraphs: `page.elements` describes
page-local content. Synthetic sections assign a continued paragraph to its starting
section, even across pages 25→26. Existing 25-page navigation ranges remain intact;
semantic source indexes may extend beyond them. `.never` and manually
created pages retain the conservative whole-page projection. Manually created
legacy chapters preserve their text without fabricated page-level attribution.

```swift
let document = book.semanticDocument
for chapter in document.chapters {
    for element in chapter.elements {
        print(element.kind, element.text, element.sourcePageIndexes)
    }
}

let saved = try JSONEncoder().encode(document)
let restored = try JSONDecoder().decode(PdfSemanticDocument.self, from: saved)
```

**Pass 4 adds shared text, Markdown and HTML conversion.** Defaults include all
retained elements, omit generated chapter titles and return unstyled HTML fragments.
Filters never change the model or merge separate paragraphs.

```swift
let body = book.toPlainText(options: .init(elementFilter: .only([.paragraph])))
let markdown = chapter.toMarkdown(options: .init(
    elementFilter: .excluding([.footnote, .pageHeader, .pageFooter])
))
let html = chapter.toHTML(options: .init(
    includeChapterTitles: true,
    html: .init(format: .document, includesDefaultStyles: true)
))
```

These methods also exist on `PdfSemanticChapter` and `PdfSemanticDocument`.
Parser-produced `chapter.plainText` now uses semantic text with all elements and
no generated title; `htmlPreview` uses complete styled HTML with duplicate titles
suppressed. Manual chapter initializers retain their supplied strings. Canonical
page text, `allPlainText(separator:)`, chapter IDs/navigation and legacy TTS algorithms
retain their contracts. Existing chapter-based consumers receive the corrected text.
Pass 5 adds the rich shared demo. Pass 6 adds review fixes and evaluation/resource
harnesses; Apple runtime/UI validation and measurements remain pending. See
[the final review](docs/SEMANTIC_REVIEW.md) for precise status and limitations.
Compare `page.elements` separately when assessing
semantic differences: page equality/hash retain the canonical text/provenance
contract. See [the semantic API contract](docs/SEMANTIC_OUTPUT.md) for mapping,
limitations, persistence and pass boundaries.

## Chapters and navigation

PDF outline entries are retained as navigation metadata independently from audiobook chapter boundaries. Nested and repeated outline destinations are normalized into monotonic, non-overlapping spoken chapter ranges, and meaningful content before the first chapter is preserved as front matter.

## Audiobook segmentation

PDFKitAudio provides an engine-agnostic convenience segmenter for callers that want bounded text with page provenance. `TTSChunkingConfiguration` controls generic document behavior such as character limits and paragraph preservation; model token limits, prosody, pause durations, retries, and synthesis policy belong in the consuming TTS layer.

```swift
let segments = book.audiobookScript(configuration: TTSChunkingConfiguration(
    maxCharacters: 2_800,
    preferredMinimumCharacters: 700,
    preserveParagraphs: true
))
```

The configuration-based API may pack adjacent short pieces across page boundaries inside the same chapter. Every resulting `AudiobookSegment` carries the exact union `sourcePageRange`, character-weighted confidence, deterministic ordering, and a stable generated ID. Segments never merge across chapter boundaries.

The legacy `audiobookScript(maxCharsPerSegment:)` API remains page-bounded so existing callers do not silently receive wider provenance ranges.

Chunking prefers paragraph and Foundation sentence boundaries, then clause/word boundaries. A hard split is reserved for an unbroken token that exceeds the maximum, and Swift grapheme-cluster indexing keeps Unicode characters intact.

## Async parsing, progress, and cancellation

For UI-driven imports and large/bulk workflows, use the async API instead of manually wrapping synchronous parsing in `Task.detached`:

```swift
let parser = PdfParser(configuration: PdfParserConfiguration(
    ocr: PdfOCRConfiguration(mode: .auto),
    layout: PdfLayoutConfiguration(mode: .auto),
    extractCoverImage: false,
    retainNativeText: false
))

let book = try await parser.parse(at: pdfURL, progress: { progress in
    print("\(progress.stage): \(progress.completedPages)/\(progress.totalPages)")
})
```

When progress is not needed, `parseAsync(at:)` and `parseAsync(data:)` provide the shorter form:

```swift
let book = try await parser.parseAsync(at: pdfURL)
```

The older synchronous `parse(at:)` and `parse(data:)` APIs remain source-compatible, including when called from an async context. The progress-reporting async overload therefore requires the `progress:` label instead of using a default that could shadow an existing synchronous call.

`PdfParseProgress` reports these high-level stages: `loading`, `extracting`, `cleaning`, `buildingChapters`, `finishing`, and `finished`. Extraction progress uses monotonic completed/total source-page counts. Layout reconstruction intentionally remains part of `.extracting`; it does not add another public progress stage.

Progress callbacks run on the parser task's executor. Callers that update UI should hop to `MainActor` rather than assuming main-thread delivery.

Async parsing preserves Swift task cancellation as `CancellationError`. Cancellation is checked before every source page, immediately before OCR rendering/recognition, immediately after OCR returns, around page-local layout units, and around document-wide cleanup/chapter/cover work. Vision recognition itself is synchronous, so one OCR page is the maximum non-interruptible unit.

PDFKit access is intentionally serial rather than page-parallel. Each page is processed inside an autorelease pool, OCR thumbnails are page-scoped, and no rendered page images are retained by `PdfBook`. Full layout graphs are also page-scoped; only compact document-cleanup fingerprints may survive until document cleanup. Cover rendering is deferred until text/chapter work is complete, remains bounded to a small thumbnail, and can be disabled for bulk imports.

The package deliberately does not add an `AsyncSequence` page-streaming API yet. Stage/page progress is the smaller public surface unless a real standalone use case demonstrates a need for streaming partial page objects.

## Shared macOS and iOS demo

A shared SwiftUI demo lives in `Demo` and is generated with XcodeGen. It has separate macOS 15+ and iOS 26+ targets while reusing the same source files. The generated `.xcodeproj` is intentionally not committed.

Requirements:

```sh
brew install xcodegen
```

Generate and open the project:

```sh
make example-open
```

Build it from the command line:

```sh
make example-build
```

Or build and launch it:

```sh
make example-run
```

The demo bundles `Demo/sample.pdf` and supports user-selected PDFs, listening
previews and policy choices, rich semantic rendering, ordered element/source inspection, and exact configurable
text/Markdown/HTML previews with copy/export. Source PDF, selected page text and
raw native text are separate views. Samples also include small original PDFs for
wraps, paragraphs, inline emphasis, page/column transitions, uncertain structures
and an optional 27-page synthetic-section boundary. A clearly labeled manual
typed-content gallery demonstrates every exposed element kind without claiming
parser detection. See [Demo/README.md](Demo/README.md) for the inspection workflow
and platform validation steps.

The macOS demo uses bundle identifier `com.hoangbkit.pdfkit.demo`; the iOS demo uses `com.hoangbkit.pdfkit.demo.ios`. Both import the package through a local Swift package dependency (`..`), so the demo always exercises the checkout being edited.

## Current limitations

The analyzer is intentionally not a general document-understanding model. It can still fall back or produce only degraded-but-readable order for:

- highly graphical magazine/poster pages with many overlapping floating boxes
- arbitrary forms, diagrams, equations, and layouts where text meaning depends on graphics
- deeply nested, merged-cell, or visually semantic tables that require structural understanding beyond repeated geometry
- vertical writing systems; horizontal CJK is supported but vertical CJK remains outside the intended scope
- malformed or unusual embedded text encodings where PDFKit itself cannot expose trustworthy text/geometry
- scanned languages or scripts not supported by the Vision version on the target OS release
- layouts whose geometry is too ambiguous to cross the conservative confidence/acceptance gates

These cases keep the selected-text fallback permanently. The package does not silently drop sidebars/tables or force a low-confidence reconstructed order merely because layout mode is `.auto` or `.always`.

## Development

Run the package regression suite with:

```sh
swift test
```

Unit tests generate deterministic small PDFs at runtime. The layout suite includes a large positioned fixture matrix plus adversarial geometry and quality/performance gates. The shared demo bundles `Demo/sample.pdf` for manual checks. CI remains manually triggered: Fast CI runs package tests and builds both macOS and iOS Simulator demos; Full CI runs the macOS 15 Intel, macOS 15 Apple Silicon, and macOS 26 Apple Silicon matrix and additionally builds the iOS Simulator demo on the macOS 26 runner. The package supports macOS 15+ and iOS 26+.

Layout diagnostics remain internal on purpose. Future problematic PDFs should be investigated through `PdfLayoutDiagnostics` snapshots rather than adding one-off production logging or widening the public API.

The original hardening plan is retained in `PLAN.md` for historical design context. `PHASE_STATUS.md` records the completed package-hardening work. `LAYOUT_ANALYZER_PLAN.md` records the geometry-first layout design, and `IMPLEMENTATION_STATUS.md` tracks its phase-by-phase implementation.
