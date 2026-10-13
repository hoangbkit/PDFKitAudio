# Semantic output review — pass 6

## Pagination/context correctness follow-up — 2026-10-13

Address the three PR #11 review findings:

- Allow a corroborated pagination sequence to resolve competing footnote/pull-quote
  layout guesses. Single-page labels cannot override these roles; other structural
  roles remain barriers.
- Resolve an unseparated numeric candidate back into body flow only with an
  independent spacing profile and an ordinary margin/style/height-compatible wrap.
  Candidates remain excluded from spacing samples, preventing circular evidence.
- Track source-order fallback provenance separately from page-continuity confidence.
  Revalidate remaining body geometry for context donation after excluding/cleaning
  folios. Bad geometry and untrusted layout still abstain; page joins stay gated.

Add six regression methods: actual role-classifier integration, sequence-only role
overrides with negative cases, top/bottom numeric body wraps and blank barriers,
public native imports with small footers/centered headers, source-order context
before/after cleanup for native/OCR geometry, and invalid/untrusted donor rejection.
Tests check source conservation and keep cross-page joins unresolved.

Local verification: syntax parsing of all 113 Swift files and whitespace checks.
Apple compilation and test execution remain pending; no Swift/Xcode is installed
here. No workflows were dispatched or rerun. The original PDF remains unavailable.

## Retained pagination follow-up — 2026-10-12

PR #11 now excludes numeric edge candidates before learning prose profiles and
classifies supported pagination as page headers/footers. Sequence offsets, decimal
and Roman formats, explicit labels, separation, placement clusters and mirrored
margins supply evidence. Ambiguous candidates remain separate preserved content;
body numbers and explicit structural roles are not relabeled. Classification does
not delete or rewrite canonical page text, and existing cleanup still runs first.

Add 14 regression methods covering native/geometry-only sequences, Roman numerals,
mirrored margins, explicit/ambiguous labels, profile contamination, ordinary numbers,
headings/lists/tables/footnotes, inconsistent totals/placement, geometry absence,
filtering, exact source mappings and native/injected-OCR public parser paths.

Local verification: all 113 Swift source/test/demo files parse without syntax errors;
whitespace checks and eight independent CommonMark/HTML literal contracts pass.
Swift compilation and Apple test execution remain pending because this environment
has no Swift/Xcode. No workflows were dispatched or rerun. The original PDF remains
unavailable; fixture coverage is not confirmation against the user's actual file.


## Stacked contextual paragraph fix — 2026-10-12

Stacked on PR #10 at `89b6953`; the parent implementation remains unchanged.

- Separate prose classification from uncertainty at same-page and page boundaries.
  Supported prose retains paragraph type, normalized text and source attribution;
  unresolved relationships keep fragments separate. Remove the narrow page-end,
  three-line, larger-preceding-type, short-final-line promotion exception.
- Prepare independent body profiles after cleanup. Prefer local measured spacing,
  then compatible same-page lanes, then immediately adjacent pages. Require matching
  direction, font/geometry and width; reject conflicting donors. Borrow spacing only,
  never margins/order/indentation. Do not propagate borrowed profiles or use them to
  authorize page/column continuation. Empty pages are not skipped.
- Learn spacing from a repeated relative cluster rather than a median polluted by
  paragraph gaps. Exclude explicit blanks, large gaps, structural content, substantial
  alignment changes and incompatible typography. Keep ordinary double spacing.
- Retain language cues as bounded support for modest spacing anomalies. Add a lower
  spacing bound and a font-compatibility gate to primary joins. Preserve canonical
  source text, supported wrap normalization and validated UTF-16 attribution.
- Add 16 regression methods covering context priority/conflicts, short passages,
  mid-page and one-line paragraphs, negative merge cases, native/injected-OCR public
  parsing, conversion and exact source conservation. Update prior type assertions
  for the new prose/boundary contract while retaining boundary and attribution checks.
  The equation-barrier golden case now requires two correctly classified paragraphs;
  standalone sparse input still requires abstention.
- Add **Short & Uncertain Paragraphs** to the shared demo for visual review.

Local verification: 111 Swift source/test/demo files parse without tree-sitter errors;
`git diff --check` passes; the independent CommonMark/HTML script passes eight existing
literal rendering contracts. These checks do **not** compile Swift or execute the
parser. No Swift/Xcode toolchain is installed in this environment. Apple package,
native PDFKit, injected-OCR and hosted demo tests remain pending. No workflows were
dispatched or rerun. Actual screenshot geometry remains unverified because the source
PDF has not been provided; new fixtures are original examples, not a reproduction.

The profile prepass retains scalar metadata rather than PDF objects or duplicate
page text. It adds work that still needs device/time/RSS measurement; no new iPhone
performance claim is made.


Implementation and static review for issue [#9](https://github.com/hoangbkit/PDFKitAudio/issues/9)
are recorded in [PR #10](https://github.com/hoangbkit/PDFKitAudio/pull/10). Review
fixes, regression/evaluation cases and measurement harnesses are implemented.
**The prior CI fixes passed Fast CI and the Full CI matrix at `38f4a16`.
The wide-heading follow-up ran at `b5dc567`: its only failure was an incorrect
OCR canonical-spacing expectation, corrected and passed at `a7b10a6`.
The latest textual fallback awaits Apple execution. Hosted demo tests, UI/device checks, corpus accuracy and opt-in
resource measurements remain pending.** This review does not close #9 or establish
release readiness.

## Findings fixed

| Finding | Result |
| --- | --- |
| Two plausible prose lines could authorize a same-page join without an independently learned spacing step. | Such boundaries stay unresolved, with original physical lines preserved. Sparse abstention is not counted as successful paragraph detection. |
| An explicit source blank line could disappear when unsupported fragments were split into unresolved elements. | Its evidence survives; plain-text output preserves the blank line without reclassifying either fragment as a paragraph. |
| Generated Markdown `<br>` source lines could trigger a setext heading or an HTML block, changing literal text. | Ordinary text breaks remain inline on one physical Markdown line. Paragraph/list/heading boundaries and fenced content keep their own serialization policies. |
| HTML discards one line ending immediately after a `pre` start tag. | Preformatted payloads beginning with LF/CR/CRLF receive the optional authoring newline, so their first intentional break survives HTML parsing. Code's existing inner `code` wrapper needs no additional prefix. |
| A queued PDF scroll notification could undo a newer explicit page selection. | The demo checks the expected binding and navigation generation before publishing a scroll. Programmatic navigation is suppressed at notification delivery. |
| A source preview could outlive the model's import access lease during document replacement. | Each PDF preview coordinator owns its own immutable access lease until replacement/teardown; cancelled parsers retain their independent lease. |
| Paragraph construction repeatedly counted a growing Unicode output string. | A running UTF-16 offset accounts for pieces and inserted separators. Element validation measures text length once while explicitly rejecting surrogate-splitting endpoints for every range/join. |
| Synthetic navigation prototypes were converted before their final semantic elements were assigned. | Identity is seeded from canonical navigation text and final content is converted once. Source-page set collection avoids unnecessary per-element sorting. |
| Cancelled demo conversions retained the entire old book, including raw pages and cover data. | Conversion tasks retain their needed semantic value projection and compare an object identifier plus generation, without retaining the old book solely for an identity check. |
| Raw native text was handled as optional even though the public field is a String. | Empty text gets an accurate explicit message; the invalid optional fallback is removed. |

Canonical page text, `allPlainText(separator:)`, manually supplied chapter strings,
chapter IDs/navigation, page equality/hash, schema version and legacy TTS algorithms
retain their existing contracts. Parser-derived chapter text/previews deliberately
use semantic conversion. Existing canonical/geometry quality gates were not relaxed.
The sparse regression expectation changes because the incoming lines now abstain
individually; it also checks their exact preserved text and valid attribution.

## Review coverage and execution status

| Surface | Review/coverage | Execution status here |
| --- | --- | --- |
| Parser/source selection | Native selections and accepted OCR observations feed evidence; conversion never extracts or OCRs again. Cleanup rebases exact removed-line ranges and releases detailed evidence after reconstruction. | First macOS package run executed native/OCR paths; fixes below await rerun. |
| Paragraphs and barriers | Local typography/spacing/margins; supported page/column joins; headings, structures, missing pages and genuine chapter boundaries are not skipped. Sparse and conflicting evidence remains conservative. | Six native golden cases passed across Auto/Always/Never. Two continuity cases need the CI fixes below. |
| Provenance/persistence | UTF-16 bounds and Unicode endpoints remain checked, including unsorted/overlapping/empty intervals and continuation offsets. Older schema-1 records still decode. | Darwin exposed surrogate-splitting endpoints; explicit validation is added, pending rerun. |
| Conversion | Shared filters/order/title rules, escaping, fence collisions, separate list containers, explicit blank evidence and leading preformatted line endings. | Eight shared literal export contracts checked with independent Markdown/HTML parsers. Swift parity test also passed in the first package run. |
| Demo | Source/element inspection, all contributing pages, stale import/conversion guards, exact snapshot export, source access ownership and queued-scroll guards. Native and real Vision imports feed every format through the public APIs. | iOS archive and universal macOS demo build passed at the prior head. Hosted tests and visual checks remain pending. |
| Resources | Transient scalar evidence, retained source/semantic/presentation values and asynchronous conversion ownership reviewed. Opt-in matched-head/baseline and Unicode model measurements prepared. | New opt-in resource cases skipped; existing layout timing/RSS reports ran, without a pre-semantic baseline. |

Tree-sitter parsed all 110 source/test/demo Swift files without syntax errors;
this is not compilation or type checking. JSON export fixtures, project YAML and
entitlements were structurally checked, and whitespace checks passed. No workflow
was manually dispatched by the assistant.

### First Apple CI run and follow-up fixes

The user dispatched [Fast CI #6](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38222970173)
and [Demo Release #6](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38222991118)
at `d90a5a40b4d11a509a72ab4be186fa2e2381bf70` on Xcode 26.3/macOS 26.
The package compiled and ran **395 methods: 4 skipped, 12 assertion failures
across 8 methods**. The separate release workflow generated the demo project,
archived iOS and built the universal macOS demo successfully. Hosted demo tests
were not run. These results apply to that exact prior commit, not this follow-up.

The failures led to two implementation fixes:

- Darwin Foundation accepted `NSRange` endpoints inside a UTF-16 surrogate pair.
  Explicit checks now reject those endpoints, including zero-length continuation
  offsets, at construction, lookup and decoding.
- A page's sole narrow/centered prose block could meet the pull-quote score without
  independent callout context. That score now requires another block; the
  unchanged mirrored/different-page-size parser test still requires one complete
  paragraph with attribution to both pages. A focused classifier regression is added.

The remaining expectations are corrected against existing contracts: Unicode
spans refer to **cleaned** text (control cleanup removes the emoji ZWJ), a
reconstructed first element can have an unspecified leading boundary, and the
heading-barrier fixture now supplies three incoming body lines for independent
spacing evidence. Exact text, span checks and structural barriers remain asserted.
No canonical/geometry quality threshold or resource gate is relaxed.

The follow-up passes local syntax/whitespace checks. **It has not yet been run on
Apple CI; the failed suite is not reported as green.** No workflow was dispatched
or rerun by the assistant.

### Wide chapter heading and prose follow-up

[Fast CI](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38224566897),
[Full CI](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38225141949) and
[Demo Release](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38225170223)
passed at `38f4a16bc285ac8359b6dfb2c3d02688ff175e01`. Full CI passed package tests
and macOS demo builds on macOS 15 Intel, macOS 15 Apple Silicon and macOS 26
Apple Silicon, plus the iOS Simulator build on macOS 26. These are prior-head
results; hosted demo tests and the new follow-up have not run.

The user supplied screenshots of a wide chapter heading and ordinary body prose
being classified as preserved content. They show the outcome, not the extracted
PDF geometry; the actual book/page PDF has not been supplied or reproduced.
Code inspection found and corrected two general mechanisms matching this result:

- Wide headings may use independent typography, a clear gap and three adjacent
  aligned body lines, even without an upstream heading label. Sparse contexts,
  inline emphasis and unseparated large text do not gain this classification.
  Heading/body typography transitions no longer contribute body-spacing samples.
- An uncertain leading/trailing boundary can retain the preserved-content kind
  without undoing supported internal prose wraps. Source ranges remain per-line;
  unsupported structures retain their exact source layout. Unknown boundaries
  remain unknown and no paragraphs are joined across them.

Five regression methods cover wide native/OCR geometry, negative sparse/dense
cases, unresolved outer edges, a public native justified paragraph in Auto/Always
with text/Markdown/HTML and provenance checks, and the public injected OCR path.
The previous conflicting-gap test still requires two preserved fragments and an
unresolved boundary, while now requiring normalized internal wraps. The demo adds
an original **Wide Chapter Heading** sample for manual comparison.

Local syntax/whitespace checks and the existing independent export-contract check
pass. **This follow-up needs Apple execution and verification against the user's
PDF before claiming that the screenshot's exact case is resolved.** No workflow
was dispatched or rerun by the assistant.

### Wide-heading Apple execution and canonical-spacing correction

[Fast CI](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38243685366) compiled
and executed **401 methods at `b5dc567`: 4 skipped, 1 assertion failure**. The new
wide native/OCR heading classification, supported-wrap normalization, public native
justified-paragraph exports, negative cases and attribution assertions passed.
The sole failure expected raw OCR text in `page.text`; the existing canonical
extraction path correctly restores a blank line between the title and body.
The test now checks that exact canonical spacing and `allPlainText()` parity,
while retaining exact semantic text, kinds, exports and source-span checks.
No production parser behavior or quality gate changed in this correction.

[Demo Release](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38243703595)
also passed at `b5dc567`, including iOS archive and universal macOS demo build.
The corrected test has not run on Apple CI. The original user PDF remains
unverified, and hosted demo/device/resource checks remain pending. No workflow
was dispatched or rerun by the assistant.

### Textual fallback and flowing-paragraph follow-up

[Fast CI](https://github.com/hoangbkit/PDFKitAudio/actions/runs/38244392135) passed
at `a7b10a6113ed697bd68100c12512a144eaf439c5`, including the corrected canonical
spacing assertion. This is the baseline for the new textual fallback.

The update adds lowercase/non-terminal-text cues for small body-spacing anomalies
and near-full page/validated-column edges while retaining existing structural,
blank-line, indentation, order, font and position gates. A clean-ended, short-final-
line body run isolated below larger type can be promoted despite an uncertain
preceding classification. Sparse/geometry-free content, initials, abbreviations,
ellipses, lists and code do not gain paragraph status merely by ending with a dot.

Six new regression methods cover recovery versus abbreviations/ellipsis, dot-only
negative cases, normalized text/Markdown/HTML, forbidden merges, a public injected
OCR import with exact canonical text/spans, and near-full page transitions with
lowercase versus uppercase starts. Existing broad corpus/quality checks remain.
Supported physical wraps collapse within parser-produced paragraph text; intentional
structure and caller-authored semantic text keep their existing contracts.

Local Swift syntax/whitespace and independent export-contract checks pass. The new
fallback has not run on Apple CI or against the user's actual PDF. No workflows
were dispatched or rerun by the assistant.

### Independent rendering contracts

The same eight cases in
`Tests/PDFKitAudioTests/TestFixtures/PDFLayout/semantic-export-cases.json` are used
by `PdfSemanticFinalReviewTests` and this optional local check:

```sh
python -m pip install -r Scripts/semantic-review-requirements.txt
python Scripts/check-semantic-rendering.py
```

The check verifies CommonMark interpretation and parsed HTML text/breaks, and
reproduces the former setext-heading, raw-HTML escape and dropped-pre-newline
failures. It **does not execute Swift or inspect browser/Apple UI layout**. The
Swift test must also pass to establish that actual converter output matches these
contracts. Ordinary paragraph whitespace follows renderer layout rules; code,
poetry, tables, formulas and unknown content use preformatted policies. HTML parsers
normalize CR/CRLF to LF; plain text retains the semantic String's original endings.
The fixes follow the [HTML newline rule](https://html.spec.whatwg.org/multipage/syntax.html)
and [CommonMark block rules](https://spec.commonmark.org/0.30/).

### Paragraph evaluation

```sh
swift test --filter PdfSemanticEvaluationTests
```

Six original native golden cases declare paragraph membership independently of
parser decisions and exercise Auto/Always/Never: physical wraps, a real paragraph
gap, a heading barrier, a page wrap, sparse two-line input and an uncertain equation
barrier. Reports separate:

- exact complete paragraphs;
- false split boundaries;
- false merge boundaries;
- prose classifications outside declared prose;
- paragraphs touched by unresolved/preserved content and preserved-element count;
- exact source-word order/conservation.

The scoring regression deliberately supplies a merge, split and abstention to
check that these categories cannot be hidden by a single aggregate accuracy score.
Abstentions and missing coverage do not enter the successful-detection count.
These cases are a small authored evaluation, **not a representative real-world
accuracy result**. Existing exact native/OCR, Unicode, cleanup, column, cross-page
and 27-page regressions remain necessary. None of their Swift results were measured
in this environment.

## Resource measurements to collect on an Apple host

Opt-in tests are skipped unless explicitly enabled. Run them alone in Release:

```sh
PDFKIT_AUDIO_SEMANTIC_BENCHMARKS=1 \
  swift test -c release --filter PdfSemanticResourceTests
```

Optionally include a representative unlocked user PDF with
`PDFKIT_AUDIO_BENCHMARK_PDF=/absolute/path/book.pdf`. The pipeline report uses OCR
Never, minimal cleanup, retained native text and no cover; it generates original
100-page prose and two-column inputs and rotates layout mode order. Round 0 is
warm-up; compare the remaining rounds' medians. It records parse time, canonical
text hashes, semantic element/span counts, conversion time/bytes and sampled RSS
before/during/after parsing, with a retained book and after caller release. The
Unicode model case separately measures 5,000 interval validations and conversions.
All measurements here are **pending**, with no speed/memory threshold invented.

For an actual pre-semantic parser comparison, use the same test on the PR's base:

```sh
git worktree add --detach ../PDFKitAudio-semantic-baseline \
  5c3f488809c6c79eb937acff00f26746b503b3b0
cp Tests/PDFKitAudioTests/PdfSemanticResourceTests.swift \
  ../PDFKitAudio-semantic-baseline/Tests/PDFKitAudioTests/
cd ../PDFKitAudio-semantic-baseline
PDFKIT_AUDIO_SEMANTIC_BENCHMARKS=1 \
  swift test -c release -Xswiftc -DPDFKIT_AUDIO_BASELINE \
  --filter PdfSemanticResourceTests/testPublicParserAndConversionResourceReport
```

The baseline flag excludes new semantic API calls. Use the same machine, toolchain,
inputs, build configuration and mode; compare canonical hashes before interpreting
cost differences. Never mode on the PR still constructs conservative semantic
values and converted chapter fields, so comparing PR Auto with PR Never alone is
**not** a pre-semantic overhead measurement. Converters did not exist on the base;
new converter timings are reported only on the PR.

RSS includes PDFKit/allocator caches and retained output and is sampled, not a peak
memory or object-lifetime proof. Package-only RSS excludes the demo's separate
WebKit/PDF preview costs. Native geometry capture is additional semantic work on
simple pages; its overhead needs measurement. Paragraphs spanning many pages also
require progressively larger immutable joins; no linear-runtime claim is made.
Run Instruments and the hosted demo on representative iPhone/iPad hardware before
claiming mobile performance or responsiveness. Vision OCR needs separate device
measurements under the actual app configuration.

## Pending release validation

- Compile/run package regressions on supported macOS/Xcode configurations.
- Generate the demo project and run both hosted schemes, including native/Vision
  parser-to-export checks and PDF navigation races.
- Visually check macOS windows, iPhone and iPad: import/cancel/reparse, chapter/outline,
  cross-page inspector navigation, source intervals, all filters, copy/export byte
  equality, HTML preview/source, empty/error states and Dynamic Type.
- Collect the matched baseline/head reports and representative native/OCR device
  measurements. Do not infer mobile speed from static review or another parser.
- Inspect real PDFs for false splits, false merges and unresolved coverage, recording
  those separately. Resolve material runtime findings before closing #9 or merging
  as a fully validated release. Downstream ReadAloud integration remains separate.
