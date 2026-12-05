// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-face.cc, hb-font.cc, hb-ot-font.cc, hb-ot-hmtx-table.hh, hb-ot-var-fvar-table.hh, hb-ot-var-avar-table.hh, hb-ot-var-hvar-table.hh, hb-ot-metrics.cc, hb-open-file.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'cff.dart';
import 'cmap.dart';
import 'glyf.dart';
import 'kern.dart';
import 'layout.dart';
import 'layout_common.dart';
import 'post.dart';
import 'reader.dart';
import 'sfnt.dart';

/// Glyph extents (HB `hb_glyph_extents_t`), y up.
final class GlyphExtents {
  GlyphExtents(this.xBearing, this.yBearing, this.width, this.height);
  int xBearing;
  int yBearing;
  int width;
  int height;
}

/// A variation axis from `fvar`.
final class VarAxis {
  VarAxis(this.tag, this.min, this.def, this.max);
  final int tag;
  final double min;
  final double def;
  final double max;

  /// `normalize_axis_value` (float).
  double normalize(double v) {
    final mn = f32(min < def ? min : def);
    final mx = f32(max > def ? max : def);
    final d = f32(def);
    var x = f32(v);
    if (x < mn) x = mn;
    if (x > mx) x = mx;
    if (x == d) return 0;
    if (x < d) return f32(f32(x - d) / f32(d - mn));
    return f32(f32(x - d) / f32(mx - d));
  }
}

/// Horizontal or vertical metrics accelerator (`hmtx`/`vmtx`).
final class _Metrics {
  _Metrics(
    this._r,
    int numLongMetrics,
    int numGlyphs,
    this.defaultAdvance,
    this.varStore,
    this.advMap,
    this.lsbMap,
    this.vorgMap,
    this.hasVar,
  ) {
    var len = _r?.length ?? 0;
    if (len & 1 != 0) len--;
    var nlm = numLongMetrics;
    if (nlm * 4 > len) nlm = len ~/ 4;
    len -= nlm * 4;
    var nb = numGlyphs;
    if (nb < nlm) nb = nlm;
    if ((nb - nlm) * 2 > len) nb = nlm + len ~/ 2;
    len -= (nb - nlm) * 2;
    if (nlm == 0) nb = nlm = 0;
    this.numLongMetrics = nlm;
    numBearings = nb;
    numAdvances = nb + len ~/ 2;
    this.numGlyphs = numGlyphs < numAdvances ? numAdvances : numGlyphs;
  }

  final FontReader? _r;
  late final int numLongMetrics;
  late final int numBearings;
  late final int numAdvances;
  late final int numGlyphs;
  final int defaultAdvance;
  final ItemVariationStore varStore;
  final DeltaSetIndexMap advMap;
  final DeltaSetIndexMap? lsbMap;
  final DeltaSetIndexMap? vorgMap;
  final bool hasVar;

  bool get hasData => numBearings != 0;

  /// `get_leading_bearing_without_var_unscaled` (0 past the bearings).
  int leadingBearing(int glyph) {
    if (glyph < numLongMetrics) return _r!.i16(glyph * 4 + 2);
    if (glyph >= numBearings) return 0;
    return _r!.i16(numLongMetrics * 4 + 2 * (glyph - numLongMetrics));
  }

  /// `get_advance_without_var_unscaled`.
  int advanceWithoutVar(int glyph) {
    if (glyph < numBearings) {
      final i = glyph < numLongMetrics - 1 ? glyph : numLongMetrics - 1;
      return _r!.u16(i * 4);
    }
    // No metrics table for this direction: the default advance.
    if (numAdvances == 0) return defaultAdvance;
    return 0;
  }
}

/// A parsed OpenType font face. Tables are parsed lazily and cached; the
/// font bytes are never copied.
final class OtFont {
  /// Parses [bytes] (a TrueType/OpenType font or collection; [index] picks
  /// the face). Throws [FontFormatException] on malformed headers.
  OtFont(Uint8List bytes, {int index = 0})
    : sfnt = _isResourceFork(bytes)
          ? Sfnt.parse(_resourceForkFace(bytes, index))
          : Sfnt.parse(bytes, index: index) {
    final head = sfnt.table('head');
    var upem = 1000;
    if (head != null && head.length >= 54) {
      upem = head.u16(18);
      if (upem < 16 || upem > 16384) upem = 1000;
      indexToLocFormat = head.i16(50);
    }
    unitsPerEm = upem;
    final maxp = sfnt.table('maxp');
    numGlyphs = maxp != null && maxp.length >= 6 ? maxp.u16(4) : 0;
  }

  final Sfnt sfnt;
  late final int unitsPerEm;
  late final int numGlyphs;
  int indexToLocFormat = 0;

  /// Arbitrary per-font cache for the shaping layer (plans, accelerators).
  final Map<Object, Object?> shapingCache = {};

  FontReader? table(String tag) => sfnt.table(tag);

  // ---- OS/2, hhea ----------------------------------------------------------

  late final FontReader? _os2 = () {
    final r = sfnt.table('OS/2');
    if (r == null || r.length < 78) return null;
    return r;
  }();

  int get _fontPage {
    final r = _os2;
    if (r == null) return 0;
    return r.u16(0) == 0 ? (r.u16(62) & 0xFF00) : 0;
  }

  late final FontReader? _hhea = () {
    final r = sfnt.table('hhea');
    if (r == null || r.length < 36) return null;
    return r;
  }();

  late final FontReader? _vhea = () {
    final r = sfnt.table('vhea');
    if (r == null || r.length < 36) return null;
    return r;
  }();

  late final Cmap cmap = Cmap.parse(sfnt.table('cmap'), _fontPage);

  late final PostNames post = PostNames.parse(sfnt.table('post'));

  late final Gdef gdef = Gdef.parse(sfnt.table('GDEF'));
  late final LayoutTable gsub = LayoutTable.parse(sfnt.table('GSUB'), false);
  late final LayoutTable gpos = LayoutTable.parse(sfnt.table('GPOS'), true);

  late final KernTable kern = KernTable.parse(sfnt.table('kern'), numGlyphs);

  late final Cff? cff = () {
    try {
      final r = sfnt.table('CFF ');
      if (r != null) return Cff.parse(r, false, numGlyphs);
      final r2 = sfnt.table('CFF2');
      if (r2 != null) return Cff.parse(r2, true, numGlyphs);
    } on FontFormatException {
      return null;
    }
    return null;
  }();

  late final Glyf? glyf = () {
    final g = sfnt.table('glyf');
    final l = sfnt.table('loca');
    if (g == null || l == null) return null;
    return Glyf(g, l, indexToLocFormat, numGlyphs, sfnt.table('gvar'));
  }();

  // ---- Metrics -------------------------------------------------------------

  ItemVariationStore _varStoreOf(FontReader? r) {
    if (r == null) return ItemVariationStore.empty;
    try {
      return ItemVariationStore.parse(r, r.u32(4));
    } on FontFormatException {
      return ItemVariationStore.empty;
    }
  }

  DeltaSetIndexMap? _mapOf(FontReader? r, int at) {
    if (r == null || !r.inRange(at, 4)) return null;
    final o = r.u32(at);
    if (o == 0) return null;
    return DeltaSetIndexMap.parse(r, o);
  }

  late final _Metrics _hmtx = () {
    final hvar = sfnt.table('HVAR');
    final hvarOk = hvar != null && hvar.length >= 20 && hvar.u16(0) == 1;
    final h = hvarOk ? hvar : null;
    return _Metrics(
      sfnt.table('hmtx'),
      _hhea?.u16(34) ?? 0,
      numGlyphs,
      unitsPerEm ~/ 2,
      _varStoreOf(h),
      _mapOf(h, 8) ?? DeltaSetIndexMap.identity,
      _mapOf(h, 12),
      null,
      h != null,
    );
  }();

  late final _Metrics _vmtx = () {
    final vvar = sfnt.table('VVAR');
    final ok = vvar != null && vvar.length >= 24 && vvar.u16(0) == 1;
    final v = ok ? vvar : null;
    return _Metrics(
      sfnt.table('vmtx'),
      _vhea?.u16(34) ?? 0,
      numGlyphs,
      unitsPerEm,
      _varStoreOf(v),
      _mapOf(v, 8) ?? DeltaSetIndexMap.identity,
      _mapOf(v, 12),
      _mapOf(v, 20),
      v != null,
    );
  }();

  bool get hasVerticalMetrics => _vmtx.hasData;

  /// Unscaled horizontal advance at nonzero [coords]
  /// (`hb_ot_get_glyph_h_advances`): HVAR when present, else glyf+gvar
  /// phantom points, else the plain advance.
  int hAdvanceUnscaled(int glyph, List<int> coords) =>
      _advance(_hmtx, glyph, coords, false);

  /// Vertical counterpart of [hAdvanceUnscaled] (VVAR, glyf+gvar).
  int vAdvanceUnscaled(int glyph, List<int> coords) =>
      _advance(_vmtx, glyph, coords, true);

  int _advance(_Metrics m, int glyph, List<int> coords, bool vertical) {
    try {
      if (m.hasVar) {
        // hmtx::get_advance_with_var_unscaled: clamped to unsigned.
        final v =
            m.advanceWithoutVar(glyph) +
            roundf(m.varStore.getDelta(m.advMap.map(glyph), coords));
        return v < 0 ? 0 : v;
      }
      final g = glyf;
      if (g != null && g.hasGvar) {
        return g.advanceWithVar(glyph, coords, vertical, this);
      }
      return m.advanceWithoutVar(glyph);
    } on FontFormatException {
      return 0;
    }
  }

  /// Leading bearing (lsb/tsb) without variations.
  int leadingBearingWithoutVar(int glyph, bool vertical) {
    try {
      return (vertical ? _vmtx : _hmtx).leadingBearing(glyph);
    } on FontFormatException {
      return 0;
    }
  }

  /// HVAR/VVAR-free advance (used by glyf phantom point computation).
  int advanceWithoutVar(int glyph, bool vertical) {
    try {
      return (vertical ? _vmtx : _hmtx).advanceWithoutVar(glyph);
    } on FontFormatException {
      return 0;
    }
  }

  // ---- VORG ----------------------------------------------------------------

  late final FontReader? _vorg = () {
    final r = sfnt.table('VORG');
    if (r == null || r.length < 8 || r.u32(0) == 0) return null;
    if (!r.inRange(8, r.u16(6) * 4)) return null;
    return r;
  }();

  bool get hasVorg => _vorg != null;

  int vorgYOrigin(int glyph) {
    final r = _vorg!;
    var lo = 0, hi = r.u16(6) - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final g = r.u16(8 + 4 * mid);
      if (glyph < g) {
        hi = mid - 1;
      } else if (glyph > g) {
        lo = mid + 1;
      } else {
        return r.i16(8 + 4 * mid + 2);
      }
    }
    return r.i16(4);
  }

  double vorgDelta(int glyph, List<int> coords) {
    final map = _vmtx.vorgMap;
    if (map == null) return 0;
    return _vmtx.varStore.getDelta(map.map(glyph), coords);
  }

  // ---- Font-wide metrics ---------------------------------------------------

  /// Unscaled (ascender, descender, lineGap) per `hb_ot_metrics`, or null if
  /// neither OS/2 typo (with USE_TYPO_METRICS) nor hhea has data.
  (int, int, int)? get hMetricsUnscaled {
    final os2 = _os2;
    if (os2 != null && (os2.u16(62) & 0x80) != 0 && _os2HasData(os2)) {
      return (os2.i16(68).abs(), -os2.i16(70).abs(), os2.i16(72));
    }
    final hh = _hhea;
    if (hh != null && hh.u16(0) != 0) {
      return (hh.i16(4).abs(), -hh.i16(6).abs(), hh.i16(8));
    }
    return null;
  }

  (int, int, int)? get vMetricsUnscaled {
    final vh = _vhea;
    if (vh != null && vh.u16(0) != 0) {
      return (vh.i16(4).abs(), -vh.i16(6).abs(), vh.i16(8));
    }
    return null;
  }

  /// (ascender, descender, lineGap) per `_hb_ot_metrics_get_position_common`
  /// in font units, with `MVAR` deltas at [coords]; null if neither OS/2
  /// typo (with USE_TYPO_METRICS) nor hhea has data.
  (double, double, double)? hMetrics(List<int> coords) {
    final os2 = _os2;
    if (os2 != null && (os2.u16(62) & 0x80) != 0 && _os2HasData(os2)) {
      return (
        f32(os2.i16(68) + mvarDelta(_tHasc, coords)).abs(),
        -f32(os2.i16(70) + mvarDelta(_tHdsc, coords)).abs(),
        f32(os2.i16(72) + mvarDelta(_tHlgp, coords)),
      );
    }
    final hh = _hhea;
    if (hh != null && hh.u16(0) != 0) {
      return (
        f32(hh.i16(4) + mvarDelta(_tHasc, coords)).abs(),
        -f32(hh.i16(6) + mvarDelta(_tHdsc, coords)).abs(),
        f32(hh.i16(8) + mvarDelta(_tHlgp, coords)),
      );
    }
    return null;
  }

  /// Vertical counterpart of [hMetrics] (vhea).
  (double, double, double)? vMetrics(List<int> coords) {
    final vh = _vhea;
    if (vh != null && vh.u16(0) != 0) {
      return (
        f32(vh.i16(4) + mvarDelta(_tVasc, coords)).abs(),
        -f32(vh.i16(6) + mvarDelta(_tVdsc, coords)).abs(),
        f32(vh.i16(8) + mvarDelta(_tVlgp, coords)),
      );
    }
    return null;
  }

  static const int _tHasc = 0x68617363,
      _tHdsc = 0x68647363,
      _tHlgp = 0x686C6770;
  static const int _tVasc = 0x76617363,
      _tVdsc = 0x76647363,
      _tVlgp = 0x766C6770;

  late final (FontReader, ItemVariationStore, int, int)? _mvar = () {
    final r = sfnt.table('MVAR');
    if (r == null || r.length < 12) return null;
    try {
      if (r.u16(0) != 1) return null;
      final recSize = r.u16(6);
      final count = r.u16(8);
      if (recSize < 8 || !r.inRange(12, recSize * count)) return null;
      final store = ItemVariationStore.parse(r, r.u16(10));
      return (r, store, recSize, count);
    } on FontFormatException {
      return null;
    }
  }();

  /// `MVAR::get_var`: the delta for metrics [tag] at [coords].
  double mvarDelta(int tag, List<int> coords) {
    final m = _mvar;
    if (m == null || coords.isEmpty) return 0;
    final (r, store, recSize, count) = m;
    var lo = 0, hi = count - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final o = 12 + mid * recSize;
      final t = r.u32(o);
      if (tag < t) {
        hi = mid - 1;
      } else if (tag > t) {
        lo = mid + 1;
      } else {
        return store.getDelta((r.u16(o + 4) << 16) | r.u16(o + 6), coords);
      }
    }
    return 0;
  }

  static bool _os2HasData(FontReader r) =>
      r.u16(4) != 0 || r.u16(6) != 0 || r.u16(64) != 0 || r.u16(66) != 0;

  // ---- Variations ----------------------------------------------------------

  late final List<VarAxis> axes = () {
    final r = sfnt.table('fvar');
    if (r == null) return const <VarAxis>[];
    try {
      if (r.u16(0) != 1) return const <VarAxis>[];
      final axesOff = r.u16(4);
      final count = r.u16(8);
      final size = r.u16(10);
      if (size < 20) return const <VarAxis>[];
      return [
        for (var i = 0; i < count; i++)
          VarAxis(
            r.u32(axesOff + i * size),
            r.fixed(axesOff + i * size + 4),
            r.fixed(axesOff + i * size + 8),
            r.fixed(axesOff + i * size + 12),
          ),
      ];
    } on FontFormatException {
      return const <VarAxis>[];
    }
  }();

  /// Normalized coordinates for user [variations] (tag → design value),
  /// as `hb_font_set_variations` computes them. Empty if the font has no
  /// `fvar`.
  List<int> normalizeVariations(List<(int, double)> variations) {
    final ax = axes;
    if (ax.isEmpty) return const [];
    final design = [for (final a in ax) a.def];
    for (final (tag, value) in variations) {
      for (var i = 0; i < ax.length; i++) {
        if (ax[i].tag == tag) design[i] = value;
      }
    }
    // hb_ot_var_normalize_coords: 16.16, avar, then round to 2.14.
    final coords = [
      for (var i = 0; i < ax.length; i++)
        roundf(f32(ax[i].normalize(design[i]) * 65536.0)),
    ];
    _avarMap16(coords);
    for (var i = 0; i < coords.length; i++) {
      coords[i] = (coords[i] + 2) >> 2;
    }
    return coords;
  }

  /// `avar::map_coords_16_16`.
  void _avarMap16(List<int> coords) {
    final r = sfnt.table('avar');
    if (r == null) return;
    try {
      final major = r.u16(0);
      if (major != 1 && major != 2) return;
      final axisCount = r.u16(6);
      final count = coords.length < axisCount ? coords.length : axisCount;
      var o = 8;
      for (var i = 0; i < axisCount; i++) {
        final n = r.u16(o);
        if (!r.inRange(o + 2, 4 * n)) return;
        if (i < count) {
          final v = _mapFloat(r, o + 2, n, f32(coords[i] / 65536.0));
          coords[i] = roundf(f32(v * 65536.0));
        }
        o += 2 + 4 * n;
      }
      if (major < 2) return;
      final mapOff = r.u32(o);
      final storeOff = r.u32(o + 4);
      final map = mapOff == 0
          ? DeltaSetIndexMap.identity
          : DeltaSetIndexMap.parse(r, mapOff);
      final store = storeOff == 0
          ? ItemVariationStore.empty
          : ItemVariationStore.parse(r, storeOff);
      final coords214 = [for (final c in coords) roundf(f32(c / 4.0))];
      final out = List<int>.filled(coords.length, 0);
      for (var i = 0; i < coords.length; i++) {
        var v = coords[i];
        final delta = store.getDelta(map.map(i), coords214);
        var d = f32(delta * 4);
        if (d < -131072) d = -131072;
        if (d > 131072) d = 131072;
        v += roundf(d);
        if (v < -65536) v = -65536;
        if (v > 65536) v = 65536;
        out[i] = v;
      }
      coords.setAll(0, out);
    } on FontFormatException {
      return;
    }
  }

  /// `SegmentMaps::map_float` (linear scans).
  static double _mapFloat(FontReader r, int o, int len, double value) {
    double from(int i) => r.i16(o + 4 * i) / 16384.0;
    double to(int i) => r.i16(o + 4 * i + 2) / 16384.0;
    double shift(int i) => f32(f32(value - from(i)) + to(i));
    if (len < 2) {
      if (len == 0) return value;
      return shift(0);
    }
    var start = 0, end = len;
    if (from(start) == -1 && to(start) == -1 && from(start + 1) == -1) start++;
    if (from(end - 1) == 1 && to(end - 1) == 1 && from(end - 2) == 1) end--;
    var i = start;
    while (i < end && value != from(i)) {
      i++;
    }
    if (i < end) {
      var j = i;
      while (j + 1 < end && value == from(j + 1)) {
        j++;
      }
      if (i == j) return to(i);
      if (i + 2 == j) return to(i + 1);
      if (value < 0) return to(j);
      if (value > 0) return to(i);
      return to(i).abs() < to(j).abs() ? to(i) : to(j);
    }
    i = start;
    while (i < end && !(value < from(i))) {
      i++;
    }
    if (i == start) return shift(start);
    if (i == end) return shift(end - 1);
    final denom = f32(from(i) - from(i - 1));
    final t = f32(f32(to(i) - to(i - 1)) * f32(value - from(i - 1)));
    return f32(to(i - 1) + f32(t / denom));
  }

  // ---- Glyph names and extents ---------------------------------------------

  /// Glyph name from `post`, then CFF; null if none.
  String? glyphName(int glyph) {
    final n = post.name(glyph);
    if (n != null) return n;
    final c = cff;
    if (c != null && !c.isCff2) return c.glyphName(glyph);
    return null;
  }

  /// Glyph extents scaled by the given multipliers (HB `x_multf`,
  /// `y_multf`), as `hb_font_get_glyph_extents` with the OT font functions
  /// computes them; null if the glyph has no outline data.
  GlyphExtents? glyphExtents(
    int glyph,
    List<int> coords,
    double xMultf,
    double yMultf,
  ) {
    final g = glyf;
    if (g != null && coords.any((c) => c != 0)) {
      // get_extents_at with coordinates: bounds of the varied outline.
      final b = g.boundsWithVar(glyph, coords, this);
      if (b == null) return null;
      final (minX, minY, maxX, maxY) = b;
      if (minX == 0 && minY == 0 && maxX == 0 && maxY == 0) {
        return GlyphExtents(0, 0, 0, 0);
      }
      return roundGlyphExtents(
        f32(minX * xMultf),
        f32(maxY * yMultf),
        f32(maxX * xMultf),
        f32(minY * yMultf),
      );
    }
    if (g != null) {
      final e = g.extents(glyph, coords, this);
      if (e == null) return null;
      if (e.width == 0 && e.height == 0 && e.xBearing == 0 && e.yBearing == 0) {
        return e;
      }
      // hb_font_t::scale_glyph_extents
      final x1 = f32(e.xBearing.toDouble() * xMultf);
      final y1 = f32(e.yBearing.toDouble() * yMultf);
      final x2 = f32(x1 + f32(e.width.toDouble() * xMultf));
      final y2 = f32(y1 + f32(e.height.toDouble() * yMultf));
      return roundGlyphExtents(x1, y1, x2, y2);
    }
    final c = cff;
    if (c != null) {
      final b = c.bounds(glyph, coords);
      if (b == null) return null;
      final (minX, minY, maxX, maxY) = b;
      return roundGlyphExtents(
        f32(minX * xMultf),
        f32(maxY * yMultf),
        f32(maxX * xMultf),
        f32(minY * yMultf),
      );
    }
    return null;
  }

  /// `hb_font_t::round_glyph_extents`: rounds outward.
  static GlyphExtents roundGlyphExtents(
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    int clamp(num v) {
      if (v.isNaN) return 0;
      if (v > 0x7FFFFFFF) return 0x7FFFFFFF;
      if (v < -0x80000000) return -0x80000000;
      return v.toInt();
    }

    final xForward = x1 <= x2;
    final yForward = y1 >= y2;
    final xb = clamp(xForward ? x1.floorToDouble() : x1.ceilToDouble());
    final yb = clamp(yForward ? y1.ceilToDouble() : y1.floorToDouble());
    final w = clamp((xForward ? x2.ceilToDouble() : x2.floorToDouble()) - xb);
    final h = clamp((yForward ? y2.floorToDouble() : y2.ceilToDouble()) - yb);
    return GlyphExtents(xb, yb, w, h);
  }

  /// Whether `hmtx` has data (HB `hmtx_accelerator_t::has_data`).
  bool get hasHorizontalMetrics => _hmtx.hasData;
}

/// Whether [bytes] is a Mac resource-fork font suitcase (`.dfont`).
bool _isResourceFork(Uint8List bytes) =>
    bytes.length >= 16 &&
    bytes[0] == 0 &&
    bytes[1] == 0 &&
    bytes[2] == 1 &&
    bytes[3] == 0;

/// The bytes of the [index]th `sfnt` resource of a resource fork
/// (`OT::ResourceForkHeader::get_face`, hb-open-file.hh).
Uint8List _resourceForkFace(Uint8List bytes, int index) {
  final r = FontReader(ByteData.sublistView(bytes));
  final dataOff = r.u32(0);
  final mapOff = r.u32(4);
  final typeList = mapOff + r.u16(mapOff + 24);
  final typeCount = r.u16(typeList) + 1;
  var seen = 0;
  for (var t = 0; t < typeCount; t++) {
    final rec = typeList + 2 + 8 * t;
    if (r.tag(rec) != 'sfnt') continue;
    final resCount = r.u16(rec + 4) + 1;
    final refList = typeList + r.u16(rec + 6);
    for (var i = 0; i < resCount; i++, seen++) {
      if (seen != index) continue;
      final ref = refList + 12 * i;
      final data = dataOff + r.u24(ref + 5);
      final len = r.u32(data);
      if (data + 4 + len > bytes.length) {
        throw FontFormatException('dfont resource');
      }
      return Uint8List.sublistView(bytes, data + 4, data + 4 + len);
    }
  }
  throw FontFormatException('dfont face $index not found');
}
