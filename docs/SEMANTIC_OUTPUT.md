# Semantic output — pass 1

Issue [#9](https://github.com/hoangbkit/PDFKitAudio/issues/9) adds document structure
for Swift apps that display extracted content and handle their own TTS chunking.
This pass establishes models and compatible accessors. It does not introduce new
paragraph heuristics, speech segments, exporters or demo behavior.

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

Typed cases permit caller construction; they do not assert that pass 1's parser
already recognizes every role. Tables/formulas retain text, not an inferred cell
grid, LaTeX or a generated interpretation. Array order is authoritative; `order`
is chapter metadata and is not used to silently reorder caller-supplied arrays.

## Current parser and compatibility projection

`PdfPageContent.elements` returns preserved content with full cleaned-page
attribution. Chapter construction supplies corresponding ordered elements from
its retained nonempty pages. `chapter.semanticContent` and
`book.semanticDocument` expose that projection without another extraction pass.

The entire selected page text is one `preservedContent` element. Neither existing
single/double newlines nor a page boundary are promoted to proven paragraphs.
Page transitions carry `unresolved` decisions. Gaps in retained source page indexes
also carry `missingOrEmptyPage`; this distinguishes an uncertain gap from direct
adjacency. Whitespace-only pages remain excluded by the existing chapter policy.

The legacy `PdfChapter` initializer still works. Without explicit `elements`, it
preserves supplied `plainText` as unclassified content **without source spans**:
a chapter's page envelope cannot identify which characters came from which page.
An explicit empty array remains empty. Supplying elements does not rewrite legacy
`plainText`, `htmlPreview`, metrics, IDs or TTS behavior; callers supplying both
representations are responsible for keeping them consistent in this initial API.
Chapter equality/hash continue to use the existing chapter identity.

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

Source/output lengths may differ after future dehyphenation or normalization.
Inserted output spaces can be unmapped; a zero-length output range can attribute
removed source characters. Spans retain source order and may overlap for
many-to-one transformations. This is interval provenance, not a bijection for
every character. `sourcePageIndexes` lists exact contributing pages, excluding
unattributed gaps.

## Persistence

Encode/decode `PdfSemanticDocument` using Swift's Codable APIs. The envelope
contains `schemaVersion: 1`; unsupported versions are rejected. Invalid decoded
ranges, page indexes, heading levels and element output ranges also fail instead
of bypassing initializer invariants. A missing source span means unknown
attribution, not an inferred page range.

Codable stores this document projection, not `PdfBook`, page images or PDFKit
objects. Retain the source PDF/page text separately when source lookups are needed.

## Remaining implementation passes

1. **This pass:** types, spans, boundary decisions, persistence and compatibility.
2. Same-page paragraph recovery, local typography and inline-emphasis safeguards.
3. Cross-page/column continuity, cleanup-aware mapping and synthetic sections.
4. Shared text/Markdown/HTML conversion with element filters and title options.
5. Rich shared macOS/iOS demo with source inspection and conversion previews.
6. End-to-end correctness, compatibility and resource review.

The app continues to choose all TTS chunks independently.
