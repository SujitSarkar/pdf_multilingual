// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import '../opentype/cff.dart';
import '../opentype/reader.dart';
import 'byte_writer.dart';

/// Glyph-ID-preserving subsetter for a bare CFF (version 1) font program,
/// the `CFF ` table of an OpenType font.
///
/// The output is a bare CFF suitable for a PDF `FontFile3` stream with
/// `/Subtype /CIDFontType0C`, used by a `CIDFontType0` CIDFont with
/// `Identity-H` encoding, where the PDF CID must equal the glyph ID:
///
/// * **Name-keyed CFF** (no ROS): PDF uses CIDs directly as glyph indices
///   into the CharStrings INDEX (ISO 32000-1 §9.7.4.2), so CID == GID holds
///   as long as glyph IDs are kept.
/// * **CID-keyed CFF** (ROS, FDArray, FDSelect): PDF maps CID → GID through
///   the CFF `charset`. The subsetter rewrites the charset to the identity
///   (GID n ↔ CID n) and sets `CIDCount`, so CID == GID holds here too.
///
/// What changes: unused glyphs get a one-byte `endchar` charstring; glyphs
/// after the highest kept ID are dropped; the CharStrings INDEX, charset and
/// FDSelect are rebuilt; Top/Font DICT offsets are rewritten (as fixed
/// 5-byte integers); `Encoding`, `UniqueID` and `XUID` are dropped. Global
/// and local subroutines, Private DICTs and the String INDEX are kept
/// verbatim.
/// Glyphs drawn with the deprecated `seac` form of `endchar` (accented
/// characters built from two StandardEncoding components) keep their base
/// and accent glyphs too.
final class CffSubsetter {
  CffSubsetter(this.cff) : _r = FontReader(ByteData.sublistView(cff)) {
    if (_r.u8(0) != 1) {
      throw FontFormatException('CFF major version ${_r.u8(0)} not supported');
    }
    final hdrSize = _r.u8(2);
    _name = _index(hdrSize);
    _topIdx = _index(_name.end);
    _strings = _index(_topIdx.end);
    _gsubrs = _index(_strings.end);
    if (_topIdx.count < 1) throw FontFormatException('CFF without Top DICT');
    _top = _Dict.parse(_r, _topIdx.itemStart(0), _topIdx.itemEnd(0));
    final csOff = _top.int1(17);
    if (csOff == null) throw FontFormatException('CFF without CharStrings');
    _charStrings = _index(csOff);
    numGlyphs = _charStrings.count;
    if ((_top.int1(1206) ?? 2) != 2) {
      throw FontFormatException('only Type 2 charstrings are supported');
    }
    isCidKeyed = _top.has(1230);
  }

  final Uint8List cff;
  final FontReader _r;
  late final _Index _name;
  late final _Index _topIdx;
  late final _Index _strings;
  late final _Index _gsubrs;
  late final _Dict _top;
  late final _Index _charStrings;

  /// Number of glyphs in the source font.
  late final int numGlyphs;

  /// Whether the font is CID-keyed (has an ROS operator).
  late final bool isCidKeyed;

  _Index _index(int offset) => _Index.parse(_r, offset);

  /// Raw charstring of glyph [gid].
  Uint8List charString(int gid) => Uint8List.sublistView(
    cff,
    _charStrings.itemStart(gid),
    _charStrings.itemEnd(gid),
  );

  /// Builds the subset CFF for [glyphs] (plus .notdef).
  Uint8List subset(Iterable<int> glyphs) {
    final keep = <int>{0};
    for (final g in glyphs) {
      if (g >= 0 && g < numGlyphs) keep.add(g);
    }
    if (!isCidKeyed) {
      // seac components (a seac glyph cannot itself be a component).
      final outlines = Cff.parse(_r, false, numGlyphs);
      for (final g in keep.toList()) {
        final c = outlines.seacComponents(g);
        if (c != null) {
          keep
            ..add(c.$1)
            ..add(c.$2);
        }
      }
    }
    var maxGid = 0;
    for (final g in keep) {
      if (g > maxGid) maxGid = g;
    }
    final n = maxGid + 1;

    // CharStrings INDEX.
    final csItems = <Uint8List>[];
    final endchar = Uint8List.fromList(const [14]);
    for (var g = 0; g < n; g++) {
      csItems.add(keep.contains(g) ? charString(g) : endchar);
    }
    final charStrings = _buildIndex(csItems);

    // charset.
    Uint8List? charset;
    int? predefinedCharset;
    if (isCidKeyed) {
      final w = ByteWriter();
      if (n > 1) {
        w.u8(2);
        w.u16(1);
        w.u16(n - 2);
      } else {
        w.u8(0);
      }
      charset = w.toBytes();
    } else {
      final off = _top.int1(15) ?? 0;
      if (off <= 2) {
        predefinedCharset = off;
      } else {
        final sids = _parseCharset(off, numGlyphs);
        final w = ByteWriter(1 + 2 * n);
        w.u8(0);
        for (var g = 1; g < n; g++) {
          w.u16(g < sids.length ? sids[g] : 0);
        }
        charset = w.toBytes();
      }
    }

    // FDSelect (format 3) and FDArray for CID-keyed fonts.
    Uint8List? fdSelect;
    final fdDicts = <_Dict>[];
    final privates = <({Uint8List dict, Uint8List? subrs})>[];
    if (isCidKeyed) {
      final fds = _parseFdSelect(_top.int1(1237) ?? 0, numGlyphs);
      final w = ByteWriter();
      w.u8(3);
      final ranges = <(int, int)>[];
      for (var g = 0; g < n; g++) {
        final fd = g < fds.length ? fds[g] : 0;
        if (ranges.isEmpty || ranges.last.$2 != fd) ranges.add((g, fd));
      }
      w.u16(ranges.length);
      for (final (first, fd) in ranges) {
        w.u16(first);
        w.u8(fd);
      }
      w.u16(n);
      fdSelect = w.toBytes();
      final fdArray = _index(
        _top.int1(1236) ??
            (throw FontFormatException('CID-keyed CFF without FDArray')),
      );
      for (var i = 0; i < fdArray.count; i++) {
        final fd = _Dict.parse(_r, fdArray.itemStart(i), fdArray.itemEnd(i));
        fdDicts.add(fd);
        privates.add(_readPrivate(fd));
      }
    } else {
      privates.add(_readPrivate(_top));
    }

    // Rewritten Private DICTs: Subrs (if any) placed right after the dict.
    final privateBlobs = <Uint8List>[];
    final privateSizes = <int>[]; // DICT size, without the Subrs INDEX
    for (final p in privates) {
      final d = _Dict.parse(
        FontReader(ByteData.sublistView(p.dict)),
        0,
        p.dict.length,
      );
      final w = ByteWriter(p.dict.length + 8);
      if (p.subrs == null) {
        d.write(w, skip: const {19});
        privateBlobs.add(w.toBytes());
        privateSizes.add(privateBlobs.last.length);
      } else {
        // Size is fixed because the Subrs operand uses the 5-byte form.
        final size = d.sizeWithout(const {19}) + 6;
        d.write(w, skip: const {19});
        _Dict.writeInt5(w, size);
        w.u8(19);
        w.bytes(p.subrs!);
        privateBlobs.add(w.toBytes());
        privateSizes.add(size);
      }
    }

    // Layout. Every offset operand we write is 5 bytes, so sizes don't
    // depend on the offsets themselves.
    const removedTop = {15, 16, 17, 18, 13, 14, 1234, 1236, 1237};
    final topFixed = _top.sizeWithout(removedTop);
    var topSize = topFixed;
    if (charset != null || predefinedCharset != null) topSize += 6;
    topSize += 6; // CharStrings
    if (!isCidKeyed) topSize += 11; // Private size offset
    if (isCidKeyed) {
      topSize += 7 + 7 + 7; // CIDCount, FDArray, FDSelect (escaped ops)
    }
    final topIndexSize = _indexSize([topSize]);

    var pos =
        4 + _name.length + topIndexSize + _strings.length + _gsubrs.length;
    final charsetPos = pos;
    pos += charset?.length ?? 0;
    final fdSelectPos = pos;
    pos += fdSelect?.length ?? 0;
    final charStringsPos = pos;
    pos += charStrings.length;

    // FDArray: Font DICTs with rewritten Private operands.
    final fdArrayPos = pos;
    final fdSizes = [
      for (final fd in fdDicts) fd.sizeWithout(const {18}) + 11,
    ];
    if (isCidKeyed) pos += _indexSize(fdSizes);
    final privatePos = <int>[];
    for (final b in privateBlobs) {
      privatePos.add(pos);
      pos += b.length;
    }

    final out = ByteWriter(pos + 16);
    out.u8(1);
    out.u8(0);
    out.u8(4);
    out.u8(4);
    out.bytes(cff, _name.start, _name.end);

    final top = ByteWriter(topSize);
    _top.write(top, skip: removedTop);
    if (charset != null) {
      _Dict.writeInt5(top, charsetPos);
      top.u8(15);
    } else if (predefinedCharset != null) {
      _Dict.writeInt5(top, predefinedCharset);
      top.u8(15);
    }
    _Dict.writeInt5(top, charStringsPos);
    top.u8(17);
    if (!isCidKeyed) {
      _Dict.writeInt5(top, privateSizes[0]);
      _Dict.writeInt5(top, privatePos[0]);
      top.u8(18);
    } else {
      _Dict.writeInt5(top, n);
      top.u8(12);
      top.u8(34);
      _Dict.writeInt5(top, fdArrayPos);
      top.u8(12);
      top.u8(36);
      _Dict.writeInt5(top, fdSelectPos);
      top.u8(12);
      top.u8(37);
    }
    final topBytes = top.toBytes();
    assert(topBytes.length == topSize);
    out.bytes(_buildIndex([topBytes]));
    out.bytes(cff, _strings.start, _strings.end);
    out.bytes(cff, _gsubrs.start, _gsubrs.end);
    if (charset != null) out.bytes(charset);
    if (fdSelect != null) out.bytes(fdSelect);
    out.bytes(charStrings);
    if (isCidKeyed) {
      final items = <Uint8List>[];
      for (var i = 0; i < fdDicts.length; i++) {
        final w = ByteWriter(fdSizes[i]);
        fdDicts[i].write(w, skip: const {18});
        _Dict.writeInt5(w, privateSizes[i]);
        _Dict.writeInt5(w, privatePos[i]);
        w.u8(18);
        items.add(w.toBytes());
      }
      out.bytes(_buildIndex(items));
    }
    for (final b in privateBlobs) {
      out.bytes(b);
    }
    final result = out.toBytes();
    assert(result.length == pos);
    return result;
  }

  ({Uint8List dict, Uint8List? subrs}) _readPrivate(_Dict d) {
    final ops = d.operands(18);
    if (ops == null || ops.length < 2) {
      return (dict: Uint8List(0), subrs: null);
    }
    final size = ops[0].toInt();
    final off = ops[1].toInt();
    if (!_r.inRange(off, size)) throw FontFormatException('bad Private DICT');
    final dict = Uint8List.sublistView(cff, off, off + size);
    final pd = _Dict.parse(_r, off, off + size);
    final subrsOff = pd.int1(19);
    Uint8List? subrs;
    if (subrsOff != null) {
      final idx = _index(off + subrsOff);
      subrs = Uint8List.sublistView(cff, idx.start, idx.end);
    }
    return (dict: dict, subrs: subrs);
  }

  List<int> _parseCharset(int off, int nGlyphs) {
    final sids = <int>[0];
    final format = _r.u8(off);
    var o = off + 1;
    switch (format) {
      case 0:
        for (var g = 1; g < nGlyphs; g++) {
          sids.add(_r.u16(o));
          o += 2;
        }
      case 1:
      case 2:
        while (sids.length < nGlyphs) {
          final first = _r.u16(o);
          final nLeft = format == 1 ? _r.u8(o + 2) : _r.u16(o + 2);
          o += format == 1 ? 3 : 4;
          for (var k = 0; k <= nLeft && sids.length < nGlyphs; k++) {
            sids.add(first + k);
          }
        }
      default:
        throw FontFormatException('bad charset format $format');
    }
    return sids;
  }

  List<int> _parseFdSelect(int off, int nGlyphs) {
    final fds = List<int>.filled(nGlyphs, 0);
    final format = _r.u8(off);
    if (format == 0) {
      for (var g = 0; g < nGlyphs; g++) {
        fds[g] = _r.u8(off + 1 + g);
      }
    } else if (format == 3) {
      final nRanges = _r.u16(off + 1);
      for (var i = 0; i < nRanges; i++) {
        final o = off + 3 + 3 * i;
        final first = _r.u16(o);
        final fd = _r.u8(o + 2);
        final next = _r.u16(o + 3);
        for (var g = first; g < next && g < nGlyphs; g++) {
          fds[g] = fd;
        }
      }
    } else {
      throw FontFormatException('bad FDSelect format $format');
    }
    return fds;
  }
}

/// A parsed CFF INDEX (absolute positions within the CFF data).
final class _Index {
  _Index(this.start, this.end, this.count, this._offsets, this._dataBase);

  factory _Index.parse(FontReader r, int offset) {
    final count = r.u16(offset);
    if (count == 0) return _Index(offset, offset + 2, 0, const [], 0);
    final offSize = r.u8(offset + 2);
    if (offSize < 1 || offSize > 4) {
      throw FontFormatException('bad INDEX offSize $offSize');
    }
    final offsets = <int>[];
    var o = offset + 3;
    for (var i = 0; i <= count; i++) {
      var v = 0;
      for (var k = 0; k < offSize; k++) {
        v = (v << 8) | r.u8(o + k);
      }
      offsets.add(v);
      o += offSize;
    }
    final dataBase = o - 1;
    final end = dataBase + offsets.last;
    for (var i = 0; i < count; i++) {
      if (offsets[i] < 1 || offsets[i + 1] < offsets[i]) {
        throw FontFormatException('bad INDEX offsets');
      }
    }
    if (!r.inRange(dataBase, offsets.last)) {
      throw FontFormatException('INDEX data out of range');
    }
    return _Index(offset, end, count, offsets, dataBase);
  }

  final int start;
  final int end;
  final int count;
  final List<int> _offsets;
  final int _dataBase;

  int get length => end - start;
  int itemStart(int i) => _dataBase + _offsets[i];
  int itemEnd(int i) => _dataBase + _offsets[i + 1];
}

int _offSizeFor(int maxOffset) => maxOffset < 0x100
    ? 1
    : maxOffset < 0x10000
    ? 2
    : maxOffset < 0x1000000
    ? 3
    : 4;

int _indexSize(List<int> itemSizes) {
  if (itemSizes.isEmpty) return 2;
  var total = 0;
  for (final s in itemSizes) {
    total += s;
  }
  final offSize = _offSizeFor(total + 1);
  return 3 + offSize * (itemSizes.length + 1) + total;
}

Uint8List _buildIndex(List<Uint8List> items) {
  if (items.isEmpty) return Uint8List.fromList(const [0, 0]);
  var total = 0;
  for (final it in items) {
    total += it.length;
  }
  final offSize = _offSizeFor(total + 1);
  final w = ByteWriter(3 + offSize * (items.length + 1) + total);
  w.u16(items.length);
  w.u8(offSize);
  var o = 1;
  w.uN(o, offSize);
  for (final it in items) {
    o += it.length;
    w.uN(o, offSize);
  }
  for (final it in items) {
    w.bytes(it);
  }
  return w.toBytes();
}

/// A CFF DICT as an ordered list of entries, each keeping its raw bytes.
final class _Dict {
  _Dict(this._entries);

  /// Parses the DICT in `[start, end)` of [r].
  factory _Dict.parse(FontReader r, int start, int end) {
    final entries = <_DictEntry>[];
    var o = start;
    var entryStart = start;
    final operands = <num>[];
    while (o < end) {
      final b0 = r.u8(o);
      if (b0 <= 21) {
        int op;
        if (b0 == 12) {
          op = 1200 + r.u8(o + 1);
          o += 2;
        } else {
          op = b0;
          o += 1;
        }
        entries.add(_DictEntry(op, List.of(operands), r, entryStart, o));
        operands.clear();
        entryStart = o;
      } else if (b0 == 28) {
        operands.add(r.i16(o + 1));
        o += 3;
      } else if (b0 == 29) {
        operands.add(r.i32(o + 1));
        o += 5;
      } else if (b0 == 30) {
        // Real number: nibbles until 0xf. Only its extent matters here.
        o++;
        final sb = StringBuffer();
        var done = false;
        while (!done) {
          final b = r.u8(o++);
          for (final nib in [b >> 4, b & 0xF]) {
            if (nib == 0xF) {
              done = true;
              break;
            }
            sb.write(
              const [
                '0',
                '1',
                '2',
                '3',
                '4',
                '5',
                '6',
                '7',
                '8',
                '9',
                '.',
                'E',
                'E-',
                '',
                '-',
                '',
              ][nib],
            );
          }
        }
        operands.add(num.tryParse(sb.toString()) ?? 0);
      } else if (b0 >= 32 && b0 <= 246) {
        operands.add(b0 - 139);
        o += 1;
      } else if (b0 >= 247 && b0 <= 250) {
        operands.add((b0 - 247) * 256 + r.u8(o + 1) + 108);
        o += 2;
      } else if (b0 >= 251 && b0 <= 254) {
        operands.add(-(b0 - 251) * 256 - r.u8(o + 1) - 108);
        o += 2;
      } else {
        throw FontFormatException('bad DICT byte $b0');
      }
    }
    return _Dict(entries);
  }

  final List<_DictEntry> _entries;

  bool has(int op) => _entries.any((e) => e.op == op);

  List<num>? operands(int op) {
    for (final e in _entries) {
      if (e.op == op) return e.operands;
    }
    return null;
  }

  /// The first operand of [op] as an int.
  int? int1(int op) {
    final ops = operands(op);
    return ops == null || ops.isEmpty ? null : ops[0].toInt();
  }

  int sizeWithout(Set<int> skip) {
    var n = 0;
    for (final e in _entries) {
      if (!skip.contains(e.op)) n += e.end - e.start;
    }
    return n;
  }

  /// Writes the entries not in [skip], byte for byte.
  void write(ByteWriter w, {Set<int> skip = const {}}) {
    for (final e in _entries) {
      if (skip.contains(e.op)) continue;
      for (var o = e.start; o < e.end; o++) {
        w.u8(e.reader.u8(o));
      }
    }
  }

  /// Writes [v] as a 5-byte DICT integer (operator 29 form).
  static void writeInt5(ByteWriter w, int v) {
    w.u8(29);
    w.u32(v & 0xFFFFFFFF);
  }
}

final class _DictEntry {
  _DictEntry(this.op, this.operands, this.reader, this.start, this.end);

  final int op;
  final List<num> operands;
  final FontReader reader;
  final int start;
  final int end;
}
