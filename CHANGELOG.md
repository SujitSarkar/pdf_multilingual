## 0.1.1

- Fixed: in right-to-left text, `MlBullet` put the bullet on the left and
  `MlChartLegend` put the swatch after the label (the `Row` reversed them a
  second time).
- `MlTableHelper.fromTextArray` mirrors right-to-left tables: the first
  column is on the right, and left/right alignments swap. Column indices
  (`columnWidths`, `cellAlignments`, `cellDecoration`) stay in reading order.
  `MlBullet` mirrors `textAlign` the same way.
- README and pub.dev screenshots of sample output; removed the migration
  section.

## 0.1.0

First release.

- `MultilingualFont`: a `pw.Font` with OpenType shaping. Supports TrueType,
  CFF/OpenType and TrueType collections. Glyphs are subset and the text stays
  searchable through `ToUnicode` and `/ActualText`.
- Pure-Dart port of HarfBuzz 15.2.0 OpenType shaping: GSUB, GPOS, GDEF, and
  the Indic, USE, Arabic, Khmer, Myanmar, Thai, Hangul, Hebrew and default
  shapers.
- Unicode 18.0 data: bidi (UAX #9), line breaking (UAX #14), grapheme
  clusters (UAX #29), script itemization and per-character font fallback.
- `MultilingualTheme` makes all `pdf` widgets use multilingual fonts.
- `MlText`, `MlRichText` and `MlTextSpan` provide paragraph layout for
  right-to-left and mixed-direction text and for scripts written without
  spaces. Text flows across pages in `MultiPage`.
- `Ml*` versions of `TableHelper.fromTextArray`, `Header`, `Paragraph`,
  `Bullet`, `Watermark.text`, `TableOfContent`, `ChartLegend`, chart axis and
  pie labels, and `TextField`.
- `MultilingualPdf.generate` and `PdfWorker` build PDFs in background
  isolates. On the web they run on the main thread; shaping and PDF output
  are tested in the browser.
