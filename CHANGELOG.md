# Changelog

Notable user-facing changes to PDFKitAudio are recorded here. This file starts with
the changes after the `1.1.0` tag; earlier releases are not retroactively
summarized.

## [1.2.1] — 2026-12-03

This is a **patch correctness release** built from changes since `1.2.0`, with no
public API changes. It fixes layout/reading-order, Unicode, and chaptering bugs,
eliminates quadratic/cubic hot spots, and resolves the outline-recursion and
long-paragraph-join resource risks noted in `1.2.0`.

### Fixed

- **Strict weak ordering in layout and reading-order sorting:** Replaced the
  non-transitive pairwise `rowTolerance` comparator in `PdfReadingOrderResolver`
  with deterministic visual row grouping and precomputed geometric ranks for
  topological tie-breaking, and quantized `1e-6` epsilon comparators across
  line/block/region/role/table sorting to guarantee deterministic, crash-free
  ordering.
- **Multi-column heading precedence edges:** Scoped `PdfLayoutRoleClassifier`
  heading-to-next-block edges to the heading's own column in columnar regions
  (and horizontally overlapping blocks elsewhere), eliminating high-confidence
  backward cross-column cycles that could scramble column reading order or
  trigger page fallbacks.
- **Pull-quote deferral without breaking chains or footnote placement:**
  Bridged predecessor-to-successor links before removing a pull quote's
  geometric edges, anchored region-scoped pull quotes before subsequent
  regions, and deferred pull quotes before attaching footnote/caption edges so
  column order and footnote placement remain intact.
- **Complete block partitioning around spanning elements:** Replaced
  vertical-cursor band slicing in `PdfLayoutRegionDetector` with an exact
  partition across bands and spanning-region companions so blocks sharing a
  baseline with or overlapping a spanning element are never dropped into a dead
  zone.
- **UTF-16 line-range safety for Unicode whitespace and CRLF:** Unified
  trimming and leading-offset measurement in `PdfSemanticPageEvidence.textLines`
  on `Character.isWhitespace` (preventing shifted or out-of-bounds ranges on
  `U+2028`/`U+2029` separators) and normalized `\r\n`/`\r` line endings in
  `markingSourceBreaks`.
- **Top-of-page classification in simple multi-column layouts:** Updated
  `PdfSimpleColumnLayout` to walk upward from `bodyTop` and check gutter
  crossing, vertical contiguity, and prefix barriers before assigning a line to
  a column lane, keeping headers above titles and RTL top spans in `prefix`.
- **Paragraph continuity across dehyphenated line wraps:** Retained real entry
  and exit line geometry (`leadingRect`, `trailingRect`, and internal physical
  line steps) in `PdfSemanticPageEvidence` without synthesizing a fake
  single-line box, preventing default `dehyphenatesLineWraps = true` cleanup
  from shattering paragraphs into `.preservedContent` fragments.
- **Cycle and depth guards in `PdfTOCParser`:** Added ancestor-cycle detection,
  maximum outline depth (`64`), and node-count bounds (`100_000`) to prevent
  stack overflow on malformed or deeply nested PDF outlines (resolving the
  outline-recursion risk noted in `1.2.0`).
- **Rotated single-column semantic evidence:** Removed the `page.rotation == 0`
  short-circuit from `PdfPositionedTextExtractor.semanticCandidates` and
  `nativeTextPreservingParagraphs`, leveraging existing rotation-aware
  normalized geometry on `.auto` fast-path pages.
- **Non-finite / non-positive font-size safety:** Filtered `NaN`, infinite, and
  `<= 0` font sizes in `PdfLayoutLine.semanticFontSize` and
  `PdfPositionedTextExtractor.styleHints` before sorting and aggregation.
- **UTF-16 surrogate pair safety during glyph-gap splitting:** Advanced
  `PdfPositionedTextExtractor.nativeGlyphs` by 2 UTF-16 code units across
  lead/trail surrogate pairs so non-BMP characters (e.g. mathematical symbols,
  emoji, CJK Ext B) are never sliced across column fragments.
- **Row-matching window in line reconstruction:** Anchored
  `PdfLayoutLineBuilder.bestRowIndex` on immutable `seedMidY` and scaled the
  search window by fragment and row height so large-font headings and expanding
  rows no longer break early and split same-baseline fragments.
- **Compacted fallback chapters:** Eliminated empty ghost chapters in
  `PdfChapterBuilder.buildFallbackPageChunks` when a subsequent 25-page chunk's
  content is fully absorbed into the preceding section's continuing paragraph,
  expanding the owning chapter's `pageRange` and renumbering `order`
  accordingly.
- **Same-page paragraph preservation and CJK spacing in `audiobookScript`:**
  Updated `PdfBook.packAdjacentPieces` to keep distinct same-page paragraphs
  separate when `TTSChunkingConfiguration.preserveParagraphs` is `true` and to
  use `TTSChunker.separatorBetween` so CJK chunks are joined without spurious
  ASCII spaces.

### Performance

- **Linear-time span validation and multi-page paragraph joining:** Replaced
  repeated `O(spans × length)` UTF-16 indexing in `PdfSemanticElement.init`
  with single-pass scalar-boundary validation and added an in-place
  `PdfSemanticTextJoiner.Builder` in `PdfSemanticContentBuilder` and
  `PdfReadingFlowBuilder`, eliminating `O(pages³)` blowup on long multi-page
  paragraphs (resolving the long-join resource risk noted in `1.2.0`).
- **Sweep-line gutter detection:** Replaced the `O(N³)` full-page blocker scan
  in `PdfSimpleColumnLayout.persistentGutters` with an active vertical overlap
  sweep.

### Documentation

- Consolidated 18 Markdown files (including historical PR/phase plans and
  fixture notes) into 7 focused guides, adding
  [Architecture](docs/ARCHITECTURE.md) and [Testing & Benchmarks](docs/TESTING.md).

### Behavior notes

- Fallback 25-page chapters whose content is entirely absorbed by an earlier
  continuing paragraph are now compacted instead of remaining empty chapters.
- `audiobookScript(configuration:)` with `preserveParagraphs == true` now keeps
  short same-page paragraphs in separate segments rather than re-packing them.

## [1.2.0] — 2026-10-14

This is a **minor, additive release** built from the changes since `1.1.0`,
including the typed semantic output merged to `master` and
[listening output PR #13](https://github.com/hoangbkit/PDFKitAudio/pull/13).

### Added

- **Typed semantic output:** `PdfPageContent.elements`,
  `PdfChapter.elements` / `semanticContent`, and
  `PdfBook.semanticDocument` expose paragraphs, headings, lists, and other
  structures with boundary decisions, continuation metadata, and source spans.
  The value models are immutable, Codable, and Sendable where applicable.
- **Semantic conversion:** `toPlainText(options:)`,
  `toMarkdown(options:)`, and `toHTML(options:)` on the supported book,
  chapter, and semantic-document types. Conversion filters are presentation
  choices; they do not change the parser's source text or decisions.
- **Listening output API:** `PdfBook.readingResult(policy:)` and
  `readingResultAsync(policy:)` return a `PdfReadingResult` with
  `items`, included `blocks`, inspectable `omissions`, and
  `toPlainText(separator:)`. Reading items retain their type, decision,
  evidence, policy reason, contributing semantic element IDs, and cleaned-page
  source spans. The same policy APIs are available on
  `PdfSemanticDocument`, without parser-only reconstruction evidence.
- **Listening preset:** `PdfParserConfiguration.listening` uses minimal
  cleanup to keep margins available for later skip decisions. Existing default
  parser configuration is unchanged. `PdfReadingPolicy.listening`,
  `.includeAll`, and customizable footnote, caption, table, running-matter,
  and kind-level overrides allow apps to change speech inclusion without
  reparsing the PDF.
- **Diagnostics:** `PdfPageContent.semanticDiagnostics` records
  evidence-alignment, pagination, reconciliation, and conservative fallback
  reasons with cleaned-page source coordinates where applicable.
- **Shared demo:** Reading view with Included / Skipped / Uncertain / All
  inspection, source-span navigation, policy controls, and text copy/export.
  On iOS, the home screen lists chapters; a chapter opens into a full-height
  content view, with controls moved into a toolbar-presented settings sheet.

### Improved and fixed

- Reconstruct compatible logical paragraphs across physical line wraps, accepted
  block/column transitions, and supported page boundaries while retaining
  meaningful paragraph, chapter, and structural barriers.
- Recognize corroborated page numbers and repeated running headers/footers using
  shared geometry, typography, and sequence evidence, including supported inset,
  sparse, and dash-decorated folios. Confirmed margins can be skipped without
  becoming spoken text.
- Reconcile provisional semantic elements with document-level evidence,
  including splitting exactly attributable mixed blocks, preserving uncertain
  content, and retaining source-ownership information.
- Allow a body paragraph to continue across **confirmed omitted** running
  matter when the independent continuation checks pass. Retained omission items
  remain separately inspectable; including running matter blocks a join across
  that content. Excluding an arbitrary caption/footnote/table does **not**
  authorize a new join.
- Improve conservative evidence recovery after partial line-alignment failures:
  ambiguous, reordered, or unsupported regions remain readable and do not
  trigger speculative paragraph joins.
- Preserve canonical page text, source attribution, and the existing
  audiobook-script / chunking paths separately from the new listening result.

### Compatibility and behavior notes

- The new APIs are additive; existing `PdfParser` initializers,
  `PdfBook.allPlainText()`, `PdfChapter.plainText`, conversion paths, and
  audiobook segmentation remain available. **Using the new listening output
  requires an explicit consumer migration.**
- One intentional parsing/cleanup behavior change: when reliable line evidence
  is available, a rejected running-matter candidate no longer falls back to
  deletion solely because it is first or last in the selected text. Legacy
  text-only cases retain their existing recurrence requirements.
- `readingResult()` returns **logical reading blocks**, not synthesis-sized
  TTS chunks. Apps still own chunking, synthesis, caching, and playback.
- `sourceElementIDs` reference elements of the input semantic document.
  `PdfSourceSpan` source ranges use **UTF-16 offsets into cleaned
  `PdfPageContent.text`**, not raw PDF glyph or exported-text offsets.
- `omissions` reports retained skipped content only. Text already removed by
  a legacy cleanup configuration cannot be restored or inspected with the
  reading API. Use the listening preset when that evidence is needed.
- Serialized/manual semantic documents do not carry private parser evidence;
  a header/footer label alone is not proof that it should be skipped.
- Minimum supported platforms remain **macOS 15** and **iOS 26**.

### Migration example

```swift
import PDFKitAudio

// Prefer this preset for PDF-to-speech imports.
let parser = PdfParser(configuration: .listening)
let book = try await parser.parseAsync(at: pdfURL)
let reading = try await book.readingResultAsync(policy: .listening)

// Feed logical blocks, not page.text or chapter.plainText, to the app's
// existing speech segmentation pipeline.
for item in reading.blocks {
    let spokenText = item.element.text
    let sourceSpans = item.element.sourceSpans
    // App-owned TTS chunking / scheduling uses spokenText.
}

// Optional inspection of retained content excluded from speech.
let skipped = reading.omissions
```

For chapter-based apps (such as Spokio and ReadAloud), group reading items by
their **first contributing semantic element's owning chapter**, instead of
splitting joined paragraphs at physical page or artificial section boundaries.
Keep meaningful block boundaries and source locators when adapting to app
storage. Updating those consuming apps is separate from the package release.

### Known limitations and validation

- Paragraph reconstruction remains conservative: incomplete geometry, unsafe
  reading order, unsupported layouts, or ambiguous evidence may leave
  paragraphs unresolved or content preserved rather than guessing. Mixed
  meaningful title/folio text within a single physical line still needs more
  precise evidence for partial-line separation.
- Page-number and running-matter detection depends on corroboration; isolated,
  short, or atypical documents may keep numbers readable rather than
  incorrectly omitting meaningful text.
- The unsafe font-size-to-`Int` conversion identified in
  [issue #14](https://github.com/hoangbkit/PDFKitAudio/issues/14)
  is guarded against nonfinite, nonpositive, and unrepresentable metadata,
  with dedicated fingerprint-builder regression tests. Deeply nested outlines
  and repeated very-long paragraph joins retain **unresolved stack/resource
  risks**. These are source-review findings, **not** demonstrated crashes on
  ordinary PDFs.
- CI exercises the package and demo on Apple toolchains, but green unit tests
  do not establish accuracy or performance across arbitrary real-world PDFs.
  Real-document, device, OCR-recognition, and long-book memory/time validation
  should be completed before treating the new pipeline as fully hardened.

### Further documentation

- [Listening-output contract and acceptance cases](docs/LISTENING_OUTPUT.md)
- [Typed semantic-output documentation](docs/SEMANTIC_OUTPUT.md)
- [Demo usage and platform notes](Demo/README.md)
- [PR #13](https://github.com/hoangbkit/PDFKitAudio/pull/13)

[Unreleased]: https://github.com/hoangbkit/PDFKitAudio/compare/1.2.1...develop
[1.2.1]: https://github.com/hoangbkit/PDFKitAudio/compare/1.2.0...1.2.1
[1.2.0]: https://github.com/hoangbkit/PDFKitAudio/compare/1.1.0...1.2.0
