// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Stand-in shapers for the PDF layer tests (the real shaper is developed
/// separately):
///  * [FakeShaper]: one glyph per code point from the cmap, hmtx advances.
///  * [HbShaper]: runs the `hb-shape` command line tool, so tests get real
///    reordering, conjuncts, reph, mark offsets and Arabic forms.
///  * [buildRun]: builds a [ShapedRun] by hand.
///  * [TestShapedFont]: a `pw.Font` that builds a [ShapedPdfFont], mirroring
///    how `pw.TtfFont` builds a `PdfTtfFont`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/src/opentype/sfnt.dart';
import 'package:pdf_multilingual/src/pdf/cmap.dart';
import 'package:pdf_multilingual/src/pdf/sfnt_info.dart';
import 'package:pdf_multilingual/src/pdf/shaped_pdf_font.dart';
import 'package:pdf_multilingual/src/shaping/types.dart';

const fontsDir = 'test/fonts';

/// Loads `test/fonts/[name]`.
Uint8List fontBytes(String name) => File('$fontsDir/$name').readAsBytesSync();

/// Parses `test/fonts/[name]`.
Sfnt loadSfnt(String name) => Sfnt.parse(fontBytes(name));

/// Builds a run from lists (all positions in font units).
ShapedRun buildRun(
  List<int> glyphs, {
  List<int>? clusters,
  required List<int> advances,
  List<int>? xOffsets,
  List<int>? yOffsets,
  int unitsPerEm = 1000,
  Direction direction = Direction.ltr,
}) {
  final n = glyphs.length;
  return ShapedRun(
    glyphs: Uint32List.fromList(glyphs),
    clusters: Uint32List.fromList(clusters ?? List.generate(n, (i) => i)),
    xAdvances: Int32List.fromList(advances),
    yAdvances: Int32List(n),
    xOffsets: Int32List.fromList(xOffsets ?? List.filled(n, 0)),
    yOffsets: Int32List.fromList(yOffsets ?? List.filled(n, 0)),
    unitsPerEm: unitsPerEm,
    direction: direction,
  );
}

/// One glyph per code point (cmap lookup), hmtx advances, no positioning.
/// Clusters are UTF-16 indices.
class FakeShaper {
  FakeShaper(this.sfnt)
    : cmap = CmapTable.parse(sfnt),
      info = SfntInfo.parse(sfnt);

  final Sfnt sfnt;
  final CmapTable cmap;
  final SfntInfo info;

  ShapedRun call(String text) {
    final glyphs = <int>[];
    final clusters = <int>[];
    final adv = <int>[];
    var i = 0;
    for (final r in text.runes) {
      final g = cmap.glyphOf(r);
      glyphs.add(g);
      clusters.add(i);
      adv.add(info.advance(g));
      i += r > 0xFFFF ? 2 : 1;
    }
    return buildRun(
      glyphs,
      clusters: clusters,
      advances: adv,
      unitsPerEm: info.unitsPerEm,
    );
  }

  bool covers(int rune) => cmap.mapping.containsKey(rune);
}

/// Shapes with the `hb-shape` tool (cached). Clusters are converted from
/// hb-shape's code point indices to UTF-16 indices.
class HbShaper {
  HbShaper(this.fontPath, {this.direction, this.script, this.language})
    : info = SfntInfo.parse(Sfnt.parse(File(fontPath).readAsBytesSync()));

  final String fontPath;
  final String? direction;
  final String? script;
  final String? language;
  final SfntInfo info;
  final Map<String, ShapedRun> _cache = {};

  static bool get available {
    try {
      return Process.runSync('hb-shape', ['--version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  ShapedRun call(String text) => _cache[text] ??= _shape(text);

  ShapedRun _shape(String text) {
    if (text.isEmpty) return ShapedRun.empty(info.unitsPerEm, Direction.ltr);
    final args = [
      '--output-format=json',
      '--no-glyph-names',
      if (direction != null) '--direction=$direction',
      if (script != null) '--script=$script',
      if (language != null) '--language=$language',
      fontPath,
      '--',
      text,
    ];
    final r = Process.runSync('hb-shape', args, stdoutEncoding: utf8);
    if (r.exitCode != 0) throw StateError('hb-shape failed: ${r.stderr}');
    final list = (jsonDecode(r.stdout as String) as List<Object?>)
        .cast<Map<String, Object?>>();
    // code point index -> UTF-16 index
    final cpToUnit = <int>[];
    var u = 0;
    for (final rune in text.runes) {
      cpToUnit.add(u);
      u += rune > 0xFFFF ? 2 : 1;
    }
    cpToUnit.add(u);
    final glyphs = [for (final g in list) g['g']! as int];
    final rtl = _isRtl(list);
    return buildRun(
      glyphs,
      clusters: [for (final g in list) cpToUnit[g['cl']! as int]],
      advances: [for (final g in list) g['ax']! as int],
      xOffsets: [for (final g in list) g['dx']! as int],
      yOffsets: [for (final g in list) g['dy']! as int],
      unitsPerEm: info.unitsPerEm,
      direction: rtl ? Direction.rtl : Direction.ltr,
    );
  }

  bool _isRtl(List<Map<String, Object?>> list) {
    if (direction != null) return direction == 'rtl';
    // hb-shape guesses the direction; RTL output has decreasing clusters.
    for (var i = 1; i < list.length; i++) {
      final a = list[i - 1]['cl']! as int;
      final b = list[i]['cl']! as int;
      if (a != b) return b < a;
    }
    return false;
  }
}

/// A `pw.Font` that builds a [ShapedPdfFont] for each document, like
/// `pw.TtfFont` builds a `PdfTtfFont`. (The real `MultilingualFont` lives in
/// lib/src/widgets and is written separately.)
class TestShapedFont extends pw.Font {
  TestShapedFont(
    this.bytes, {
    ShapedRun Function(String)? shaper,
    bool Function(int)? coverage,
    this.name,
  }) : sfnt = Sfnt.parse(bytes) {
    final fake = FakeShaper(sfnt);
    _shaper = shaper ?? fake.call;
    _covers = coverage ?? fake.covers;
  }

  final Uint8List bytes;
  final Sfnt sfnt;
  final String? name;
  late final ShapedRun Function(String) _shaper;
  late final bool Function(int) _covers;

  /// Every [ShapedPdfFont] built, for inspection.
  final List<ShapedPdfFont> built = [];

  @override
  PdfFont buildFont(PdfDocument pdfDocument) {
    final f = ShapedPdfFont(
      pdfDocument,
      sfnt,
      shaper: _shaper,
      coverage: _covers,
      fontName: name,
    );
    built.add(f);
    return f;
  }

  @override
  String get fontName => name ?? SfntInfo.parse(sfnt).pdfName;
}
