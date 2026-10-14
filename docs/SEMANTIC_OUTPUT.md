# Semantic output — passes 1–6

Issue [#9](https://github.com/hoangbkit/PDFKitAudio/issues/9) adds document structure
for Swift apps that display extracted content and handle their own TTS chunking.
Pass 1 establishes models and compatible accessors. Pass 2 reconstructs supported
same-page prose. Pass 3 adds supported page/column joins and synthetic-section
ownership. Pass 4 adds shared configurable conversion and adopts it for parser
chapter text/previews. Pass 5 adds the shared rich demo with source inspection and
configurable exports. Pass 6 reviews correctness/resource use and adds targeted
fixes and evaluation/measurement harnesses. Apple CI has executed the package
suite and identified follow-up fixes; a passing rerun and device validation remain
pending; see [the review](SEMANTIC_REVIEW.md). Speech segmentation remains app-owned.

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
- `PdfSemanticContinuation`: a supported join inside an element, at the incoming
  text's UTF-16 `outputOffset`, with reasons such as page/column transition.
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
Uniform double spacing remains a wrap pattern. Short passages can reuse compatible,
independently measured body spacing from another lane on the page or an immediately
adjacent page. Without that context, two plausible prose lines still abstain. A period, capital letter, legacy
heading hint, bold run or block boundary alone does not create a paragraph.
Native semantic font sizes are weighted by non-whitespace run length, separately
from legacy layout style hints. Typographic headings are currently level 1;
heading hierarchy is not inferred. Wide headings can use clear spatial separation
from three adjacent ordinary body lines, together with larger type/height; a
heading-to-body gap cannot supply a missing body-spacing sample.

Content type, boundary confidence and wrap normalization are separate decisions.
Supported prose keeps its `paragraph` type even when its leading or following
boundary is `unresolved`. An unresolved boundary keeps fragments separate; it does
not establish two complete author-intended paragraphs. One-line and two-line groups
can be prose when their body profile is supported, including in the middle of a page.
Unsupported content retains `preservedContent` and its original source line breaks. Code/list/formula cues and short verse are conservative
barriers, not comprehensive genre recognition. Long verse, sparse pages, unusual
typography, rotated native fast-path pages and ambiguous layouts may remain
unresolved or require further evaluation. Recovery is heuristic; no PDF can
guarantee that every visual paragraph is reconstructed correctly.

If geometry is unavailable or its complete sequence cannot be aligned exactly to
cleaned selected text, the whole page remains one `preservedContent` element.
Existing single/double newlines alone never prove a semantic paragraph. `.never`
does not capture geometry and keeps the whole-page projection. Unsupported page
transitions carry `unresolved` decisions. Gaps in retained source page indexes
also carry `missingOrEmptyPage`; this distinguishes an uncertain gap from direct
adjacency. Whitespace-only pages remain excluded by the existing chapter policy.

The legacy `PdfChapter` initializer still works. Without explicit `elements`, it
preserves supplied `plainText` as unclassified content **without source spans**:
a chapter's page envelope cannot identify which characters came from which page.
An explicit empty array remains empty. Manual initializers do not rewrite supplied
`plainText`, `htmlPreview`, metrics or IDs; callers supplying both representations
are responsible for keeping them consistent. Conversion methods use the semantic
content independently of those manually supplied strings.
Chapter equality/hash continue to use the existing chapter identity.
Page equality/hash continue to compare canonical text/provenance fields; compare
`elements` or `semanticDocument` explicitly to inspect semantic changes.

Canonical page text, `.never` layout behavior, TOC navigation and
`allPlainText(separator:)` overrides retain their contracts. Parser-produced chapter
text/previews now use the conversion policy below. Existing TTS algorithms are
unchanged; chapter helpers receive corrected chapter text. Page-based audiobook
helpers still use their existing canonical page input/provenance policy.
Books manually initialized with chapter text preserve their own chapter content;
the new API does not rebuild it from potentially inconsistent manually supplied
page values.

## Textual fallback and paragraph line breaks

Parser-produced paragraph text collapses supported physical wraps using script-aware
spaces and evidenced hyphen joins. Real paragraphs remain separate elements; code,
poetry, lists and unsupported structures retain intentional source breaks. Canonical
page text and manually authored semantic strings keep their existing contracts.
Converters do not guess new structure or rewrite caller-supplied paragraph text.

Text cues can strengthen an otherwise compatible layout:

- A full-width, margin-aligned body line ending in a letter/number followed by a
  lowercase continuation can resolve a modest spacing outlier (up to 1.45 times
  the independent body baseline). Heights/fonts must agree; explicit blank lines,
  learned indentation, strong gaps, structural barriers and bad order still block it.
- At supported page/validated-column transitions, the same cue can accept an
  outgoing line at least 75% of local body width, while retaining all profile,
  direction, font, margin and page-position/order gates. Very short edges abstain.
- A period alone never promotes unknown content. Independently supported prose
  does not need a clean ending, short final line, preceding title or page-end position
  to retain its paragraph type. Abbreviations and unfinished sentences are allowed
  inside prose; they do not resolve an ambiguous boundary.

Body spacing is the densest cluster of at least two compatible adjacent-line steps
(within 18%), excluding source blanks, structural content, substantial alignment
changes, incompatible typography and gaps exceeding three ordinary line heights.
The smaller cluster wins equal-support ties. Uniform double spacing remains valid.

Context is prepared after document cleanup from independent lane profiles. Local
spacing takes precedence, then compatible same-page lanes, then immediately adjacent
pages. Donors require at least three eligible lines, an independently measured step,
matching writing direction, compatible known fonts (within 15%) or geometry-only
profiles on both sides, height ratio 0.8–1.25 and width ratio 0.85–1.15. Spacing is
scaled by local line height. Equally eligible donors must agree within 18%; conflicts
abstain. Local margins and indentation remain local. Empty/missing pages are not
skipped, unreliable page order cannot donate, and borrowed profiles never become
donors. Borrowing alone cannot authorize page or column continuation.

Boundary checks still reject backtracking, incompatible fonts, explicit blanks,
unexplained indentation and strong gaps. Steps below 75% of the selected baseline
remain unresolved. No textual cue can override these layout barriers.

Uppercase proper-name continuations still work when the primary layout evidence
supports them. Lowercase is an extra fallback cue, not a general requirement.
Provenance is rebased through the same normalization path; inserted separators
remain unmapped and merged page/column transitions retain continuation metadata.

## Retained page numbers

Pagination patterns are excluded before learning body profiles. A retained number
near a page edge cannot supply its own spacing evidence. An unseparated, unlabeled
number may remain in prose when an independently established profile proves an
ordinary adjacent wrap, with matching margin, height, font and body role. Explicit
blanks, incompatible styles and unknown spacing still block that recovery.
Confirmed top numbers become `pageHeader`, bottom numbers
become `pageFooter`; source text and UTF-16 attribution remain intact. Ambiguous
edge-number candidates stay separate as `preservedContent` with unresolved boundaries.

Issue #12 pass 3 now shares document decisions with cleanup. Positioned folios
support decimal/Roman numbers, labels, dash decoration, totals, and explicitly
separated running-text-plus-number forms. Three independent, separated sequence
members establish a placement; sparse pages can reuse it, and an independently
identified chapter opening can support a moved folio. Insets in the outer quarter
need sequence evidence. Standalone labels still require the conventional outer
12% and body separation; cleanup still needs a sequence before numeric removal.

Strong structural roles remain protected. Exact dash-decorated grammar can resolve
the known list-marker guess; other weak role overrides require low confidence
and absent structural signals. Roman/decimal formats, totals and numbering offsets
do not corroborate each other. Repeated titles keep a meaningful first occurrence
or independently identified chapter anchor. Missing geometry, crowded candidates,
and genuine lists/tables remain readable. See [the listening pipeline](LISTENING_OUTPUT.md)
for bounded corroboration and the documented cleanup compatibility change.
Use `.minimal` cleanup for retained source text and filterable pagination.

Issue #12 pass 4 adds an explicit final reconciliation pass over provisional
elements, including preserved fallbacks. It uses frozen document decisions and
exact source ownership to split supported mixed blocks and reclassify confirmed
running matter. Ambiguous mappings and explicit structures stay intact. Changed
IDs, source/output ranges, continuations and edge metadata are rebuilt or
conservatively invalidated; unchanged elements retain their identities. Canonical
page text is unchanged. Accepted and rejected corrections are available through
`page.semanticDiagnostics`; full details are in the listening pipeline document.

Issue #12 pass 5 adds a separate internal reading-flow assembler. It crosses
parser-confirmed running matter using retained scalar body-edge facts and accepted
same-page connections, without changing canonical page elements or generic export
filtering. Actual TOC/heuristic chapter boundaries block joins; artificial sections
do not. Confirmed running headers are excluded from heuristic chapter detection so
repeated chapter titles no longer create false chapter starts. Issue #12 pass 6
exposes `book.readingResult(policy:)` / `readingResultAsync(policy:)`, the listening
preset, configurable omissions, and finalized plain text. Public source IDs point
into `book.semanticDocument`. The semantic-document factory applies policy only;
serialized/manual header labels do not restore private parser confirmation.
See `LISTENING_OUTPUT.md` for migration, cancellation, and cleanup limitations.
Issue #12 pass 7 uses this result in the demo Read view, with skipped/uncertain
inspection, listening options, source navigation, and finalized reading text copy/export.

On the native/OCR source-order fallback path, body-context reliability is checked
again after excluding pagination candidates or after cleanup removes them. The
remaining geometry must contain at least three lines in monotonic, overlapping
order. This allows an outer-margin folio to coexist with a useful body-spacing
donor. It does not relax cross-page continuity or revive rejected layout evidence.

```swift
let options = PdfConversionOptions(
    elementFilter: .excluding([.pageHeader, .pageFooter])
)
let text = book.toPlainText(options: options)
```

Retained page numbers remain structural barriers during document assembly. Filtering
hides them in exports; it does not retroactively join the prose around them.

## Page and column continuity

Page-local elements remain source-local fragments. Consume chapter/document
elements for complete supported logical paragraphs. Cross-page joins are evaluated
after document cleanup, only between directly adjacent source pages and directly
adjacent body paragraphs. No intervening heading, list, footnote, preserved region
or empty page is skipped. Real TOC and detected chapter ranges are assembled
independently and cannot be bridged.

Each edge needs an independent local prose profile with at least three eligible
lines and a measured spacing baseline, ordinary edge height and compatible writing
direction. Known native body font sizes must agree within 15%. Body margins are
compared relative to each local profile, allowing mirrored margins and changed page
dimensions. The outgoing line must reach the lower page region (bottom at least
65% down the page), and incoming prose must start in the upper region (at most
35% down). Large blank page tails, sparse profiles and uncertain order abstain.

A full outgoing line (at least 88% of local typical width) and a margin-aligned
incoming line support a wrap even after a period. A learned incoming paragraph
indent establishes a new paragraph; a conflicting hyphen abstains. A short completed
outgoing line supports separation, while a short incomplete line stays unresolved.
These thresholds define conservative covered cases, not a calibrated accuracy
guarantee. Flush-left paragraphs with no distinguishing cues can remain ambiguous.

Column transitions additionally require at least 0.80 reading-order/region/column
confidence, no geometry conflict/fallback, an intact column sequence and direct
adjacency in final order. Profiles must start at compatible vertical positions and
the transition must actually return upward from the lane end to the next lane start.
Side-by-side proximity alone is insufficient. Structural/inset regions remain
barriers. RTL sequences follow accepted RTL order.

When page-edge decisions remain unresolved, document assembly retains each fragment's
content type, normalized text, identity and attribution, and records the unresolved
relationship on the incoming element. Fragments remain separate. `paragraph` denotes
supported prose, not a guarantee that its outer boundaries are complete. Canonical
page text retains its original selected structure.

Internal joins use `element.continuations`; `leadingBoundary` still describes only
the boundary before the element. Continuation offsets are validated UTF-16 positions
in element text, after any inserted separator and before incoming content. Joined
elements get deterministic IDs from their complete content, spans and decisions.

## Synthetic sections

Fallback sections remain legacy navigation groups of 25 source pages. Semantic
continuity is decided over the complete ordered document before assigning elements.
A paragraph belongs exactly once to the section containing its first source page.
A paragraph starting on page index 24 can therefore include index 25 in the first
section; subsequent elements starting on index 25 belong to the next section.

`PdfChapter.pageRange` and IDs retain their navigation contracts. For semantic attribution use
`chapter.semanticContent.sourcePageIndexes` and element spans, which may extend
beyond that legacy range. Two sections may reference different ranges of one page.
If a single paragraph covers an entire later section, that section's semantic
elements and converted chapter text are empty; it remains available for navigation.
Exports omit empty sections, including their generated titles. Confidence/OCR flags
use exact contributing source pages when available; empty/unattributed content
retains the original navigation-page quality metadata.

## Shared conversion API

`toPlainText(options:)`, `toMarkdown(options:)` and `toHTML(options:)` are available
on `PdfSemanticChapter`, `PdfSemanticDocument`, `PdfChapter` and `PdfBook`.
They all use one filtered traversal of the completed semantic representation.
No converter runs extraction, OCR or another paragraph inference pass.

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

`PdfElementFilter` is `.all`, `.only(Set<PdfElementKind>)` or
`.excluding(Set<PdfElementKind>)`; there are no competing include/exclude lists.
Defaults are `.all`, `includeChapterTitles: false`, and HTML `.fragment` with
`includesDefaultStyles: false`. Options/filter values are `Codable`, `Hashable`
and `Sendable`. Sets are membership filters; model array order remains authoritative.
Filtering never changes text, kinds, IDs, joins, boundary decisions or source spans.
It cannot restore text already removed by extraction/cleanup.

| Content | Plain text | Markdown | HTML |
| --- | --- | --- | --- |
| Paragraph | Text; distinct paragraphs separated by blank lines | Escaped literal text | `p` |
| Heading | Text | ATX heading, levels 1–6 | `h1`–`h6`; deeper original level retained in an attribute |
| List item | Supplied marker, or `•` | Decimal ordered marker or `-` | Flat `ol`/`ul`, preserving explicit numeric values |
| Code | Exact text | Collision-safe fence with a validated optional language | Escaped `pre`/`code` |
| Poetry | Intentional line structure | Fenced `text` | `pre.poetry` |
| Table/formula | Preserved text | Fenced `text` | `pre.table` / `pre.formula`; no grid or math syntax inferred |
| Caption/footnote/running matter | Text without generated labels | Escaped literal text | Caption `p`, footnote `aside`, running-matter `div` |
| Preserved content | Text with source line structure | Fenced `text` | `pre.preserved-content`, with available boundary metadata |

Plain text uses a single newline at unresolved/preserved fragment boundaries.
Supplied explicit source-blank-line evidence retains a blank line without claiming
a complete paragraph. Explicit structural boundaries use blank
lines, and distinct typed paragraphs always remain separate, including after filters
remove intervening content. Confirmed relationships between separate non-paragraph
structures can use a single newline; they are never concatenated into a new element.
Literal leading/trailing whitespace inside nonempty content is retained. Empty or
whitespace-only elements and their empty containers are omitted.

Lists are flat because the current model has no nesting/grid containers. Consecutive
surviving items group by ordered/unordered marker type. Filtered/empty intervening
elements break containers. Common bullet markers normalize to bullets; decimal
markers normalize to decimal counters in Markdown/HTML. Other markers remain literal
item prefixes. Plain text retains the supplied marker; item text is the body and
must not duplicate the separately supplied marker. Markdown readers may renumber
nonsequential ordered markers; HTML retains explicit values. An inert generated
comment separates otherwise mergeable Markdown list containers across filtered gaps
or chapters.

Markdown escapes literal markup, HTML/entity introducers and line-start block
markers. Leading indentation in ordinary text uses numeric entities to avoid
accidentally creating a code block. Explicit ordinary-text breaks use generated
inline `<br>` tags without inserted physical source-line breaks, preventing
accidental setext headings or HTML blocks. Markdown line endings are
LF. Code/text fences exceed the longest source backtick run. Language hints must be
1–64 ASCII letters/digits or `_+.-`; invalid hints are omitted. Fences necessarily
add the separating line ending before their closing delimiter.

HTML escapes source text, titles, IDs and marker text. Ordinary text breaks use
`br`; preformatted content retains its whitespace under HTML's CR/LF normalization.
A leading line ending after `pre` is protected by an optional authoring newline.
Nonempty chapters use
`section` containers with escaped chapter IDs. The optional static CSS is scoped
to `.pdfkit-audio`; there are no scripts, network assets or caller CSS interpolation.
Full-document mode provides a UTF-8 document shell and escaped head title. With an
empty selection, plain text, Markdown and HTML fragments are empty; explicitly
requested full HTML still returns its document shell, without empty sections/lists.

Chapter titles are metadata independent of element filters. Opting in adds a title
only to nonempty retained sections. Case/whitespace-equivalent retained headings
already represent it; a first retained preserved element beginning with the same
source title line also suppresses the generated title. Source text is never removed
or reclassified for title deduplication. Document titles only populate the HTML head;
they are not implicitly inserted into body text.

Parser-produced `chapter.plainText` uses all elements with generated titles disabled.
`htmlPreview` uses all elements, titles enabled, full-document HTML and default
styles. Supported physical/page/column wraps therefore reach chapter-based app
consumers as continuous text. Unresolved fragments retain their conservative
presentation. `.never` supplies preserved source content through the same converters;
its canonical page text stays unchanged, while chapter presentation may differ from
the old page-joined string. IDs are seeded from the original canonical navigation
text, preserving identity across this presentation change. Chapter word metrics
derive from corrected chapter text; whole-book canonical page metrics retain their
existing policy.

## Source spans

`pageIndex` is zero-based. Both ranges are half-open UTF-16 code-unit intervals:

- `sourceRange` indexes the contributing **cleaned** `PdfPageContent.text`.
- `outputRange` indexes this element's `text`.

They are not glyph indexes, raw `nativeText` indexes, Swift Character offsets or
offsets in exported plain text/Markdown/HTML or `chapter.plainText`. Use `PdfTextRange.substring(in:)` rather than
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
using the exact removed line indexes, then released after reconstruction. Only
compact scalar edge profiles remain for chapter assembly. Page
cleanup that combines multiple physical lines has no reliable single-line box;
that segment stays conservative. Hard wrap hyphens are retained by the semantic
joiner; the existing page-local cleanup policy still runs before it. Disabling
`retainNativeText` keeps semantic content and cleaned-text attribution.

Discretionary U+00AD cues are captured before cleanup even if the existing cleaner
removes the marker. A supported word continuation then joins without a space;
canonical cleaned-page text is unchanged. Remaining explicit soft hyphens are removed
only at supported letter-to-letter joins. Hard hyphens stay intact. Source/output
spans are rebased when trimming a remaining marker and when appending incoming text;
inserted spaces remain unmapped.

## Persistence

Encode/decode `PdfSemanticDocument` using Swift's Codable APIs. The envelope
contains `schemaVersion: 1`; unsupported versions are rejected. Invalid decoded
ranges, page indexes, heading levels, continuation offsets and element output ranges also fail instead
of bypassing initializer invariants. A missing source span means unknown
attribution, not an inferred page range.
Earlier version-1 records without `continuations` decode with an empty array.

Codable stores this document projection, not `PdfBook`, page images or PDFKit
objects. Retain the source PDF/page text separately when source lookups are needed.

## Pass status

1. **Implemented:** types, spans, boundary decisions, persistence and compatibility.
2. **Implemented:** same-page paragraph recovery, local typography and inline-emphasis safeguards.
3. **Implemented:** supported cross-page/column continuity, cleanup-aware mapping and synthetic sections.
4. **Implemented:** shared text/Markdown/HTML conversion, filters/title options and parser chapter integration.
5. **Implemented:** rich shared macOS/iOS demo with source inspection and conversion previews.
6. **Review fixes/harnesses implemented; execution pending:** end-to-end correctness,
   compatibility and resource review. See [the review and validation status](SEMANTIC_REVIEW.md).

The app continues to choose all TTS chunks independently.
