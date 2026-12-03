# Architecture

PDFKitAudio is a lightweight, local-only Swift package for macOS 15+ and iOS 26+ that extracts text from PDFs and prepares structured content for audiobook and reading workflows.

## Pipeline Overview

```text
PDF
  -> PDFKit native text extraction (page-by-page)
  -> Selective Vision OCR fallback (only when native text is missing/unreliable)
  -> Geometry-first layout analysis (`.auto` / `.always`; skipped in `.never`)
  -> Shared running-matter & pagination detection + single-pass cleanup
  -> Canonical PdfPageContent values (source of truth)
  -> Semantic paragraph reconstruction & bounded element reconciliation
  -> Chapters (TOC-aware / 25-page fallback), semantic conversions, TTS chunks, and derived listening flow
```

## Design Principles & Non-Goals

- **Lightweight by default:** PDFKit native extraction is always tried first. Vision OCR is selective, and ordinary single-column pages stay on the fast path. The package intentionally avoids heavyweight document-understanding models (VLMs, Docling, Core ML layout models, remote services, or Python runtimes).
- **Canonical source provenance:** Ordered `PdfPageContent` values with zero-based source page indexes and `.native`, `.ocr`, or `.empty` extraction provenance remain the canonical source of truth. Layout analysis never replaces extraction provenance.
- **No silent content loss or duplication:** Navigation outlines (`PdfTOCEntry`) are preserved independently of monotonic, non-overlapping spoken chapter boundaries (`PdfChapter`). Safety gates prefer falling back to readable selected text over emitting a low-confidence or destructive reordering.
- **Deterministic output:** Page, TOC, chapter, semantic element, and audiobook segment identifiers are deterministically derived from content and provenance.
- **Local failure isolation:** `PdfError` is reserved for fatal whole-document failures (missing file, invalid PDF, password-protected PDF). Recoverable page-level OCR or layout misses keep selected text or yield an empty page rather than aborting a long import.
- **Small public API:** Public configuration is kept compact (`PdfParserConfiguration`, `PdfOCRConfiguration`, `PdfLayoutConfiguration`, `PdfCleanupConfiguration`, `PdfConversionOptions`, `PdfReadingPolicy`); internal thresholds, layout graphs, and diagnostics remain private.

## Geometry-First Layout Analysis

PDFKit text streams do not guarantee visual reading order. When enabled, `PdfLayoutAnalyzer` follows a strict trust hierarchy so downstream stages never rely on heuristics to repair broken early geometry:

1. **Unified positioned fragments (`PdfPositionedTextExtractor`, `PdfLayoutFragment`):** Native PDFKit line selections and retained Vision OCR observations map into a shared top-left normalized `[0, 1]` coordinate space with media-box/crop-box and 0°/90°/180°/270° rotation normalization. Native extraction selectively probes glyph bounds to split same-baseline multi-column or table selections along persistent gutters.
2. **Complexity gate (`PdfLayoutComplexityDetector`):** In `.auto` mode, ordinary single-column pages remain on the fast path (with conservative spacing-based paragraph restoration). Only pages with conservative evidence of columns, mixed regions, tables, sidebars, or irregular positioning enter full analysis. `.never` is a permanent escape hatch; `.always` runs analysis on any page with usable geometry while still enforcing all safety gates.
3. **Line & block reconstruction (`PdfLayoutLineBuilder`, `PdfLayoutBlockBuilder`):** Groups fragments into lines using adaptive vertical tolerances, gutter-aware splits, and CJK/RTL-aware spacing, then groups compatible active lanes into blocks while preserving hyphenation evidence for cleanup.
4. **Region & column segmentation (`PdfSimpleColumnLayout`, `PdfMixedRegionLayout`, `PdfLayoutRegionDetector`):** Separates full-width spanning regions from 1–3 primary columns using persistent gutters and isolates sparse non-primary sidebars.
5. **Non-destructive role classification (`PdfLayoutRoleClassifier`, `PdfTableLinearizer`):** Annotates headings, list items, sidebars, pull quotes, captions, footnotes, and table cells without mutating geometry. Tables use conservative row-major linearization (with optional header-aware speech when a header row is clear).
6. **Deterministic reading-order DAG (`PdfReadingOrderResolver`):** Orders regions, columns, and blocks with explicit precedence edges and semantic hints (deferring footnotes and pull quotes, attaching captions to horizontally overlapping anchors). Any cycle is broken deterministically by removing the lowest-confidence inferred edge without dropping blocks.

### Acceptance & Safety Gates

Analyzer output replaces selected text only if it passes all gates:

- Unique fragment and block identities
- Exact fragment conservation through line and block reconstruction
- Alphanumeric character-inventory conservation (rejecting destructive or duplicating output)
- Complete role coverage (one assignment per block)
- Complete non-fallback reading order meeting minimum confidence
- Non-empty meaningful output

Failure at any gate degrades permanently to the selected-text path.

## Shared Running Matter & Cleanup

`PdfDocumentRunningMatter` and `PdfPaginationPattern` resolve repeated running headers/footers and sequential pagination once across the document before cleanup:

- Analyzed pages contribute compact `PdfDocumentLayoutFingerprint` records (normalized line signatures, normalized bounding boxes, page/block identity, coarse style metadata). Full layout graphs and page images are never retained across pages.
- `PdfDocumentTextCleaner` applies configured removals in a single pass, keeping the first semantic occurrence of repeated running text (preferring confident chapter headings) and requiring multi-page corroboration before deleting pagination.
- When line evidence is available, rejected candidates are never deleted solely by first/last text position.
- Semantic reconstruction and reconciliation consume the same frozen document decisions for retained lines (especially under `PdfParserConfiguration.listening`, which uses `.minimal` cleanup so margins remain inspectable).

## Semantic & Listening Layers

- **Semantic output** (`PdfSemanticParagraphReconstructor`, `PdfSemanticReconciler`, `PdfSemanticContentBuilder`, `PdfSemanticConverter`): Reconstructs typed elements, reconciles provisional elements against frozen running-matter decisions, resolves supported cross-page/column paragraph continuity, and renders plain text, Markdown, and HTML. See [SEMANTIC_OUTPUT.md](SEMANTIC_OUTPUT.md).
- **Listening output** (`PdfReadingFlowBuilder`, `PdfReadingResultFactory`): Derives logical spoken blocks and inspectable omissions from an immutable `PdfBook` according to `PdfReadingPolicy`, allowing body prose to join across confirmed omitted margins without mutating canonical pages or generic exports. See [LISTENING_OUTPUT.md](LISTENING_OUTPUT.md).

## Concurrency, Cancellation & Memory

- **Serial PDFKit access:** Pages are processed serially inside per-page autorelease pools to avoid PDFKit thread-safety issues and memory spikes.
- **Page-scoped intermediates:** OCR raster thumbnails, positioned fragments, line evidence, and full layout graphs are discarded after each page/reconstruction phase; only canonical text, compact semantic/reading metadata, and optional cover thumbnails survive on `PdfBook`.
- **Cancellation & progress:** Async APIs check Swift task cancellation before each page, around OCR rendering/recognition, around layout units, and during cleanup, chaptering, and reading assembly. Vision recognition of a single page is the largest non-interruptible unit. `PdfParseProgress` reports monotonic stage/page updates (`loading`, `extracting`, `cleaning`, `buildingChapters`, `finishing`, `finished`).

## Internal Diagnostics

`PdfLayoutDiagnostics` captures page-local text and pretty-JSON snapshots (complexity decision, normalized fragments, reconstructed lines, blocks and roles, regions/columns/gutters, reading-order edges, removed cycle edges, and the final `accepted` / `fastPath` / `fallback` reason). It is intentionally internal and disabled during normal parsing so production imports pay no retention or serialization overhead. See [TESTING.md](TESTING.md) for how to enable diagnostic output during test runs.
