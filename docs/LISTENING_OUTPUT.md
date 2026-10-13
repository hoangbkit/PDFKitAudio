# Listening output: contracts and evidence (passes 1–2)

Tracking: [issue #12](https://github.com/hoangbkit/PDFKitAudio/issues/12).
Baseline: `6f386ba` (master). Pass 1 adds value models, executable desired
outcomes, and compatibility tests. Pass 2 adds conservative partial evidence
recovery and public fallback diagnostics. **There is no listening preset or
parser-to-reading factory yet.** Unified detection, document reconciliation,
body-flow assembly, and policy evaluation belong to passes 3–6. Demo adoption
belongs to pass 7.

## Product contract

Spokio and ReadAloud need complete logical paragraphs and reliable omission
decisions. The package owns PDF interpretation. Apps own speech segmentation,
synthesis, playback, queues, and user preferences. No reading block represents
a model token limit, audio job, or TTS chunk.

| Content | Planned listening default |
| --- | --- |
| Supported body | Read reconstructed paragraphs |
| Genuine headings/list items | Read separately; preserve meaningful boundaries |
| Confirmed pagination/repeated running matter | Skip, with evidence |
| Confirmed footnotes | Optional; listening preset omits them |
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
`confirmed…` must eventually be supplied by the shared evidence pipeline, not
inferred from a provisional element kind alone. A caller can override inclusion
without rewriting the classification. The values support Codable, Hashable, and
Sendable; decoding validates source-reference shape and nested semantic ranges.
The result rejects unsupported schema versions.

The pass-1 constructors are transport APIs, not inference or validation of a
whole source document: they cannot prove that referenced IDs exist, that the
caller supplied correct evidence, or that every source occurrence is covered.
The future factory must validate those relationships. `blocks` and `omissions`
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
navigation envelope. Future reading output follows the same ownership rule.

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
This pass does not relax pagination thresholds or override competing roles.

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

## Baseline and desired outcomes

`PdfListeningBaselineTests` generates original fixtures in code. No external
PDF or model download is required. The decorated-folio fixture goes through
actual PDF generation, PDFKit extraction, `.always` layout and role assignment;
it does not supply a fabricated `.body` role. The other targeted fixtures supply
exact line evidence to isolate individual gates without platform box jitter.

The baseline consumer proxy omits typed headers/footers and retains all other
elements. This is deliberately labeled `semantic-type-filter` in its output;
it is not the not-yet-implemented listening policy.

| Case | Desired outcome | Baseline source finding / owner |
| --- | --- | --- |
| Retained page footer/header between body fragments | One exact combined paragraph; pagination omitted | Literal endpoint check prevents join; pass 5 |
| Native dash-decorated folios | Three folios classified/omitted; prose retained | Competing list role can veto candidates; pass 3 |
| Three established sequence members plus sparse fourth page | Fourth folio classified using document evidence | Mandatory two-prose-line rule rejects fourth; pass 3 |
| Repeated separated folios at y=0.85 | Resolve using document evidence | Fixed edge band rejects candidates; pass 3 |
| One mismatched body line, independently matchable labeled footer | Preserve uncertain body; retain footer evidence | Pass 2 recovers the unique footer; ordinary assertion, Apple execution pending |
| Numeric body content | Exact paragraph, no omitted number | Passing protection contract |
| Genuine chapter heading | Heading readable; two separate body paragraphs | Passing protection contract |

The first four desired outcomes use **strict, narrowly scoped
`XCTExpectFailure`** assertions. Extraction, evidence prerequisites and source
conservation assertions remain outside the wrapper. Unexpected success is a
failure so a later pass must retire the wrapper when it fixes that case.
These are tracked known failures, not skipped tests or weakened expected text.
Pass 2 removes the alignment-case wrapper and adds 15 focused regressions for
recovery, repeated/crossing matches, candidate gaps, cleanup rebasing, role
metadata, geometry diagnostics, and the public parser path with mocked OCR.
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

Pass 2 passed Swift grammar parsing for all 12 changed/new Swift files and
`git diff --check`. Grammar parsing is not Swift compilation or type checking.

Apple execution is pending for this pass. The source-level findings above are
not measured results or a reproduction of the user's own PDF. The implementation
environment has neither Swift nor Apple PDFKit/AppKit. Do not report expected
failures as confirmed runtime results until an Apple test run supplies them.

On the supported macOS toolchain:

```sh
swift test --filter 'PdfReadingContractTests|PdfListeningBaselineTests|PdfSemanticEvidenceRecoveryTests|PdfLayoutRoleClassifierTests'
swift test --filter 'PdfSemanticParagraphTests|PdfSemanticContinuityTests|PdfSemanticPaginationTests|PdfSemanticConversionTests|PdfChapterBuilderTests'
```

Keep the repo's manually dispatched workflows manual. Passes 2–6 must remove
their resolved expected-failure wrappers and add realistic native/OCR coverage;
pass 8 records full Apple/device/resource results before closing issue #12.
