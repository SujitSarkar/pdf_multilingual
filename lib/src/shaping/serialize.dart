// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-buffer-serialize.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/font.dart';
import 'font_instance.dart';
import 'shape.dart';
import 'types.dart';

/// Serializes [run] in `hb-shape`'s text format
/// (`[name=cluster@dx,dy+ax,ay#flags<x,y,w,h>|...]`).
///
/// The flags mirror `hb-shape`'s output options. Extents need [options] (to
/// size the font the same way the run was shaped).
String serializeGlyphsText(
  OtFont font,
  ShapedRun run, {
  ShapeOptions options = const ShapeOptions(),
  bool glyphNames = true,
  bool clusters = true,
  bool positions = true,
  bool advances = true,
  bool showFlags = false,
  bool showExtents = false,
}) {
  final b = StringBuffer();
  FontInstance? fi;
  var x = 0, y = 0;
  final n = run.length;
  if (n == 0) return '[]';
  for (var i = 0; i < n; i++) {
    b.write(i == 0 ? '[' : '|');
    final g = run.glyphs[i];
    if (glyphNames) {
      b.write(font.glyphName(g) ?? 'gid$g');
    } else {
      b.write(g);
    }
    if (clusters) b.write('=${run.clusters[i]}');
    if (positions) {
      final dx = satAdd(x, run.xOffsets[i]);
      final dy = satAdd(y, run.yOffsets[i]);
      if (dx != 0 || dy != 0) b.write('@$dx,$dy');
      if (advances) {
        b.write('+${run.xAdvances[i]}');
        if (run.yAdvances[i] != 0) b.write(',${run.yAdvances[i]}');
      }
    }
    if (showFlags) {
      final f = (run.flags?[i] ?? 0) & 7;
      if (f != 0) b.write('#${f.toRadixString(16).toUpperCase()}');
    }
    if (showExtents) {
      fi ??= fontInstanceFor(font, options);
      final e = fi.extents(g);
      if (e != null) {
        b.write('<${e.xBearing},${e.yBearing},${e.width},${e.height}>');
      }
    }
    if (positions && !advances) {
      x = satAdd(x, run.xAdvances[i]);
      y = satAdd(y, run.yAdvances[i]);
    }
  }
  b.write(']');
  return b.toString();
}
