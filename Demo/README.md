# PDFKitAudio Demo

A shared SwiftUI inspection app with separate macOS 15+ and iOS 26+ targets.
It uses the local package checkout and its real public parser/semantic/conversion
APIs. Speech scheduling remains app-owned.

## Generate and run

```bash
cd Demo
xcodegen generate --spec project.yml
open PDFKitAudioDemo.xcodeproj
```

Choose `PDFKitAudioDemo` for macOS or `PDFKitAudioDemo-iOS` for iPhone/iPad.
The generated project is ignored and must not be committed. Existing bundle IDs
and the bundled `sample.pdf` remain unchanged.

## Workspace

| View | Content |
| --- | --- |
| Read | Ordered semantic elements, with heading hierarchy, paragraphs, flat lists, code/table/formula text, poetry and secondary roles. Unknown structure stays visibly preserved. |
| Inspect | Ordered element list and an inspector with full text, ID, leading boundary decision/reasons, internal continuation offsets/reasons, and every contributing source page/span. |
| Source | Source PDF, canonical selected page text, or retained raw PDFKit text. The page selector and PDF scrolling stay synchronized. |
| Export | Exact text, Markdown or HTML source; HTML can also render as a preview. Options apply only to this output. |
| Audio Script | Existing chapter TTS chunks, explicitly labeled as a legacy helper. They do not define semantic paragraphs or exports. |

Read, Inspect and Export have **Chapter / Document** scope. Chapter selection and
PDF outline navigation remain available. The outline includes nested entries.
On iOS, Document Details expands metadata/cover/provenance/outline information;
on macOS these appear in the sidebar. Native appearance and Dynamic Type are used.

## Import and parsing

**Open PDF** uses the native file picker. Import owns security-scoped access while
parsing and while the source preview is in use. Replacing or cancelling an import
keeps the previous parser's access alive until it returns; obsolete results and
progress cannot replace the current document. **Cancel** is available during
parsing; progress reports the public parser's stage/page values.

**Parse Settings** selects OCR and layout Auto/Always/Never. Changes apply to the
next import or **Reparse Current PDF**, not to existing extracted content. Export
options and view/scope switches never reparse the PDF. Layout Never preserves the
legacy selected-text path; its uncertain semantic representation is visible.

## Export options

The Options sheet controls:

- all, only, or excluding element kinds, including an empty kind selection;
- generated chapter-title inclusion;
- HTML fragment or full-document container and opt-in default styles.

Defaults match the package: all kinds, no generated titles, unstyled HTML
fragment. Read and Inspect always show the original parsed elements, independently
of export filters. A filter does not invent classifications or mutate attribution.

Conversion runs on a serial actor away from the UI thread, with debounced control
changes and generation checks. Expensive conversions finish their current render
before cancellation is observed; queued obsolete requests are skipped. The demo
holds only the current generated format, and copy/export are disabled while it is
updating. This is not a performance benchmark.

**Copy** uses the exact generated string. **Export…** snapshots that same UTF-8
string, type and filename before opening the native exporter (`.txt`, `.md` or
`.html`). Empty text/Markdown/fragment output can be exported as an empty file;
full-document HTML can still contain its explicit shell. HTML Preview displays
the same generated source with JavaScript disabled. No extra preview stylesheet
is injected, so enabling Default Styles changes both preview and export.

**Copy Canonical Page Text** is a separate action using `allPlainText()`, without
semantic conversion. It is useful when comparing physical wraps with exports.

## Original examples

The Samples menu retains Bundled PDF and adds small original PDFs generated with
Core Graphics/Core Text in the app's temporary directory. No fixture downloads,
model dependencies or extra package OCR are introduced.

| Sample | What to inspect |
| --- | --- |
| Wide Chapter Heading | A nearly full-width chapter title above original prose; compare heading classification and flowing body text with Source. |
| Wraps & Paragraphs | Physical wraps, genuine spacing/indent boundaries, and inline emphasized words within a paragraph. |
| Across Two Pages | Prose near a page bottom and the next page top; inspect the actual join or abstention and contributing spans. |
| Two Columns | Accepted column order and supported continuity. Try Layout Always and inspect reasons. |
| Lists & Uncertain Content | List, code-like, table-like and sparse content that may remain preserved. |
| Pages 25–26 | Optional 27-page PDF exercising the synthetic navigation-section boundary; not loaded with the normal sample. |
| Typed Content Gallery | Manually authored public Swift elements covering every exposed kind, including kinds the parser may not detect. No PDF pages or source spans are fabricated. |

These PDFs demonstrate inputs, not guaranteed parser classifications. The typed
gallery is prominently labeled manual and cannot navigate to a nonexistent PDF.

## Investigate a false split or merge

1. Import the suspected PDF and choose Read or Inspect. Document scope is useful
   when a paragraph starts in an earlier synthetic navigation section.
2. Open the relevant element's inspector. Review the full text, leading boundary
   and internal continuations. Missing diagnostics are labeled unspecified rather
   than treated as successful decisions.
3. Use each contributing page button to open the actual PDF page. Cross-page
   elements expose all source pages, even outside their owning navigation range.
4. Expand a span to compare the cleaned source interval with its element interval.
   **Show This Page Interval** opens canonical Page Text with the source range in
   orange. Raw Native is a separate pre-cleanup view and may differ from OCR.
5. Compare Export Text/Markdown/HTML using the same scope/options. Include the
   source PDF, element ID, page numbers, boundary reasons and selected parser
   settings in a bug report.

Span offsets are half-open UTF-16 intervals in cleaned page/element text, not PDF
glyph coordinates or offsets in serialized exports. No PDF rectangle highlight
is inferred from them. Source and output lengths can differ after normalization;
zero-length output intervals can represent removed characters.

## Demo checks

Both generated schemes include a hosted unit-test target using `Tests/DemoTests.swift`.
Use Product → Test in Xcode for the chosen macOS or iOS scheme. The eleven cases
cover native fixture usability/page counts, manual-gallery provenance, exact
public converter parity, rapid option replacement, empty filters, document scope,
import cancellation/replacement, inspector attribution, queued PDF scroll races
and native/Vision parser-to-export parity. Each preview owns its source access
lease independently of a replaced import. Existing manual CI
build workflows remain unchanged and are not dispatched automatically.

Before considering the demo validated, run it on macOS and iPhone/iPad and check
import/cancel/reparse, chapter/outline selection, all contributing page buttons,
PDF/page-text synchronization, options, exact copy/export and HTML preview. This
Linux editing environment cannot compile, run or visually inspect Apple UI; those
checks remain pending release validation. See [the pass-6 review](../docs/SEMANTIC_REVIEW.md)
for findings, execution status and opt-in measurements.

## Demo Release

The existing manual Demo Release workflow supports platform `macOS`, `iOS` or
`both` and configuration `Debug`, `Release` or `both`. Selected artifacts are
published in one `mycli-build-*` prerelease. macOS uses an unsigned universal
`.app.zip`; iOS uses an unsigned `.xcarchive.zip` for local mycli signing/export.

### Contextual paragraph regression sample

Choose **Short & Uncertain Paragraphs** with Layout Auto or Always. The first page
has a heading and a two-line introduction; it should display one flowing paragraph
using compatible body spacing measured on page two. The second page has body prose
between unclassified comments and a separate one-line paragraph. Prose should render
normally even when Inspect shows an unresolved outer boundary. Compare Source and
Export to check that canonical wraps remain in page text and supported wraps collapse
in prose. This is an original fixture; it does not reproduce the user's PDF geometry.
