# Listening Output

PDFKitAudio provides a dedicated listening pipeline (`PdfReadingResult`, `PdfReadingPolicy`, and `PdfParserConfiguration.listening`) for document-to-audio apps such as Spokio and ReadAloud. The package owns PDF interpretation, running-matter decisions, and logical paragraph assembly; consuming apps own TTS chunking, synthesis, playback, queues, and user preferences.

## Product Contract

No `PdfReadingItem` represents a model token limit, audio job, or synthesis chunk—each item is a logical reading block or inspectable omission.

| Content | Listening Default (`PdfReadingPolicy.listening`) |
| --- | --- |
| Supported body prose | Read reconstructed logical paragraphs |
| Genuine headings & list items | Read separately; preserve meaningful boundaries |
| Confirmed pagination & repeated running matter | Skip, with explicit evidence |
| Typed footnotes | Optional; omitted by default |
| Captions & tables | Optional; included unless caller excludes them |
| Uncertain / preserved content | Read, preserving intentional line structure |
| Code, poetry & formulas | Preserve structure; do not flatten as prose |

Skipping content via user preference never proves it is running matter and never authorizes joining surrounding prose. Only independently confirmed running matter may be crossed during body-flow assembly when all continuation gates pass.

## Public API & Quick Start

```swift
import PDFKitAudio

// Parse once with minimal cleanup so margins remain inspectable.
let parser = PdfParser(configuration: .listening)
let book = try await parser.parseAsync(at: pdfURL)

// Derive finalized spoken blocks and inspectable omissions.
let reading = try await book.readingResultAsync(policy: .listening)
let blocks = reading.blocks        // Logical reading items for app-owned TTS splitting.
let skipped = reading.omissions    // Retained skipped items with evidence & policy reasons.
let text = reading.toPlainText()

// Change inclusion preferences without reparsing, OCR, or re-classification.
var policy = PdfReadingPolicy.listening
policy.includesFootnotes = true
policy.includesTables = false
let adjusted = try book.readingResult(policy: policy)
```

### Configuration & Policy Types

- **`PdfParserConfiguration.listening`:** Uses `.minimal` cleanup so confirmed headers, footers, and page numbers remain in canonical page text and can appear in `reading.omissions`. All other parser settings match the default configuration.
- **`PdfReadingPolicy`:**
  - `.listening` — skips confirmed running matter and typed footnotes; retains body, headings, lists, captions, tables, code/poetry/formulas, and uncertain content.
  - `.includeAll` — reads everything.
  - Properties: `includesFootnotes`, `includesCaptions`, `includesTables`, `includesRunningMatter`, plus kind-level `overrides` (`read`/`skip`, which take precedence and report `.userOverride`).
  - Including a confirmed margin prevents joining across it so spoken source order stays intact; excluding a footnote, caption, or table never authorizes a new join.
- **`PdfReadingResult` & `PdfReadingItem`:** Immutable, `Codable`, `Hashable`, `Sendable` values containing a title, schema version, and ordered items. Each item carries:
  - `element`: a `PdfSemanticElement` with text, spans, leading boundary, and continuations.
  - `sourceElementIDs`: non-empty, unique, ordered IDs referencing elements in `book.semanticDocument` (multiple items may reference one split source element).
  - `decision.disposition`: `.read` or `.skip`.
  - `decision.evidence`: `.supportedContent`, `.confirmedPagination`, `.confirmedRunningMatter`, or `.uncertainContent` (categorical declarations supplied by the evidence pipeline, never inferred from element kind alone).
  - `decision.reason`: `.includeByDefault`, `.skipRunningMatter`, `.optionalContent`, or `.userOverride`.
- **Sync & async factories:** Both `book.readingResult(policy:)` and `book.readingResultAsync(policy:)` share one implementation and never re-run extraction, OCR, or classification. The async variant checks task cancellation between pages, elements, and mapping operations.
- **Standalone `PdfSemanticDocument` / manual books:** `document.readingResult(policy:)` (and manually constructed books) apply policy without reconstructing flow. Because serialized or manual semantic documents do not carry private parser proof, a `pageHeader`/`pageFooter` kind alone receives `.uncertainContent` and stays readable unless excluded via `overrides`. Persist `PdfReadingResult` when finalized omission evidence must survive `Codable` round-trips.
- **Errors & rendering:** Invalid/duplicate/blank source IDs throw `PdfReadingError.invalidSourceElementIDs`; inconsistent factory occurrence accounting throws `.invalidSourceMapping`. `reading.toPlainText(separator:)` concatenates finalized `blocks`, preserving intentional internal line breaks without adding metadata titles.

## Ordering, Provenance & Canonical Separation

- **Anchored ordering:** Items follow accepted source order anchored at each item's first contributing occurrence. A paragraph joined across pages appears once at its starting occurrence while omitted headers/footers keep their own items and attribution. Filtering `blocks` yields reading order; filtering `omissions` yields omission order. Do not concatenate all `items` to reconstruct a page because source spans can interleave across joined and omitted items.
- **UTF-16 source spans:** All `PdfSourceSpan.sourceRange` values index **cleaned `PdfPageContent.text`** (not raw PDF glyphs or exported text). Joined paragraphs exclude skipped running-matter text from their spans.
- **Retained omissions only:** `omissions` reports retained skipped content only. Content already deleted by legacy/default cleanup (`.audiobookDefault`) has no cleaned-text span and cannot be recovered or restored by `.includeAll`. Use `PdfParserConfiguration.listening` whenever inspectable omissions are needed.
- **Non-mutating derived view:** Computing a reading result never mutates canonical pages, `allPlainText(separator:)`, `chapter.plainText`, generic export filters, or legacy `audiobookScript` outputs.
- **Chapters vs. artificial sections:** Real TOC/detected chapter starts are semantic barriers. Artificial 25-page fallback sections are not—a joined paragraph belongs to the section containing its first contributing source page.

## Evidence Recovery & Diagnostics

Native PDFKit selections and Vision OCR observations share a compact page-local line-evidence contract (normalized geometry, font size, provisional role/signals, lane/block identity, accepted reading-order/column edges, explicit breaks, and discretionary-hyphen cues) that is discarded after reconstruction.

- **Conservative partial recovery:** Exact sequential line alignment is preferred. If a local mismatch occurs, recovery aligns only lines whose text is unique in both streams and mutually ordered; repeated or crossing matches stay uncertain, unmatched lines keep source text without borrowed geometry, and wholly unmapped pages fall back to `preservedContent`. Candidate gaps and recovered pages block speculative cross-page joins and context donation.
- **Diagnostics (`PdfPageContent.semanticDiagnostics`):** Compact `PdfSemanticDiagnostic` records (stable reason code + optional cleaned-page UTF-16 `sourceRange`) explain missing/invalid geometry, alignment mismatches, cleanup mapping failures, unreliable order, pagination rejections, and reconciliation outcomes (`reconciliationConfirmedRunningMatter`, `reconciliationSplit`, `reconciliationRejectedMapping`, `reconciliationProtectedStructure`). Diagnostics contain no extracted text, survive `retainNativeText: false`, and do not affect canonical page equality or hashing.

## Shared Pagination & Running-Matter Detection

`PdfPaginationPattern` and `PdfDocumentRunningMatter` resolve document evidence once before cleanup; cleanup applies its removal policy while semantic reconstruction consumes the same frozen decisions for retained lines.

- **Supported patterns:** Decimal and Roman folios, explicit labels (`Page N`), dash decoration, totals (`N / M`), and running-text-plus-number forms with an explicit separator (e.g., `Some Book • 17`).
- **Corroboration:** Grouping by page side, format/total, and printed-number offset requires at least three original, independently separated sequence members establishing compatible placement and typography. Mirrored margins are supported. Sequence-backed candidates may occupy the outer quarter; standalone labeled folios require the outer 12% and body separation. Sparse pages can reuse an established placement, and independently identified chapter openings can support a moved folio.
- **Safeguards:** Roman/decimal formats and numbering resets require separate corroboration; gaps over eight physical pages split runs. Strong headings, table cells, genuine list markers, referenced footnotes, crowded/unmappable candidates, and repeated narrative sentences stay protected. Repeated running titles keep their first meaningful occurrence (preferring confident chapter headings). Splitting mixed title/folio text on a single physical line is not inferred from punctuation alone.
- **Cleanup compatibility note:** When reliable line evidence is available, a rejected running-matter candidate never falls back to deletion solely because it sits first or last in selected text. Text-only callers and `.never` layout retain legacy recurrence heuristics.

## Bounded Element Reconciliation

Before temporary page evidence is released, `PdfSemanticReconciler` inspects every provisional element (including whole-page fallbacks) against the frozen document decisions in a single non-iterative pass:

- A confirmed line must have valid aligned geometry, current cleaned-page coordinates, one owning element, and an exact monotonic source-to-output mapping. Ambiguous, stale, or many-to-one mappings preserve the original element and emit a rejection diagnostic.
- Supported mixed blocks split cleanly into individually attributable running matter and residual content whose concatenation reproduces the original element text verbatim. Residual text from an over-broad header/footer becomes `preservedContent`; explicit code, poetry, tables, formulas, strong roles, and genuine list markers stay protected.
- Untouched elements keep their IDs; split/changed elements receive deterministic IDs with clipped/rebased spans and updated boundary/continuation metadata.

## Body-Flow Assembly

`PdfReadingFlowBuilder` walks accepted source order using compact retained proofs (confirmed running-matter identities, eligible body edges, and accepted same-page connections—no line text, PDFKit objects, or layout graphs):

- Crosses only **confirmed omitted** running matter; never searches past headings, footnotes, captions, tables, code, poetry, formulas, lists, or uncertain blocks.
- Reuses same-page spacing/indentation/style checks, validated column edges, and cross-page continuity rules (consecutive page indexes, independent body profiles, compatible style/direction, page-edge placement, and line fullness/margin return).
- Uses the shared text joiner (discretionary-hyphen repair, CJK spacing, UTF-16 output offsets, full source-span attribution) and records `confirmedRunningMatter` as the continuation reason.
- Confirmed repeated headers (such as a running `"Chapter II"` header) are excluded from heuristic chapter detection so they do not create false chapter splits.

## Consumer Adoption (Spokio & ReadAloud)

Parse once with `.listening`, keep the immutable `PdfBook` while toggling user preferences, and feed `reading.blocks` into the app's own TTS chunker/scheduler:

```swift
var parserConfig = PdfParserConfiguration.listening
parserConfig.extractCoverImage = false
let book = try await PdfParser(configuration: parserConfig).parseAsync(at: pdfURL)

var policy = PdfReadingPolicy.listening
policy.includesFootnotes = false
let reading = try await book.readingResultAsync(policy: policy)

for item in reading.blocks {
    let spokenText = item.element.text
    let sourcePages = item.element.sourcePageIndexes
    let sourceSpans = item.element.sourceSpans
    // Pass spokenText to app-owned TTS splitting/playback; keep sourcePages/sourceSpans for navigation.
}

// Optional user-visible explanation of skipped margins/notes.
let skippedItems = reading.omissions
```

For chapter-based apps, group reading items by their **first contributing semantic element's owning chapter** rather than splitting joined paragraphs at physical pages or artificial 25-page sections. Replace `allPlainText()` or filtered generic exports as speech input—filtering an export never reassembles body prose across removed margins.

See [Demo/README.md](../Demo/README.md) for the interactive macOS/iOS inspection workflow and [TESTING.md](TESTING.md) for listening regression suites.
