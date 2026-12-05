// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:collection';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../opentype/font.dart';
import '../opentype/reader.dart' show FontFormatException;
import '../pdf/sfnt_info.dart';
import '../pdf/shaped_pdf_font.dart';
import '../shaping/shape.dart';
import '../shaping/types.dart';
import '../unicode/props.dart';

/// A font that shapes text with OpenType rules, for any script.
///
/// Use it anywhere the `pdf` package accepts a [pw.Font]: in a
/// [pw.TextStyle], in a theme (see `MultilingualTheme`), or directly with
/// [MlText]. The font file is parsed lazily and once; shaping results are
/// cached.
///
/// ```dart
/// final bengali = MultilingualFont(await rootBundle.load('fonts/NotoSansBengali-Regular.ttf'));
/// pw.Text('আমি বাংলায় গান গাই', style: pw.TextStyle(font: bengali));
/// ```
///
/// Accepts TrueType (`glyf`) and CFF/CFF2 OpenType fonts, and TrueType
/// Collections via [index]. WOFF/WOFF2 must be decompressed first.
class MultilingualFont extends pw.Font {
  /// Creates a font from [data], a [Uint8List] or [ByteData] of a TTF, OTF
  /// or TTC file.
  ///
  /// [features] are OpenType features applied to all text, in HarfBuzz
  /// syntax (`'smcp'`, `'liga=0'`, `'ss01'`). [language] is a BCP 47 tag used
  /// for language-specific forms (for example `'sa'` for Sanskrit, `'mr'` for
  /// Marathi) when the text does not specify one.
  MultilingualFont(
    Object data, {
    this.index = 0,
    List<String> features = const [],
    this.language,
    this.shapeCacheSize = 4096,
  }) : bytes = _bytesOf(data),
       features = List.unmodifiable(features.map(Feature.parse)) {
    // Fail fast on malformed, truncated or unsupported files.
    final sfnt = otFont.sfnt;
    for (final tag in const ['head', 'hhea', 'maxp', 'hmtx', 'cmap']) {
      if (!sfnt.has(tag)) {
        throw FontFormatException('missing or truncated required table $tag');
      }
    }
    if (!(sfnt.has('glyf') && sfnt.has('loca')) &&
        !sfnt.has('CFF ') &&
        !sfnt.has('CFF2')) {
      throw FontFormatException('no glyph outlines (glyf, CFF or CFF2)');
    }
    info;
    otFont.cmap;
  }

  static Uint8List _bytesOf(Object data) {
    if (data is Uint8List) return data;
    if (data is ByteData) {
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    if (data is List<int>) return Uint8List.fromList(data);
    throw ArgumentError.value(
      data,
      'data',
      'must be a Uint8List, ByteData or List<int>',
    );
  }

  /// The font file bytes.
  final Uint8List bytes;

  /// Font index inside a TrueType Collection.
  final int index;

  /// Default OpenType features.
  final List<Feature> features;

  /// Default BCP 47 language tag, or null to infer from the text's script.
  final String? language;

  /// Maximum number of cached shaping results.
  final int shapeCacheSize;

  /// The parsed font.
  late final OtFont otFont = OtFont(bytes, index: index);

  /// Font metrics used for layout and PDF output.
  late final SfntInfo info = SfntInfo.parse(otFont.sfnt);

  final LinkedHashMap<_ShapeKey, ShapedRun> _cache =
      LinkedHashMap<_ShapeKey, ShapedRun>();

  /// Units per em of the font design grid.
  int get unitsPerEm => otFont.unitsPerEm;

  /// Ascent as a fraction of the font size (positive, above the baseline).
  double get ascent => info.ascent / unitsPerEm;

  /// Descent as a fraction of the font size (negative, below the baseline).
  double get descent => info.descent / unitsPerEm;

  /// Line gap as a fraction of the font size.
  double get lineGap => info.lineGap / unitsPerEm;

  /// Underline position (negative, below baseline) and thickness, as
  /// fractions of the font size.
  double get underlinePosition =>
      info.underlinePosition != 0 ? info.underlinePosition / unitsPerEm : -0.1;
  double get underlineThickness => info.underlineThickness != 0
      ? info.underlineThickness / unitsPerEm
      : 0.05;

  /// Whether this font has a glyph for [rune].
  ///
  /// Default-ignorable characters (ZWJ, ZWNJ, variation selectors, …) are
  /// always reported as covered so that `pdf`'s per-character font fallback
  /// never separates them from the surrounding text.
  bool covers(int rune) {
    if (isDefaultIgnorable(rune)) return true;
    return (otFont.cmap.nominal(rune) ?? 0) != 0;
  }

  /// Shapes [text] (or `text[start..end)`, with the rest as context).
  ///
  /// Results for whole strings are cached. Clusters are UTF-16 indices into
  /// [text]. Direction, script and language are guessed from the text when
  /// omitted.
  ShapedRun shape(
    String text, {
    int start = 0,
    int? end,
    Direction? direction,
    int? script,
    String? language,
    List<Feature>? features,
  }) {
    final e = end ?? text.length;
    final feats = features ?? this.features;
    final lang = language ?? this.language;
    final key = _ShapeKey(
      text,
      start,
      e,
      direction,
      script,
      lang,
      identical(feats, this.features) ? null : feats,
    );
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached; // move to most-recently-used
      return cached;
    }
    final run = shapeString(
      otFont,
      text,
      start: start,
      end: e,
      direction: direction,
      script: script,
      language: lang,
      features: feats,
    );
    _cache[key] = run;
    if (_cache.length > shapeCacheSize) {
      _cache.remove(_cache.keys.first);
    }
    return run;
  }

  /// Clears cached shaping results.
  void clearCache() => _cache.clear();

  /// Shapes one word handed over by `pdf`'s own text layout (`pw.Text`).
  ///
  /// `pw.Text(textDirection: TextDirection.rtl)` rewrites Arabic text into
  /// presentation forms in visual order before the font sees it, and moves
  /// diacritics, so the original cannot be fully recovered. That case is
  /// detected: in debug mode it throws an [AssertionError] pointing to
  /// `MlText`; in release mode it renders a best-effort reconstruction.
  ShapedRun _shapeForPdf(String text) {
    if (_hasPresentationForms(text)) {
      assert(
        false,
        'MultilingualFont received Arabic presentation forms. This happens '
        'when pw.Text/pw.RichText is used with TextDirection.rtl: the pdf '
        'package pre-shapes and reverses the text before the font sees it. '
        'Use MlText / MlRichText for right-to-left text instead.',
      );
      return shape(_undoPdfRtlRewrite(text));
    }
    return shape(text);
  }

  static bool _hasPresentationForms(String text) {
    for (final cu in text.codeUnits) {
      if (isArabicPresentationForm(cu)) return true;
    }
    return false;
  }

  /// Best-effort reversal of pdf's `arabic.convert`: restores logical order
  /// and base letters (the shaper then re-applies contextual forms).
  static String _undoPdfRtlRewrite(String text) {
    final runes = text.runes.toList().reversed;
    final out = <int>[];
    for (final r in runes) {
      final base = arabicPresentationFormBase(r);
      if (base != null) {
        out.addAll(base);
      } else {
        out.add(r);
      }
    }
    return String.fromCharCodes(out);
  }

  @override
  PdfFont buildFont(PdfDocument pdfDocument) => ShapedPdfFont(
    pdfDocument,
    otFont.sfnt,
    shaper: _shapeForPdf,
    coverage: covers,
  );

  @override
  String get fontName => info.pdfName;

  @override
  String toString() => '<MultilingualFont "$fontName">';
}

final class _ShapeKey {
  _ShapeKey(
    this.text,
    this.start,
    this.end,
    this.direction,
    this.script,
    this.language,
    this.features,
  ) : hashCode = Object.hash(
        text,
        start,
        end,
        direction,
        script,
        language,
        features == null
            ? null
            : Object.hashAll(features.map((f) => f.toString())),
      );

  final String text;
  final int start;
  final int end;
  final Direction? direction;
  final int? script;
  final String? language;
  final List<Feature>? features;

  @override
  final int hashCode;

  @override
  bool operator ==(Object other) =>
      other is _ShapeKey &&
      other.hashCode == hashCode &&
      other.text == text &&
      other.start == start &&
      other.end == end &&
      other.direction == direction &&
      other.script == script &&
      other.language == language &&
      _sameFeatures(other.features, features);

  static bool _sameFeatures(List<Feature>? a, List<Feature>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].toString() != b[i].toString()) return false;
    }
    return true;
  }
}
