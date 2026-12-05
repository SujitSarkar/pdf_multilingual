// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-layout-common.hh, hb-set-digest.hh,
// OT/Layout/Common/Coverage*.hh, hb-ot-var-hvar-table.hh), Old MIT License;
// see THIRD_PARTY_NOTICES.md.

/// Shared OpenType layout structures: Coverage, ClassDef, Device,
/// ItemVariationStore, DeltaSetIndexMap, FeatureVariations and the set
/// digest used to skip lookups quickly.
library;

import 'dart:typed_data';

import 'reader.dart';

/// Returned by [Coverage.get] for glyphs that are not covered.
const int notCovered = -1;

final Float32List _f32 = Float32List(1);

/// Rounds [v] to IEEE single precision, emulating C `float` arithmetic.
double f32(double v) {
  _f32[0] = v;
  return _f32[0];
}

/// HarfBuzz `roundf` (`_hb_roundf`: `floor (x + .5)`, i.e. halves round
/// towards +infinity).
int roundf(double v) => v.isFinite ? (v + 0.5).floor() : 0;

// ---------------------------------------------------------------------------
// Set digest (hb_set_digest_t). A conservative glyph-set filter made of three
// bit patterns. Uses 32-bit masks so that it is exact on the web too.

final class SetDigest {
  int _m4 = 0;
  int _m0 = 0;
  int _m9 = 0;

  void clear() {
    _m4 = 0;
    _m0 = 0;
    _m9 = 0;
  }

  void setFull() {
    _m4 = 0xFFFFFFFF;
    _m0 = 0xFFFFFFFF;
    _m9 = 0xFFFFFFFF;
  }

  void add(int g) {
    _m4 |= 1 << ((g >> 4) & 31);
    _m0 |= 1 << (g & 31);
    _m9 |= 1 << ((g >> 9) & 31);
  }

  static int _addRange(int mask, int a, int b, int shift) {
    if (mask == 0xFFFFFFFF) return mask;
    if ((b >> shift) - (a >> shift) >= 31) return 0xFFFFFFFF;
    final ma = 1 << ((a >> shift) & 31);
    final mb = 1 << ((b >> shift) & 31);
    return (mask | (mb + (mb - ma) - (mb < ma ? 1 : 0))) & 0xFFFFFFFF;
  }

  void addRange(int a, int b) {
    _m4 = _addRange(_m4, a, b, 4);
    _m0 = _addRange(_m0, a, b, 0);
    _m9 = _addRange(_m9, a, b, 9);
  }

  void union(SetDigest o) {
    _m4 |= o._m4;
    _m0 |= o._m0;
    _m9 |= o._m9;
  }

  bool mayHave(int g) =>
      (_m4 & (1 << ((g >> 4) & 31))) != 0 &&
      (_m0 & (1 << (g & 31))) != 0 &&
      (_m9 & (1 << ((g >> 9) & 31))) != 0;

  bool mayHaveDigest(SetDigest o) =>
      (_m4 & o._m4) != 0 && (_m0 & o._m0) != 0 && (_m9 & o._m9) != 0;
}

// ---------------------------------------------------------------------------
// Coverage

/// An OpenType Coverage table (formats 1 and 2). Unknown formats and null
/// offsets give an empty coverage.
final class Coverage {
  Coverage._(this._format, this._glyphs, this._starts, this._ends, this._index);

  /// The empty (Null) coverage.
  static final Coverage empty = Coverage._(
    0,
    Uint16List(0),
    Uint16List(0),
    Uint16List(0),
    Uint16List(0),
  );

  /// Parses a coverage table at [offset] in [r]. A zero offset (when
  /// [nullable]) or malformed data gives [empty].
  static Coverage parse(FontReader r, int offset, {bool nullable = true}) {
    if (nullable && offset == 0) return empty;
    try {
      final format = r.u16(offset);
      switch (format) {
        case 1:
          final n = r.u16(offset + 2);
          if (!r.inRange(offset + 4, n * 2)) return empty;
          final g = Uint16List(n);
          for (var i = 0; i < n; i++) {
            g[i] = r.u16(offset + 4 + 2 * i);
          }
          return Coverage._(1, g, Uint16List(0), Uint16List(0), Uint16List(0));
        case 2:
          final n = r.u16(offset + 2);
          if (!r.inRange(offset + 4, n * 6)) return empty;
          final s = Uint16List(n), e = Uint16List(n), idx = Uint16List(n);
          for (var i = 0; i < n; i++) {
            final o = offset + 4 + 6 * i;
            s[i] = r.u16(o);
            e[i] = r.u16(o + 2);
            idx[i] = r.u16(o + 4);
          }
          return Coverage._(2, Uint16List(0), s, e, idx);
        default:
          return Coverage._(
            0,
            Uint16List(0),
            Uint16List(0),
            Uint16List(0),
            Uint16List(0),
          );
      }
    } on FontFormatException {
      return empty;
    }
  }

  final int _format;
  final Uint16List _glyphs;
  final Uint16List _starts;
  final Uint16List _ends;
  final Uint16List _index;

  /// Coverage index of [g], or [notCovered].
  int get(int g) {
    if (_format == 1) {
      final a = _glyphs;
      var lo = 0, hi = a.length - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final v = a[mid];
        if (g < v) {
          hi = mid - 1;
        } else if (g > v) {
          lo = mid + 1;
        } else {
          return mid;
        }
      }
      return notCovered;
    } else if (_format == 2) {
      final s = _starts, e = _ends;
      var lo = 0, hi = s.length - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (g < s[mid]) {
          hi = mid - 1;
        } else if (g > e[mid]) {
          lo = mid + 1;
        } else {
          // range.first <= range.last always holds for a found range.
          return _index[mid] + (g - s[mid]);
        }
      }
      return notCovered;
    }
    return notCovered;
  }

  /// Adds all covered glyphs to [d].
  void collect(SetDigest d) {
    if (_format == 1) {
      for (final g in _glyphs) {
        d.add(g);
      }
    } else if (_format == 2) {
      for (var i = 0; i < _starts.length; i++) {
        if (_starts[i] <= _ends[i]) d.addRange(_starts[i], _ends[i]);
      }
    }
  }

  /// Iterates all (glyph, index) pairs.
  void forEach(void Function(int glyph, int index) f) {
    if (_format == 1) {
      for (var i = 0; i < _glyphs.length; i++) {
        f(_glyphs[i], i);
      }
    } else if (_format == 2) {
      for (var i = 0; i < _starts.length; i++) {
        for (var g = _starts[i]; g <= _ends[i]; g++) {
          f(g, _index[i] + g - _starts[i]);
        }
      }
    }
  }
}

// ---------------------------------------------------------------------------
// ClassDef

/// An OpenType ClassDef table (formats 1 and 2).
final class ClassDef {
  ClassDef._(this._format, this._start, this._values, this._starts, this._ends);

  static final ClassDef empty = ClassDef._(
    0,
    0,
    Uint16List(0),
    Uint16List(0),
    Uint16List(0),
  );

  static ClassDef parse(FontReader r, int offset) {
    if (offset == 0) return empty;
    try {
      final format = r.u16(offset);
      switch (format) {
        case 1:
          final start = r.u16(offset + 2);
          final n = r.u16(offset + 4);
          if (!r.inRange(offset + 6, n * 2)) return empty;
          final v = Uint16List(n);
          for (var i = 0; i < n; i++) {
            v[i] = r.u16(offset + 6 + 2 * i);
          }
          return ClassDef._(1, start, v, Uint16List(0), Uint16List(0));
        case 2:
          final n = r.u16(offset + 2);
          if (!r.inRange(offset + 4, n * 6)) return empty;
          final s = Uint16List(n), e = Uint16List(n), v = Uint16List(n);
          for (var i = 0; i < n; i++) {
            final o = offset + 4 + 6 * i;
            s[i] = r.u16(o);
            e[i] = r.u16(o + 2);
            v[i] = r.u16(o + 4);
          }
          return ClassDef._(2, 0, v, s, e);
        default:
          return empty;
      }
    } on FontFormatException {
      return empty;
    }
  }

  final int _format;
  final int _start;
  final Uint16List _values;
  final Uint16List _starts;
  final Uint16List _ends;

  bool get isEmpty => _format == 0;

  int get(int g) {
    if (_format == 1) {
      final i = (g - _start) & 0xFFFFFFFF;
      return i < _values.length ? _values[i] : 0;
    } else if (_format == 2) {
      final s = _starts, e = _ends;
      var lo = 0, hi = s.length - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (g < s[mid]) {
          hi = mid - 1;
        } else if (g > e[mid]) {
          lo = mid + 1;
        } else {
          return _values[mid];
        }
      }
      return 0;
    }
    return 0;
  }
}

// ---------------------------------------------------------------------------
// Item variation store

/// ItemVariationStore (format 1) with float32 delta evaluation identical to
/// HarfBuzz.
final class ItemVariationStore {
  ItemVariationStore._(
    this._r,
    this._axisCount,
    this._regionCount,
    this._regionsOff,
    this._dataOffsets,
  );

  static final ItemVariationStore empty = ItemVariationStore._(
    null,
    0,
    0,
    0,
    Int32List(0),
  );

  static ItemVariationStore parse(FontReader r, int offset) {
    if (offset == 0) return empty;
    try {
      if (r.u16(offset) != 1) return empty;
      final regionListOff = r.u32(offset + 2);
      final dataCount = r.u16(offset + 6);
      var axisCount = 0, regionCount = 0, regionsOff = 0;
      if (regionListOff != 0) {
        final ro = offset + regionListOff;
        axisCount = r.u16(ro);
        regionCount = r.u16(ro + 2);
        regionsOff = ro + 4;
        if (!r.inRange(regionsOff, axisCount * regionCount * 6)) {
          // Neutered region list.
          axisCount = 0;
          regionCount = 0;
        }
      }
      final offs = Int32List(dataCount);
      for (var i = 0; i < dataCount; i++) {
        final o = r.u32(offset + 8 + 4 * i);
        offs[i] = o == 0 ? -1 : offset + o;
        if (o != 0 && !_varDataValid(r, offset + o)) offs[i] = -1;
      }
      return ItemVariationStore._(r, axisCount, regionCount, regionsOff, offs);
    } on FontFormatException {
      return empty;
    }
  }

  static bool _varDataValid(FontReader r, int o) {
    try {
      final itemCount = r.u16(o);
      final wc = r.u16(o + 2);
      final regionIndexCount = r.u16(o + 4);
      if (!r.inRange(o + 6, regionIndexCount * 2)) return false;
      final wordCount = wc & 0x7FFF;
      final longWords = (wc & 0x8000) != 0;
      if (wordCount > regionIndexCount) return false;
      final rowSize = (wordCount + regionIndexCount) * (longWords ? 2 : 1);
      return r.inRange(o + 6 + regionIndexCount * 2, itemCount * rowSize);
    } on FontFormatException {
      return false;
    }
  }

  final FontReader? _r;
  final int _axisCount;
  final int _regionCount;
  final int _regionsOff;
  final Int32List _dataOffsets;

  bool get isEmpty => _r == null;

  double _axisEval(int axesOff, int coord) {
    final r = _r!;
    final start = r.i16(axesOff);
    final peak = r.i16(axesOff + 2);
    final end = r.i16(axesOff + 4);
    if (peak == 0 || coord == peak) return 1.0;
    if (coord == 0) return 0.0;
    if (start > peak || peak > end) return 1.0;
    if (start < 0 && end > 0 && peak != 0) return 1.0;
    if (coord <= start || end <= coord) return 0.0;
    if (coord < peak) {
      return f32((coord - start) / (peak - start));
    } else {
      return f32((end - coord) / (end - peak));
    }
  }

  double _regionEval(int regionIndex, List<int> coords) {
    if (regionIndex >= _regionCount) return 0.0;
    var v = 1.0;
    final base = _regionsOff + regionIndex * _axisCount * 6;
    for (var i = 0; i < _axisCount; i++) {
      final coord = i < coords.length ? coords[i] : 0;
      final factor = _axisEval(base + i * 6, coord);
      if (factor == 0.0) return 0.0;
      v = f32(v * factor);
    }
    return v;
  }

  /// `ItemVariationStore::get_region_index_count`: number of region indices
  /// of VarData [major] (0 if absent).
  int regionIndexCount(int major) {
    final r = _r;
    if (r == null || major < 0 || major >= _dataOffsets.length) return 0;
    final o = _dataOffsets[major];
    return o < 0 ? 0 : r.u16(o + 4);
  }

  /// `ItemVariationStore::get_region_scalars`: fills [out] with the scalars
  /// of VarData [major]'s regions at [coords] (zeros past its region count).
  void regionScalars(int major, List<int> coords, List<double> out) {
    final count = regionIndexCount(major);
    final n = count < out.length ? count : out.length;
    if (n > 0) {
      final o = _dataOffsets[major];
      final r = _r!;
      for (var i = 0; i < n; i++) {
        out[i] = _regionEval(r.u16(o + 6 + 2 * i), coords);
      }
    }
    for (var i = n; i < out.length; i++) {
      out[i] = 0.0;
    }
  }

  /// Delta for [varIdx] (outer << 16 | inner) at normalized [coords].
  double getDelta(int varIdx, List<int> coords) {
    final r = _r;
    if (r == null) return 0.0;
    final outer = (varIdx >> 16) & 0xFFFF;
    final inner = varIdx & 0xFFFF;
    if (outer >= _dataOffsets.length) return 0.0;
    final o = _dataOffsets[outer];
    if (o < 0) return 0.0;
    final itemCount = r.u16(o);
    if (inner >= itemCount) return 0.0;
    final wc = r.u16(o + 2);
    final count = r.u16(o + 4);
    final isLong = (wc & 0x8000) != 0;
    final wordCount = wc & 0x7FFF;
    final scount = isLong ? count : wordCount;
    final lcount = isLong ? wordCount : 0;
    final rowSize = (wordCount + count) * (isLong ? 2 : 1);
    final regionIdx = o + 6;
    var p = o + 6 + count * 2 + inner * rowSize;
    var delta = 0.0;
    var i = 0;
    for (; i < lcount; i++) {
      final scalar = _regionEval(r.u16(regionIdx + 2 * i), coords);
      delta = f32(delta + f32(scalar * f32(r.i32(p).toDouble())));
      p += 4;
    }
    for (; i < scount; i++) {
      final scalar = _regionEval(r.u16(regionIdx + 2 * i), coords);
      delta = f32(delta + f32(scalar * r.i16(p)));
      p += 2;
    }
    for (; i < count; i++) {
      final scalar = _regionEval(r.u16(regionIdx + 2 * i), coords);
      delta = f32(delta + f32(scalar * r.i8(p)));
      p += 1;
    }
    return delta;
  }
}

/// DeltaSetIndexMap (formats 0 and 1). A null map passes values through.
final class DeltaSetIndexMap {
  DeltaSetIndexMap._(this._r, this._entryFormat, this._count, this._dataOff);

  static final DeltaSetIndexMap identity = DeltaSetIndexMap._(null, 0, 0, 0);

  static DeltaSetIndexMap parse(FontReader r, int offset) {
    if (offset == 0) return identity;
    try {
      final format = r.u8(offset);
      final entryFormat = r.u8(offset + 1);
      int count, dataOff;
      if (format == 0) {
        count = r.u16(offset + 2);
        dataOff = offset + 4;
      } else if (format == 1) {
        count = r.u32(offset + 2);
        dataOff = offset + 6;
      } else {
        return identity;
      }
      final width = ((entryFormat >> 4) & 3) + 1;
      if (!r.inRange(dataOff, count * width)) return identity;
      return DeltaSetIndexMap._(r, entryFormat, count, dataOff);
    } on FontFormatException {
      return identity;
    }
  }

  final FontReader? _r;
  final int _entryFormat;
  final int _count;
  final int _dataOff;

  bool get isIdentity => _r == null;

  int map(int v) {
    if (_count == 0) return v;
    if (v >= _count) v = _count - 1;
    final w = ((_entryFormat >> 4) & 3) + 1;
    var u = 0;
    var p = _dataOff + w * v;
    for (var k = 0; k < w; k++) {
      u = (u << 8) + _r!.u8(p++);
    }
    final n = (_entryFormat & 0xF) + 1;
    final outer = u >> n;
    final inner = u & ((1 << n) - 1);
    return ((outer << 16) | inner) & 0xFFFFFFFF;
  }
}

// ---------------------------------------------------------------------------
// Device tables

/// Reads a Device / VariationIndex table at [offset] and returns the delta in
/// font units for the given axis. [ppem] and [scale] are used for hinting
/// devices; [coords] for variation devices.
int deviceDelta(
  FontReader r,
  int offset,
  int ppem,
  int scale,
  List<int> coords,
  ItemVariationStore store,
  double Function(double) emScalef,
) {
  if (offset == 0) return 0;
  try {
    final format = r.u16(offset + 4);
    switch (format) {
      case 1:
      case 2:
      case 3:
        final startSize = r.u16(offset);
        final endSize = r.u16(offset + 2);
        if (startSize > endSize) return 0;
        final size = 2 * (4 + ((endSize - startSize) >> (4 - format)));
        if (!r.inRange(offset, size)) return 0;
        if (ppem == 0) return 0;
        if (ppem < startSize || ppem > endSize) return 0;
        final s = ppem - startSize;
        final word = r.u16(offset + 6 + 2 * (s >> (4 - format)));
        final bits =
            word >> (16 - (((s & ((1 << (4 - format)) - 1)) + 1) << format));
        final mask = 0xFFFF >> (16 - (1 << format));
        var delta = bits & mask;
        if (delta >= ((mask + 1) >> 1)) delta -= mask + 1;
        if (delta == 0) return 0;
        return (delta * scale) ~/ ppem;
      case 0x8000:
        final varIdx = r.u32(offset);
        return roundf(emScalef(store.getDelta(varIdx, coords)));
      default:
        return 0;
    }
  } on FontFormatException {
    return 0;
  }
}

// ---------------------------------------------------------------------------
// Feature variations

/// FeatureVariations table of GSUB/GPOS.
final class FeatureVariations {
  FeatureVariations._(this._r, this._offset, this._count);

  static final FeatureVariations empty = FeatureVariations._(null, 0, 0);

  static FeatureVariations parse(FontReader r, int offset) {
    if (offset == 0) return empty;
    try {
      // version (4) + count (4)
      final version = r.u32(offset);
      final count = r.u32(offset + 4);
      if (!r.inRange(offset + 8, count * 8)) return empty;
      final fv = FeatureVariations._(r, offset, count);
      if (version >= 0x00010001) {
        final lo = offset + 8 + count * 8;
        final n = r.u32(lo);
        if (r.inRange(lo + 4, n * 6)) {
          fv._lookupVarCount = n;
          fv._lookupVarRecords = lo + 4;
        }
      }
      return fv;
    } on FontFormatException {
      return empty;
    }
  }

  final FontReader? _r;
  final int _offset;
  final int _count;
  int _lookupVarCount = 0;
  int _lookupVarRecords = 0;

  static const int notFound = 0xFFFFFFFF;

  /// Whether the table has FeatureVariations 1.1 lookup variation records.
  bool get hasLookupVariations => _lookupVarCount > 0;

  /// `FeatureVariations::get_lookup_variations`: when feature [featureIndex]
  /// has a lookup variation record, returns its lookup indices (sorted,
  /// unique) at [coords]; [defaultLookups] are the feature's own lookups
  /// (after substitution). Returns null when there is no record.
  List<int>? lookupVariations(
    int featureIndex,
    List<int> defaultLookups,
    List<int> coords,
    ItemVariationStore store,
  ) {
    final r = _r;
    if (r == null) return null;
    for (var i = 0; i < _lookupVarCount; i++) {
      final rec = _lookupVarRecords + 6 * i;
      if (r.u16(rec) != featureIndex) continue;
      final set = <int>{};
      try {
        final tOff = r.u32(rec + 2);
        if (tOff == 0) return const [];
        final t = _offset + tOff;
        if (r.u16(t) != 1) return const []; // Neutered by sanitize.
        final n = r.u32(t + 6);
        if (!r.inRange(t + 10, n * 8)) return const [];
        if ((r.u16(t + 4) & 1) != 0) set.addAll(defaultLookups);
        for (var k = 0; k < n; k++) {
          final cOff = r.u32(t + 10 + 8 * k);
          if (cOff != 0 && !_evalCondition(r, t + cOff, coords, store, 0)) {
            continue;
          }
          final lOff = r.u32(t + 10 + 8 * k + 4);
          if (lOff == 0) continue;
          final l = t + lOff;
          final m = r.u16(l);
          if (!r.inRange(l + 2, 2 * m)) continue;
          for (var j = 0; j < m; j++) {
            set.add(r.u16(l + 2 + 2 * j));
          }
        }
      } on FontFormatException {
        // Keep what was collected.
      }
      return set.toList()..sort();
    }
    return null;
  }

  /// Index of the first record whose condition set matches [coords], or
  /// [notFound].
  int findIndex(List<int> coords, ItemVariationStore store) {
    final r = _r;
    if (r == null) return notFound;
    for (var i = 0; i < _count; i++) {
      final condSetOff = r.u32(_offset + 8 + i * 8);
      if (_evalConditionSet(
        r,
        condSetOff == 0 ? 0 : _offset + condSetOff,
        condSetOff == 0,
        coords,
        store,
      )) {
        return i;
      }
    }
    return notFound;
  }

  static bool _evalConditionSet(
    FontReader r,
    int o,
    bool isNull,
    List<int> coords,
    ItemVariationStore store,
  ) {
    if (isNull) return true; // Null ConditionSet has no conditions.
    try {
      final n = r.u16(o);
      if (!r.inRange(o + 2, n * 4)) return true; // neutered -> Null
      for (var i = 0; i < n; i++) {
        final co = r.u32(o + 2 + 4 * i);
        if (co == 0) continue; // Null condition: format 0 -> True
        if (!_evalCondition(r, o + co, coords, store, 0)) return false;
      }
      return true;
    } on FontFormatException {
      return true;
    }
  }

  static bool _evalCondition(
    FontReader r,
    int o,
    List<int> coords,
    ItemVariationStore store,
    int depth,
  ) {
    if (depth > 64) return false;
    try {
      switch (r.u16(o)) {
        case 1:
          final axis = r.u16(o + 2);
          final min = r.i16(o + 4);
          final max = r.i16(o + 6);
          final coord = axis < coords.length ? coords[axis] : 0;
          return min <= coord && coord <= max;
        case 2:
          final varIdx = r.u32(o + 4);
          final value =
              r.i16(o + 2) +
              (coords.isEmpty || varIdx == 0xFFFFFFFF
                  ? 0.0
                  : store.getDelta(varIdx, coords));
          return value > 0;
        case 3:
          final n = r.u8(o + 2);
          for (var i = 0; i < n; i++) {
            final co = r.u24(o + 3 + 3 * i);
            if (co == 0) continue;
            if (!_evalCondition(r, o + co, coords, store, depth + 1)) {
              return false;
            }
          }
          return true;
        case 4:
          final n = r.u8(o + 2);
          for (var i = 0; i < n; i++) {
            final co = r.u24(o + 3 + 3 * i);
            if (co == 0 ||
                _evalCondition(r, o + co, coords, store, depth + 1)) {
              return true;
            }
          }
          return false;
        case 5:
          final co = r.u24(o + 2);
          return !(co == 0 ||
              _evalCondition(r, o + co, coords, store, depth + 1));
        default:
          return false;
      }
    } on FontFormatException {
      return false;
    }
  }

  /// Offset (absolute, in the table reader) of the substitute Feature table
  /// for [featureIndex] under record [variationsIndex], or -1.
  int findSubstitute(int variationsIndex, int featureIndex) {
    final r = _r;
    if (r == null || variationsIndex >= _count) return -1;
    try {
      final substOff = r.u32(_offset + 8 + variationsIndex * 8 + 4);
      if (substOff == 0) return -1;
      final so = _offset + substOff;
      final n = r.u16(so + 4);
      for (var i = 0; i < n; i++) {
        final rec = so + 6 + i * 6;
        if (r.u16(rec) == featureIndex) {
          final fo = r.u32(rec + 2);
          return fo == 0 ? -2 : so + fo;
        }
      }
    } on FontFormatException {
      return -1;
    }
    return -1;
  }
}
