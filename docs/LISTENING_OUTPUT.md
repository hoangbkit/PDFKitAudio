# Listening output: contracts and evidence (passes 1–7)

Tracking: [issue #12](https://github.com/hoangbkit/PDFKitAudio/issues/12).
Baseline: `6f386ba` (master). Pass 1 adds value models, executable desired
outcomes, and compatibility tests. Pass 2 adds conservative partial evidence
recovery and public fallback diagnostics. Pass 3 shares document decisions
between cleanup and retained semantics. Pass 4 reconciles provisional elements
against those frozen decisions. Pass 5 builds an internal derived body flow across
confirmed running matter. Pass 6 exposes the listening preset, typed reading
factory, policy controls, and finalized plain-text rendering. Pass 7 wires the shared
macOS/iOS demo to that reading API. Apple runtime/corpus/resource validation remains
pass 8.

## Product contract

Spokio and ReadAloud need complete logical paragraphs and reliable omission
decisions. The package owns PDF interpretation. Apps own speech segmentation,
synthesis, playback, queues, and user preferences. No reading block represents
a model token limit, audio job, or TTS chunk.

| Content | Listening default |
| --- | --- |
| Supported body | Read reconstructed paragraphs |
| Genuine headings/list items | Read separately; preserve meaningful boundaries |
| Confirmed pagination/repeated running matter | Skip, with evidence |
| Typed footnotes | Optional; listening preset omits them |
| Captions/tables | Optional; retained unless caller excludes them |
| Uncertain/preserved content | Read, preserving intentional line structure |
| Code/poetry/other structures | Preserve structure; do not flatten as prose |

Skipping something because of user preference never proves it is running matter
and never authorizes a paragraph join. Only independently confirmed non-content
running matter may be crossed when all other continuation checks succeed.

## Additive Swift values

`PdfReadingResult` contains a title, schema version, and ordered
`PdfReadingItem` values. Each item contains:

- `element`: a `PdfSemanticElement` with semantic text, source spans, boundary,
  and supported continuation metadata;
- `sourceElementIDs`: nonempty, unique, ordered IDs of contributing input
  semantic elements (multiple output items may reference one split source);
- `decision.disposition`: `read` or `skip`;
- `decision.evidence`: `supportedContent`, `confirmedPagination`,
  `confirmedRunningMatter`, or `uncertainContent`;
- `decision.reason`: the independent policy choice (`includeByDefault`,
  `skipRunningMatter`, `optionalContent`, or `userOverride`).

The evidence cases are categorical declarations, not calibrated probabilities.
`confirmed…` is supplied by the shared evidence pipeline, never inferred from
a provisional element kind alone. A caller can override inclusion
without rewriting the classification. The values support Codable, Hashable, and
Sendable; decoding validates source-reference shape and nested semantic ranges.
The result rejects unsupported schema versions.

The pass-1 constructors are transport APIs, not inference or validation of a
whole source document: they cannot prove that referenced IDs exist, that the
caller supplied correct evidence, or that every source occurrence is covered.
The parser-backed factory validates those relationships and source accounting. `blocks` and `omissions`
are stable projections of the supplied decisions, not classifiers.

### Ordering and provenance

Items follow accepted source order, anchored at each item's first contributing
occurrence. A paragraph joined across pages appears once at its starting
occurrence, even if it spans an omitted footer/header. The omissions keep their
own items and source attribution. Filtering `blocks` gives reading order;
filtering `omissions` gives omission order. Do not concatenate all item text to
reconstruct the PDF: source ranges can interleave across these items.

`sourceElementIDs` refer to the retained input semantic document. They describe
lineage; the element's spans describe exact source occurrences. Splitting a
mixed element can reuse the input ID across several items with disjoint spans.
A joined paragraph's source references must exclude skipped header/footer text.

All `PdfSourceSpan.sourceRange` values address UTF-16 offsets in **cleaned
`PdfPageContent.text`**. Output ranges address the individual element's semantic
text. Neither is a raw PDF glyph offset or a Markdown/HTML offset. Inserted
spaces may be unmapped, as in the existing semantic contract. Raw removal
diagnostics introduced later must identify their own coordinate domain; they
must not masquerade as cleaned-page spans.

Legacy cleanup may already have removed content before these values exist.
Such text cannot be recovered from this result or falsely advertised as an
inspectable retained omission. Future removal diagnostics and retained omission
items must remain explicitly distinguishable.

### Canonical content and chapters

The reading result is a derived view. It must not mutate canonical pages,
caller-authored semantic elements, or their IDs/spans. `allPlainText(separator:)`
retains canonical-page joining behavior. Generic text/Markdown/HTML filtering
remains presentation-only; excluding an intervening footnote does not rejoin
the surrounding paragraphs.

A real TOC/detected chapter start is a semantic barrier. An artificial 25-page
navigation section is not. Existing `PdfChapterBuilder.buildFallbackPageChunks`
already assembles global semantic continuity before assigning a paragraph to
the section containing its first source page. Preserve this behavior; do not
implement it again. A paragraph may refer to pages beyond its owning section's
navigation envelope. Reading output follows the same ownership rule.

## Pass 2: evidence recovery and diagnostics

Native and OCR extraction share the compact line-evidence contract. It retains
normalized geometry, font size, provisional role plus classifier confidence
and signals, lane/block identity, accepted order/column edges, explicit breaks,
and discretionary-hyphen cues. Existing body profiles and page-edge facts remain
available during semantic assembly. No PDFKit selections, page renders, or full
layout graphs are retained across the document; temporary evidence is discarded
after semantic reconstruction as before.

Exact sequential alignment remains the first choice, including repeated lines
and bounded cleanup joins. If it fails, recovery uses only text that is unique
in both streams and ordered relative to every other unique match. Repeated
occurrences and both sides of a crossing match remain uncertain. Unmatched
lines keep their source text without borrowed geometry. A wholly unmapped page
keeps its original preserved-content fallback.

Candidate gaps and uncertain regions block paragraph joins. Recovered pages
cannot supply cross-page continuity or body-profile donor context, and partial
recovery discards column-transition claims. Cleanup rebases surviving evidence
and diagnostics to cleaned offsets; unexpected cleanup changes use the same
conservative recovery. Merged physical lines have no invented single-line box.
Pass 2 did not change pagination thresholds or override competing roles; pass 3 below extends the detector.

`PdfPageContent.semanticDiagnostics` contains compact `PdfSemanticDiagnostic`
values: a stable reason code and optional `sourceRange`. Ranges address UTF-16
offsets in the owning page's **cleaned `text`**; nil means a page-level reason.
They explain missing/invalid geometry, ambiguous/unmatched/reordered text,
cleanup mapping failures, unreliable order, pagination role/geometry/separation/
sequence rejection, and whole-page fallback. They do not contain extracted text,
retain legacy-cleanup removals, or make read/skip decisions. Diagnostics survive
`retainNativeText: false` and do not change canonical page equality or hashing.

Recovery indexes text once and scans unique matches in source order; it does not
search all possible subsequences or choose an arbitrary repeated occurrence.
Performance and peak-memory measurements on real books remain part of pass 8.

## Pass 3: shared document decisions

`PdfPaginationPattern` parses decimal/Roman folios, labels, dash decoration,
totals, and running-text-plus-number forms with an explicit separator (for
example `Some Book • 17`). `PdfDocumentRunningMatter` resolves document evidence
once before cleanup. Cleanup applies its configured removal choices to those
decisions; semantic reconstruction consumes the same retained decisions after
physical line indexes are rebased. A repeated title's first meaningful occurrence
stays readable; a confidently identified chapter occurrence takes priority.

The numbering detector groups by side, format/total, and printed-number offset.
Three original, independently separated members must establish a compatible
placement and typography. Mirrored margins are supported. Sequence-backed
candidates may lie in the outer quarter; a standalone labeled folio still needs
the conventional outer 12% and independent body separation. Sparse pages can
reuse an established placement, including a page containing only a known folio.
A moved folio requires an independently identified chapter heading and compatible
typography. Unknown placements do not become donors for more exceptions.

Canonical Roman and decimal sections, resets, and unnumbered insertions keep
separate offsets; a changed offset must earn its own three-member support.
Gaps over eight physical pages split corroboration runs. Each run has at most
32 placement hypotheses. Repetition clustering uses sorted sliding windows,
not a scan of every pair of pages.

The known dash-marker list guess can be reconsidered only for the exact
folio grammar and original classifier signal. Weak heading/caption/sidebar
roles need low confidence and no structural signals. Strong headings, table
cells, genuine list markers and referenced notes remain protected. Crowded,
overlapping or unmappable candidates remain uncertain. Repeated narrative
sentences are retained. Mixed title/folio lines retain one meaningful occurrence;
splitting an individual physical line still requires finer source evidence and
is not inferred from punctuation alone.

### Cleanup compatibility

Configuration defaults are unchanged. `.minimal` retains canonical text and
`.never` layout retains the legacy text-only cleanup adapter. The latter and
direct text/fingerprint-only cleanup callers use the shared grammar but retain
their existing recurrence requirements because line evidence is unavailable.

**Intentional behavior change:** when line evidence is available, rejected
candidates cannot fall back to deletion based only on first/last text position.
Inline numbers, oversized numeric boxes, and missing geometry remain readable.
The native cleanup fixture now uses physically separated margins; the OCR
continuity fixture uses three narrow supported folios plus an empty-page member.
Separate protection tests cover the formerly removable inline content.
A single explicit label may be typed as pagination, but cleanup still requires
a corroborated sequence before deleting numeric pagination.

## Pass 4: bounded element reconciliation

`PdfSemanticParagraphReconstructor` now produces provisional page elements,
then always invokes `PdfSemanticReconciler` before temporary evidence is released.
This includes whole-page preserved-content fallbacks. The reconciler consumes
frozen document decisions; it never feeds new labels back into the detector,
relearns profiles from its output, or loops until classifications stabilize.

Every provisional element kind participates in source-ownership inspection.
A confirmed source line must have aligned, valid geometry, current cleaned-page
coordinates, and one owning element. Its source-to-output map must be exact and
monotonic. Missing, overlapping, duplicated, cross-page, stale, or many-to-one
mappings preserve the original element and report rejection. A repeated string
is matched by its source occurrence, never by searching the output text.

Supported mixed blocks split into individually attributable running matter and
remaining content. Concatenating the pieces reproduces the original element text
exactly, including whitespace and Unicode. Source spans are clipped and rebased;
inserted separators remain unmapped. Residual content keeps its existing type
and attributes where applicable. Residual text from an over-broad header/footer
label becomes preserved content. Explicit code, poetry, tables, formulas, strong
source roles and genuine list markers remain protected.

Changed elements receive deterministic IDs; untouched elements retain their IDs.
Internal continuation offsets are rebased, continuations crossing a new boundary
are dropped, and following boundaries become structural. Page-edge metadata is
retained only when it still names an unchanged paragraph at the same literal edge.
Replaying the same decisions preserves elements, IDs, diagnostics, and boundaries.
All changes are derived; canonical page text and public caller-authored semantic
models are not mutated by a new public normalization API.

Diagnostics now include `reconciliationConfirmedRunningMatter`,
`reconciliationSplit`, `reconciliationRejectedMapping`, and
`reconciliationProtectedStructure`. They use the same cleaned-page UTF-16 domain.
Invalid/stale coordinates are reported without a range. Repeated diagnostics are
deduplicated. Interval indexing avoids scanning every element against every line.

This pass separates whole, exactly mapped source lines inside mixed elements.
It does not invent a box for part of a physical line, guess through an ambiguous
mapping. Reconciliation itself does not join body paragraphs; the separate
pass-5 assembly below consumes its confirmed identities. Pass 6 exposes that
assembly through the public reading factory.

## Pass 5: complete body flow

`PdfReadingFlowBuilder` is the internal assembly stage used by the public reading
factory. Page reconstruction retains compact proof after reconciliation: confirmed
running-matter identities, eligible first/last body edges, and supported or rejected
same-page connections. It retains no line text, PDFKit objects, or layout graphs.
Dropping native text does not drop these facts. Manually assigning a header/footer
kind supplies no such proof and cannot authorize a join.

The assembler walks accepted content order and crosses only confirmed running
matter. The first/last **non-running element** must be supported prose: searching
past a heading, footnote, caption, table, code, poetry, formula, list, or uncertain
block is forbidden. Same-page gaps reuse the existing spacing/indentation/style
checks; column transitions also require the accepted direct column edge. Page
transitions require consecutive page indexes, reliable independent body profiles,
compatible style/direction, and body geometry near the page edges. Fullness and
margin return support a wrap; punctuation or capitalization alone cannot establish
one. Missing/empty/running-matter-only pages and duplicate page indexes block joins.

Supported physical wraps use the shared text joiner. Explicit discretionary-hyphen
cues allow word repair; meaningful hard hyphens remain. CJK spacing, UTF-16 output
offsets, every source span, and internal continuation reasons are retained. A new
`confirmedRunningMatter` boundary reason identifies joins across confirmed margins.
Skipped occurrences remain separate entries at their original anchors; the joined
paragraph appears once at its first body occurrence. Source spans can therefore
interleave **across entries**, while remaining ordered inside each paragraph.

Canonical page elements, canonical text, and generic export filtering still use
their existing paths. Excluding arbitrary content in an export does not invoke
reading assembly. Pass 5's internal lineage references page-local semantic elements;
pass 6 translates those contributors to the public input semantic document and
applies inclusion policy. Policy can prevent crossing a confirmed margin by
including it; it cannot authorize crossing any other kind.

`PdfChapterBuilder.bodyFlowBarriers` reuses the TOC/heuristic boundary selection.
Artificial 25-page sections create no barrier; the reading paragraph is anchored
to the section containing its starting page. Confirmed repeated “Chapter II”
headers are now ignored by heuristic chapter detection, preventing false chapter
splits. A genuine heading or unconfirmed occurrence still establishes a barrier.
This is the only intentional change to canonical chapter selection in this pass.

The flow builder accepts a cancellation checkpoint and performs a source-order
walk, with indexed same-page connections. It does not re-run extraction, OCR,
classification, or layout. Existing full-paragraph text/span concatenation costs
still apply to very long paragraphs; Apple performance measurement remains pass 8.

`PdfReadingFlowTests` adds 22 tests for exact joins and non-joins, all structural
barriers, source-occurrence accounting, Unicode/hyphens, multi-page chains,
TOC versus artificial grouping, retained versus cleanup-removed folios, native
PDFKit integration, mocked OCR, native-text retention, determinism, and cancellation.
These tests are written but have not been executed on Apple platforms here.

## Pass 6: public listening API and policy

```swift
// Parse once, keeping running matter inspectable.
let parser = PdfParser(configuration: .listening)
let book = try await parser.parseAsync(at: url)
let reading = try await book.readingResultAsync()

let paragraphs = reading.blocks       // Logical blocks; the app owns TTS sizing.
let skipped = reading.omissions       // Retained elements with evidence/reasons.
let speechText = reading.toPlainText()

// Change preferences without extraction, OCR, or classification.
var policy = PdfReadingPolicy.listening
policy.includesFootnotes = true
policy.includesTables = false
let adjusted = try book.readingResult(policy: policy)
```

`PdfParserConfiguration.listening` changes cleanup to `.minimal` so confirmed
margins remain available for attribution. All other parser settings and the
existing default configuration are unchanged. `PdfReadingPolicy.listening` omits
confirmed running matter and typed footnotes; captions/tables, headings/lists,
code/poetry/formulas, and uncertain content remain readable. This does not add
new footnote detection: typed caller content is treated as supplied, while parser
regions that remain preserved/uncertain are read by default.

`includesFootnotes`, `includesCaptions`, `includesTables`, and
`includesRunningMatter` provide explicit choices. `overrides` accepts kind-level
`read`/`skip` choices with precedence over those settings and reports `userOverride`.
Classification evidence is unchanged by policy. `.includeAll` reads everything.
An included confirmed margin blocks paragraph assembly across that occurrence,
so the result stays in spoken source order. An excluded footnote/table/caption
never becomes permission to join surrounding prose.

Both synchronous `book.readingResult(policy:)` and asynchronous
`book.readingResultAsync(policy:)` use one factory. The async method checks task
cancellation between pages, elements, and mapping operations; the synchronous
method remains synchronous and does not inherit task cancellation. The shared
sync/async parser core builds the same immutable provenance index with parse
cancellation checks. Neither reading method invokes extraction/OCR/classification.

The parser freezes a map from page-local source occurrences to canonical chapter
element IDs, including paragraphs already joined across pages or artificial
navigation sections. The factory deduplicates contributing IDs in source order
and verifies that every retained occurrence and page-local contributor appears
exactly once. References point into `book.semanticDocument`, not temporary
page-local IDs. No native text, line geometry, or layout graph is added to this
index. Inconsistent parser provenance conservatively disables the enhanced flow
and uses the canonical document projection; it never silently drops content or
causes an otherwise usable parse to fail.

`PdfSemanticDocument.readingResult(policy:)` (and its async counterpart) applies
policy to supplied content without reconstructing it. Manually constructed books
also use their chapters as authoritative input, even if their pages were copied
from a parsed book. Header/footer labels alone receive `uncertainContent` and stay
readable; explicit kind overrides can exclude them. Persist `PdfReadingResult`
when finalized omission evidence is needed after Codable round-trip. Deserializing
a semantic document alone cannot restore private parser evidence.

Invalid/duplicate/blank source IDs throw `PdfReadingError.invalidSourceElementIDs`;
inconsistent factory occurrence accounting throws `.invalidSourceMapping`.
Transport constructors still validate reference shape only. Rendering an existing
reading result with `toPlainText(separator:)` concatenates its finalized read
blocks, preserves intentional internal line breaks, and adds no metadata titles.
To change inclusion policy, derive another result from the book/document rather
than treating a serialized reading result as an evidence source.

`omissions` includes **retained** skipped elements only. With legacy/default
cleanup, removed margins have no recoverable semantic element or cleaned-text
range and cannot be restored by `.includeAll`. Use the listening parser preset
when inspectable omissions matter. Existing `allPlainText()`, generic exports,
chapter content, and TTS chunking APIs keep their previous behavior.

`PdfReadingResultFactoryTests` adds 25 regressions for public policy, source-ID
translation/accounting, policy changes and spoken order, manual/serialized input,
legacy cleanup, Unicode, chapter grouping, sync/async parity, cancellation, and
native/mocked-OCR parser integration. Execution on Apple platforms is pending.

## Pass 7: demo and consumer integration

The shared demo's **Read** view consumes `book.readingResultAsync(policy:)` and
renders logical reading items, using Included/Skipped/Uncertain/All inspection
filters. Listening Options changes footnote/caption/table/running-matter inclusion
on the current book, with no extraction, OCR or synthesis. Reading tasks run away
from the UI actor; generation and book identity checks prevent obsolete output.
Actions and inspector selections are cleared while a new reading result is pending.

Every reading row exposes disposition, evidence and policy reason. Its inspector
shows original semantic references, boundary/continuation metadata, every source
page, and each cleaned-page/output interval. Source navigation works for joined
paragraphs and skipped content. A paragraph belongs to the chapter of its first
canonical contributor, including artificial section crossings; actual chapter
barriers remain enforced by the package. Canonical Inspect and generic Export
remain available for comparison. Reading copy/export uses the finalized included
blocks for the current scope, independently of the inspection filter.

Imports now use the listening parser preset so margins remain inspectable. The
new original **Paragraphs & Page Numbers** sample demonstrates retained folios;
include the margins to inspect spoken-order changes. The manually authored Typed
Content Gallery continues to demonstrate optional types and uncertain structure,
without fabricating PDF pages or running-matter proof.

Eight new demo tests cover public API parity, decision filters, rapid policy
replacement, retained-margin inclusion order, joined/skipped source navigation,
import replacement, artificial-section ownership, and generic-export independence.
macOS/iPhone/iPad execution and visual verification remain pending pass 8.
See [the demo guide](../Demo/README.md) for its workspace and Apple test schemes.

### Spokio and ReadAloud adoption

Both apps can use the same package flow. Parse once, retain the book while changing
preferences, and pass each finalized included element's text to the app's existing
speech segmentation. Keep the item's source pages/spans for navigation and the
omissions for a user-visible explanation. No app-side PDF string cleanup is needed.

```swift
var parserConfiguration = PdfParserConfiguration.listening
parserConfiguration.extractCoverImage = false // Optional for an import-only screen.
let book = try await PdfParser(configuration: parserConfiguration).parseAsync(at: pdfURL)

var policy = PdfReadingPolicy.listening
policy.includesFootnotes = false
let reading = try await book.readingResultAsync(policy: policy)
let speechBlocks = reading.blocks.map(\.element) // Text, kind, boundaries and spans.
let skippedItems = reading.omissions             // Evidence and policy reasons.

// Use each speechBlocks[i].text with the app's own TTS splitter/scheduler.
// Navigate using sourcePageIndexes or sourceSpans; do not split at page groups.
// Plain text is already derived from these same finalized blocks:
let speechText = reading.toPlainText()
```

For migration, replace generic export filtering or canonical `allPlainText()` as
speech input with the reading result. Those legacy methods keep their previous
contracts, and merely filtering a footer never retries paragraph assembly. Preserve
uncertain/preserved blocks and intentional code/poetry lines. Retained omissions
are inspectable; cleanup-removed text cannot be recovered from their cleaned spans.
Changing the Spokio/ReadAloud repositories remains separate adoption work.

## Baseline and desired outcomes

`PdfListeningBaselineTests` generates original fixtures in code. No external
PDF or model download is required. The decorated-folio fixture goes through
actual PDF generation, PDFKit extraction, `.always` layout and role assignment;
it does not supply a fabricated `.body` role. The other targeted fixtures supply
exact line evidence to isolate individual gates without platform box jitter.

The baseline consumer proxy omits typed headers/footers and retains all other
elements. This is deliberately labeled `semantic-type-filter` in its output;
it is not the public listening policy. `PdfReadingResultFactoryTests` exercises
that policy and validates public source references.

| Case | Desired outcome | Baseline source finding / owner |
| --- | --- | --- |
| Retained page footer/header between body fragments | One exact combined paragraph; pagination omitted | Pass 5 derives body adjacency while canonical export remains unchanged; Apple execution pending |
| Native dash-decorated folios | Three folios classified/omitted; prose retained | Pass 3 uses exact dash grammar plus sequence evidence; Apple execution pending |
| Three established sequence members plus sparse fourth page | Fourth folio classified using document evidence | Pass 3 reuses established placement; Apple execution pending |
| Repeated separated folios at y=0.85 | Resolve using document evidence | Pass 3 confirms recurring inset placement; Apple execution pending |
| One mismatched body line, independently matchable labeled footer | Preserve uncertain body; retain footer evidence | Pass 2 recovers the unique footer; ordinary assertion, Apple execution pending |
| Numeric body content | Exact paragraph, no omitted number | Passing protection contract |
| Genuine chapter heading | Heading readable; two separate body paragraphs | Passing protection contract |

Pass 5 removes the last `XCTExpectFailure` wrapper. The retained-pagination case
now exercises internal reading assembly and asserts exact output plus zero false
splits. This is a derived reading-view assertion; the canonical semantic builder
intentionally keeps retained margin elements in source order. None of the issue-12
baseline cases remain marked expected failures, but Apple execution is pending.
Pass 2 removes the alignment-case wrapper and adds 15 focused regressions for
recovery, repeated/crossing matches, candidate gaps, cleanup rebasing, role
metadata, geometry diagnostics, and the public parser path with mocked OCR.
Pass 3 removes three further wrappers and adds 22 tests for shared decisions,
cleanup parity, section/reset handling, role protection, repeated headers,
native parsing and mocked OCR.
Pass 4 adds 22 regressions for all provisional kinds, exact mixed-block splitting,
ambiguous mappings, Unicode, stable replay, continuation/edge metadata, fallback
recovery, and the public mocked-OCR path. The native decorated-folio baseline now
also requires a reconciliation diagnostic.
An Apple run may expose a platform-specific fixture issue; correct the fixture
or implementation diagnosis rather than broadening an expected-failure scope.

Every baseline reports separate source-occurrence measures:

- false paragraph splits and false merges;
- unresolved paragraphs (abstentions, never credited as correct);
- running matter still included and meaningful occurrences omitted;
- missing and duplicated occurrences.

The evaluator uses fixture page/line identities and complete range coverage,
not matching strings. It does not measure OCR recognition accuracy, partial-line
normalization accuracy, or corpus-wide quality; exact-text assertions and the
existing semantic mapping tests cover those separate contracts. A zero score
alone is not proof of a complete or correct paragraph reconstruction.

### Existing acceptance gates to retain

`PdfSemanticContinuityTests` already covers:

- `testTOCAndDetectedChapterStartsPreventCrossPageJoins`;
- `testSyntheticSectionOwnsCrossingParagraphByStartPageWithoutDuplication`;
- `testParagraphCoveringEntireSyntheticSectionIsNotSpeechChunkedOrDuplicated`;
- `testPublicOCRParserKeepsParagraphAcrossPageTwentyFiveInItsStartingSection`;
- `testPublicOCRCleanupJoinsFinalBodyEdgesAndRetainsNativeRetentionPolicy`.

Keep those tests alongside the new baseline; do not replace them with a second
implementation of their helper logic. Existing canonical text, cleanup, export,
Unicode/source mapping, and `.never` behavior tests remain compatibility gates.

## Validation status

The Apple [Demo Release run #12](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38516478194)
reached iOS compilation and failed because synchronous calls omitted a throwing
checkpoint argument on `rethrows` helpers. Swift treats the default argument as
potentially throwing. The correction adds explicit nonthrowing entry points for
ordinary calls and requires an explicit checkpoint on cancellation-aware overloads,
including the related context, flow and provenance helpers used by package tests.
The reported failure is corrected in source; a new Apple run is still required to
establish successful compilation, tests and archives.

Pass 2 passed Swift grammar parsing for all 12 changed/new Swift files and
`git diff --check`. Pass 3 passed the same checks across 11 changed/new Swift
files. Pass 4 passed those checks for five changed/new Swift files. Pass 5 passed
them for 11 changed/new Swift files, including the demo boundary-reason label.
Pass 6 passed those checks for 13 changed/new Swift files. Pass 7 passed them for
six changed/new Swift files in the shared demo, including its hosted tests.
Grammar parsing is not Swift compilation or type checking.

Apple execution is pending for this pass. The source-level findings above are
not measured results or a reproduction of the user's own PDF. The implementation
environment has neither Swift nor Apple PDFKit/AppKit. Do not report expected
failures as confirmed runtime results until an Apple test run supplies them.

On the supported macOS toolchain:

```sh
swift test --filter 'PdfReadingContractTests|PdfListeningBaselineTests|PdfSemanticEvidenceRecoveryTests|PdfLayoutRoleClassifierTests|PdfDocumentRunningMatterTests|PdfSemanticReconciliationTests|PdfReadingFlowTests|PdfReadingResultFactoryTests'
swift test --filter 'PdfSemanticParagraphTests|PdfSemanticContinuityTests|PdfSemanticPaginationTests|PdfSemanticConversionTests|PdfChapterBuilderTests|PdfCleanupParserTests|PdfDocumentTextCleanerTests|PdfGeometryAwareDocumentTextCleanerTests|PdfGeometryAwareDocumentTextCleanerIntegrationTests|PdfLayoutPhase3Tests'
```

Keep the repo's manually dispatched workflows manual. Passes 2–6 must remove
their resolved expected-failure wrappers and add realistic native/OCR coverage;
pass 8 records full Apple/device/resource results before closing issue #12.
