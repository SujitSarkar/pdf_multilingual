// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (OT/glyf/glyf.hh, OT/glyf/Glyph.hh, OT/glyf/GlyphHeader.hh, OT/glyf/SimpleGlyph.hh, OT/glyf/CompositeGlyph.hh, OT/glyf/composite-iter.hh, hb-ot-var-gvar-table.hh, hb-ot-var-common.hh, hb-decycler.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'font.dart';
import 'layout_common.dart';
import 'reader.dart';

const int _phantomLeft = 0,
    _phantomRight = 1,
    _phantomTop = 2,
    _phantomBottom = 3;
const int _phantomCount = 4;
const int _maxNestingLevel = 64;
const int _maxGraphEdgeCount = 16384;
const int _maxPoints = 200000;

// Simple glyph flags.
const int _flagXShort = 0x02, _flagYShort = 0x04, _flagRepeat = 0x08;
const int _flagXSame = 0x10, _flagYSame = 0x20, _flagCubic = 0x80;

// Composite glyph flags.
const int _argsAreWords = 0x0001,
    _argsAreXyValues = 0x0002,
    _haveScale = 0x0008;
const int _moreComponents = 0x0020,
    _haveXyScale = 0x0040,
    _haveTwoByTwo = 0x0080;
const int _useMyMetrics = 0x0200,
    _scaledOffset = 0x0800,
    _unscaledOffset = 0x1000;

/// A growable vector of `contour_point_t` (float32 coordinates).
final class _Points {
  Float64List x = Float64List(64);
  Float64List y = Float64List(64);
  Uint8List flag = Uint8List(64);
  Uint8List end = Uint8List(64);
  int length = 0;

  void _grow(int n) {
    var cap = x.length;
    if (n <= cap) return;
    while (cap < n) {
      cap *= 2;
    }
    x = Float64List(cap)..setRange(0, length, x);
    y = Float64List(cap)..setRange(0, length, y);
    flag = Uint8List(cap)..setRange(0, length, flag);
    end = Uint8List(cap)..setRange(0, length, end);
  }

  /// Resizes to [n], zero-filling new points.
  void resize(int n) {
    if (n > length) {
      _grow(n);
      x.fillRange(length, n, 0);
      y.fillRange(length, n, 0);
      flag.fillRange(length, n, 0);
      end.fillRange(length, n, 0);
    }
    length = n;
  }

  void push(double px, double py, int f, bool isEnd) {
    _grow(length + 1);
    x[length] = px;
    y[length] = py;
    flag[length] = f;
    end[length] = isEnd ? 1 : 0;
    length++;
  }

  void copyFrom(_Points src, int from, int count) {
    for (var i = 0; i < count; i++) {
      push(
        src.x[from + i],
        src.y[from + i],
        src.flag[from + i],
        src.end[from + i] != 0,
      );
    }
  }
}

/// `hb_decycler_t` (Floyd tortoise-and-hare over the composite path).
final class _Decycler {
  final List<int> values = [];
  int tortoise = -1;
  bool awake = false;

  int enter() {
    awake = !awake;
    if (tortoise < 0) {
      tortoise = 0;
    } else if (awake) {
      tortoise++;
    }
    values.add(0);
    return values.length - 1;
  }

  void leave() {
    values.removeLast();
    if (awake) tortoise--;
    awake = !awake;
  }

  bool visit(int node, int value) {
    values[node] = value;
    if (tortoise == node) return true;
    return values[tortoise] != value;
  }
}

/// `gvar` accelerator.
final class _Gvar {
  _Gvar(
    this.r,
    this.axisCount,
    this.sharedTuples,
    this.sharedTupleCount,
    this.longOffsets,
    this.dataOffset,
    this.glyphCount,
  );

  static _Gvar? parse(FontReader? r, int numGlyphs) {
    if (r == null) return null;
    try {
      if (r.u16(0) != 1) return null;
      final axisCount = r.u16(4);
      final sharedCount = r.u16(6);
      final sharedOff = r.u32(8);
      final flags = r.u16(14);
      final dataOff = r.u32(16);
      if (sharedOff != 0 &&
          !r.inRange(sharedOff, axisCount * sharedCount * 2)) {
        return null;
      }
      final long = (flags & 1) != 0;
      if (!r.inRange(20, (numGlyphs + 1) * (long ? 4 : 2))) return null;
      return _Gvar(
        r,
        axisCount,
        sharedOff,
        sharedCount,
        long,
        dataOff,
        numGlyphs,
      );
    } on FontFormatException {
      return null;
    }
  }

  final FontReader r;
  final int axisCount;
  final int sharedTuples;
  final int sharedTupleCount;
  final bool longOffsets;
  final int dataOffset;
  final int glyphCount;

  // Scratch.
  final List<int> _sharedIndices = [];
  final List<int> _privateIndices = [];
  Float64List _xDeltas = Float64List(64);
  Float64List _yDeltas = Float64List(64);
  Float64List _dx = Float64List(64);
  Float64List _dy = Float64List(64);
  Uint8List _dflag = Uint8List(64);
  Float64List _ox = Float64List(64);
  Float64List _oy = Float64List(64);

  int _offset(int i) => longOffsets ? r.u32(20 + 4 * i) : r.u16(20 + 2 * i) * 2;

  /// Byte range of glyph [g]'s variation data (absolute), or null.
  (int, int)? _glyphData(int g) {
    final s = _offset(g), e = _offset(g + 1);
    if (e < s) return null;
    var start = dataOffset + s;
    var end = start + (e - s);
    // hb_array_t::sub_array clamps to the blob.
    if (dataOffset > r.length) return null;
    if (start > r.length) start = r.length;
    if (end > r.length) end = r.length;
    if (end - start < 4) return null;
    return (start, end);
  }

  static int _f2(FontReader r, int o) => r.i16(o);

  /// `TupleVariationHeader::calculate_scalar`.
  double _scalar(int tupleIndex, int headerAt, List<int> coords) {
    final n = axisCount;
    int peakAt;
    if ((tupleIndex & 0x8000) != 0) {
      peakAt = headerAt + 4;
    } else {
      final index = tupleIndex & 0x0FFF;
      if ((index + 1) * n > sharedTupleCount * n || sharedTuples == 0) return 0;
      peakAt = sharedTuples + index * n * 2;
    }
    final hasInterm = (tupleIndex & 0x4000) != 0;
    final hasPeak = (tupleIndex & 0x8000) != 0 ? 1 : 0;
    final startAt = headerAt + 4 + hasPeak * n * 2;
    final endAt = startAt + n * 2;
    var scalar = 1.0;
    for (var i = 0; i < n; i++) {
      final peak = _f2(r, peakAt + 2 * i);
      if (peak == 0) continue;
      final v = i < coords.length ? coords[i] : 0;
      if (v == 0) return 0;
      if (v == peak) continue;
      if (hasInterm) {
        final start = _f2(r, startAt + 2 * i);
        final end = _f2(r, endAt + 2 * i);
        if (start > peak || peak > end || (start < 0 && end > 0 && peak != 0)) {
          continue;
        }
        if (v < start || v > end) return 0;
        if (v < peak) {
          if (peak != start) {
            scalar = f32(scalar * f32((v - start) / (peak - start)));
          }
        } else {
          if (peak != end) scalar = f32(scalar * f32((end - v) / (end - peak)));
        }
      } else if (v < (peak < 0 ? peak : 0) || v > (peak > 0 ? peak : 0)) {
        return 0;
      } else {
        scalar = f32(scalar * f32(v / peak));
      }
    }
    return scalar;
  }

  /// `decompile_points`; returns the new position or -1.
  int _decompilePoints(int p, int end, List<int> out) {
    out.clear();
    if (p + 1 > end) return -1;
    var count = r.u8(p++);
    if ((count & 0x80) != 0) {
      if (p + 1 > end) return -1;
      count = ((count & 0x7F) << 8) | r.u8(p++);
    }
    var n = 0;
    var i = 0;
    while (i < count) {
      if (p + 1 > end) return -1;
      final control = r.u8(p++);
      final run = (control & 0x7F) + 1;
      final stop = i + run;
      if (stop > count) return -1;
      if ((control & 0x80) != 0) {
        if (p + run * 2 > end) return -1;
        for (; i < stop; i++) {
          n += r.u16(p);
          out.add(n);
          p += 2;
        }
      } else {
        if (p + run > end) return -1;
        for (; i < stop; i++) {
          n += r.u8(p++);
          out.add(n);
        }
      }
    }
    return p;
  }

  /// `TupleValues::decompile` into [values] (length [count], from [start]);
  /// returns the new position or -1.
  int _decompileDeltas(
    int p,
    int end,
    Float64List values,
    int count,
    int start,
  ) {
    var i = 0;
    while (i < count) {
      if (p >= end) return -1;
      final control = r.u8(p++);
      final run = (control & 0x3F) + 1;
      final stop = i + run;
      if (stop > count) return -1;
      final skip = i < start ? (start - i < run ? start - i : run) : 0;
      i += skip;
      switch (control & 0xC0) {
        case 0x80: // zeros
          for (; i < stop; i++) {
            values[i] = 0;
          }
        case 0x40: // words
          if (end - p < run * 2) return -1;
          p += skip * 2;
          for (; i < stop; i++) {
            values[i] = r.i16(p).toDouble();
            p += 2;
          }
        case 0xC0: // longs
          if (end - p < run * 4) return -1;
          p += skip * 4;
          for (; i < stop; i++) {
            values[i] = r.i32(p).toDouble();
            p += 4;
          }
        default: // bytes
          if (end - p < run) return -1;
          p += skip;
          for (; i < stop; i++) {
            values[i] = r.i8(p++).toDouble();
          }
      }
    }
    return p;
  }

  /// `decompile_deltas_add_to_points`; returns the new position or -1.
  int _addDeltasToPoints(
    int p,
    int end,
    _Points pts,
    int base,
    int count,
    double scalar,
    int start,
    bool isX,
  ) {
    var i = 0;
    final arr = isX ? pts.x : pts.y;
    while (i < count) {
      if (p + 1 > end) return -1;
      final control = r.u8(p++);
      final run = (control & 0x3F) + 1;
      final stop = i + run;
      if (stop > count) return -1;
      final skip = i < start ? (start - i < run ? start - i : run) : 0;
      i += skip;
      switch (control & 0xC0) {
        case 0x80:
          i = stop;
        case 0x40:
          if (p + run * 2 > end) return -1;
          p += skip * 2;
          for (; i < stop; i++) {
            arr[base + i] = f32(arr[base + i] + f32(r.i16(p) * scalar));
            p += 2;
          }
        case 0xC0:
          if (p + run * 4 > end) return -1;
          p += skip * 4;
          for (; i < stop; i++) {
            arr[base + i] = f32(arr[base + i] + f32(r.i32(p) * scalar));
            p += 4;
          }
        default:
          if (p + run > end) return -1;
          p += skip;
          for (; i < stop; i++) {
            arr[base + i] = f32(arr[base + i] + f32(r.i8(p++) * scalar));
          }
      }
    }
    return p;
  }

  static int _cap(int have, int n) {
    var cap = have;
    while (cap < n) {
      cap *= 2;
    }
    return cap;
  }

  /// Sizes the per-point buffers (deltas, flags, original points).
  void _ensurePoints(int n) {
    if (_dx.length >= n) return;
    final cap = _cap(_dx.length, n);
    _dx = Float64List(cap);
    _dy = Float64List(cap);
    _dflag = Uint8List(cap);
    _ox = Float64List(cap);
    _oy = Float64List(cap);
  }

  /// Sizes the decoded delta buffers.
  void _ensureDeltas(int n) {
    if (_xDeltas.length >= n) return;
    final cap = _cap(_xDeltas.length, n);
    _xDeltas = Float64List(cap);
    _yDeltas = Float64List(cap);
  }

  static int _next(int i, int start, int end) => i >= end ? start : i + 1;

  static double _infer(
    Float64List pts,
    Float64List deltas,
    int target,
    int prev,
    int next,
  ) {
    final t = pts[target], p = pts[prev], n = pts[next];
    final pd = deltas[prev], nd = deltas[next];
    if (p == n) return pd == nd ? pd : 0;
    if (t <= (p < n ? p : n)) return p < n ? pd : nd;
    if (t >= (p > n ? p : n)) return p > n ? pd : nd;
    final ratio = f32(f32(t - p) / f32(n - p));
    // Contracted to a fused multiply-add by the compiler.
    return f32(pd + ratio * f32(nd - pd));
  }

  /// `apply_deltas_to_points` for points `[base, base + count)` of [pts].
  bool apply(
    int glyph,
    List<int> coords,
    _Points pts,
    int base,
    bool phantomOnly,
  ) {
    if (glyph >= glyphCount) return true;
    try {
      return _apply(glyph, coords, pts, base, phantomOnly);
    } on FontFormatException {
      return false;
    }
  }

  bool _apply(
    int glyph,
    List<int> coords,
    _Points pts,
    int base,
    bool phantomOnly,
  ) {
    final range = _glyphData(glyph);
    if (range == null) return true;
    final (vs, ve) = range;
    final tupleVarCount = r.u16(vs);
    if ((tupleVarCount & 0x0FFF) == 0) return true;
    final dataBase = vs + r.u16(vs + 2);
    var dataOffset = 0;
    final shared = _sharedIndices..clear();
    if ((tupleVarCount & 0x8000) != 0) {
      final p = _decompilePoints(dataBase, ve, shared);
      if (p < 0) return true; // get_tuple_iterator failed: not applied.
      dataOffset = p - dataBase;
    }
    var tuplesLeft = tupleVarCount & 0x0FFF;
    var header = vs + 4;
    final n2 = axisCount * 2;
    int tupleSize(int h) {
      final ti = r.u16(h + 2);
      return 4 +
          (((ti & 0x8000) != 0 ? 1 : 0) + ((ti & 0x4000) != 0 ? 2 : 0)) * n2;
    }

    bool valid(int h) =>
        tuplesLeft > 0 && h + 4 <= ve && h + tupleSize(h) <= ve;
    if (!valid(header)) return true;

    final count = pts.length - base;
    _ensurePoints(count);
    var anyPrivatePoints = false;
    var privateChecked = false;
    var haveOrig = false;
    var haveDeltas = false;
    var flush = false;
    final dx = _dx, dy = _dy, df = _dflag;
    final px = pts.x, py = pts.y;

    void clearDeltas() {
      final from = phantomOnly ? count - 4 : 0;
      for (var i = from; i < count; i++) {
        dx[i] = 0;
        dy[i] = 0;
        df[i] = 0;
      }
    }

    do {
      final ti = r.u16(header + 2);
      final dataSize = r.u16(header);
      final size = tupleSize(header);
      final scalar = _scalar(ti, header, coords);
      if (scalar != 0) {
        if (!privateChecked) {
          var h = header;
          var left = tuplesLeft;
          while (true) {
            if ((r.u16(h + 2) & 0x2000) != 0) {
              anyPrivatePoints = true;
              break;
            }
            final next = h + tupleSize(h);
            left--;
            if (!(left > 0 && next + 4 <= ve && next + tupleSize(next) <= ve)) {
              break;
            }
            h = next;
          }
          privateChecked = true;
        }
        var p = dataBase + dataOffset;
        final end = p + dataSize;
        if (p < vs || end > ve) return false;
        if (!haveDeltas) {
          clearDeltas();
          haveDeltas = true;
        }
        final hasPrivate = (ti & 0x2000) != 0;
        if (hasPrivate) {
          p = _decompilePoints(p, end, _privateIndices);
          if (p < 0) return false;
        }
        final indices = hasPrivate ? _privateIndices : shared;
        final applyToAll = indices.isEmpty;
        final numDeltas = applyToAll ? count : indices.length;
        final startDeltas = applyToAll && phantomOnly && numDeltas >= 4
            ? numDeltas - 4
            : 0;
        if (applyToAll && !anyPrivatePoints) {
          p = _addDeltasToPoints(
            p,
            end,
            pts,
            base,
            count,
            scalar,
            startDeltas,
            true,
          );
          if (p < 0) return false;
          p = _addDeltasToPoints(
            p,
            end,
            pts,
            base,
            count,
            scalar,
            startDeltas,
            false,
          );
          if (p < 0) return false;
        } else {
          _ensureDeltas(numDeltas);
          final xd = _xDeltas, yd = _yDeltas;
          p = _decompileDeltas(p, end, xd, numDeltas, startDeltas);
          if (p < 0) return false;
          p = _decompileDeltas(p, end, yd, numDeltas, startDeltas);
          if (p < 0) return false;
          if (!applyToAll) {
            if (!haveOrig && !phantomOnly) {
              for (var i = 0; i < count; i++) {
                _ox[i] = px[base + i];
                _oy[i] = py[base + i];
              }
              haveOrig = true;
            }
            if (flush) {
              for (var i = phantomOnly ? count - 4 : 0; i < count; i++) {
                px[base + i] = f32(px[base + i] + dx[i]);
                py[base + i] = f32(py[base + i] + dy[i]);
              }
            }
            clearDeltas();
          }
          if (applyToAll) {
            for (var i = phantomOnly ? count - 4 : 0; i < count; i++) {
              dx[i] = f32(dx[i] + (scalar != 1 ? f32(xd[i] * scalar) : xd[i]));
              dy[i] = f32(dy[i] + (scalar != 1 ? f32(yd[i] * scalar) : yd[i]));
            }
          } else {
            for (var i = 0; i < numDeltas; i++) {
              final pt = indices[i];
              if (pt >= count) continue;
              if (phantomOnly && pt < count - 4) continue;
              df[pt] = 1;
              dx[pt] = f32(
                dx[pt] + (scalar != 1 ? f32(xd[i] * scalar) : xd[i]),
              );
              dy[pt] = f32(
                dy[pt] + (scalar != 1 ? f32(yd[i] * scalar) : yd[i]),
              );
            }
          }
          if (!applyToAll && !phantomOnly) _inferDeltas(pts, base, count);
          flush = true;
        }
      }
      dataOffset += dataSize;
      header += size;
      tuplesLeft--;
    } while (valid(header));

    if (flush) {
      for (var i = phantomOnly ? count - 4 : 0; i < count; i++) {
        px[base + i] = f32(px[base + i] + dx[i]);
        py[base + i] = f32(py[base + i] + dy[i]);
      }
    }
    return true;
  }

  /// Infers deltas for unreferenced points (IUP).
  void _inferDeltas(_Points pts, int base, int count) {
    final dx = _dx, dy = _dy, df = _dflag;
    final ends = pts.end;
    var startPoint = 0, endPoint = 0;
    while (true) {
      while (endPoint < count && ends[base + endPoint] == 0) {
        endPoint++;
      }
      if (endPoint == count) break;
      var unref = 0;
      for (var i = startPoint; i < endPoint + 1; i++) {
        unref += df[i];
      }
      unref = (endPoint - startPoint + 1) - unref;
      var j = startPoint;
      if (!(unref == 0 || unref > endPoint - startPoint)) {
        outer:
        for (;;) {
          int prev, next, i;
          for (;;) {
            i = j;
            j = _next(i, startPoint, endPoint);
            if (df[i] != 0 && df[j] == 0) break;
          }
          prev = j = i;
          for (;;) {
            i = j;
            j = _next(i, startPoint, endPoint);
            if (df[i] == 0 && df[j] != 0) break;
          }
          next = j;
          i = prev;
          for (;;) {
            i = _next(i, startPoint, endPoint);
            if (i == next) break;
            dx[i] = _infer(_ox, dx, i, prev, next);
            dy[i] = _infer(_oy, dy, i, prev, next);
            if (--unref == 0) break outer;
          }
        }
      }
      startPoint = endPoint = endPoint + 1;
    }
  }
}

/// TrueType outlines (`glyf`/`loca`), used for glyph extents and, with
/// `gvar`, for variable advances, origins and extents (phantom points).
final class Glyf {
  Glyf(this._glyf, this._loca, this._locFormat, int numGlyphs, FontReader? gvar)
    : _numGlyphs = _computeNumGlyphs(_loca, _locFormat, numGlyphs),
      _gvar = _Gvar.parse(gvar, numGlyphs);

  static int _computeNumGlyphs(FontReader loca, int fmt, int numGlyphs) {
    final entries = fmt == 0 ? loca.length ~/ 2 : loca.length ~/ 4;
    final n = entries > 0 ? entries - 1 : 0;
    return n < numGlyphs ? n : numGlyphs;
  }

  final FontReader _glyf;
  final FontReader _loca;
  final int _locFormat;
  final int _numGlyphs;
  final _Gvar? _gvar;

  /// Whether a usable `gvar` table is present.
  bool get hasGvar => _gvar != null;

  // Scratch.
  final _Points _all = _Points();
  final _Points _comp = _Points();
  final _Decycler _decycler = _Decycler();
  int _edgeCount = 0;

  /// Byte range of glyph [gid] in `glyf`, or null if empty/invalid.
  (int, int)? _range(int gid) {
    if (gid >= _numGlyphs) return null;
    int s, e;
    if (_locFormat == 0) {
      s = _loca.u16(2 * gid) * 2;
      e = _loca.u16(2 * gid + 2) * 2;
    } else {
      s = _loca.u32(4 * gid);
      e = _loca.u32(4 * gid + 4);
    }
    if (s > e || e > _glyf.length) return null;
    if (e - s < 10) return null;
    return (s, e);
  }

  /// Unscaled extents as HB computes them before `scale_glyph_extents`
  /// (x_bearing, y_bearing, width, height), or null if not available.
  GlyphExtents? extents(int gid, List<int> coords, OtFont font) {
    if (gid >= _numGlyphs) return null;
    try {
      final r = _range(gid);
      if (r == null) return GlyphExtents(0, 0, 0, 0);
      final o = r.$1;
      if (_glyf.i16(o) == 0) return GlyphExtents(0, 0, 0, 0);
      final xMin = _glyf.i16(o + 2);
      final yMin = _glyf.i16(o + 4);
      final xMax = _glyf.i16(o + 6);
      final yMax = _glyf.i16(o + 8);
      final lsb = font.leadingBearingWithoutVar(gid, false);
      return GlyphExtents(
        lsb,
        yMin > yMax ? yMin : yMax,
        (xMin > xMax ? xMin : xMax) - (xMin < xMax ? xMin : xMax),
        (yMin < yMax ? yMin : yMax) - (yMin > yMax ? yMin : yMax),
      );
    } on FontFormatException {
      return null;
    }
  }

  /// Float bounds (minX, minY, maxX, maxY) of the outline at nonzero
  /// [coords] (`get_extents_at` with `points_aggregator_t`); all zeros when
  /// empty; null on failure.
  (double, double, double, double)? boundsWithVar(
    int gid,
    List<int> coords,
    OtFont font,
  ) {
    if (gid >= _numGlyphs) return null;
    if (!_loadPoints(gid, false, coords, font)) return null;
    final all = _all;
    final count = all.length - _phantomCount;
    var minX = double.maxFinite, minY = double.maxFinite;
    var maxX = -double.maxFinite, maxY = -double.maxFinite;
    for (var i = 0; i < count; i++) {
      final x = all.x[i], y = all.y[i];
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
    if (minX >= maxX || minY >= maxY) return (0, 0, 0, 0);
    return (minX, minY, maxX, maxY);
  }

  /// `get_advance_with_var_unscaled` from the phantom points at [coords].
  int advanceWithVar(int gid, List<int> coords, bool vertical, OtFont font) {
    if (gid >= _numGlyphs) return 0;
    final nonzero = coords.any((c) => c != 0) ? coords : const <int>[];
    if (!_loadPoints(gid, true, nonzero, font)) {
      final upem = font.unitsPerEm;
      return vertical ? upem : upem ~/ 2;
    }
    final b = _all.length - _phantomCount;
    final result = vertical
        ? f32(_all.y[b + _phantomTop] - _all.y[b + _phantomBottom])
        : f32(_all.x[b + _phantomRight] - _all.x[b + _phantomLeft]);
    final v = roundf(result);
    return v < 0 ? 0 : (v > 0x7FFFFFFF ? 0x7FFFFFFF : v);
  }

  /// `get_v_origin_with_var_unscaled`: the top phantom point.
  double vOriginWithVar(int gid, List<int> coords, OtFont font) {
    if (gid >= _numGlyphs) return 0;
    final nonzero = coords.any((c) => c != 0) ? coords : const <int>[];
    if (!_loadPoints(gid, true, nonzero, font)) {
      return font.unitsPerEm.toDouble();
    }
    return _all.y[_all.length - _phantomCount + _phantomTop];
  }

  // ---- Points ----------------------------------------------------------------

  bool _loadPoints(int gid, bool phantomOnly, List<int> coords, OtFont font) {
    _all.length = 0;
    _comp.length = 0;
    _edgeCount = 0;
    try {
      return _getPoints(gid, phantomOnly, coords, font, 0);
    } on FontFormatException {
      return false;
    }
  }

  /// `Glyph::get_points` (shift_points_hori and use_my_metrics true).
  bool _getPoints(
    int gid,
    bool phantomOnly,
    List<int> coords,
    OtFont font,
    int depth,
  ) {
    if (depth > _maxNestingLevel) return false;
    if (_edgeCount > _maxGraphEdgeCount) return false;
    _edgeCount++;

    final range = _range(gid);
    final g = _glyf;
    var type = 0; // 0 empty, 1 simple, 2 composite
    var xMin = 0, yMax = 0, numContours = 0, start = 0, end = 0;
    if (range != null) {
      (start, end) = range;
      numContours = g.i16(start);
      xMin = g.i16(start + 2);
      yMax = g.i16(start + 8);
      type = numContours > 0 ? 1 : (numContours <= -1 ? 2 : 0);
    }
    final all = _all;
    final points = type == 1 ? all : _comp;
    final oldLength = points.length;

    if (type == 1) {
      if (!_simplePoints(start, end, numContours, phantomOnly)) return false;
    } else if (type == 2) {
      var p = start + 10;
      while (true) {
        if (p + 4 > end) break;
        final flags = g.u16(p);
        final size = _componentSize(flags);
        if (p + size > end) break;
        final (tx, ty) = _componentOffset(p, flags);
        points.push(tx.toDouble(), ty.toDouble(), 0, true);
        if ((flags & _moreComponents) == 0) break;
        p += size;
      }
    }

    // Phantom points.
    final lsb = font.leadingBearingWithoutVar(gid, false);
    final hDelta = xMin - lsb;
    final tsb = font.leadingBearingWithoutVar(gid, true);
    final vOrig = yMax + tsb;
    final hAdv = font.advanceWithoutVar(gid, false);
    final vAdv = font.advanceWithoutVar(gid, true);
    final ph = points.length;
    points.push(hDelta.toDouble(), 0, 0, false);
    points.push((hAdv + hDelta).toDouble(), 0, 0, false);
    points.push(0, vOrig.toDouble(), 0, false);
    points.push(0, (vOrig - vAdv).toDouble(), 0, false);

    final gv = _gvar;
    if (gv != null && coords.isNotEmpty) {
      if (!gv.apply(gid, coords, points, oldLength, phantomOnly && type == 1)) {
        points.resize(oldLength);
        return false;
      }
    }

    double shift;
    if (type == 1) {
      shift = all.x[ph + _phantomLeft];
    } else if (type == 2) {
      final startPoint = all.length;
      final node = _decycler.enter();
      try {
        // Phantoms of this composite: the last four of `points`.
        var metricsItem = -1;
        if (phantomOnly) {
          var q = start + 10;
          while (q + 4 <= end) {
            final flags = g.u16(q);
            final size = _componentSize(flags);
            if (q + size > end) break;
            if ((flags & _useMyMetrics) != 0 &&
                _decycler.visit(node, g.u16(q + 2))) {
              metricsItem = q;
            }
            if ((flags & _moreComponents) == 0) break;
            q += size;
          }
        }
        var compIndex = 0;
        var q = start + 10;
        while (q + 4 <= end) {
          final flags = g.u16(q);
          final size = _componentSize(flags);
          if (q + size > end) break;
          final itemGid = g.u16(q + 2);
          final more = (flags & _moreComponents) != 0;
          if (!_decycler.visit(node, itemGid)) {
            compIndex++;
            if (!more) break;
            q += size;
            continue;
          }
          final copyMetrics =
              (flags & _useMyMetrics) != 0 &&
              (!phantomOnly || q == metricsItem);
          if (phantomOnly && !copyMetrics) {
            compIndex++;
            if (!more) break;
            q += size;
            continue;
          }
          final oldCount = all.length;
          if (!_getPoints(itemGid, phantomOnly, coords, font, depth + 1)) {
            points.resize(oldLength);
            return false;
          }
          final phantoms = points.length - _phantomCount;
          final compLen = all.length - oldCount;
          if (copyMetrics) {
            for (var k = 0; k < _phantomCount; k++) {
              points.x[phantoms + k] = all.x[all.length - _phantomCount + k];
              points.y[phantoms + k] = all.y[all.length - _phantomCount + k];
            }
          }
          if (!phantomOnly) {
            _transformComponent(
              q,
              flags,
              all,
              oldCount,
              compLen,
              points.x[oldLength + compIndex],
              points.y[oldLength + compIndex],
            );
          }
          if ((flags & _argsAreXyValues) == 0 && !phantomOnly) {
            final ap = q + 4;
            int p1, p2;
            if ((flags & _argsAreWords) != 0) {
              p1 = g.u16(ap);
              p2 = g.u16(ap + 2);
            } else {
              p1 = g.u8(ap);
              p2 = g.u8(ap + 1);
            }
            if (p1 < all.length - startPoint && p2 < compLen) {
              final dX = f32(all.x[startPoint + p1] - all.x[oldCount + p2]);
              final dY = f32(all.y[startPoint + p1] - all.y[oldCount + p2]);
              _translate(all, oldCount, compLen, dX, dY);
            }
          }
          all.length = phantomOnly ? oldCount : all.length - _phantomCount;
          if (all.length > _maxPoints) {
            points.resize(oldLength);
            return false;
          }
          compIndex++;
          if (!more) break;
          q += size;
        }
        final phantoms = points.length - _phantomCount;
        all.copyFrom(points, phantoms, _phantomCount);
        shift = points.x[phantoms + _phantomLeft];
        points.resize(oldLength);
      } finally {
        _decycler.leave();
      }
    } else {
      all.copyFrom(points, ph, _phantomCount);
      shift = points.x[ph + _phantomLeft];
      points.resize(oldLength);
    }

    if (depth == 0 && shift != 0) {
      final from = phantomOnly && all.length >= _phantomCount
          ? all.length - _phantomCount
          : 0;
      for (var i = from; i < all.length; i++) {
        all.x[i] = f32(all.x[i] - shift);
      }
    }
    return true;
  }

  static int _componentSize(int flags) {
    var size = 4;
    size += (flags & _argsAreWords) != 0 ? 4 : 2;
    if ((flags & _haveScale) != 0) {
      size += 2;
    } else if ((flags & _haveXyScale) != 0) {
      size += 4;
    } else if ((flags & _haveTwoByTwo) != 0) {
      size += 8;
    }
    return size;
  }

  (int, int) _componentOffset(int p, int flags) {
    final g = _glyf;
    int tx, ty;
    if ((flags & _argsAreWords) != 0) {
      tx = g.i16(p + 4);
      ty = g.i16(p + 6);
    } else {
      tx = g.i8(p + 4);
      ty = g.i8(p + 5);
    }
    if ((flags & _argsAreXyValues) == 0) return (0, 0);
    return (tx, ty);
  }

  /// `CompositeGlyphRecord::transform_points`.
  void _transformComponent(
    int p,
    int flags,
    _Points pts,
    int from,
    int count,
    double tx,
    double ty,
  ) {
    final g = _glyf;
    var m0 = 1.0, m1 = 0.0, m2 = 0.0, m3 = 1.0;
    final s = p + 4 + ((flags & _argsAreWords) != 0 ? 4 : 2);
    if ((flags & _haveScale) != 0) {
      m0 = m3 = g.f2dot14(s);
    } else if ((flags & _haveXyScale) != 0) {
      m0 = g.f2dot14(s);
      m3 = g.f2dot14(s + 2);
    } else if ((flags & _haveTwoByTwo) != 0) {
      m0 = g.f2dot14(s);
      m1 = g.f2dot14(s + 2);
      m2 = g.f2dot14(s + 4);
      m3 = g.f2dot14(s + 6);
    }
    final scaled = (flags & (_scaledOffset | _unscaledOffset)) == _scaledOffset;
    if (scaled) {
      _translate(pts, from, count, tx, ty);
      _transform(pts, from, count, m0, m1, m2, m3);
    } else {
      _transform(pts, from, count, m0, m1, m2, m3);
      _translate(pts, from, count, tx, ty);
    }
  }

  static void _transform(
    _Points pts,
    int from,
    int count,
    double m0,
    double m1,
    double m2,
    double m3,
  ) {
    if (m0 == 1 && m1 == 0 && m2 == 0 && m3 == 1) return;
    for (var i = from; i < from + count; i++) {
      final x = pts.x[i], y = pts.y[i];
      pts.x[i] = f32(x * m0 + y * m2);
      pts.y[i] = f32(x * m1 + y * m3);
    }
  }

  static void _translate(
    _Points pts,
    int from,
    int count,
    double tx,
    double ty,
  ) {
    if (tx != 0) {
      for (var i = from; i < from + count; i++) {
        pts.x[i] = f32(pts.x[i] + tx);
      }
    }
    if (ty != 0) {
      for (var i = from; i < from + count; i++) {
        pts.y[i] = f32(pts.y[i] + ty);
      }
    }
  }

  /// `SimpleGlyph::get_contour_points` into [_all].
  bool _simplePoints(int start, int end, int numContours, bool phantomOnly) {
    final g = _glyf;
    final endPts = start + 10;
    if (endPts + 2 * numContours + 2 > end) return false;
    final numPoints = g.u16(endPts + 2 * (numContours - 1)) + 1;
    if (numPoints < numContours) return false;
    final all = _all;
    final base = all.length;
    all.resize(base + numPoints);
    if (phantomOnly) return true;
    for (var i = 0; i < numContours; i++) {
      final e = g.u16(endPts + 2 * i);
      if (e < numPoints) all.end[base + e] = 1;
    }
    var p = endPts + 2 * numContours + 2 + g.u16(endPts + 2 * numContours);
    if (p >= end) return false;
    // Flags.
    for (var i = 0; i < numPoints;) {
      if (p + 1 > end) return false;
      final flag = g.u8(p++) & ~_flagCubic;
      all.flag[base + i++] = flag;
      if ((flag & _flagRepeat) != 0) {
        if (p + 1 > end) return false;
        final repeat = g.u8(p++);
        final stop = i + repeat < numPoints ? i + repeat : numPoints;
        for (; i < stop; i++) {
          all.flag[base + i] = flag;
        }
      }
    }
    // Coordinates.
    for (var axis = 0; axis < 2; axis++) {
      final shortFlag = axis == 0 ? _flagXShort : _flagYShort;
      final sameFlag = axis == 0 ? _flagXSame : _flagYSame;
      final arr = axis == 0 ? all.x : all.y;
      var v = 0;
      for (var i = 0; i < numPoints; i++) {
        final flag = all.flag[base + i];
        if ((flag & shortFlag) != 0) {
          if (p + 1 > end) return false;
          final d = g.u8(p++);
          v += (flag & sameFlag) != 0 ? d : -d;
        } else if ((flag & sameFlag) == 0) {
          if (p + 2 > end) return false;
          v += g.i16(p);
          p += 2;
        }
        arr[base + i] = v.toDouble();
      }
    }
    return true;
  }
}
