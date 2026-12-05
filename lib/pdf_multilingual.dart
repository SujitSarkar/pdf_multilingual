// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Create PDFs in any language with the `pdf` package.
///
/// Pure-Dart OpenType text shaping (a port of HarfBuzz), Unicode bidi and
/// line breaking, and font subsetting with searchable, copyable text.
///
/// * [MultilingualFont] — a `pw.Font` that shapes text; use it anywhere the
///   `pdf` package takes a font.
/// * [MultilingualTheme] — a theme that makes every widget multilingual.
/// * [MlText], [MlRichText] and the `Ml*` widgets — full paragraph layout
///   for right-to-left scripts and scripts written without spaces.
/// * [MultilingualPdf] and [PdfWorker] — build documents off the UI isolate.
library;

export 'src/isolate/worker.dart' show MultilingualPdf, PdfBuilder, PdfWorker;
export 'src/opentype/reader.dart' show FontFormatException;
export 'src/segment/line_break.dart'
    show LineBreakOpportunity, LineBreaker, WordSegmenter;
export 'src/shaping/types.dart' show Direction, Feature, ShapedRun, Variation;
export 'src/unicode/props.dart' show unicodeVersion;
export 'src/widgets/ml_chart.dart' show MlChartLabels, MlChartLegend;
export 'src/widgets/ml_content.dart'
    show MlBullet, MlHeader, MlParagraph, MlTableOfContent, MlWatermark;
export 'src/widgets/ml_form.dart' show MlTextField;
export 'src/widgets/ml_table.dart' show MlTableHelper;
export 'src/widgets/ml_text.dart'
    show MlRichText, MlText, MlTextContext, MlTextSpan;
export 'src/widgets/multilingual_font.dart' show MultilingualFont;
export 'src/widgets/theme.dart' show MultilingualTheme;
