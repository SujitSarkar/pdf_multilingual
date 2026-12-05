// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import '../opentype/reader.dart';
import '../opentype/sfnt.dart';

/// Font-wide values the PDF layer needs (FontDescriptor, widths, metrics),
/// read from `head`, `hhea`, `hmtx`, `maxp`, `OS/2`, `post` and `name`.
final class SfntInfo {
  SfntInfo._({
    required this.unitsPerEm,
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
    required this.macStyle,
    required this.numGlyphs,
    required this.ascent,
    required this.descent,
    required this.lineGap,
    required this.advances,
    required this.weightClass,
    required this.capHeight,
    required this.xHeight,
    required this.italicAngle,
    required this.isFixedPitch,
    required this.underlinePosition,
    required this.underlineThickness,
    required this.postScriptName,
    required this.familyName,
  });

  /// Reads the info. Missing optional tables fall back to sensible defaults;
  /// a font without `head`, `hhea`, `hmtx` or `maxp` throws
  /// [FontFormatException].
  factory SfntInfo.parse(Sfnt sfnt) {
    final head = sfnt.table('head');
    final hhea = sfnt.table('hhea');
    final hmtx = sfnt.table('hmtx');
    final maxp = sfnt.table('maxp');
    if (head == null || hhea == null || hmtx == null || maxp == null) {
      throw FontFormatException('missing head, hhea, hmtx or maxp table');
    }
    var upem = head.u16(18);
    if (upem < 16 || upem > 16384) upem = 1000;
    final numGlyphs = maxp.u16(4);
    final numH = hhea.u16(34);
    final advances = Uint16List(numGlyphs);
    var last = 0;
    for (var g = 0; g < numGlyphs; g++) {
      if (g < numH && hmtx.inRange(4 * g, 2)) {
        last = hmtx.u16(4 * g);
      }
      advances[g] = last;
    }
    final ascent = hhea.i16(4);
    final descent = hhea.i16(6);
    final lineGap = hhea.i16(8);

    var weight = 400;
    var capHeight = 0;
    var xHeight = 0;
    var italicFromOs2 = false;
    final os2 = sfnt.table('OS/2');
    if (os2 != null && os2.length >= 78) {
      weight = os2.u16(4);
      italicFromOs2 = (os2.u16(62) & 1) != 0;
      if (os2.u16(0) >= 2 && os2.length >= 90) {
        xHeight = os2.i16(86);
        capHeight = os2.i16(88);
      }
    }
    if (capHeight <= 0) capHeight = (ascent * 0.7).round();
    if (xHeight <= 0) xHeight = (capHeight * 0.7).round();

    var italicAngle = 0.0;
    var fixed = false;
    var ulPos = -(upem ~/ 10);
    var ulThick = upem ~/ 20;
    final post = sfnt.table('post');
    if (post != null && post.length >= 16) {
      italicAngle = post.fixed(4);
      ulPos = post.i16(8);
      ulThick = post.i16(10);
      fixed = post.u32(12) != 0;
    }
    final macStyle = head.u16(44);

    final names = _readNames(sfnt.table('name'));
    return SfntInfo._(
      unitsPerEm: upem,
      xMin: head.i16(36),
      yMin: head.i16(38),
      xMax: head.i16(40),
      yMax: head.i16(42),
      macStyle: macStyle | (italicFromOs2 ? 2 : 0),
      numGlyphs: numGlyphs,
      ascent: ascent,
      descent: descent,
      lineGap: lineGap,
      advances: advances,
      weightClass: weight,
      capHeight: capHeight,
      xHeight: xHeight,
      italicAngle: italicAngle,
      isFixedPitch: fixed,
      underlinePosition: ulPos,
      underlineThickness: ulThick,
      postScriptName: names[6],
      familyName: names[1],
    );
  }

  final int unitsPerEm;
  final int xMin;
  final int yMin;
  final int xMax;
  final int yMax;
  final int macStyle;
  final int numGlyphs;

  /// `hhea` ascender / descender / line gap (font units).
  final int ascent;
  final int descent;
  final int lineGap;

  /// Advance width of every glyph (font units).
  final Uint16List advances;

  final int weightClass;
  final int capHeight;
  final int xHeight;
  final double italicAngle;
  final bool isFixedPitch;
  final int underlinePosition;
  final int underlineThickness;

  /// Name ID 6, if present.
  final String? postScriptName;

  /// Name ID 1, if present.
  final String? familyName;

  bool get isItalic => (macStyle & 2) != 0 || italicAngle != 0;
  bool get isBold => (macStyle & 1) != 0 || weightClass >= 600;

  /// Advance of glyph [gid] in font units (0 for out-of-range IDs).
  int advance(int gid) => gid >= 0 && gid < advances.length ? advances[gid] : 0;

  /// An estimate of the dominant vertical stem width for the
  /// FontDescriptor's /StemV (fonts don't store it; viewers use it only
  /// for substitution).
  int get stemV =>
      (10 + 220 * ((weightClass.clamp(100, 900)) - 50) / 900).round();

  /// A PDF-safe font name: the PostScript name, else the family name, with
  /// characters outside `[A-Za-z0-9_.-]` removed.
  String get pdfName {
    final raw = postScriptName ?? familyName ?? 'Font';
    final sb = StringBuffer();
    for (final c in raw.codeUnits) {
      final ok =
          (c >= 0x30 && c <= 0x39) ||
          (c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          c == 0x2D ||
          c == 0x5F ||
          c == 0x2E;
      if (ok) sb.writeCharCode(c);
    }
    final s = sb.toString();
    return s.isEmpty ? 'Font' : (s.length > 120 ? s.substring(0, 120) : s);
  }

  static Map<int, String> _readNames(FontReader? r) {
    final out = <int, String>{};
    if (r == null) return out;
    try {
      final count = r.u16(2);
      final strOff = r.u16(4);
      final rank = <int, int>{};
      for (var i = 0; i < count; i++) {
        final o = 6 + 12 * i;
        final platform = r.u16(o);
        final encoding = r.u16(o + 2);
        final language = r.u16(o + 4);
        final nameId = r.u16(o + 6);
        final len = r.u16(o + 8);
        final off = r.u16(o + 10);
        if (nameId != 1 && nameId != 4 && nameId != 6) continue;
        int score;
        bool utf16;
        if (platform == 3 && (encoding == 1 || encoding == 10)) {
          score = language == 0x409 ? 4 : 3;
          utf16 = true;
        } else if (platform == 0) {
          score = 2;
          utf16 = true;
        } else if (platform == 1 && encoding == 0) {
          score = 1;
          utf16 = false;
        } else {
          continue;
        }
        if ((rank[nameId] ?? -1) >= score) continue;
        if (!r.inRange(strOff + off, len)) continue;
        final codes = <int>[];
        if (utf16) {
          for (var k = 0; k + 1 < len; k += 2) {
            codes.add(r.u16(strOff + off + k));
          }
        } else {
          for (var k = 0; k < len; k++) {
            codes.add(r.u8(strOff + off + k));
          }
        }
        rank[nameId] = score;
        out[nameId] = String.fromCharCodes(codes);
      }
    } on FontFormatException {
      // Names are cosmetic; ignore a broken table.
    }
    return out;
  }
}
