// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-cff1-table.hh, hb-ot-cff1-table.cc, hb-ot-cff2-table.hh, hb-ot-cff2-table.cc, hb-ot-cff-common.hh, hb-cff-interp-common.hh, hb-cff-interp-cs-common.hh, hb-cff-interp-dict-common.hh, hb-cff1-interp-cs.hh, hb-cff2-interp-cs.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'cff_tables.dart';
import 'layout_common.dart';
import 'reader.dart';

/// A CFF INDEX: element `i` spans `[start(i), end(i))` in table bytes.
final class _Index {
  _Index(this.count, this.offSize, this.offsetsAt, this.dataBase, this.size);

  static final _Index empty = _Index(0, 0, 0, 0, 0);

  /// Parses the INDEX at [o] (CFF2 INDEX counts are 32-bit).
  static _Index parse(Uint8List b, int o, bool cff2) {
    final hdr = cff2 ? 4 : 2;
    if (o < 0 || o + hdr > b.length) throw FontFormatException('CFF INDEX');
    final count = cff2
        ? (b[o] << 24 | b[o + 1] << 16 | b[o + 2] << 8 | b[o + 3])
        : (b[o] << 8 | b[o + 1]);
    if (count == 0) return _Index(0, 0, 0, 0, hdr);
    if (o + hdr >= b.length) throw FontFormatException('CFF INDEX');
    final offSize = b[o + hdr];
    if (offSize < 1 || offSize > 4) throw FontFormatException('CFF offSize');
    final offsetsAt = o + hdr + 1;
    final dataBase = offsetsAt + (count + 1) * offSize - 1;
    if (dataBase >= b.length) throw FontFormatException('CFF INDEX');
    final idx = _Index(count, offSize, offsetsAt, dataBase, 0);
    final last = idx._off(b, count);
    if (dataBase + last > b.length) throw FontFormatException('CFF INDEX data');
    return _Index(count, offSize, offsetsAt, dataBase, dataBase + last - o);
  }

  final int count;
  final int offSize;
  final int offsetsAt;
  final int dataBase;

  /// Total byte size of the INDEX.
  final int size;

  int _off(Uint8List b, int i) {
    var p = offsetsAt + i * offSize;
    var v = 0;
    for (var k = 0; k < offSize; k++) {
      v = v * 256 + b[p++];
    }
    return v;
  }

  /// Start of element [i] (absolute), or -1 if it is invalid.
  int start(Uint8List b, int i) {
    if (i < 0 || i >= count) return -1;
    final s = _off(b, i), e = _off(b, i + 1);
    if (s < 1 || e < s || dataBase + e > b.length) return -1;
    return dataBase + s;
  }

  /// End of element [i] (absolute); only valid if [start] is not -1.
  int end(Uint8List b, int i) => dataBase + _off(b, i + 1);
}

/// Parses a DICT in `b[start..end)`; calls [op] with each operator and its
/// operands. Escaped operators are `256 + b1`.
void _parseDict(
  Uint8List b,
  int start,
  int end,
  void Function(int op, List<double> args) op,
) {
  final args = <double>[];
  var p = start;
  while (p < end) {
    final b0 = b[p++];
    if (b0 >= 32 && b0 <= 246) {
      args.add((b0 - 139).toDouble());
    } else if (b0 >= 247 && b0 <= 250) {
      if (p >= end) throw FontFormatException('CFF dict');
      args.add(((b0 - 247) * 256 + b[p++] + 108).toDouble());
    } else if (b0 >= 251 && b0 <= 254) {
      if (p >= end) throw FontFormatException('CFF dict');
      args.add((-(b0 - 251) * 256 - b[p++] - 108).toDouble());
    } else if (b0 == 28) {
      if (p + 2 > end) throw FontFormatException('CFF dict');
      args.add(((b[p] << 8 | b[p + 1]) << 16 >> 16).toDouble());
      p += 2;
    } else if (b0 == 29) {
      if (p + 4 > end) throw FontFormatException('CFF dict');
      args.add(
        ((b[p] << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3]).toSigned(
          32,
        )).toDouble(),
      );
      p += 4;
    } else if (b0 == 30) {
      // Real number: BCD nibbles up to 0xF.
      final s = StringBuffer();
      var done = false;
      while (!done) {
        if (p >= end) throw FontFormatException('CFF dict real');
        final byte = b[p++];
        for (final nib in [byte >> 4, byte & 0xF]) {
          if (done) break;
          switch (nib) {
            case < 10:
              s.write(nib);
            case 0xA:
              s.write('.');
            case 0xB:
              s.write('E');
            case 0xC:
              s.write('E-');
            case 0xE:
              s.write('-');
            case 0xF:
              done = true;
            default:
              throw FontFormatException('CFF dict real');
          }
        }
      }
      args.add(double.tryParse(s.toString()) ?? 0.0);
    } else if (b0 == 12) {
      if (p >= end) throw FontFormatException('CFF dict');
      op(256 + b[p++], args);
      args.clear();
    } else if (b0 <= 21 || b0 == 22 || b0 == 23 || b0 == 24) {
      op(b0, args);
      args.clear();
    } else {
      // Reserved: invalid operator, operands dropped.
      args.clear();
    }
  }
}

const int _intMax = 0x7FFFFFFF;
const int _intMin = -0x80000000;

/// CFF / CFF2 accelerator: glyph names (CFF1 charset) and glyph bounds
/// (Type 2 charstring interpretation), as HarfBuzz's `cff1::accelerator_t`
/// and `cff2::accelerator_t` compute them.
final class Cff {
  Cff._(this.isCff2, this._b);

  /// Parses a `CFF ` ([isCff2] false) or `CFF2` table. [numGlyphs] is the
  /// `maxp` glyph count; returns an invalid accelerator (no names, no
  /// bounds) on malformed data, as HarfBuzz does.
  static Cff parse(FontReader r, bool isCff2, [int? numGlyphs]) {
    final c = Cff._(isCff2, r.bytes(0, r.length));
    try {
      if (isCff2) {
        c._initCff2(numGlyphs);
      } else {
        c._initCff1(numGlyphs);
      }
    } on FontFormatException {
      c._valid = false;
    } on RangeError {
      c._valid = false;
    }
    return c;
  }

  final bool isCff2;
  final Uint8List _b;
  bool _valid = false;

  /// Whether the table parsed (HarfBuzz `is_valid`).
  bool get isValid => _valid;

  int _numGlyphs = 0;
  _Index _charStrings = _Index.empty;
  _Index _globalSubrs = _Index.empty;
  _Index _stringIndex = _Index.empty;
  List<_Index> _localSubrs = const [];
  List<int> _privateIvs = const [];

  // FDSelect: format and absolute offset (-1: none, fd 0).
  int _fdSelectFormat = -1;
  int _fdSelectAt = -1;

  // CFF1 charset.
  bool _isCid = false;
  int _charsetOffset = 0;
  int _charsetFormat = -1; // -1: predefined charset
  Int32List? _glyphToSid;
  Uint16List? _stdCodeToGlyph;

  // CFF2 variation store.
  ItemVariationStore _varStore = ItemVariationStore.empty;

  void _initCff1(int? maxpGlyphs) {
    final b = _b;
    if (b.length < 4) throw FontFormatException('CFF header');
    final hdrSize = b[2];
    final nameIndex = _Index.parse(b, hdrSize, false);
    final topDictIndexAt = hdrSize + nameIndex.size;
    final topDictIndex = _Index.parse(b, topDictIndexAt, false);
    if (topDictIndex.count == 0) throw FontFormatException('CFF top dict');
    final ts = topDictIndex.start(b, 0);
    if (ts < 0) throw FontFormatException('CFF top dict');
    var charset = 0, encoding = 0, charStrings = 0;
    var privSize = 0, privOff = 0;
    var fdArray = 0, fdSelect = 0;
    _parseDict(b, ts, topDictIndex.end(b, 0), (op, a) {
      int last() => a.isEmpty ? 0 : a.last.toInt();
      switch (op) {
        case 15:
          charset = last();
        case 16:
          encoding = last();
        case 17:
          charStrings = last();
        case 18:
          if (a.length >= 2) {
            privSize = a[a.length - 2].toInt();
            privOff = a[a.length - 1].toInt();
          }
        case 286: // ROS (12 30)
          _isCid = true;
        case 292: // 12 36
          fdArray = last();
        case 293: // 12 37
          fdSelect = last();
      }
    });
    _charsetOffset = charset;
    if (charset > 2) {
      _charsetFormat = b[charset];
      if (_charsetFormat > 2) throw FontFormatException('CFF charset');
    }
    var fdCount = 1;
    _Index? fdArrayIndex;
    if (_isCid) {
      if (fdArray == 0 || fdSelect == 0) {
        throw FontFormatException('CFF FDArray');
      }
      fdArrayIndex = _Index.parse(b, fdArray, false);
      fdCount = fdArrayIndex.count;
      _fdSelectFormat = b[fdSelect];
      _fdSelectAt = fdSelect;
      if (_fdSelectFormat != 0 && _fdSelectFormat != 3) {
        throw FontFormatException('CFF FDSelect');
      }
      if (_charsetFormat < 0) throw FontFormatException('CFF CID charset');
    } else if (encoding > 1) {
      final f = b[encoding] & 0x7F;
      if (f > 1) throw FontFormatException('CFF encoding');
    }
    _stringIndex = _Index.parse(b, topDictIndexAt + topDictIndex.size, false);
    _globalSubrs = _Index.parse(
      b,
      topDictIndexAt + topDictIndex.size + _stringIndex.size,
      false,
    );
    if (charStrings == 0) throw FontFormatException('CFF CharStrings');
    _charStrings = _Index.parse(b, charStrings, false);
    _numGlyphs = _charStrings.count;
    if (maxpGlyphs != null && _numGlyphs != maxpGlyphs) {
      throw FontFormatException('CFF glyph count');
    }
    _validateCharset();
    final subrs = List<_Index>.filled(fdCount, _Index.empty);
    if (_isCid) {
      for (var i = 0; i < fdCount; i++) {
        final s = fdArrayIndex!.start(b, i);
        if (s < 0) throw FontFormatException('CFF font dict');
        var pSize = 0, pOff = 0;
        _parseDict(b, s, fdArrayIndex.end(b, i), (op, a) {
          if (op == 18 && a.length >= 2) {
            pSize = a[a.length - 2].toInt();
            pOff = a[a.length - 1].toInt();
          }
        });
        subrs[i] = _privateSubrs(pOff, pSize, i, null);
      }
    } else {
      subrs[0] = _privateSubrs(privOff, privSize, 0, null);
    }
    _localSubrs = subrs;
    _valid = true;
  }

  void _initCff2(int? maxpGlyphs) {
    final b = _b;
    if (b.length < 5) throw FontFormatException('CFF2 header');
    final hdrSize = b[2];
    final topLen = b[3] << 8 | b[4];
    if (hdrSize + topLen > b.length) throw FontFormatException('CFF2 top dict');
    var charStrings = 0, vstore = 0, fdArray = 0, fdSelect = 0;
    _parseDict(b, hdrSize, hdrSize + topLen, (op, a) {
      int last() => a.isEmpty ? 0 : a.last.toInt();
      switch (op) {
        case 17:
          charStrings = last();
        case 24:
          vstore = last();
        case 292: // 12 36
          fdArray = last();
        case 293: // 12 37
          fdSelect = last();
      }
    });
    _globalSubrs = _Index.parse(b, hdrSize + topLen, true);
    if (charStrings == 0 || fdArray == 0) {
      throw FontFormatException('CFF2 tables');
    }
    _charStrings = _Index.parse(b, charStrings, true);
    final fdArrayIndex = _Index.parse(b, fdArray, true);
    _numGlyphs = _charStrings.count;
    if (maxpGlyphs != null && _numGlyphs > maxpGlyphs) {
      throw FontFormatException('CFF2 glyph count');
    }
    if (vstore != 0) {
      if (vstore + 2 > b.length) throw FontFormatException('CFF2 vstore');
      _varStore = ItemVariationStore.parse(
        FontReader(ByteData.sublistView(b)),
        vstore + 2,
      );
    }
    if (fdSelect != 0) {
      _fdSelectFormat = b[fdSelect];
      _fdSelectAt = fdSelect;
      if (_fdSelectFormat != 0 &&
          _fdSelectFormat != 3 &&
          _fdSelectFormat != 4) {
        throw FontFormatException('CFF2 FDSelect');
      }
    }
    final fdCount = fdArrayIndex.count;
    final subrs = List<_Index>.filled(fdCount, _Index.empty);
    final ivs = List<int>.filled(fdCount, 0);
    for (var i = 0; i < fdCount; i++) {
      final s = fdArrayIndex.start(b, i);
      if (s < 0) throw FontFormatException('CFF2 font dict');
      var pSize = 0, pOff = 0;
      _parseDict(b, s, fdArrayIndex.end(b, i), (op, a) {
        if (op == 18 && a.length >= 2) {
          pSize = a[a.length - 2].toInt();
          pOff = a[a.length - 1].toInt();
        }
      });
      subrs[i] = _privateSubrs(pOff, pSize, i, ivs);
    }
    _localSubrs = subrs;
    _privateIvs = ivs;
    _valid = true;
  }

  /// Parses the Private DICT at [off] (size [size]) and returns its local
  /// Subrs INDEX; records `vsindex` into [ivs] for CFF2.
  _Index _privateSubrs(int off, int size, int fd, List<int>? ivs) {
    final b = _b;
    if (size == 0) return _Index.empty;
    if (off < 0 || size < 0 || off + size > b.length) {
      throw FontFormatException('CFF private dict');
    }
    var subrs = 0;
    _parseDict(b, off, off + size, (op, a) {
      if (op == 19) {
        subrs = a.isEmpty ? 0 : a.last.toInt();
      } else if (op == 22 && ivs != null) {
        final v = a.isEmpty ? 0 : a.last.toInt();
        ivs[fd] = v < 0 ? 0 : v;
      }
    });
    if (subrs == 0) return _Index.empty;
    try {
      return _Index.parse(b, off + subrs, isCff2);
    } on FontFormatException {
      return _Index.empty;
    }
  }

  void _validateCharset() {
    if (_charsetFormat < 0) return;
    final b = _b;
    final o = _charsetOffset + 1;
    if (_charsetFormat == 0) {
      if (o + 2 * (_numGlyphs - 1) > b.length) {
        throw FontFormatException('CFF charset0');
      }
      return;
    }
    // Formats 1 and 2: ranges must cover numGlyphs - 1 glyphs exactly.
    final rangeSize = _charsetFormat == 1 ? 3 : 4;
    var remaining = _numGlyphs - 1;
    var p = o;
    while (remaining > 0) {
      if (p + rangeSize > b.length) {
        throw FontFormatException('CFF charset range');
      }
      final nLeft = _charsetFormat == 1 ? b[p + 2] : (b[p + 2] << 8 | b[p + 3]);
      if (remaining < nLeft + 1) throw FontFormatException('CFF charset range');
      remaining -= nLeft + 1;
      p += rangeSize;
    }
  }

  // ---- Charset -------------------------------------------------------------

  /// `glyph_to_sid`.
  int _glyphToSidOf(int glyph) {
    if (_charsetFormat < 0) {
      switch (_charsetOffset) {
        case 0: // ISOAdobe
          return glyph <= 228 ? glyph : 0;
        case 1:
          return glyph < cffExpertCharsetToSid.length
              ? cffExpertCharsetToSid[glyph]
              : 0;
        case 2:
          return glyph < cffExpertSubsetCharsetToSid.length
              ? cffExpertSubsetCharsetToSid[glyph]
              : 0;
      }
      return 0;
    }
    if (glyph >= _numGlyphs || glyph == 0) return 0;
    final b = _b;
    if (_charsetFormat == 0) {
      final p = _charsetOffset + 1 + 2 * (glyph - 1);
      return b[p] << 8 | b[p + 1];
    }
    final table = _glyphToSid ??= _buildGlyphToSid();
    return table[glyph];
  }

  Int32List _buildGlyphToSid() {
    final b = _b;
    final t = Int32List(_numGlyphs);
    final rangeSize = _charsetFormat == 1 ? 3 : 4;
    var p = _charsetOffset + 1;
    var g = 1;
    while (g < _numGlyphs) {
      final first = b[p] << 8 | b[p + 1];
      final nLeft = _charsetFormat == 1 ? b[p + 2] : (b[p + 2] << 8 | b[p + 3]);
      for (var k = 0; k <= nLeft && g < _numGlyphs; k++) {
        t[g++] = first + k;
      }
      p += rangeSize;
    }
    return t;
  }

  /// `std_code_to_glyph` (used by `seac`).
  int _stdCodeToGlyphOf(int code) {
    if (code < 0 || code >= cffStandardEncodingToSid.length) return 0;
    final sid = cffStandardEncodingToSid[code];
    if (_charsetFormat >= 0) {
      final table = _stdCodeToGlyph ??= () {
        final t = Uint16List(256);
        final sidToCode = <int, int>{};
        for (var c = 0; c < cffStandardEncodingToSid.length; c++) {
          final s = cffStandardEncodingToSid[c];
          if (s != 0) sidToCode[s] = c;
        }
        for (var g = 1; g < _numGlyphs; g++) {
          final s = _glyphToSidOf(g);
          if (s == 0) continue;
          final c = sidToCode[s];
          if (c != null && t[c] == 0) t[c] = g;
        }
        return t;
      }();
      return table[code];
    } else if (_charsetOffset == 0 && code <= 228) {
      return sid;
    }
    return 0;
  }

  /// Glyph name (CFF1 non-CID fonts only), or null.
  String? glyphName(int glyph) {
    if (!_valid || isCff2 || _isCid || glyph < 0 || glyph >= _numGlyphs) {
      return null;
    }
    final sid = _glyphToSidOf(glyph);
    if (sid < cffStdStrings.length) {
      final s = cffStdStrings[sid];
      return s.isEmpty ? null : s;
    }
    final i = sid - cffStdStrings.length;
    final s = _stringIndex.start(_b, i);
    if (s < 0) return null;
    final e = _stringIndex.end(_b, i);
    if (e <= s) return null;
    return String.fromCharCodes(_b, s, e);
  }

  // ---- FDSelect ------------------------------------------------------------

  int _fdOf(int glyph) {
    if (_fdSelectAt < 0) return 0;
    final b = _b;
    final o = _fdSelectAt + 1;
    switch (_fdSelectFormat) {
      case 0:
        return o + glyph < b.length ? b[o + glyph] : 0;
      case 3:
      case 4:
        final wide = _fdSelectFormat == 4;
        final gs = wide ? 4 : 2, fs = wide ? 2 : 1;
        int rd(int p, int n) {
          var v = 0;
          for (var k = 0; k < n; k++) {
            v = v * 256 + b[p + k];
          }
          return v;
        }

        final n = rd(o, gs);
        if (n == 0) return 0;
        final ranges = o + gs;
        final rs = gs + fs;
        // Binary search over the first n - 1 ranges.
        var lo = 0, hi = n - 2;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final first = rd(ranges + mid * rs, gs);
          final next = rd(ranges + (mid + 1) * rs, gs);
          if (glyph < first) {
            hi = mid - 1;
          } else if (glyph >= next) {
            lo = mid + 1;
          } else {
            return rd(ranges + mid * rs + gs, fs);
          }
        }
        return rd(ranges + (n - 1) * rs + gs, fs);
    }
    return 0;
  }

  // ---- Bounds --------------------------------------------------------------

  _CharStringInterp? _interp;

  /// Bounds (minX, minY, maxX, maxY) in font units, with an axis that has no
  /// extent collapsed to 0 (as `get_extents`), or null when the charstring
  /// fails to interpret.
  (double, double, double, double)? bounds(int glyph, List<int> coords) {
    if (!_valid || glyph < 0 || glyph >= _numGlyphs) return null;
    final it = _interp ??= _CharStringInterp(this);
    if (!it.run(glyph, coords, false)) return null;
    final hasX = it.minX < it.maxX;
    final hasY = it.minY < it.maxY;
    return (
      hasX ? f32(it.minX) : 0.0,
      hasY ? f32(it.minY) : 0.0,
      hasX ? f32(it.maxX) : 0.0,
      hasY ? f32(it.maxY) : 0.0,
    );
  }

  /// The base and accent glyphs of [glyph] when it is drawn with the
  /// deprecated `seac` form of `endchar` (CFF1 only), else null.
  (int, int)? seacComponents(int glyph) {
    if (!_valid || isCff2 || glyph < 0 || glyph >= _numGlyphs) return null;
    final it = _interp ??= _CharStringInterp(this);
    it.run(glyph, const [], false);
    final base = it.seacBase, accent = it.seacAccent;
    return base > 0 && accent > 0 ? (base, accent) : null;
  }
}

/// Type 2 charstring interpreter computing bounds (control points included),
/// `cff1_cs_opset_extents_t` / `cff2_cs_opset_extents_t`.
final class _CharStringInterp {
  _CharStringInterp(this.cff);

  static const int _maxOps = 200000;
  static const int _argMax = 513;
  static const int _callLimit = 10;

  final Cff cff;
  final Float64List _stack = Float64List(_argMax);
  int _count = 0;
  bool _error = false;

  // Current string [_pos, _end); call stack of saved (pos, end).
  int _pos = 0;
  int _end = 0;
  final Int32List _callPos = Int32List(_callLimit);
  final Int32List _callEnd = Int32List(_callLimit);
  int _callDepth = 0;

  double _x = 0, _y = 0;
  double minX = 0, minY = 0, maxX = 0, maxY = 0;
  bool _pathOpen = false;

  bool _endchar = false;
  bool _seenHintmask = false;
  int _hstemCount = 0;
  int _vstemCount = 0;
  int _hintmaskSize = 0;
  bool _processedWidth = false;
  bool _inSeac = false;

  _Index _local = _Index.empty;
  int _localBias = 107;
  int _globalBias = 107;

  // CFF2 blending.
  List<int> _coords = const [];
  bool _doBlend = false;
  int _ivs = 0;
  bool _seenVsindex = false;
  bool _seenBlend = false;
  int _regionCount = 0;
  Float64List _scalars = Float64List(0);

  /// Component glyphs of the last `seac` seen by [run] (-1: none).
  int seacBase = -1;
  int seacAccent = -1;

  static int _bias(int n) => n < 1240 ? 107 : (n < 33900 ? 1131 : 32768);

  /// Interprets [glyph]; on success the bounds are in min/max fields
  /// (`INT_MAX`/`INT_MIN` when empty).
  bool run(int glyph, List<int> coords, bool inSeac) {
    final b = cff._b;
    final s = cff._charStrings.start(b, glyph);
    _count = 0;
    _error = false;
    _callDepth = 0;
    _x = 0;
    _y = 0;
    minX = _intMax.toDouble();
    minY = _intMax.toDouble();
    maxX = _intMin.toDouble();
    maxY = _intMin.toDouble();
    _pathOpen = false;
    _endchar = false;
    _seenHintmask = false;
    _hstemCount = 0;
    _vstemCount = 0;
    _hintmaskSize = 0;
    _processedWidth = false;
    _inSeac = inSeac;
    seacBase = -1;
    seacAccent = -1;
    if (s < 0) {
      _pos = 0;
      _end = 0;
    } else {
      _pos = s;
      _end = cff._charStrings.end(b, glyph);
    }
    final fd = cff._fdOf(glyph);
    _local = fd < cff._localSubrs.length ? cff._localSubrs[fd] : _Index.empty;
    _localBias = _bias(_local.count);
    _globalBias = _bias(cff._globalSubrs.count);
    if (cff.isCff2) {
      _coords = coords;
      _doBlend = coords.isNotEmpty && !cff._varStore.isEmpty;
      _ivs = fd < cff._privateIvs.length ? cff._privateIvs[fd] : 0;
      _seenVsindex = false;
      _seenBlend = false;
      _regionCount = 0;
    }
    var maxOps = _maxOps;
    for (;;) {
      final op = _fetchOp();
      _processOp(op);
      if (_error || --maxOps == 0) return false;
      if (_endchar) break;
    }
    return true;
  }

  // ---- Stack -----------------------------------------------------------------

  void _push(double v) {
    if (_count < _argMax) {
      _stack[_count++] = v;
    } else {
      _error = true;
    }
  }

  double _pop() {
    if (_count > 0) return _stack[--_count];
    _error = true;
    return 0;
  }

  double _arg(int i) {
    if (i < _count) return _stack[i];
    _error = true;
    return 0;
  }

  void _clear() => _count = 0;

  static int _toInt(double v) {
    if (!(v >= _intMin && v <= _intMax)) {
      return v < 0 ? _intMin : (v > 0 ? _intMax : 0);
    }
    return v.truncate();
  }

  int _popInt() {
    final v = _pop();
    if (!(v >= _intMin && v <= _intMax)) {
      _error = true;
      return 0;
    }
    return v.truncate();
  }

  // ---- Fetch -----------------------------------------------------------------

  int _fetchOp() {
    final b = cff._b;
    if (_pos >= _end) {
      if (cff.isCff2) return _callDepth == 0 ? 14 : 11;
      _error = true;
      return 0xFFFF;
    }
    var op = b[_pos++];
    if (op == 12) {
      if (_pos >= _end) {
        _error = true;
        return 0xFFFF;
      }
      op = 256 + b[_pos++];
    }
    return op;
  }

  int _byte(int i) {
    if (_pos + i >= _end) {
      _error = true;
      return 0;
    }
    return cff._b[_pos + i];
  }

  void _inc(int n) {
    _pos += n;
    if (_pos > _end) _error = true;
  }

  // ---- Operators -------------------------------------------------------------

  void _processOp(int op) {
    switch (op) {
      case 11: // return
        if (_callDepth == 0) {
          _error = true;
          return;
        }
        _callDepth--;
        _pos = _callPos[_callDepth];
        _end = _callEnd[_callDepth];
      case 14: // endchar
        _checkWidth(op);
        if (!cff.isCff2 && _count >= 4) _seac();
        _clear();
        _endchar = true;
      case 255: // fixedcs
        if (_pos + 4 <= _end) {
          final b = cff._b;
          final v =
              (b[_pos] << 24 |
                      b[_pos + 1] << 16 |
                      b[_pos + 2] << 8 |
                      b[_pos + 3])
                  .toSigned(32);
          _push(v / 65536.0);
          _pos += 4;
        }
      case 10: // callsubr
        _callSubr(_local, _localBias);
      case 29: // callgsubr
        _callSubr(cff._globalSubrs, _globalBias);
      case 1: // hstem
      case 18: // hstemhm
        _checkWidth(op);
        _hstemCount += _count ~/ 2;
        _clear();
      case 3: // vstem
      case 23: // vstemhm
        _checkWidth(op);
        _vstemCount += _count ~/ 2;
        _clear();
      case 19: // hintmask
      case 20: // cntrmask
        _checkWidth(op);
        if (!_seenHintmask) {
          _vstemCount += _count ~/ 2;
          _hintmaskSize = (_hstemCount + _vstemCount + 7) >> 3;
          _seenHintmask = true;
        }
        if (_pos + _hintmaskSize <= _end) {
          _clear();
          _pos += _hintmaskSize;
        }
      case 21: // rmoveto
        _checkWidth(op);
        final dy = _pop();
        final dx = _pop();
        _moveto(_x + dx, _y + dy);
        _clear();
      case 22: // hmoveto
        _checkWidth(op);
        _moveto(_x + _pop(), _y);
        _clear();
      case 4: // vmoveto
        _checkWidth(op);
        _moveto(_x, _y + _pop());
        _clear();
      case 5:
        _rlineto();
        _clear();
      case 6:
        _hvlineto(true);
        _clear();
      case 7:
        _hvlineto(false);
        _clear();
      case 8:
        _rrcurveto();
        _clear();
      case 24:
        _rcurveline();
        _clear();
      case 25:
        _rlinecurve();
        _clear();
      case 26:
        _vvcurveto();
        _clear();
      case 27:
        _hhcurveto();
        _clear();
      case 30:
        _vhcurveto();
        _clear();
      case 31:
        _hvcurveto();
        _clear();
      case 290: // hflex (12 34)
        _hflex();
        _clear();
      case 291: // flex (12 35)
        _flex();
        _clear();
      case 292: // 12 36
        _hflex1();
        _clear();
      case 293: // 12 37
        _flex1();
        _clear();
      case 256 when !cff.isCff2: // dotsection: no flush
        break;
      case 15 when cff.isCff2: // vsindex
        final index = _popInt();
        if (index < 0) _error = true;
        if (_seenVsindex || _seenBlend) {
          _error = true;
        } else {
          _ivs = index < 0 ? 0 : index;
        }
        _seenVsindex = true;
        _clear();
      case 16 when cff.isCff2: // blend
        _blend();
      default:
        if (op >= 32 && op <= 246) {
          _push((op - 139).toDouble());
        } else if (op >= 247 && op <= 250) {
          _push(((op - 247) * 256 + _byte(0) + 108).toDouble());
          _inc(1);
        } else if (op >= 251 && op <= 254) {
          _push((-(op - 251) * 256 - _byte(0) - 108).toDouble());
          _inc(1);
        } else if (op == 28) {
          _push(((_byte(0) << 8 | _byte(1)) << 16 >> 16).toDouble());
          _inc(2);
        } else {
          _clear();
        }
    }
  }

  void _checkWidth(int op) {
    if (cff.isCff2 || _processedWidth) return;
    // Only whether the width was processed matters for bounds.
    switch (op) {
      case 14:
      case 1:
      case 18:
      case 3:
      case 23:
      case 19:
      case 20:
      case 22:
      case 4:
      case 21:
        _processedWidth = true;
    }
  }

  void _callSubr(_Index subrs, int bias) {
    final n = _popInt() + bias;
    if (_error || n < 0 || n >= subrs.count || _callDepth >= _callLimit) {
      _error = true;
      return;
    }
    if (_pos > _end) {
      _error = true;
      return;
    }
    _callPos[_callDepth] = _pos;
    _callEnd[_callDepth] = _end;
    _callDepth++;
    final b = cff._b;
    final s = subrs.start(b, n);
    if (s < 0) {
      _pos = 0;
      _end = 0;
    } else {
      _pos = s;
      _end = subrs.end(b, n);
    }
  }

  void _blend() {
    if (!_seenBlend) {
      _regionCount = cff._varStore.regionIndexCount(_ivs);
      if (_doBlend) {
        if (_scalars.length != _regionCount) {
          _scalars = Float64List(_regionCount);
        }
        cff._varStore.regionScalars(_ivs, _coords, _scalars);
      }
      _seenBlend = true;
    }
    final k = _regionCount;
    final nv = _popInt();
    if (nv < 0) {
      _error = true;
      return;
    }
    final total = (k + 1) * nv;
    if (total > _count) {
      _error = true;
      return;
    }
    final start = _count - total;
    for (var i = 0; i < nv; i++) {
      var v = 0.0;
      if (_doBlend && _scalars.length == k) {
        final d = start + nv + i * k;
        for (var j = 0; j < k; j++) {
          v += _scalars[j] * _stack[d + j];
        }
      }
      _stack[start + i] = _stack[start + i] + v;
    }
    _count -= k * nv;
  }

  void _seac() {
    final n = _count;
    final dx = _stack[n - 4], dy = _stack[n - 3];
    final base = cff._stdCodeToGlyphOf(_toInt(_stack[n - 2]));
    final accent = cff._stdCodeToGlyphOf(_toInt(_stack[n - 1]));
    seacBase = base;
    seacAccent = accent;
    if (_inSeac || base == 0 || accent == 0) {
      _error = true;
      return;
    }
    final sub = _CharStringInterp(cff);
    if (!sub.run(base, const [], true)) {
      _error = true;
      return;
    }
    final bMinX = sub.minX,
        bMinY = sub.minY,
        bMaxX = sub.maxX,
        bMaxY = sub.maxY;
    if (!sub.run(accent, const [], true)) {
      _error = true;
      return;
    }
    _merge(bMinX, bMinY, bMaxX, bMaxY);
    var aMinX = sub.minX, aMinY = sub.minY, aMaxX = sub.maxX, aMaxY = sub.maxY;
    if (!(aMinX >= aMaxX || aMinY >= aMaxY)) {
      aMinX += dx;
      aMaxX += dx;
      aMinY += dy;
      aMaxY += dy;
    }
    _merge(aMinX, aMinY, aMaxX, aMaxY);
  }

  /// `bounds_t::merge`.
  void _merge(double x0, double y0, double x1, double y1) {
    if (minX >= maxX || minY >= maxY) {
      minX = x0;
      minY = y0;
      maxX = x1;
      maxY = y1;
    } else if (!(x0 >= x1 || y0 >= y1)) {
      if (x0 < minX) minX = x0;
      if (x1 > maxX) maxX = x1;
      if (y0 < minY) minY = y0;
      if (y1 > maxY) maxY = y1;
    }
  }

  // ---- Path procs (extents) ----------------------------------------------------

  void _update(double x, double y) {
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }

  void _moveto(double x, double y) {
    _pathOpen = false;
    _x = x;
    _y = y;
  }

  void _line(double x, double y) {
    if (!_pathOpen) {
      _pathOpen = true;
      _update(_x, _y);
    }
    _x = x;
    _y = y;
    _update(x, y);
  }

  void _curve(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {
    if (!_pathOpen) {
      _pathOpen = true;
      _update(_x, _y);
    }
    _update(x1, y1);
    _update(x2, y2);
    _x = x3;
    _y = y3;
    _update(x3, y3);
  }

  void _rlineto() {
    for (var i = 0; i + 2 <= _count; i += 2) {
      _line(_x + _arg(i), _y + _arg(i + 1));
    }
  }

  void _hvlineto(bool horizontalFirst) {
    var i = 0;
    for (; i + 2 <= _count; i += 2) {
      if (horizontalFirst) {
        final x = _x + _arg(i);
        final y = _y;
        _line(x, y);
        _line(x, y + _arg(i + 1));
      } else {
        final x = _x;
        final y = _y + _arg(i);
        _line(x, y);
        _line(x + _arg(i + 1), y);
      }
    }
    if (i < _count) {
      if (horizontalFirst) {
        _line(_x + _arg(i), _y);
      } else {
        _line(_x, _y + _arg(i));
      }
    }
  }

  void _rrcurve(int i) {
    final x1 = _x + _arg(i), y1 = _y + _arg(i + 1);
    final x2 = x1 + _arg(i + 2), y2 = y1 + _arg(i + 3);
    final x3 = x2 + _arg(i + 4), y3 = y2 + _arg(i + 5);
    _curve(x1, y1, x2, y2, x3, y3);
  }

  void _rrcurveto() {
    for (var i = 0; i + 6 <= _count; i += 6) {
      _rrcurve(i);
    }
  }

  void _rcurveline() {
    final n = _count;
    if (n < 8) return;
    var i = 0;
    final limit = n - 2;
    for (; i + 6 <= limit; i += 6) {
      _rrcurve(i);
    }
    _line(_x + _arg(i), _y + _arg(i + 1));
  }

  void _rlinecurve() {
    final n = _count;
    if (n < 8) return;
    var i = 0;
    final limit = n - 6;
    for (; i + 2 <= limit; i += 2) {
      _line(_x + _arg(i), _y + _arg(i + 1));
    }
    _rrcurve(i);
  }

  void _vvcurveto() {
    var i = 0;
    var x1 = _x, y1 = _y;
    if ((_count & 1) != 0) x1 += _arg(i++);
    for (; i + 4 <= _count; i += 4) {
      y1 += _arg(i);
      final x2 = x1 + _arg(i + 1), y2 = y1 + _arg(i + 2);
      final x3 = x2, y3 = y2 + _arg(i + 3);
      _curve(x1, y1, x2, y2, x3, y3);
      x1 = _x;
      y1 = _y;
    }
  }

  void _hhcurveto() {
    var i = 0;
    var x1 = _x, y1 = _y;
    if ((_count & 1) != 0) y1 += _arg(i++);
    for (; i + 4 <= _count; i += 4) {
      x1 += _arg(i);
      final x2 = x1 + _arg(i + 1), y2 = y1 + _arg(i + 2);
      final x3 = x2 + _arg(i + 3), y3 = y2;
      _curve(x1, y1, x2, y2, x3, y3);
      x1 = _x;
      y1 = _y;
    }
  }

  /// vhcurveto ([vertical] true) / hvcurveto.
  void _alternatingCurve(bool vertical) {
    final n = _count;
    var i = 0;
    // Moves along the first (a) or second (!a) axis of the pair.
    double x1, y1, x2, y2, x3, y3;
    if ((n % 8) >= 4) {
      x1 = _x;
      y1 = _y;
      if (vertical) {
        y1 += _arg(i);
      } else {
        x1 += _arg(i);
      }
      x2 = x1 + _arg(i + 1);
      y2 = y1 + _arg(i + 2);
      x3 = x2;
      y3 = y2;
      if (vertical) {
        x3 += _arg(i + 3);
      } else {
        y3 += _arg(i + 3);
      }
      i += 4;
      for (; i + 8 <= n; i += 8) {
        _curve(x1, y1, x2, y2, x3, y3);
        x1 = _x;
        y1 = _y;
        if (vertical) {
          x1 += _arg(i);
        } else {
          y1 += _arg(i);
        }
        x2 = x1 + _arg(i + 1);
        y2 = y1 + _arg(i + 2);
        x3 = x2;
        y3 = y2;
        if (vertical) {
          y3 += _arg(i + 3);
        } else {
          x3 += _arg(i + 3);
        }
        _curve(x1, y1, x2, y2, x3, y3);
        x1 = x3;
        y1 = y3;
        if (vertical) {
          y1 += _arg(i + 4);
        } else {
          x1 += _arg(i + 4);
        }
        x2 = x1 + _arg(i + 5);
        y2 = y1 + _arg(i + 6);
        x3 = x2;
        y3 = y2;
        if (vertical) {
          x3 += _arg(i + 7);
        } else {
          y3 += _arg(i + 7);
        }
      }
      if (i < n) {
        if (vertical) {
          y3 += _arg(i);
        } else {
          x3 += _arg(i);
        }
      }
      _curve(x1, y1, x2, y2, x3, y3);
    } else {
      for (; i + 8 <= n; i += 8) {
        x1 = _x;
        y1 = _y;
        if (vertical) {
          y1 += _arg(i);
        } else {
          x1 += _arg(i);
        }
        x2 = x1 + _arg(i + 1);
        y2 = y1 + _arg(i + 2);
        x3 = x2;
        y3 = y2;
        if (vertical) {
          x3 += _arg(i + 3);
        } else {
          y3 += _arg(i + 3);
        }
        _curve(x1, y1, x2, y2, x3, y3);
        x1 = x3;
        y1 = y3;
        if (vertical) {
          x1 += _arg(i + 4);
        } else {
          y1 += _arg(i + 4);
        }
        x2 = x1 + _arg(i + 5);
        y2 = y1 + _arg(i + 6);
        x3 = x2;
        y3 = y2;
        if (vertical) {
          y3 += _arg(i + 7);
        } else {
          x3 += _arg(i + 7);
        }
        if ((n - i < 16) && ((n & 1) != 0)) {
          if (vertical) {
            x3 += _arg(i + 8);
          } else {
            y3 += _arg(i + 8);
          }
        }
        _curve(x1, y1, x2, y2, x3, y3);
      }
    }
  }

  void _vhcurveto() => _alternatingCurve(true);

  void _hvcurveto() => _alternatingCurve(false);

  void _curve2(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
    double x4,
    double y4,
    double x5,
    double y5,
    double x6,
    double y6,
  ) {
    _curve(x1, y1, x2, y2, x3, y3);
    _curve(x4, y4, x5, y5, x6, y6);
  }

  void _hflex() {
    if (_count != 7) {
      _error = true;
      return;
    }
    final x1 = _x + _arg(0), y1 = _y;
    final x2 = x1 + _arg(1), y2 = y1 + _arg(2);
    final x3 = x2 + _arg(3), y3 = y2;
    final x4 = x3 + _arg(4), y4 = y3;
    final x5 = x4 + _arg(5), y5 = y1;
    final x6 = x5 + _arg(6), y6 = y5;
    _curve2(x1, y1, x2, y2, x3, y3, x4, y4, x5, y5, x6, y6);
  }

  void _flex() {
    if (_count != 13) {
      _error = true;
      return;
    }
    final x1 = _x + _arg(0), y1 = _y + _arg(1);
    final x2 = x1 + _arg(2), y2 = y1 + _arg(3);
    final x3 = x2 + _arg(4), y3 = y2 + _arg(5);
    final x4 = x3 + _arg(6), y4 = y3 + _arg(7);
    final x5 = x4 + _arg(8), y5 = y4 + _arg(9);
    final x6 = x5 + _arg(10), y6 = y5 + _arg(11);
    _curve2(x1, y1, x2, y2, x3, y3, x4, y4, x5, y5, x6, y6);
  }

  void _hflex1() {
    if (_count != 9) {
      _error = true;
      return;
    }
    final x1 = _x + _arg(0), y1 = _y + _arg(1);
    final x2 = x1 + _arg(2), y2 = y1 + _arg(3);
    final x3 = x2 + _arg(4), y3 = y2;
    final x4 = x3 + _arg(5), y4 = y3;
    final x5 = x4 + _arg(6), y5 = y4 + _arg(7);
    final x6 = x5 + _arg(8);
    // The curve helper moves the current point only after the first curve,
    // and pt6.y is taken from the current point before any curve.
    final y6 = _y;
    _curve2(x1, y1, x2, y2, x3, y3, x4, y4, x5, y5, x6, y6);
  }

  void _flex1() {
    if (_count != 11) {
      _error = true;
      return;
    }
    var dx = 0.0, dy = 0.0;
    for (var i = 0; i < 10; i += 2) {
      dx += _arg(i);
      dy += _arg(i + 1);
    }
    final x1 = _x + _arg(0), y1 = _y + _arg(1);
    final x2 = x1 + _arg(2), y2 = y1 + _arg(3);
    final x3 = x2 + _arg(4), y3 = y2 + _arg(5);
    final x4 = x3 + _arg(6), y4 = y3 + _arg(7);
    final x5 = x4 + _arg(8), y5 = y4 + _arg(9);
    double x6, y6;
    if (dx.abs() > dy.abs()) {
      x6 = x5 + _arg(10);
      y6 = _y;
    } else {
      x6 = _x;
      y6 = y5 + _arg(10);
    }
    _curve2(x1, y1, x2, y2, x3, y3, x4, y4, x5, y5, x6, y6);
  }
}
