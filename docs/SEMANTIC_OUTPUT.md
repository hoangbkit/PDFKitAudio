# Semantic Output

PDFKitAudio exposes typed document structure through `PdfPageContent.elements`, `PdfChapter.elements`, `PdfChapter.semanticContent`, and `PdfBook.semanticDocument` for apps that render extracted content or own their own TTS segmentation. For finalized spoken blocks and inspectable omission decisions, see [LISTENING_OUTPUT.md](LISTENING_OUTPUT.md).

## Swift API

- `PdfSemanticDocument`: title, schema version, and ordered semantic chapters.
- `PdfSemanticChapter`: chapter identity, title, order, and ordered elements.
- `PdfSemanticElement`: stable content-derived ID, typed content, source spans, internal `continuations`, and an optional `leadingBoundary` decision immediately before it.
- `PdfSemanticContent`: paragraphs, headings (positive levels), list items with optional markers, code with an optional language, poetry, preserved table/formula text, captions, footnotes, page headers/footers, and unclassified `preservedContent`.
- `PdfSemanticBoundary`: `continues`, `newParagraph`, or `unresolved`, with typed evidence reasons (categorical decisions, not calibrated probabilities).
- `PdfSemanticContinuation`: a supported join inside an element, at the incoming text's UTF-16 `outputOffset`, with reasons such as page or column transitions.
- `PdfSourceSpan` / `PdfTextRange`: half-open UTF-16 interval attribution to cleaned page text.

All document, content, and range values conform to `Codable`, `Hashable`, and `Sendable`. Initializers and decoders validate positive heading levels, UTF-16 scalar-boundary ranges, continuation offsets, and page indexes. Element IDs derive from role payload and provenance; callers may supply explicit IDs when creating manual elements (duplicate manual elements without provenance need distinct explicit IDs if placed in the same list).

```swift
let paragraph = try PdfSemanticElement(
    content: .paragraph(text: "Complete prose supplied by the caller."),
    leadingBoundary: .init(decision: .newParagraph, reasons: [.explicitParagraph])
)
let heading = try PdfSemanticElement(content: .heading(level: 2, text: "Overview"))
let item = try PdfSemanticElement(content: .listItem(marker: "•", text: "An item"))

let document = PdfSemanticDocument(title: "Document", chapters: [
    PdfSemanticChapter(
        id: "chapter-1",
        title: "Chapter",
        order: 0,
        elements: [heading, paragraph, item]
    )
])
```

Typed cases allow manual construction without implying that the parser automatically recognizes every role. Tables and formulas preserve text rather than inferring cell grids or LaTeX. Array order is authoritative; `order` is chapter metadata and never reorders caller-supplied arrays.

## Parser Extraction & Compatibility Projection

- `PdfPageContent.elements` contains page-local elements reconstructed when accepted reading order and geometry support them.
- `PdfChapter.semanticContent` and `PdfBook.semanticDocument` expose document-level elements (including supported cross-page/column joins) without another extraction pass.
- When geometry is unavailable or cannot be aligned safely to cleaned selected text, the page remains a single `preservedContent` element. `.never` layout mode captures no geometry and keeps this whole-page projection.
- Gaps in retained source page indexes carry `missingOrEmptyPage`; whitespace-only pages remain excluded by chapter policy.
- Legacy `PdfChapter` initializers without explicit `elements` preserve supplied `plainText` as unclassified content without fabricated source spans. Manual initializers never rewrite supplied `plainText`, `htmlPreview`, metrics, or IDs; conversion methods operate on semantic elements independently.
- `PdfPageContent` equality and hashing continue to compare canonical text/provenance fields; compare `elements` or `semanticDocument` explicitly to inspect semantic differences.
- Canonical page text (`page.text`), `allPlainText(separator:)`, TOC navigation, and legacy TTS chunking retain their contracts.

## Paragraph Reconstruction & Textual Fallback

Local line-height, font, spacing, and margin profiles guide prose decisions within an accepted reading lane:

- **Wrap collapsing:** Supported physical line wraps collapse with script-aware spaces and evidenced discretionary-hyphen joins. Real paragraphs stay separate; code, poetry, lists, and unsupported structures preserve source line breaks.
- **Body spacing & indentation:** Body spacing is learned from the densest cluster of at least two compatible adjacent-line steps (within 18%), excluding explicit blanks, structural barriers, typography shifts, and gaps above three line heights (uniform double spacing remains a wrap pattern). Clear paragraph gaps, modest gaps after short completed lines with margin returns, or repeated first-line indentation establish paragraph boundaries.
- **Context borrowing:** Short passages can borrow an independently measured body spacing step from a compatible same-page lane or immediately adjacent page (requiring ≥3 eligible lines, matching writing direction, compatible font/height/width, and agreement within 18% among equally eligible donors). Margins and indentation remain strictly local; borrowed profiles never propagate or authorize page/column joins.
- **Type vs. boundary separation:** Supported prose retains `.paragraph` type even when its outer boundary is `.unresolved`. Unresolved boundaries keep fragments separate rather than speculating.
- **Headings:** Native semantic font sizes are weighted by non-whitespace run length. Clear typographic/spatial separation from adjacent body lines can identify level-1 headings; deeper heading hierarchy is not inferred.
- **Bounded text cues:** A full-width margin-aligned body line ending in a letter/number followed by a lowercase continuation can resolve a modest spacing outlier (up to 1.45× body baseline) or support a near-full (≥75%) page/column transition, while still obeying all font, margin, indentation, blank-line, order, and structural gates. Punctuation or capitalization alone never creates or promotes a paragraph.

Recovery is heuristic: long verse, sparse pages, unusual typography, and ambiguous layouts may stay unresolved or preserved.

## Retained Page Numbers & Running Matter

Pagination patterns are excluded before learning body spacing profiles. Confirmed top/bottom running matter is classified as `pageHeader` or `pageFooter` with intact source text and UTF-16 attribution; ambiguous edge numbers remain `preservedContent` with unresolved boundaries.

Running-matter detection and bounded element reconciliation are shared with the listening pipeline; see [LISTENING_OUTPUT.md](LISTENING_OUTPUT.md) for corroboration rules, reconciliation, and `.minimal` cleanup behavior.

```swift
let options = PdfConversionOptions(
    elementFilter: .excluding([.pageHeader, .pageFooter])
)
let text = book.toPlainText(options: options)
```

In generic exports, retained page numbers remain structural barriers during semantic assembly: filtering hides them in output without retroactively joining prose across them. Use `book.readingResult(policy:)` when paragraphs should continue across confirmed omitted running matter.

## Page & Column Continuity

Consume chapter or document elements for complete logical paragraphs; `page.elements` is strictly page-local.

- **Page transitions:** Evaluated after cleanup only between directly adjacent source pages and directly adjacent body paragraphs. Real TOC/detected chapter boundaries, empty/missing pages, and intervening non-body elements are barriers. Both edges require independent body profiles (≥3 lines, measured spacing, compatible writing direction and font within 15%), outgoing text reaching the lower page zone (bottom ≥65%), and incoming text starting in the upper zone (top ≤35%). Full outgoing lines (≥88% width) with margin-aligned incoming lines support continuation; learned incoming indents or short completed outgoing lines separate paragraphs.
- **Column transitions:** Additionally require ≥0.80 reading-order/region/column confidence, no geometry fallback/conflict, direct adjacency in final order, and an upward return to the next column's starting zone.
- **Metadata:** Internal joins are recorded in `element.continuations` (validated UTF-16 `outputOffset` after any inserted separator) while `leadingBoundary` describes only the boundary preceding the element.

## Synthetic 25-Page Sections

When a PDF has no TOC or detected chapters, fallback navigation groups pages in 25-page sections. Semantic continuity is resolved across the full document before section assignment:

- A paragraph belongs once to the section containing its first source page (e.g., a paragraph starting on page index 24 and continuing onto 25 belongs to the first section).
- `PdfChapter.pageRange` and chapter IDs keep their navigation contracts; use `chapter.semanticContent.sourcePageIndexes` and element spans for exact semantic attribution.
- If a trailing fallback section's content is fully absorbed into a preceding continuing paragraph, empty ghost chapters are compacted and the owning chapter's `pageRange` expands accordingly. Exports omit empty sections and their generated titles.

## Shared Conversion API

`toPlainText(options:)`, `toMarkdown(options:)`, and `toHTML(options:)` are available on `PdfSemanticChapter`, `PdfSemanticDocument`, `PdfChapter`, and `PdfBook`. They perform a single filtered traversal without running extraction, OCR, or re-inference.

```swift
let options = PdfConversionOptions(
    elementFilter: .excluding([.footnote, .pageHeader, .pageFooter]),
    includeChapterTitles: false
)
let text = book.toPlainText(options: options)
let markdown = book.toMarkdown(options: options)
let html = book.toHTML(options: .init(
    elementFilter: .only([.paragraph, .heading]),
    includeChapterTitles: true,
    html: .init(format: .document, includesDefaultStyles: true)
))
```

`PdfElementFilter` supports `.all`, `.only(Set<PdfElementKind>)`, and `.excluding(Set<PdfElementKind>)`. Defaults are `.all`, `includeChapterTitles: false`, and HTML `.fragment` with `includesDefaultStyles: false`. Filtering is presentation-only: it never mutates text, IDs, joins, spans, or restores text already removed by cleanup.

| Content | Plain text | Markdown | HTML |
| --- | --- | --- | --- |
| Paragraph | Text; distinct paragraphs separated by blank lines | Escaped literal text | `<p>` |
| Heading | Text | ATX heading, levels 1–6 | `<h1>`–`<h6>` (deeper original level preserved in attribute) |
| List item | Supplied marker, or `•` | Decimal ordered marker or `-` | Flat `<ol>`/`<ul>` preserving explicit numeric values |
| Code | Exact text | Collision-safe fence + validated optional language | Escaped `<pre><code>` |
| Poetry | Intentional line structure | Fenced `text` | `<pre class="poetry">` |
| Table / formula | Preserved text | Fenced `text` | `<pre class="table">` / `<pre class="formula">` |
| Caption / footnote / running matter | Text without generated labels | Escaped literal text | Caption `<p>`, footnote `<aside>`, running-matter `<div>` |
| Preserved content | Text with source line structure | Fenced `text` | `<pre class="preserved-content">` with boundary metadata |

### Rendering Details

- **Plain text:** Single newline at unresolved/preserved fragment boundaries; blank lines for explicit structural boundaries, explicit source blank-line evidence, and distinct paragraphs (even after filtering removes intervening content). Empty/whitespace-only elements are omitted.
- **Lists:** Flat containers grouped by consecutive ordered/unordered items; filtered or empty intervening elements break containers (with an inert comment separating adjacent Markdown lists across gaps or chapters).
- **Markdown:** LF endings; escapes literal markup, HTML/entity introducers, and line-start block markers; encodes leading indentation as numeric entities to avoid unintended code blocks; uses inline `<br>` for ordinary line breaks without introducing physical source breaks; fences exceed the longest backtick run; language hints must match 1–64 ASCII letters/digits/`_+.-`.
- **HTML:** Escapes text, titles, IDs, and markers; adds an optional authoring newline inside `<pre>` when payload begins with LF/CR/CRLF so the first break survives HTML parsing; wraps non-empty chapters in `<section>` with escaped IDs; optional static CSS is scoped to `.pdfkit-audio` with no scripts or external assets.
- **Chapter titles & parser defaults:** Generated titles are added only to non-empty sections and suppressed if the first retained heading or preserved element already matches the title. Parser-produced `chapter.plainText` uses all elements with generated titles disabled; `chapter.htmlPreview` uses all elements, generated titles enabled, full-document HTML, and default styles.

## Source Spans

`PdfSourceSpan.pageIndex` is zero-based. Both `sourceRange` and `outputRange` are half-open UTF-16 code-unit intervals:

- `sourceRange` indexes the contributing **cleaned** `PdfPageContent.text`.
- `outputRange` indexes the element's own `text`.

They are not PDF glyph indexes, raw `nativeText` offsets, Swift `Character` offsets, or offsets into exported Markdown/HTML/`chapter.plainText`. Use `PdfTextRange.substring(in:)` and `span.sourceText(in: page)` to validate bounds and Unicode scalar boundaries safely.

Source and output lengths can differ after discretionary-hyphen (`U+00AD`) normalization; inserted spaces may be unmapped, and zero-length output ranges can attribute removed characters. Disabling `retainNativeText` preserves semantic elements and cleaned-text attribution.

## Persistence

`PdfSemanticDocument` conforms to `Codable` with `schemaVersion: 1`. Decoding rejects unsupported schema versions as well as invalid ranges, surrogate-splitting endpoints, page indexes, heading levels, and continuation offsets. Earlier version-1 records without `continuations` decode with an empty array.

`Codable` persists only the semantic projection—not `PdfBook`, cover images, PDFKit objects, or private parser running-matter proofs. Retain the source PDF or cleaned page text separately when source-range lookups are needed.
