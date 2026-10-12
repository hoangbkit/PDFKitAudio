# Semantic output — passes 1–2

Issue [#9](https://github.com/hoangbkit/PDFKitAudio/issues/9) adds document structure
for Swift apps that display extracted content and handle their own TTS chunking.
Pass 1 establishes models and compatible accessors. Pass 2 reconstructs supported
same-page prose. Speech segments, exporters and demo changes remain separate work.

## Swift API

- `PdfSemanticDocument`: title, schema version and ordered semantic chapters.
- `PdfSemanticChapter`: existing chapter identity/title/order and ordered elements.
- `PdfSemanticElement`: stable content-derived ID, typed content, source spans and
  an optional decision for the boundary immediately before it.
- `PdfSemanticContent`: paragraphs, headings (positive levels), list items with
  optional markers, code with an optional language, poetry, preserved table/formula
  text, captions, footnotes, page running matter, and unclassified preserved content.
- `PdfSemanticBoundary`: `continues`, `newParagraph` or `unresolved`, with typed
  evidence reasons. These are decisions, not confidence probabilities.
- `PdfSourceSpan` / `PdfTextRange`: interval attribution to cleaned page text.

All new document/content/range values conform to `Codable`, `Hashable` and
`Sendable`. The throwing element initializer validates positive heading levels
and output spans; ranges/page indexes are validated at construction and decoding.
Element IDs include role payload and provenance; callers may supply IDs when they
need a different identity policy. Repeated identical manually-created elements
without provenance need distinct explicit IDs if used in one identifiable list.

```swift
let paragraph = try PdfSemanticElement(
    content: .paragraph(text: "Complete prose supplied by the caller."),
    leadingBoundary: .init(decision: .newParagraph, reasons: [.explicitParagraph])
)
let heading = try PdfSemanticElement(content: .heading(level: 2, text: "Overview"))
let item = try PdfSemanticElement(content: .listItem(marker: "•", text: "An item"))

let document = PdfSemanticDocument(title: "Document", chapters: [
    PdfSemanticChapter(id: "chapter-1", title: "Chapter", order: 0,
        elements: [heading, paragraph, item])
])
```

Typed cases permit caller construction; they do not assert that the parser
already recognizes every role. Tables/formulas retain text, not an inferred cell
grid, LaTeX or a generated interpretation. Array order is authoritative; `order`
is chapter metadata and is not used to silently reorder caller-supplied arrays.

## Current parser and compatibility projection

`PdfPageContent.elements` returns reconstructed same-page elements when accepted
source order and geometry support them. Chapter construction collects the elements
from its retained nonempty pages. `chapter.semanticContent` and
`book.semanticDocument` expose this content without another extraction pass.

Local line-height/font/spacing/margin profiles guide prose decisions within a
reading lane. Ordinary physical wraps are joined with spaces (or script/word-wrap
appropriate joins). Paragraph gaps use the local baseline and sentence completion;
more modest gaps also require a short completed line and a margin return. Repeated
first-line indentation can establish paragraphs without terminal punctuation.
Uniform double spacing remains a wrap pattern. A period, capital letter, legacy
heading hint, bold run or block boundary alone does not create a paragraph.
Native semantic font sizes are weighted by non-whitespace run length, separately
from legacy layout style hints. Typographic headings are currently level 1;
heading hierarchy is not inferred.

Conflicting evidence, inset content, lane changes and unsupported structural roles
remain preserved content. Code/list/formula cues and short verse are conservative
barriers, not comprehensive genre recognition. Long verse, sparse pages, unusual
typography, rotated native fast-path pages and ambiguous layouts may remain
unresolved or require further evaluation. Recovery is heuristic; no PDF can
guarantee that every visual paragraph is reconstructed correctly.

If geometry is unavailable or its complete sequence cannot be aligned exactly to
cleaned selected text, the whole page remains one `preservedContent` element.
Existing single/double newlines alone never prove a semantic paragraph. `.never`
does not capture geometry and keeps the whole-page projection. Page/column joining
is deferred. Page transitions carry `unresolved` decisions. Gaps in retained source page indexes
also carry `missingOrEmptyPage`; this distinguishes an uncertain gap from direct
adjacency. Whitespace-only pages remain excluded by the existing chapter policy.

The legacy `PdfChapter` initializer still works. Without explicit `elements`, it
preserves supplied `plainText` as unclassified content **without source spans**:
a chapter's page envelope cannot identify which characters came from which page.
An explicit empty array remains empty. Supplying elements does not rewrite legacy
`plainText`, `htmlPreview`, metrics, IDs or TTS behavior; callers supplying both
representations are responsible for keeping them consistent in this initial API.
Chapter equality/hash continue to use the existing chapter identity.
Page equality/hash continue to compare canonical text/provenance fields; compare
`elements` or `semanticDocument` explicitly to inspect semantic changes.

Existing parser text, `.never`, TOC navigation, canonical
`allPlainText(separator:)` overrides and audiobook APIs retain their behavior.
Books manually initialized with chapter text preserve their own chapter content;
the new API does not rebuild it from potentially inconsistent manually supplied
page values.

## Source spans

`pageIndex` is zero-based. Both ranges are half-open UTF-16 code-unit intervals:

- `sourceRange` indexes the contributing **cleaned** `PdfPageContent.text`.
- `outputRange` indexes this element's `text`.

They are not glyph indexes, raw `nativeText` indexes, Swift Character offsets or
offsets in exported Markdown/HTML. Use `PdfTextRange.substring(in:)` rather than
indexing a String by integer. It rejects out-of-bounds and invalid Unicode ranges.
`span.sourceText(in: page)` also checks that the supplied page index matches.
Source bounds cannot be checked until the corresponding page is supplied.

Source/output lengths may differ after discretionary-hyphen normalization.
Inserted output spaces can be unmapped; a zero-length output range can attribute
removed source characters. Spans retain source order and may overlap for
many-to-one transformations. This is interval provenance, not a bijection for
every character. `sourcePageIndexes` lists exact contributing pages, excluding
unattributed gaps.

Reconstruction maps physical lines sequentially, rather than searching for repeated
text. Compact ranges/geometry are rebased after document header/footer cleanup
using the exact removed line indexes, then released after reconstruction. Page
cleanup that combines multiple physical lines has no reliable single-line box;
that segment stays conservative. Hard wrap hyphens are retained by the semantic
joiner; the existing page-local cleanup policy still runs before it. Disabling
`retainNativeText` keeps semantic content and cleaned-text attribution.

## Persistence

Encode/decode `PdfSemanticDocument` using Swift's Codable APIs. The envelope
contains `schemaVersion: 1`; unsupported versions are rejected. Invalid decoded
ranges, page indexes, heading levels and element output ranges also fail instead
of bypassing initializer invariants. A missing source span means unknown
attribution, not an inferred page range.

Codable stores this document projection, not `PdfBook`, page images or PDFKit
objects. Retain the source PDF/page text separately when source lookups are needed.

## Remaining implementation passes

1. **Implemented:** types, spans, boundary decisions, persistence and compatibility.
2. **Implemented:** same-page paragraph recovery, local typography and inline-emphasis safeguards.
3. Cross-page/column continuity, cleanup-aware mapping and synthetic sections.
4. Shared text/Markdown/HTML conversion with element filters and title options.
5. Rich shared macOS/iOS demo with source inspection and conversion previews.
6. End-to-end correctness, compatibility and resource review.

The app continues to choose all TTS chunks independently.
