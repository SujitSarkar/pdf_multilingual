// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-font.hh, hb-font.cc, hb-ot-font.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/font.dart';
import '../opentype/layout_common.dart';

/// `hb_clamp_to<hb_position_t>`.
int clampPos(num v) {
  if (v.isNaN) return 0;
  if (v > 0x7FFFFFFF) return 0x7FFFFFFF;
  if (v < -0x80000000) return -0x80000000;
  return v.toInt();
}

/// `hb_saturate_add` on int32.
int satAdd(int a, int b) => clampPos(a + b);

/// `hb_saturate_sub` on int32.
int satSub(int a, int b) => clampPos(a - b);

/// A sized, optionally variable instance of an [OtFont] (HB `hb_font_t`
/// with the OpenType font functions).
final class FontInstance {
  FontInstance(
    this.face, {
    int? xScale,
    int? yScale,
    this.xPpem = 0,
    this.yPpem = 0,
    this.ptem = 0,
    List<int> coords = const [],
  }) : xScale = xScale ?? face.unitsPerEm,
       yScale = yScale ?? face.unitsPerEm,
       coords = List<int>.unmodifiable(coords),
       hasNonzeroCoords = coords.any((c) => c != 0) {
    final upem = face.unitsPerEm;
    xMultf = f32(this.xScale / upem);
    yMultf = f32(this.yScale / upem);
    xMult = this.xScale < 0
        ? -((-this.xScale << 16) ~/ upem)
        : (this.xScale << 16) ~/ upem;
    yMult = this.yScale < 0
        ? -((-this.yScale << 16) ~/ upem)
        : (this.yScale << 16) ~/ upem;
  }

  final OtFont face;
  final int xScale;
  final int yScale;
  final int xPpem;
  final int yPpem;
  final double ptem;

  /// Normalized variation coordinates (F2DOT14 as ints); empty if none.
  final List<int> coords;

  late final double xMultf;
  late final double yMultf;
  late final int xMult;
  late final int yMult;

  int get numCoords => coords.length;

  /// `has_nonzero_coords`.
  final bool hasNonzeroCoords;

  int emScaleX(int v) => (v.toSigned(32) * xMult + 32768) >> 16;
  int emScaleY(int v) => (v.toSigned(32) * yMult + 32768) >> 16;
  int emScalefX(double v) => clampPos(roundf(f32(v * xMultf)));
  int emScalefY(double v) => clampPos(roundf(f32(v * yMultf)));
  double emFscaleX(int v) => f32(f32(v.toSigned(32).toDouble()) * xMultf);
  double emFscaleY(int v) => f32(f32(v.toSigned(32).toDouble()) * yMultf);
  double emScalefXd(double v) => f32(v * xMultf);
  double emScalefYd(double v) => f32(v * yMultf);

  // ---- Glyph lookup ---------------------------------------------------------

  int? nominalGlyph(int u) => face.cmap.nominal(u);

  int? variationGlyph(int u, int vs) => face.cmap.variation(u, vs);

  bool hasGlyph(int u) => nominalGlyph(u) != null;

  // ---- Metrics --------------------------------------------------------------

  /// `hb_ot_get_glyph_h_advances`.
  int hAdvance(int glyph) {
    final f = face;
    if (!f.hasHorizontalMetrics) return emScaleX(f.unitsPerEm ~/ 2);
    if (!hasNonzeroCoords) return emScaleX(f.advanceWithoutVar(glyph, false));
    return emScaleX(f.hAdvanceUnscaled(glyph, coords));
  }

  /// `hb_ot_get_glyph_v_advances`.
  int vAdvance(int glyph) {
    final f = face;
    if (!f.hasVerticalMetrics) {
      final (asc, desc, _) = hExtents;
      return satSub(desc, asc);
    }
    if (!hasNonzeroCoords) return emScaleY(-f.advanceWithoutVar(glyph, true));
    return emScaleY(-f.vAdvanceUnscaled(glyph, coords));
  }

  /// `get_font_h_extents_with_fallback`: (ascender, descender, lineGap).
  (int, int, int) get hExtents {
    final m = face.hMetrics(hasNonzeroCoords ? coords : const []);
    if (m != null) {
      return (emScalefY(m.$1), emScalefY(m.$2), emScalefY(m.$3));
    }
    final asc = (yScale * 0.8).truncate();
    return (asc, asc - yScale, 0);
  }

  /// `get_font_v_extents_with_fallback`.
  (int, int, int) get vExtents {
    final m = face.vMetrics(hasNonzeroCoords ? coords : const []);
    if (m != null) {
      return (emScalefX(m.$1), emScalefX(m.$2), emScalefX(m.$3));
    }
    final asc = xScale ~/ 2;
    return (asc, asc - xScale, 0);
  }

  /// `hb_ot_get_glyph_v_origins`.
  (int, int) vOrigin(int glyph) {
    final x = hAdvance(glyph) ~/ 2;
    final f = face;
    if (f.hasVorg) {
      var delta = 0.0;
      if (hasNonzeroCoords) delta = f.vorgDelta(glyph, coords);
      return (x, emScalefY(f32(f.vorgYOrigin(glyph) + delta)));
    }
    final g = f.glyf;
    if (f.hasVerticalMetrics && g != null) {
      return (
        x,
        emScalefY(
          g.vOriginWithVar(glyph, hasNonzeroCoords ? coords : const [], f),
        ),
      );
    }
    final (asc, desc, _) = hExtents;
    final fontAdvance = satSub(asc, desc);
    final e = extents(glyph);
    if (e != null) {
      // 64-bit in HarfBuzz; floor division stays exact on the web too.
      return (x, clampPos(e.yBearing + ((fontAdvance + e.height) / 2).floor()));
    }
    return (x, asc);
  }

  /// Glyph extents, or null.
  GlyphExtents? extents(int glyph) =>
      face.glyphExtents(glyph, coords, xMultf, yMultf);

  /// Glyph name per `hb_font_get_glyph_name`, or null.
  String? glyphName(int glyph) => face.glyphName(glyph);
}
