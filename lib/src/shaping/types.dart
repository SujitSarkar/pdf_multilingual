// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import '../opentype/reader.dart';

/// Text direction for shaping. Values match HarfBuzz `hb_direction_t` order.
enum Direction {
  ltr,
  rtl,
  ttb,
  btt;

  bool get isHorizontal => this == ltr || this == rtl;
  bool get isVertical => !isHorizontal;
  bool get isBackward => this == rtl || this == btt;
  bool get isForward => !isBackward;

  Direction get reverse => switch (this) {
        ltr => rtl,
        rtl => ltr,
        ttb => btt,
        btt => ttb,
      };

  static Direction? parse(String s) => switch (s.toLowerCase()) {
        'ltr' || 'l' => ltr,
        'rtl' || 'r' => rtl,
        'ttb' || 't' => ttb,
        'btt' || 'b' => btt,
        _ => null,
      };
}

/// An OpenType feature setting, optionally limited to a cluster range.
///
/// [start]/[end] are indices into the shaped text (code point units for
/// shaping APIs that take code points, UTF-16 units for string APIs).
final class Feature {
  const Feature(this.tag, [this.value = 1, this.start = 0, this.end = globalEnd]);

  /// Parses HarfBuzz feature syntax: `kern`, `-kern`, `+liga`, `aalt=2`,
  /// `kern[3:5]=0`, `liga[2:]`.
  factory Feature.parse(String s) {
    var str = s.trim();
    var value = 1;
    if (str.startsWith('-')) {
      value = 0;
      str = str.substring(1);
    } else if (str.startsWith('+')) {
      str = str.substring(1);
    }
    final eq = str.indexOf('=');
    if (eq >= 0) {
      final v = str.substring(eq + 1).trim();
      value = switch (v) {
        'on' || 'true' => 1,
        'off' || 'false' => 0,
        _ => int.parse(v),
      };
      str = str.substring(0, eq);
    }
    var start = 0;
    var end = globalEnd;
    final br = str.indexOf('[');
    if (br >= 0) {
      final close = str.indexOf(']', br);
      final range = str.substring(br + 1, close < 0 ? str.length : close);
      str = str.substring(0, br);
      if (range.contains(':')) {
        final parts = range.split(':');
        if (parts[0].isNotEmpty) start = int.parse(parts[0]);
        if (parts[1].isNotEmpty) end = int.parse(parts[1]);
      } else if (range.isNotEmpty) {
        start = int.parse(range);
        end = start + 1;
      }
    }
    str = str.trim();
    if (str.startsWith("'") || str.startsWith('"')) {
      str = str.substring(1, str.length - 1);
    }
    if (str.isEmpty || str.length > 4) {
      throw FormatException('invalid feature "$s"');
    }
    return Feature(tagFromString(str), value, start, end);
  }

  static const int globalEnd = 0xFFFFFFFF;

  final int tag;
  final int value;
  final int start;
  final int end;

  bool get isGlobal => start == 0 && end == globalEnd;

  @override
  String toString() => '${tagToString(tag)}=$value'
      '${isGlobal ? '' : '[$start:${end == globalEnd ? '' : end}]'}';
}

/// A variation axis setting such as `wght=700`.
final class Variation {
  const Variation(this.tag, this.value);

  factory Variation.parse(String s) {
    final eq = s.indexOf('=');
    if (eq < 0) throw FormatException('invalid variation "$s"');
    return Variation(tagFromString(s.substring(0, eq).trim()),
        double.parse(s.substring(eq + 1).trim()));
  }

  final int tag;
  final double value;
}

/// The output of shaping one run of text with one font.
///
/// Glyphs are in **visual order** (left to right for horizontal text), as
/// HarfBuzz returns them. Positions are in font design units.
final class ShapedRun {
  ShapedRun({
    required this.glyphs,
    required this.clusters,
    required this.xAdvances,
    required this.yAdvances,
    required this.xOffsets,
    required this.yOffsets,
    required this.unitsPerEm,
    required this.direction,
    this.flags,
  });

  /// An empty run.
  factory ShapedRun.empty(int unitsPerEm, Direction direction) => ShapedRun(
        glyphs: Uint32List(0),
        clusters: Uint32List(0),
        xAdvances: Int32List(0),
        yAdvances: Int32List(0),
        xOffsets: Int32List(0),
        yOffsets: Int32List(0),
        unitsPerEm: unitsPerEm,
        direction: direction,
      );

  /// Glyph IDs.
  final Uint32List glyphs;

  /// For each glyph, the index of the first source character of its cluster
  /// (in the units of the text that was shaped).
  final Uint32List clusters;

  final Int32List xAdvances;
  final Int32List yAdvances;
  final Int32List xOffsets;
  final Int32List yOffsets;

  /// Glyph flags (HarfBuzz `hb_glyph_flags_t`: 1 = unsafe to break,
  /// 2 = unsafe to concat, 4 = safe to insert tatweel). Null if not computed.
  final Uint32List? flags;

  final int unitsPerEm;
  final Direction direction;

  int get length => glyphs.length;

  /// Total horizontal advance in font units.
  int get advanceWidth {
    var w = 0;
    for (final a in xAdvances) {
      w += a;
    }
    return w;
  }
}
