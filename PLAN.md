# pdf_multilingual — Build Plan

> Create PDFs in any language with Flutter/Dart: Bengali, Hindi, Arabic, Urdu, Tamil, Thai, Khmer, Myanmar, Sinhala and more. Pure-Dart OpenType text shaping on top of the official [`pdf`](https://pub.dev/packages/pdf) package, using fonts the developer supplies.

Status: plan only. No code yet.
Date: 2026-12-05

---

## 1. Goals and constraints

| # | Goal | How we'll know it's met |
|---|------|-------------------------|
| G1 | Correct rendering for every script that has an OpenType shaping model | Shaped output matches HarfBuzz (glyph IDs, clusters, advances, offsets) on a per-script test corpus (§7.3) |
| G2 | Developer passes **any** TTF/OTF font; the package bundles **no** fonts | Public API takes `Uint8List`/`ByteData` only |
| G3 | Drop-in with the official `pdf` package (no fork) | Works with `pdf: ^3.13.1` and `printing`; existing `pw.Text` code keeps working |
| G4 | Smooth on large documents (hundreds or thousands of pages) | Benchmarks in §6.5 pass in CI; UI stays responsive (generation runs off the main isolate) |
| G5 | Small footprint | Pub archive ≤ 500 KB; release app size grows ≤ 600 KB (measured with `--analyze-size`) |
| G6 | Text in the PDF stays real Unicode | Copy/search/extraction in PDF viewers returns the original text (§7.5) |
| G7 | Runs on Android, iOS, macOS, Windows, Linux and **web** | CI runs the VM test suite plus `dart test -p chrome`; example app integration tests |
| G8 | **Every `pdf` widget that shows text** is multilingual, not only `Text`: tables, table helpers, headers, paragraphs, bullets, footers, table of contents, charts, barcodes, SVG text, form fields, page headers/footers | The widget coverage matrix (§3.8) has a test for every row and every script family (§7.6) |

**Toolchain (verified on this machine):**
- Flutter **3.50.1** (`~/fvm/versions/3.50.1`), which ships Dart **3.14.0**
- `pdf` **3.13.1** (latest; requires Dart ≥ 3.12.0), so it's compatible
- HarfBuzz `hb-shape` / `hb-view` **15.2.0** installed (dev-only, used to generate reference test data)

**pubspec targets:**
```yaml
name: pdf_multilingual
repository: https://github.com/SujitSarkar/pdf_multilingual
issue_tracker: https://github.com/SujitSarkar/pdf_multilingual/issues
environment:
  sdk: ">=3.12.0 <4.0.0"     # same floor as pdf 3.13.x; Flutter 3.50.1 (Dart 3.14) satisfies it
dependencies:
  pdf: ^3.13.1
  meta: ^1.15.0
# No Flutter dependency: pure Dart, so it also runs server-side and on web.
# Flutter-only helpers (rootBundle loading) live in the example and docs, not in lib/.
```
Runtime dependencies stay minimal: only `pdf` and `meta`. Bidi, line breaking and Unicode data are implemented in-package from generated tables, so they're controlled and tree-shakeable.

### Non-goals for v1 (documented in the README)
- Vertical text (CJK `vert`/`vrt2` vertical layout)
- Color emoji fonts (COLR/CPAL, CBDT, sbix). Emoji render through a monochrome fallback font if one is given
- Apple AAT (`morx`) and Graphite shaping. OpenType only
- Variable-font instancing beyond the default instance (named instances come in v1.x)

---

## 2. What shapes the design (verified in pdf 3.13.1 source)

1. **No OpenType shaping in `pdf`.** No GSUB/GPOS support anywhere in `lib/`.
2. **`PdfTtfFont` subsets by Unicode codepoint.** `putText` stores runes in a `unicodeCMap`, and the subset font is built from those codepoints. Glyphs that have no codepoint of their own (Bengali conjuncts, Arabic contextual forms, Devanagari half forms) **cannot be emitted**. → We need our own **glyph-ID-based** font object, subsetter and ToUnicode CMap.
3. **Hook points exist without forking:**
   - `PdfFont.create(PdfDocument, {subtype})` is public, so we can subclass `PdfFont`.
   - `pw.Font.buildFont(PdfDocument)` can be overridden, so a custom `pw.Font` returns our `PdfFont`.
   - `pw.Text` measures each word with `font.stringMetrics(word)` and draws it with `font.putText(stream, word)`. A shaping font can shape inside those two calls.
   - `pw.Text(lineSplitter: …)` lets us supply UAX #14 break opportunities.
4. **`pw.Text`'s RTL path is incompatible with real shaping.** When `textDirection: rtl`, it runs `arabic.convert()` (presentation forms) or `bidi.logicalToVisual()` *before* the font sees the text. The switches `useArabic`/`useBidi` are **compile-time constants** (`bool.fromEnvironment`) in `pdf/options.dart`. → RTL and mixed-direction text needs **our own paragraph widget** (§3.6). The drop-in font covers LTR text inside `pw.Text`.
5. **`pdf`'s TTF parser handles TrueType outlines (`glyf`/`loca`) only.** CFF/CFF2-flavoured OTF fonts need our own handling.
6. **All widget text goes through three paths** (checked across `lib/src/widgets` and `lib/src/svg`):
   - **`RichText` layout** (`text.dart`): `Text`, `RichText`, and every widget that builds a `Text` internally: `TableHelper.fromTextArray`, `Header`, `Paragraph`, `Bullet`, `Footer`, `TableOfContent`, chart `GridAxis`/`Legend`/`PieDataSet` labels, `TextField` appearance, `Placeholder`, `Icon`.
   - **Direct `font.stringMetrics()` + `canvas.drawString()`**: `BarcodeWidget` (human-readable text) and SVG `<text>`. These pass the text in **logical order**, untouched.
   - **Theme fonts**: internally built `Text` widgets take their font from `Theme.of(context)` (`ThemeData.withFont(base, bold, italic, boldItalic, fontFallback)`).

   So a shaping `PdfFont` installed **in the theme** reaches every widget automatically. The one exception is the RTL step from point 4: it runs inside `RichText` before the font sees the text, so it affects every widget on the first path. `arabic.convert()` also moves all diacritics to the start of the word, so the original text **can't be recovered** from what the font receives. RTL therefore needs either our own widgets or an upstream hook (§3.8).
7. **Large-document helpers already exist in `pdf` 3.13.1:** `Document.write(PdfStream)` streams output without a full in-memory copy, `save/write(enableEventLoopBalancing: true)` yields to the event loop, and JPEG streams are lazy. We build on these.

---

## 3. Architecture

```
pdf_multilingual/
├── lib/
│   ├── pdf_multilingual.dart          # public API (exports only)
│   └── src/
│       ├── opentype/                  # font parsing (read-only, zero-copy ByteData views)
│       │   ├── sfnt.dart              # table directory, TTC collections
│       │   ├── tables/                # head hhea hmtx maxp OS/2 post name cmap(0,4,6,12,13,14)
│       │   │                          # kern(legacy) GDEF GSUB GPOS glyf loca CFF CFF2 fvar avar
│       │   ├── layout/                # Coverage, ClassDef, Device/VariationIndex, FeatureVariations
│       │   └── bounds.dart            # bounds-checked reader; malformed font → typed error, never a crash
│       ├── unicode/                   # GENERATED compact tables + accessors
│       │   ├── tables.g.dart          # packed tries (Uint8List/Uint16List constants)
│       │   └── props.dart             # script, gc, ccc, bidi class, line break, joining, indic/USE categories…
│       ├── normalize/                 # NFC/NFD + shaper-specific composition (HarfBuzz-style)
│       ├── segment/                   # UAX #29 grapheme clusters, UAX #14 line break, optional dictionaries
│       ├── bidi/                      # UAX #9 full algorithm (levels, reordering, mirroring)
│       ├── itemize/                   # split text into runs: script × direction × font (fallback)
│       ├── shaping/
│       │   ├── buffer.dart            # glyph buffer: gid, cluster, mask, props, positions
│       │   ├── plan.dart              # feature selection per script/language, compiled + cached
│       │   ├── gsub_apply.dart        # lookup types 1–8 (incl. extension 7, reverse-chaining 8)
│       │   ├── gpos_apply.dart        # lookup types 1–9 (cursive, mark-to-base/lig/mark, contextual)
│       │   ├── fallback.dart          # mark positioning without GPOS; legacy `kern` table
│       │   └── shapers/
│       │       ├── default.dart       # Latin, Cyrillic, Greek, Armenian, Georgian, CJK, …
│       │       ├── arabic.dart        # Arabic, Syriac, N'Ko, Mongolian, Adlam, Mandaic, …
│       │       ├── hebrew.dart
│       │       ├── indic.dart         # Bengali, Devanagari, Gujarati, Gurmukhi, Kannada,
│       │       │                      # Malayalam, Oriya, Tamil, Telugu (old & new spec tags)
│       │       ├── khmer.dart
│       │       ├── myanmar.dart
│       │       ├── thai_lao.dart
│       │       ├── hangul.dart
│       │       └── use.dart           # Universal Shaping Engine: Sinhala, Tibetan, Javanese,
│       │                              # Balinese, Tai Tham, Chakma, Sundanese, … (~60 scripts)
│       ├── cache/                     # LRU shape cache, font-parse cache
│       ├── pdf/
│       │   ├── shaped_pdf_font.dart   # extends PdfFont: Type0/CIDFontType2 or CIDFontType0, Identity-H
│       │   ├── subset_glyf.dart       # glyph-ID subsetter for TrueType (composite glyph closure)
│       │   ├── subset_cff.dart        # CFF subsetter (phase 8; embed whole font until then)
│       │   ├── to_unicode.dart        # glyph → source text CMap (ligatures map to many chars)
│       │   └── actual_text.dart       # /ActualText marked content for reordered clusters
│       ├── widgets/
│       │   ├── multilingual_font.dart # extends pw.Font: drop-in for pw.Text and every theme-driven widget
│       │   ├── theme.dart             # MultilingualTheme → pw.ThemeData with shaping fonts everywhere
│       │   ├── line_breaker.dart      # MlLineBreaker.split for pw.Text/RichText `lineSplitter`
│       │   ├── ml_text.dart           # MlText / MlRichText: full paragraph engine (bidi + breaks + shaping)
│       │   ├── paragraph_layout.dart  # line fitting, alignment, justification, overflow, multipage spans
│       │   ├── ml_table.dart          # MlTableHelper.fromTextArray (same parameters as TableHelper)
│       │   ├── ml_content.dart        # MlParagraph, MlBullet, MlFooter, MlTableOfContent
│       │   ├── ml_chart.dart          # MlLegend + label builders for GridAxis / PieDataSet
│       │   └── ml_forms.dart          # MlTextField (shaped appearance stream)
│       └── isolate/
│           ├── worker.dart            # long-lived PdfWorker (font-parse cache stays warm)
│           ├── run_vm.dart            # Isolate.run / TransferableTypedData
│           └── run_web.dart           # same API, runs on main thread with event-loop balancing
├── tool/
│   ├── gen_unicode.dart               # UCD + HarfBuzz-derived data → tables.g.dart (pinned versions)
│   ├── gen_hb_goldens.dart            # runs hb-shape over the corpus → test/goldens/*.json
│   ├── size_report.dart               # pub archive + AOT size check
│   └── bench/                         # benchmark harness
├── test/                              # see §7
├── example/                           # Flutter app (Flutter 3.50.1) + integration_test
├── .pubignore                         # excludes test fonts, corpora, goldens, tool/ data
├── CHANGELOG.md  LICENSE  README.md  analysis_options.yaml
```

### 3.1 OpenType reader
- Zero-copy: tables are `ByteData` views over the font bytes, parsed **lazily**. GSUB/GPOS lookups are parsed on first use.
- Every offset read is bounds-checked. Detect offset cycles and cap recursion (contextual lookup nesting ≤ 64, like HarfBuzz) and total operations per buffer (prevents hangs on malicious fonts).
- TTC support: `MultilingualFont(bytes, index: n)`.

### 3.2 Unicode data (generated, compact)
- Source: Unicode Character Database (pinned version, latest at implementation time: 17.0 or newer), plus HarfBuzz's derived Indic/USE category data (MIT; attributed in LICENSE).
- Stored as adaptive three-stage packed tries (base64 string constants). Budget: **≤ 145 KB** of tables in total (140 KB measured for Unicode 18.0: 11 property tries plus delta-encoded decompositions, compositions, mirroring pairs, brackets and Arabic presentation forms).
- `tool/gen_unicode.dart` regenerates the tables. CI checks that the generated file is up to date.

### 3.3 Shaping pipeline (per run)
`normalize → map to glyphs (cmap + variation selectors) → script shaper pre-processing (reordering, syllable analysis, dotted-circle insertion) → GSUB by feature stage → script shaper post-processing → GPOS (or fallback marks + kern) → apply direction → ShapedRun`

`ShapedRun` = `Uint16List glyphIds`, `Int32List clusters`, `Float32List xAdvance, xOffset, yOffset`. Typed arrays keep it compact and cheap to send between isolates.

### 3.4 PDF output (`ShapedPdfFont extends PdfFont`)
- Type0 font, Identity-H encoding, `CIDToGIDMap /Identity`, so a CID equals a glyph ID. No codepoint limitation.
- **Subset by glyph ID** at `prepare()` time: the union of glyphs used across the whole document, plus composite-glyph dependencies.
- Text drawing: `putText` writes a `TJ` array with horizontal adjustments for GPOS x-offsets and kerning. Vertical offsets (stacked marks) use `Ts` (text rise) segments, restored at the end of the word to the rise `drawString` set (`rise` parameter, superscripts), never blindly to 0.
- **ToUnicode CMap:** glyph → source characters, including one glyph → many characters for ligatures and conjuncts. For clusters where glyph order ≠ logical order (Bengali `ি`/`ে`, Indic reph), wrap the cluster in `/Span <</ActualText (…)>> BDC … EMC`, so copy/search returns logical-order Unicode.
- Widths (`/W`) are emitted from glyph IDs.

### 3.5 Drop-in font for `pw.Text`
```dart
final bn = MultilingualFont(await rootBundle.load('assets/NotoSansBengali-Regular.ttf'));
pw.Text('আমি বাংলায় গান গাই', style: pw.TextStyle(font: bn, fontFallback: [latinFont]));
```
- `stringMetrics(word)` shapes the word (cached) and returns its advance width and bounds.
- `putText(stream, word)` shapes the word (cache hit) and writes glyph IDs.
- The same font object is what `MultilingualTheme` installs, so this path also serves every theme-driven widget (Tier 1, §3.8).
- Supported in `pw.Text`: LTR scripts (Indic, Latin, Cyrillic, Greek, …). Thai/Khmer/Myanmar/CJK work with `lineSplitter: MlLineBreaker.split` plus `wordSpacing: 0` (the splitter keeps real spaces inside its segments, because `RichText` adds a space after every segment). The README states clearly that RTL text must use `MlText`.
- **Detecting `pw.Text`'s RTL rewrite.** With `textDirection: rtl`, the font receives Arabic presentation forms (U+FB50–FDFF, U+FE70–FEFF) in visual order with diacritics moved. The font detects this: in debug mode it asserts with a message pointing to `MlText`, and in release it does a best-effort render (NFKC back to base letters, restore logical order, reshape). It never double-reverses. Text in logical order (barcodes, SVG, LTR `pw.Text` containing Arabic or Hebrew words) is shaped with bidi inside the string.
- Guardrails: if `letterSpacing` is set on a cursive or joining script, ignore it and assert in debug mode (spacing breaks Arabic joining). Hyphenation is cluster-aware: never split inside a grapheme cluster or syllable.

### 3.6 `MlText` / `MlRichText` (full paragraph engine)
Same API shape as `pw.Text`/`pw.RichText` (style, textAlign, textDirection, softWrap, maxLines, overflow, textScaleFactor) and implements `SpanningWidget`, so long paragraphs flow across pages in `pw.MultiPage`.

Pipeline: UAX #9 bidi levels → itemize (script × level × font fallback) → shape each run → UAX #14 break opportunities (plus optional dictionaries) → greedy line fitting (optimal-fit later if cheap) → per-line visual reordering (L2) → paint.

Handles: mixed English + Bengali + Arabic + numbers in one paragraph, `TextDirection.rtl`, justification (no stretching of Arabic or Indic clusters; Arabic uses kashida only when the font supports it), mirrored brackets, `TextDecoration` positions taken from font metrics (`post` underline, `OS/2` strikeout).

### 3.7 Font fallback
`MlTextStyle(fonts: [bengali, arabic, latin, symbols])`. Fallback is chosen **per cluster**, not per character, so a base letter and its marks always use the same font. Common and Inherited characters (digits, punctuation, ZWJ) take the script of the surrounding text (resolved the HarfBuzz way). If no font covers a cluster, the debug message names the codepoint and script.

Inside `pw.Text` (Tier 1), `pdf` picks fallback fonts **per character**. A mark the primary font lacks would be split from its base letter. `MultilingualFont.isRuneSupported` reports marks and joiners of the scripts the font covers as supported, so they stay with their base. The docs tell users to choose a primary font that fully covers its script, and a debug assertion warns when a cluster is split across fonts.

### 3.8 Every widget, not only `Text`

**Tier 1: automatic, through the theme (no code changes in existing layouts)**
```dart
final theme = MultilingualTheme.withFonts(
  base: MultilingualFont(regularBytes), bold: MultilingualFont(boldBytes),
  italic: …, boldItalic: …,
  fallback: [MultilingualFont(latinBytes), MultilingualFont(symbolsBytes)],
);
final doc = pw.Document(theme: theme);   // or PageTheme(theme: theme) / pw.Theme(data: theme, child: …)
```
Every widget that draws text then shapes it, because they all take fonts from the theme (§2.6). Coverage: **all left-to-right scripts that separate words with spaces**: Bengali and the other Indic scripts, Latin, Cyrillic, Greek, Armenian, Georgian, Sinhala, Tibetan, Hangul, Ethiopic, and more.

**Tier 2: Ml widgets, for RTL scripts and scripts without spaces**

These need full paragraph layout (bidi + UAX #14), which `pdf`'s `RichText` can't do with a shaping font (§2.4). Two cases:
- **Widgets that accept a child widget** (`Table`/`TableRow`, `Container`, `Header(child:)`, `Chart(title:)`, `MultiPage` header/footer, `Footer(title:)`, `Link`, `Watermark`, …): put `MlText` inside them. The layout widgets (`Row`, `Column`, `Flex`, `Wrap`, `Stack`, `GridView`, `Partitions`, `Table`) already honour `textDirection: rtl` for column and child order.
- **Widgets that only accept strings**: the package ships **mirrors with the same parameters**, which build `MlText` internally. Users swap only the class name.

**Tier 3: upstream fix (optional, in parallel)**

Propose a small hook to `pdf` (DavBfr/dart_pdf): let a `PdfFont` declare that it shapes text itself, so `RichText` skips `arabic.convert`/`logicalToVisual` for it and reorders words with bidi levels from the font. If it's accepted, Tier 1 covers RTL in every widget, and the Tier 2 mirrors become thin aliases (kept for compatibility, never removed suddenly). The package **doesn't depend on** this being accepted.

**Coverage matrix (pdf 3.13.1)**

| Widget | How it draws text | LTR scripts with spaces | RTL (Arabic, Urdu, Persian, Hebrew, …) | Scripts without spaces (Thai, Lao, Khmer, Myanmar, CJK) |
|---|---|---|---|---|
| `Text`, `RichText` | `RichText` layout | ✅ Tier 1 | `MlText` / `MlRichText` | `MlText`, or `pw.Text(lineSplitter: MlLineBreaker.split)` |
| `Table` + `TableRow` | your cell widgets; column widths come from shaped measurements | ✅ Tier 1 | `MlText` in cells; `tableDirection`/`textDirection: rtl` for column order | `MlText` in cells |
| `TableHelper.fromTextArray` / `Table.fromTextArray` | builds `Text` for headers and cells; accepts `Widget` headers and a `cellBuilder` | ✅ Tier 1 | **`MlTableHelper.fromTextArray`** (same parameters; routes headers and cells through `MlText`, honours `tableDirection`) | same mirror |
| `Header` | `Text`, or `child` | ✅ Tier 1 | `Header(child: MlText(…))` | same |
| `Paragraph`, `Bullet`, `Footer`, `TableOfContent` | build `Text` from strings | ✅ Tier 1 | **`MlParagraph`, `MlBullet`, `MlFooter`, `MlTableOfContent`** | same mirrors |
| `Page`, `MultiPage` header/footer | your widgets | ✅ Tier 1 | `MlText` (spans pages) | `MlText` |
| Chart `GridAxis` labels | `Text`, or the `buildLabel` hook | ✅ Tier 1 | `buildLabel: MlChartLabels.axis(…)` | same |
| Chart `Legend`, `PieDataSet` labels, `Chart(title:)` | build `Text`/`RichText` from strings; title is a widget | ✅ Tier 1 | **`MlLegend`**, `MlChartLabels.pie(…)`, `title: MlText(…)` | same |
| `BarcodeWidget` (human-readable text) | direct `stringMetrics` + `drawString`, logical order | ✅ Tier 1 | ✅ Tier 1: the font runs bidi inside the string | ✅ (single line) |
| `SvgImage` `<text>`/`<tspan>` | direct `stringMetrics` + `drawString`, logical order | ✅ through the SVG font lookup | ✅ Tier 1: bidi inside the string | ✅ (SVG has no wrapping) |
| `TextField`, `Checkbox`/`FlatButton` labels (forms) | appearance stream drawn with `Text` | ✅ initial appearance | **`MlTextField`** for the appearance | same |
| `Placeholder`, `Icon` | `Text`/`RichText` (Latin or icon font) | ✅ | n/a | n/a |
| `Link`, `UrlLink`, `Watermark`, `Transform`, `Opacity`, `ClipRect`, … | wrap your widgets | ✅ | ✅ with `MlText` inside | ✅ with `MlText` inside |

**Form fields:** we draw the field's initial appearance with shaped glyphs. When someone **edits** the field in a PDF viewer, the viewer redraws the text itself, and many viewers don't shape complex scripts in form fields. The README states this; it's outside what a PDF generator controls.

**Mirror rules:** each `Ml*` mirror has exactly the same constructor parameters as the original plus `MlTextStyle`-aware styling. A test compares the parameter lists to catch drift when `pdf` adds parameters. For LTR text with spaces, a mirror produces the same layout as the original widget with Tier 1 fonts (golden-tested).

---

## 4. Script coverage

| Shaper | Scripts (examples) | Phase |
|---|---|---|
| Default | Latin, Cyrillic, Greek, Armenian, Georgian, Ethiopic, Cherokee, CJK (Han, Hiragana, Katakana, Bopomofo), IPA, math symbols | M1 |
| Indic | **Bengali/Assamese**, Devanagari (Hindi, Marathi, Nepali, Sanskrit), Gujarati, Gurmukhi (Punjabi), Kannada, Malayalam, Oriya (Odia), Tamil, Telugu | M3 |
| Arabic | Arabic, **Persian, Urdu** (incl. Nastaliq fonts with cursive attachment), Pashto, Sindhi, Kurdish, Syriac, N'Ko, Mongolian, Adlam, Mandaic, Manichaean, Psalter Pahlavi | M5 |
| Hebrew | Hebrew, Yiddish | M5 |
| Thai/Lao | Thai, Lao | M6 |
| Khmer | Khmer | M6 |
| Myanmar | Burmese, Shan, Mon, Karen | M6 |
| Hangul | Korean (including old Hangul jamo composition) | M6 |
| USE | Sinhala, Tibetan, Javanese, Balinese, Sundanese, Tai Tham, Tai Viet, Chakma, Batak, Buginese, Cham, Lepcha, Limbu, Meetei Mayek, Newa, Sharada, Siddham, Tirhuta, Grantha, Kaithi, Takri, Modi, Ol Chiki, … (every script HarfBuzz routes to USE) | M6 |

Line breaking for languages written without spaces:
- CJK: per-character UAX #14 rules (in core).
- Thai, Lao, Khmer, Myanmar: dictionary-based word segmentation. The dictionaries are large (roughly 100–300 KB each), so they ship as an **optional companion package** `pdf_multilingual_dictionaries`. Without it, the core package breaks at ZWSP/spaces and at UAX #14 opportunities, and the README documents this.

---

## 5. Public API (sketch)

```dart
// Fonts: parse once, reuse everywhere
final bengali = MultilingualFont(bengaliBytes);                  // Uint8List or ByteData
final arabic  = MultilingualFont(arabicBytes, features: {'ss01': 1});
final cjk     = MultilingualFont(cjkTtc, index: 2);              // TTC collection member

// 1) Whole document: every widget shapes text (Tier 1)
final doc = pw.Document(
  theme: MultilingualTheme.withFonts(base: bengali, bold: bengaliBold, fallback: [latin]),
);
pw.Text('হিসাব খাতা');                                   // Text
pw.TableHelper.fromTextArray(headers: ['নাম', 'টাকা'], data: rows);   // tables
pw.Header(text: 'মাসিক প্রতিবেদন');                           // content widgets, charts, barcodes, SVG…

// Or per widget
pw.Text('হিসাব খাতা', style: pw.TextStyle(font: bengali));

// RTL / scripts without spaces in string-only widgets: same parameters, Ml prefix (Tier 2)
MlTableHelper.fromTextArray(
  headers: ['الاسم', 'المبلغ'], data: rows, tableDirection: pw.TextDirection.rtl,
);
MlParagraph(text: 'هذا نص عربي طويل…', textDirection: pw.TextDirection.rtl);

// 2) Full paragraph engine: any direction, mixed scripts, font fallback
MlText(
  'Invoice — চালান — فاتورة #2045',
  style: MlTextStyle(fonts: [bengali, arabic, latin], fontSize: 12),
  textDirection: pw.TextDirection.ltr,   // base direction; bidi handles embedded RTL
);

// 3) Background generation for big documents (VM: isolate; web: event-loop balanced)
final bytes = await MultilingualPdf.generate(
  fonts: {'bn': bengaliBytes, 'ar': arabicBytes},
  build: (fonts) => pw.Document()..addPage(pw.MultiPage(build: (_) => rows(fonts))),
);

// 4) Long-lived worker: parse fonts once, generate many PDFs
final worker = await PdfWorker.spawn(fonts: {...});
final a = await worker.generate(buildInvoice, data: invoiceJson);
await worker.close();

// 5) Low-level: shape without making a PDF (tests, measuring)
final run = bengali.shape('ক্ষ', script: Script.bengali, direction: TextDirection.ltr);
```

---

## 6. Large-PDF performance and isolates

### 6.1 Where time goes (to confirm with the M0 baseline)
1. Shaping. Repeated words dominate real documents (table headers, labels, names), so caching works well.
2. Layout (line fitting, table measuring). `pw.Table` measures cells repeatedly.
3. Font subsetting and compression (deflate) at save time.
4. Serialization and memory for the whole object graph.

### 6.2 Shaping speed
- **Shape cache:** an LRU keyed by `(fontId, plan, text)`, holding typed-array `ShapedRun`s and capped by bytes (default 8 MB, configurable). The measure → paint double call becomes one shape. Table re-measurement hits the cache.
- **Compiled shape plans:** per font + script + language + features, the lookup list is built once.
- **Fast lookup skipping:** each lookup stores a bitset digest of its coverage, so lookups that can't match the buffer are skipped in O(1) (the HarfBuzz set-digest idea).
- **ASCII/Latin fast path:** for runs with no GSUB/GPOS features in effect (only cmap and kerning), skip the full pipeline.
- No per-glyph object allocation in hot loops: reuse typed-array buffers.

### 6.3 Isolates (VM: Android/iOS/desktop)
- `MultilingualPdf.generate(...)` runs **the whole document build + save** inside `Isolate.run`. The UI isolate does no PDF work, so there's no jank.
  - Font bytes go to the worker as `TransferableTypedData` (no copy). The result comes back the same way.
  - `rootBundle` isn't available in a background isolate by default, so the API takes bytes that were loaded on the main isolate. The docs show the pattern.
  - The `build` callback must be a top-level or static function (or a closure capturing only sendable data). This is documented, and asserted with a clear error message.
- `PdfWorker`: a long-lived isolate keeps parsed fonts and the shape cache warm across many documents (for example, generating 1,000 invoices). Requests are queued, and the worker can be cancelled.
- Optional **parallel pre-shaping** for very large documents: collect unique strings, shape them across N isolates, and seed the main worker's cache. This is **gated by a benchmark**: it ships only if it beats single-isolate shaping by at least 25% on the large-document benchmark, since transfer costs can cancel the gain.

### 6.4 Web
- No `dart:isolate` on web, so a conditional import (`dart.library.io` vs `dart.library.js_interop`) gives the **same API**. It runs on the main thread with `enableEventLoopBalancing: true` and yields between pages, so the tab stays responsive.
- A Web Worker implementation is a possible v1.x addition, gated by benchmarks.

### 6.5 Memory and benchmarks
- Use `Document.write(PdfStream)` (pdf 3.13.1) for streaming to a file sink, documented for very large outputs.
- Subset fonts once, at save time, from the document-wide glyph set.
- Benchmark suite (`tool/bench`, run in CI on VM; results tracked over time):

| Benchmark | Content | Budget (fix the numbers after the M0 baseline) |
|---|---|---|
| B1 | 1,000-page Latin report, upstream `pdf` vs our drop-in font | ≤ 1.3× upstream time |
| B2 | 1,000-page Bengali ledger (tables, 20k rows) | ≤ 1.5× upstream `pdf` on the same document (a single `pw.Table` spanning many pages is quadratic in upstream, so the ledger is a series of tables) |
| B3 | 300-page mixed Bengali + English + Arabic with `MlText` | No main-isolate frame > 16 ms during generation |
| B4 | Shaping microbench: 100k unique Bengali/Arabic/Devanagari words | Words/sec tracked; fail on a > 10% regression |
| B5 | 5,000 one-page invoices through `PdfWorker` | Fonts parsed exactly once |

---

## 7. Testing strategy (all tests on Flutter 3.50.1 / Dart 3.14.0)

Target: **≥ 90% line coverage** of `lib/src` (generated tables excluded). Every bug fix comes with a regression test.

Test fonts (Noto family and HarfBuzz test fonts, OFL/MIT) live in `test/fonts/` and are **excluded from the published package** by `.pubignore`.

### 7.1 OpenType parser unit tests
- Every table we read, from real fonts and from minimal hand-built fonts.
- cmap formats 0, 4, 6, 12, 13, 14 (variation selectors); TTC; fonts missing optional tables (no GSUB, no GPOS, no GDEF, no OS/2, no `post`, no `kern`).
- Malformed input: truncated tables, offsets past the end, overlapping or cyclic offsets, huge counts. Each must produce a typed `FontFormatException`, never a crash or hang.

### 7.2 Lookup conformance (GSUB/GPOS engine)
- Every lookup type and format: GSUB 1–8, GPOS 1–9, contextual formats 1/2/3, chaining contextual formats 1/2/3, extension lookups, reverse chaining.
- Lookup flags: RightToLeft, IgnoreBaseGlyphs, IgnoreLigatures, IgnoreMarks, UseMarkFilteringSet, MarkAttachmentType.
- Ligature component tracking for mark-to-ligature attachment; nested lookups up to the depth limit; FeatureVariations (default instance).
- Run HarfBuzz's own in-house shaping test suite (MIT licensed, with attribution).

### 7.3 Shaping goldens against HarfBuzz
- `tool/gen_hb_goldens.dart` runs `hb-shape --output-format=json` (HarfBuzz pinned to 15.2.0, the same version in CI) over a per-script corpus and checks the expected glyph IDs, clusters, advances and offsets into `test/goldens/`.
- Corpus per script: common words, every consonant × vowel-sign combination, conjunct tables, real sentences (Wikipedia/UDHR-style text under open licenses), and edge cases (§7.4).
- Pass criteria: **100% exact match** on curated cases; **≥ 99.5%** on bulk corpora, with every known difference listed and justified in `test/goldens/KNOWN_DIFFS.md`.

### 7.4 Edge cases (each one is an explicit test)
**General text**
- Empty string, whitespace only, a single space, `\n`/`\r\n`/` ` line breaks, tabs
- ZWJ, ZWNJ, ZWSP, NBSP, soft hyphen (U+00AD), word joiner, BOM in the middle of text
- Surrogate pairs, **unpaired surrogates and invalid UTF-16** (replace with U+FFFD, no throw)
- Variation selectors (VS1–16, IVS VS17–256), emoji ZWJ sequences and flags (monochrome fallback)
- Combining-mark overflow: one base with 100+ marks (no stack overflow; output is capped)
- A 100,000-character word with no break opportunity (forced break by grapheme, no O(n²) behaviour)
- A 1-million-character paragraph across pages (`MlText` inside `MultiPage`)
- A glyph missing from every font (.notdef rendering + debug diagnostic)
- Mixed scripts inside one word (`ফাইল.pdf`, `Hello123`), digits and punctuation inheriting script
- Font size 0, negative letter spacing, textScaleFactor extremes, maxLines = 1 with ellipsis

**Indic (Bengali first)**
- Reph (`র্ক`), ya-phala (`ক্য`), ra-phala (`ক্র`), ba-phala, khanda ta (`ৎ`)
- Pre-base matras `ি`, `ে`, `ৈ` reordered before the consonant cluster
- Two-part matras `ো` = `ে` + `া` and `ৌ`, typed in both composed and decomposed form
- Conjunct chains (`ক্ষ্ম`, `ন্ত্র`), hasanta at the end of a word, ZWNJ breaking a conjunct, nukta forms (`ড়`, `ঢ়`, `য়`)
- Broken clusters (a mark at the start of the text): dotted-circle insertion
- Old (`beng`) vs new (`bng2`) OpenType script tags; fonts with only one of them
- Assamese `ৰ`/`ৱ`; Bengali digits and the `৳` currency sign
- The same coverage for Devanagari, Tamil (`க்ஷ`, `ஸ்ரீ`), Malayalam chillus and dot reph, Telugu/Kannada post-base forms, Gurmukhi addak, Oriya, Gujarati

**Arabic / RTL**
- Initial, medial, final and isolated forms; lam-alef ligatures; tatweel; joining across ZWJ; ZWNJ preventing joining
- Persian/Urdu letters, Urdu Nastaliq cursive attachment (GPOS type 3)
- Numbers inside RTL text (European and Arabic-Indic digits), mirrored brackets
- Nested bidi (LRE/RLE/PDF, LRI/RLI/FSI/PDI); RTL paragraph with LTR runs; line breaks inside a bidi paragraph
- Hebrew with niqqud
- Arabic passed to plain `pw.Text(textDirection: rtl)` with a `MultilingualFont`: the debug assertion fires, release output is readable and never double-reversed; the same text with `textDirection: ltr` is shaped correctly within each word

**Southeast Asian and others**
- Thai sara am decomposition and stacked tone marks; Lao
- Khmer coeng (subscript) consonants and pre-base vowels
- Myanmar medials, kinzi, asat, Unicode vs Zawgyi input (documented: Zawgyi is not supported)
- Sinhala yansaya and rakaransaya, Tibetan stacks; Hangul jamo composition; CJK punctuation line rules

**Fonts**
- TrueType vs CFF outlines; TTC; variable font (default instance); fonts with more than 30,000 glyphs (CJK)
- A font with only the legacy `kern` table; a font with no GPOS (fallback mark positioning)
- The same font used at several sizes and weights in one document (single embedded subset per font)

### 7.5 PDF output tests
- **Validity:** `qpdf --check` passes on every generated test PDF.
- **Text round trip:** `pdftotext`/`mutool` extraction equals the logical-order source text for every script corpus (tests ToUnicode and ActualText).
- **Embedded subset:** the extracted font file passes `ots-sanitize` and parses with fontTools. Only used glyphs are present, plus composite components.
- **Visual regression:** rasterize with `pdftoppm` and compare against an `hb-view` reference image of the same text (perceptual diff with a tolerance). Runs per script.
- **Coexistence:** a document mixing upstream `pw.Font` (Helvetica, `TtfFont`) with `MultilingualFont`.

Dev tools needed (CI and local, never shipped): `harfbuzz` (installed), `poppler` (`pdftotext`, `pdftoppm`), `qpdf`, `mupdf-tools`, `fonttools`/`ots`. On this Mac: `brew install poppler qpdf mupdf-tools fonttools`.

### 7.6 Widget and layout tests
**Widget coverage suite:** one test group per row of the §3.8 matrix × each script family (Bengali, Devanagari, Tamil, Arabic, Urdu, Hebrew, Thai, Khmer, Myanmar, Sinhala, CJK, Latin), each checking:
1. **Shaping reached the widget:** the content stream contains the expected glyph IDs (no Unicode-codepoint fallback path).
2. **Layout:** sizes and positions match a golden (column widths, row heights, line counts, wrap points).
3. **Text extraction:** the widget's text extracts in logical order (§7.5).
4. **Visual:** a rasterized golden per widget per script.

Widget-specific cases:
- **Tables:** `Table` with shaped cells (column width = widest shaped cell, intrinsic and flex widths), `TableHelper.fromTextArray` vs `MlTableHelper.fromTextArray` (header styles, `cellFormat`, `cellBuilder`, `textStyleBuilder`, alignments, odd-row styles, `headerCount` > 1), RTL column order with `tableDirection`, cells mixing Bengali + English + digits, very long words in narrow columns (cluster-safe wrap), and **tables spanning pages** inside `MultiPage` (header row repeats, no row lost).
- **Large tables:** 20,000-row Bengali ledger and 5,000-row Arabic table (also benchmark B2).
- **Content widgets:** `Header` levels 0–5, `Paragraph`, `Bullet`, `Footer`, `TableOfContent` with multilingual titles and page numbers; `Ml*` mirrors give the same layout as the originals for LTR text.
- **Charts:** axis labels (incl. rotated labels), legends, pie labels and chart titles in each script; RTL legends.
- **Barcodes and SVG:** human-readable barcode text, SVG `<text>`/`<tspan>` in mixed scripts and RTL.
- **Forms:** `TextField`/`MlTextField` appearance streams carry shaped glyphs; the field value stays the original Unicode string.
- **Theme:** `MultilingualTheme` reaches nested `pw.Theme` overrides, `bold`/`italic`/`boldItalic` styles and `DefaultTextStyle` merges.
- **Mirror drift check:** each `Ml*` mirror's constructor parameters match the `pdf` original (fails CI when `pdf` adds a parameter).
- `MlText`: alignment (left, right, center, justify, start/end with RTL), softWrap, maxLines + overflow, textScaleFactor, decorations, spans with mixed styles and fonts.
- Spanning across pages in `MultiPage`: no lost or duplicated lines; a page break never lands inside a cluster.
- `MlLineBreaker.split` with `pw.Text`: Thai, Khmer, Myanmar and CJK break correctly and no extra spaces are inserted.
- Drop-in `pw.Text`: identical output for Latin text compared with upstream `TtfFont` metrics.

### 7.7 Unicode conformance
`BidiTest.txt`, `BidiCharacterTest.txt`, `LineBreakTest.txt`, `GraphemeBreakTest.txt` and `NormalizationTest.txt`, all from the pinned UCD version. 100% pass required (or a documented tailoring).

### 7.8 Robustness
- **Fuzzing:** a mutation fuzzer over font bytes plus random text (including random codepoints across all planes). Rule: no uncaught exception and no run longer than 1 s. Runs nightly in CI, with crash corpora saved as regression tests.
- **Property tests:** shaping never loses characters (every cluster index in the input appears in the output); ToUnicode covers every emitted glyph; widths are never negative.

### 7.9 Platforms and isolates
- VM tests: `dart test`. Web: `dart test -p chrome` (checks the dart2js and dart2wasm builds and the web isolate fallback).
- Isolate tests: send fonts by transfer and check there's no copy (memory check); cancellation; error propagation from the worker; worker reuse keeps parse counts at 1.
- Example app `integration_test` on Android emulator, iOS simulator and macOS with Flutter 3.50.1: generate a 200-page multilingual PDF and assert a frame-time budget during generation.

### 7.10 CI (GitHub Actions)
- Matrix: Flutter 3.50.1 (pinned), plus stable and beta as non-blocking jobs. OS: ubuntu, macos, windows.
- Jobs: format, analyze (strict lints: `lints/recommended` + extra rules; the package is pure Dart, so not `flutter_lints`), unit and golden tests, web tests, coverage gate (≥ 90%), Unicode-table freshness check, size budget (`tool/size_report.dart`), benchmarks (regression gate), `pana` score check (aim for full pub points), nightly fuzzing.

---

## 8. Package size budget

| Item | Budget |
|---|---|
| Generated Unicode tables | ≤ 145 KB |
| Dart source in `lib/` | ≤ 1.2 MB uncompressed (the HarfBuzz port and the tables) |
| Pub archive (`dart pub publish --dry-run`) | ≤ 500 KB |
| Release app size increase (example app, `flutter build apk --analyze-size`, arm64) | ≤ 600 KB |
| Bundled fonts | **0** |

Enforced by `tool/size_report.dart` in CI. `.pubignore` excludes `test/fonts`, corpora, goldens, benchmark data and the example's assets.

---

## 9. Milestones

Each milestone ends with its exit criteria met, CI green, and a tagged pre-release.

| # | Milestone | Main work | Exit criteria |
|---|---|---|---|
| **M0** | Setup and baseline | `fvm use 3.50.1`, package scaffold, CI, lints, `.pubignore`, test fonts, HarfBuzz golden harness, upstream-`pdf` benchmark baseline | CI green; B1 baseline recorded; golden generator works for one script |
| **M1** | OpenType core | Bounds-checked reader, cmap, metrics, GDEF, full GSUB/GPOS engine, default shaper, legacy kern, fallback marks, normalization, Unicode table generator | §7.1 and §7.2 pass; Latin/Cyrillic/Greek goldens 100% |
| **M2** | PDF output, drop-in font, **Tier 1 for all widgets** | `ShapedPdfFont`, glyph-ID subsetter, ToUnicode, ActualText, `MultilingualFont`, `MultilingualTheme`, shape cache | Text round trip (§7.5) passes for Latin; `qpdf --check` clean; B1 within budget; widget coverage suite (§7.6) passes for Latin on **every** matrix row |
| **M3** | Indic | Indic shaper; **Bengali first** (replaces the dart-pdf-extended ANSI approach), then the 8 other Indic scripts | Bengali goldens 100% curated / ≥ 99.5% bulk; all Indic edge cases in §7.4 pass; **widget coverage suite passes for every Indic script (tables included)**; B2 within budget |
| **M4** | Paragraph engine and **Tier 2 widgets** | UAX #9, UAX #14, UAX #29, itemization, per-cluster fallback, `MlText`/`MlRichText`, spanning in MultiPage, `MlLineBreaker`, mirrors: `MlTableHelper`, `MlParagraph`, `MlBullet`, `MlFooter`, `MlTableOfContent`, `MlLegend`, `MlChartLabels`, `MlTextField` | §7.6 and §7.7 pass; mirror drift check in CI |
| **M5** | Arabic family and Hebrew | Arabic shaper (joining, Syriac, N'Ko, Mongolian, Nastaliq), Hebrew, RTL in `MlText` and every mirror; open the Tier 3 upstream proposal | Arabic/Urdu/Persian/Hebrew goldens and RTL edge cases pass; RTL rows of the widget matrix pass (RTL tables spanning pages included) |
| **M6** | Southeast Asian, Hangul, USE | Thai/Lao, Khmer, Myanmar, Hangul, Universal Shaping Engine scripts; optional dictionaries package | Goldens for every script in §4 pass |
| **M7** | Performance and isolates | `MultilingualPdf.generate`, `PdfWorker`, web fallback, benchmark-gated parallel pre-shaping, streaming output docs | B1–B5 within budget; isolate and web tests (§7.9) pass |
| **M8** | Hardening and release | CFF subsetting, TTC, variable-font default instance polish, fuzzing campaign, API docs, README (language list, migration guide), example app, `pana` check | Full pub points; size budget met; publish **1.0.0** |

Early releases: publish `0.1.0` after M3 (Bengali and Indic usable through `pw.Text`), so real apps such as HishabPati can adopt it early, and `0.5.0` after M5.

---

## 10. Migrating from dart-pdf-extended

| Old (fork) | New (`pdf_multilingual` + official `pdf`) |
|---|---|
| `Document(isAnsiSupportedText: true, ansiFont: …, unicodeFont: …)` | Plain `pw.Document()` |
| `TextSpan().toAnsiOrUnicodeText(text: …, ansiFont: …, unicodeFont: …)` | `pw.Text(text, style: pw.TextStyle(font: MultilingualFont(unicodeBengaliBytes), fontFallback: [latin]))` |
| Bijoy/SutonnyMJ ANSI fonts | Any Unicode Bengali font (Noto Sans Bengali, Hind Siliguri, Kalpurush, SolaimanLipi …) |
| Text not copyable as Unicode | Copy/search returns real Unicode |
| Forked `pdf` 3.11.4 (`dependency_overrides`) | Official `pdf: ^3.13.1` + `printing` from pub.dev |

The README migration guide includes before/after code for HishabPati-style invoice and table layouts.

---

## 11. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Shaping differences from HarfBuzz in rare cases | Wrong glyphs for some words | Golden tests against HarfBuzz per script; `KNOWN_DIFFS.md`; users can report a failing string and get a golden test added |
| A future `pdf` release changes how `pw.Text` calls the font | Drop-in path breaks | Pin `pdf: ^3.13.1`; CI job tests against the latest `pdf`; `MlText` doesn't depend on `pw.Text` internals |
| A future `pdf` release adds parameters or widgets | `Ml*` mirrors fall behind | Mirror drift check in CI; release a mirror update with each `pdf` minor version |
| RTL in widgets we don't mirror (third-party widgets that build `pw.Text` from strings) | Wrong word order in RTL | Document "use a child widget with `MlText`"; Tier 3 upstream hook removes the limitation if accepted |
| Viewers don't shape complex scripts when users edit form fields | Edited field text looks wrong | Shaped initial appearance; documented limitation |
| Viewer differences for `Ts`/`ActualText` | Mark placement or copy text off in some viewers | Visual tests in Chrome PDFium, pdf.js, Poppler, Apple Preview, Acrobat Reader before 1.0 |
| Isolate transfer overhead on small documents | Slower than running inline | `generate()` runs inline below a size threshold (configurable); benchmarks decide the default |
| Dictionary size for Thai/Khmer/Myanmar/Lao | Package bloat | Separate optional package |
| Malicious or broken fonts | Crash or hang in the app | Bounds-checked reader, operation and recursion limits, nightly fuzzing |
| Scope ("all languages") is large | Long timeline | Ship by milestone: Bengali/Indic first (largest user need), then RTL, then the rest |

---

## 12. Decisions still open
1. **License:** Apache-2.0 (same as `pdf`) or MIT. Either works with the MIT-licensed HarfBuzz-derived data, as long as it's attributed.
2. **Dictionaries:** ship `pdf_multilingual_dictionaries` at M6, or later on demand.
3. ~~**Repository**~~ **Decided:** https://github.com/SujitSarkar/pdf_multilingual (public; default branch `main`).
4. **Minimum supported `pdf` version:** `^3.13.1` (streaming `write`, current Dart floor) is proposed.
5. **Tier 3 upstream proposal:** whether to open an issue or PR on DavBfr/dart_pdf for a "font shapes its own text" hook (planned for M5; it's public, so it's your call to post).
