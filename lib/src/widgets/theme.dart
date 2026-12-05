// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf/widgets.dart' as pw;

import 'multilingual_font.dart';

/// Builds a [pw.ThemeData] whose fonts shape text in any script.
///
/// Every `pdf` widget that draws text takes its font from the theme, so
/// passing this theme to `pw.Document(theme: …)`, a `pw.PageTheme` or a
/// `pw.Theme` makes tables, headers, paragraphs, bullets, charts, barcodes,
/// SVG text and form fields multilingual without changing the widgets.
///
/// ```dart
/// final doc = pw.Document(
///   theme: MultilingualTheme.withFonts(
///     base: MultilingualFont(bengaliRegular),
///     bold: MultilingualFont(bengaliBold),
///     fallback: [MultilingualFont(latinRegular)],
///   ),
/// );
/// ```
///
/// Left-to-right scripts that separate words with spaces work in every
/// widget this way. For right-to-left scripts and scripts written without
/// spaces, use `MlText` and the `Ml*` widgets (see the README).
abstract final class MultilingualTheme {
  /// A theme using [base] for regular text and the optional [bold],
  /// [italic] and [boldItalic] variants (each falls back to [base]).
  ///
  /// [fallback] fonts are tried, in order, for characters [base] lacks.
  static pw.ThemeData withFonts({
    required MultilingualFont base,
    MultilingualFont? bold,
    MultilingualFont? italic,
    MultilingualFont? boldItalic,
    List<pw.Font> fallback = const [],
    pw.Font? icons,
    double? fontSize,
    double? lineSpacing,
    pw.TextAlign? textAlign,
  }) {
    final theme = pw.ThemeData.withFont(
      base: base,
      bold: bold ?? base,
      italic: italic ?? base,
      boldItalic: boldItalic ?? bold ?? italic ?? base,
      icons: icons,
      fontFallback: fallback,
    );
    if (fontSize == null && lineSpacing == null && textAlign == null) {
      return theme;
    }
    return theme.copyWith(
      defaultTextStyle: theme.defaultTextStyle.copyWith(
        fontSize: fontSize,
        lineSpacing: lineSpacing,
      ),
      textAlign: textAlign,
    );
  }

  /// Applies multilingual fonts to an existing [theme], keeping its sizes,
  /// colours and other settings.
  static pw.ThemeData apply(
    pw.ThemeData theme, {
    required MultilingualFont base,
    MultilingualFont? bold,
    MultilingualFont? italic,
    MultilingualFont? boldItalic,
    List<pw.Font> fallback = const [],
  }) {
    // copyWith merges each style separately, so the fonts are applied to
    // every text style of the theme (headers, paragraphs, bullets, tables).
    final fonts = pw.TextStyle(
      font: base,
      fontNormal: base,
      fontBold: bold ?? base,
      fontItalic: italic ?? base,
      fontBoldItalic: boldItalic ?? bold ?? italic ?? base,
      fontFallback: fallback,
    );
    return theme.copyWith(
      defaultTextStyle: fonts,
      paragraphStyle: fonts,
      bulletStyle: fonts,
      header0: fonts,
      header1: fonts,
      header2: fonts,
      header3: fonts,
      header4: fonts,
      header5: fonts,
      tableHeader: fonts,
      tableCell: fonts,
    );
  }
}
