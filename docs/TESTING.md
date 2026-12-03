# Testing, Fixtures & Benchmarks

## Running Tests

Run the full SwiftPM test suite:

```sh
swift test
```

Targeted regression suites:

```sh
# Listening output, evidence recovery, running matter, reconciliation, and reading policy
swift test --filter 'PdfReadingContractTests|PdfListeningBaselineTests|PdfSemanticEvidenceRecoveryTests|PdfLayoutRoleClassifierTests|PdfDocumentRunningMatterTests|PdfSemanticReconciliationTests|PdfReadingFlowTests|PdfReadingResultFactoryTests'

# Semantic paragraphs, continuity, pagination, conversion, and cleanup
swift test --filter 'PdfSemanticParagraphTests|PdfSemanticContinuityTests|PdfSemanticPaginationTests|PdfSemanticConversionTests|PdfChapterBuilderTests|PdfCleanupParserTests|PdfDocumentTextCleanerTests|PdfGeometryAwareDocumentTextCleanerTests|PdfGeometryAwareDocumentTextCleanerIntegrationTests|PdfLayoutPhase3Tests'

# Committed real-PDF layout fixtures and column/category gates
swift test --filter 'PdfRealFixturePhase1Tests|PdfSimpleColumnLayoutTests|PdfLayoutPhase9CategoryQualityTests|PdfPositionedTextExtractorColumnSplitTests'
```

Most unit tests generate small deterministic PDFs at runtime using Core Graphics / Core Text so no external downloads or model files are needed.

## Committed Layout Fixtures

`Tests/PDFKitAudioTests/TestFixtures/PDFLayout/` contains 12 small deterministic native PDFs bundled into `PDFKitAudioTests` via `Package.swift`:

| Fixture | Scenario |
| --- | --- |
| `01-single-column.pdf` | Simple linear article (fast-path baseline) |
| `02-two-columns.pdf` | Two independent reading columns |
| `03-three-columns.pdf` | Three-column newspaper layout |
| `04-spanning-headline-two-columns.pdf` | Full-width heading followed by two columns |
| `05-right-sidebar.pdf` | Main narrative plus boxed sidebar |
| `06-pull-quote.pdf` | Body text visually interrupted by a pull quote |
| `07-table-with-prose.pdf` | Prose, ruled table, then prose |
| `08-footnotes.pdf` | Main body plus separated footnotes |
| `09-repeated-header-footer.pdf` | Four pages with repeated running headers/footers and pagination |
| `10-mixed-column-transitions.pdf` | Full-width intro, two-column middle, full-width conclusion |
| `11-landscape-dashboard.pdf` | Landscape page with multiple boxed regions and wide data area |
| `12-dense-academic.pdf` | Compact two-column academic layout with abstract and references |

### Regenerating Fixture 09

Regenerate `09-repeated-header-footer.pdf` from the repository root with:

```sh
swift Scripts/generate-running-matter-fixture.swift
```

Four pages intentionally satisfy the conservative repeated-text threshold. Default cleanup retains one occurrence of the journal header and decorated footer, removes proven sequential `Page N` labels, and preserves every unique body line. Minimal cleanup retains all source text. Placing `Page N` on its own baseline and using `Journal 2026 • N` exercises decorated-pagination recognition without treating arbitrary years or numeric suffixes as page numbers.

### Paragraph Inference Fixture Notes

`PdfParagraphInferenceTests.nativeFixture()` generates original prose modeling repeated first-line indentation under uniform line spacing (informed by book-page measurements on a ~595 × 842 pt page with ~89.3 pt body left edge, ~102.2 pt first-line edge, ~13.0 pt indent, ~15.5 pt line step, and ~13.0 pt glyph height):

- Includes an intra-line sentence transition as a negative case (must stay within the same paragraph).
- Supports an optional heading and centered page-number footer so leading-edge spread checks do not reject ordinary book pages due to peripheral outliers.
- Covers the sparse-spacing rule: the standalone two-line absolute-gap rule applies only to a complete two-line input; a two-line subregion of a larger page abstains from spacing-only inference because it lacks an independent local spacing baseline.

## Layout & Extraction Diagnostics

Print extraction and analyzer diagnostics for the committed real PDF fixtures:

```sh
PDFKITAUDIO_LAYOUT_DIAGNOSTICS=1 swift test --filter PdfRealFixturePhase1Tests
```

## Independent CommonMark & HTML Rendering Check

`Tests/PDFKitAudioTests/TestFixtures/PDFLayout/semantic-export-cases.json` defines eight shared literal rendering contracts exercised by both `PdfSemanticFinalReviewTests` (Swift) and an independent Python verifier:

```sh
python -m pip install -r Scripts/semantic-review-requirements.txt
python Scripts/check-semantic-rendering.py
```

This script verifies CommonMark block/inline interpretation and HTML text/line-break parsing (including setext-heading safety, raw HTML escaping, and leading newlines inside `<pre>` blocks). It does not compile Swift or test Apple UI rendering; run `PdfSemanticFinalReviewTests` alongside it to verify converter parity.

## Evaluation Harnesses

### Semantic Paragraph Evaluation

```sh
swift test --filter PdfSemanticEvaluationTests
```

Runs six authored native golden cases across `.auto`, `.always`, and `.never` (physical wraps, real paragraph gap, heading barrier, page wrap, sparse two-line input, and uncertain equation barrier). Reports exact complete paragraphs, false splits, false merges, prose misclassifications, abstentions, and source-word conservation separately. These authored cases verify scoring and regression contracts rather than representing corpus-wide real-world accuracy.

### Listening Output Baseline

```sh
swift test --filter PdfListeningBaselineTests
```

Exercises listening contracts (retained pagination between body fragments, dash-decorated folios, sparse-page sequence reuse, inset folios, mismatched body line with recoverable footer, numeric body protection, and chapter-heading protection) with per-occurrence accounting for false splits/merges, unresolved abstentions, retained running matter, omitted meaningful text, and missing/duplicated occurrences.

## Opt-In Benchmarks & Resource Measurements

Performance and memory benchmarks are skipped by default in normal CI and enabled via environment variables in Release builds:

### Layout Stress Benchmarks

```sh
PDFKITAUDIO_RUN_LAYOUT_BENCHMARKS=1 \
  swift test -c release --filter PdfLayoutBenchmarkTests
```

Measures wall-clock time, peak RSS, OCR selection counts, and output size on 100-page simple, 100-page two-column, 20-page mixed native/scanned, and 500-page stress fixtures.

### Layout `.auto` vs `.never` & 500-Page Stress Test

```sh
swift test -c release --filter PdfLayoutPhase4PerformanceTests
```

Runs alternating warmed rounds of 100-page `.never` vs `.auto` parsing and a matched 500-page two-column stress/RSS comparison. Note that simple-page `.auto` parsing carries additional geometry-inspection overhead compared to `.never`; RSS figures are sampled process RSS and include PDFKit/allocator caches rather than proving object lifetimes.

### Semantic & Conversion Resource Report

```sh
PDFKIT_AUDIO_SEMANTIC_BENCHMARKS=1 \
  swift test -c release --filter PdfSemanticResourceTests
```

Optionally point at a local unlocked PDF with `PDFKIT_AUDIO_BENCHMARK_PDF=/absolute/path/book.pdf`. Reports parse time, canonical text hashes, semantic element/span counts, conversion time/bytes, sampled RSS across parsing/retention/release, and 5,000 Unicode interval validations/conversions. Use Instruments on target macOS/iOS devices for real-world memory and Vision OCR measurements.

## Demo Tests & CI Workflows

- **Demo hosted unit tests:** Generate `Demo/PDFKitAudioDemo.xcodeproj` with `xcodegen` and run `Product → Test` for `PDFKitAudioDemo` (macOS) or `PDFKitAudioDemo-iOS` (iOS) to run [Demo/Tests/DemoTests.swift](../Demo/Tests/DemoTests.swift). See [Demo/README.md](../Demo/README.md).
- **CI workflows (manually triggered):**
  - `fast-ci.yml` — runs `swift test` and builds both macOS and iOS Simulator demos.
  - `full-ci.yml` — runs the macOS 15 Intel, macOS 15 Apple Silicon, and macOS 26 Apple Silicon matrix plus the iOS Simulator demo build on macOS 26.
  - `demo-release.yml` — builds unsigned macOS `.app.zip` and/or iOS `.xcarchive.zip` prerelease artifacts.
