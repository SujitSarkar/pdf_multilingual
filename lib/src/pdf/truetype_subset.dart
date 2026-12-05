// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import '../opentype/reader.dart';
import '../opentype/sfnt.dart';
import 'byte_writer.dart';
import 'cmap.dart';

/// Glyph-ID-preserving subsetter for TrueType (`glyf`/`loca`) fonts.
///
/// The subset keeps every glyph at its original glyph ID, so a PDF can use
/// `CIDToGIDMap /Identity` with CID == glyph ID. Glyphs that are not kept
/// become empty (their `loca` entries repeat). Glyphs after the highest kept
/// ID are dropped (`numGlyphs` shrinks), which keeps IDs intact.
///
/// Kept tables: `head` (new checkSumAdjustment and indexToLocFormat),
/// `hhea` (numberOfHMetrics), `hmtx` (trailing equal advances folded),
/// `maxp` (numGlyphs), `loca`, `glyf`, `cvt `, `fpgm`, `prep`, `gasp`,
/// `OS/2`, a minimal `name` (IDs 0–6), `post` format 3, and a small `cmap`
/// (format 4, the BMP characters of kept glyphs). Layout tables (GSUB, GPOS,
/// GDEF, kern, …), hinting device tables and everything else are dropped:
/// a PDF viewer only needs outlines and hinting for a CIDFontType2 font.
final class TrueTypeSubsetter {
  TrueTypeSubsetter(this.sfnt) {
    final head = sfnt.table('head');
    final maxp = sfnt.table('maxp');
    final loca = sfnt.table('loca');
    final glyf = sfnt.table('glyf');
    if (head == null || maxp == null || loca == null || glyf == null) {
      throw FontFormatException('not a TrueType (glyf) font');
    }
    _glyf = glyf;
    numGlyphs = maxp.u16(4);
    final longLoca = head.i16(50) != 0;
    _offsets = Uint32List(numGlyphs + 1);
    for (var g = 0; g <= numGlyphs; g++) {
      int o;
      if (longLoca) {
        o = loca.inRange(4 * g, 4) ? loca.u32(4 * g) : glyf.length;
      } else {
        o = loca.inRange(2 * g, 2) ? loca.u16(2 * g) * 2 : glyf.length;
      }
      _offsets[g] = o > glyf.length ? glyf.length : o;
    }
    // Make offsets monotone so a malformed loca can't produce negative
    // lengths.
    for (var g = 1; g <= numGlyphs; g++) {
      if (_offsets[g] < _offsets[g - 1]) _offsets[g] = _offsets[g - 1];
    }
  }

  final Sfnt sfnt;
  late final int numGlyphs;
  late final FontReader _glyf;
  late final Uint32List _offsets;

  /// Raw `glyf` data of glyph [gid] (empty for empty glyphs).
  Uint8List glyphData(int gid) {
    if (gid < 0 || gid >= numGlyphs) return Uint8List(0);
    final start = _glyf.base + _offsets[gid];
    final end = _glyf.base + _offsets[gid + 1];
    return Uint8List.sublistView(sfnt.bytes, start, end);
  }

  /// Component glyph IDs of composite glyph [gid] (empty for simple glyphs).
  List<int> components(int gid) {
    final d = glyphData(gid);
    if (d.length < 10) return const [];
    final r = FontReader(ByteData.sublistView(d));
    if (r.i16(0) >= 0) return const [];
    final out = <int>[];
    var o = 10;
    try {
      while (true) {
        final flags = r.u16(o);
        out.add(r.u16(o + 2));
        o += 4;
        o += (flags & 0x0001) != 0 ? 4 : 2; // ARG_1_AND_2_ARE_WORDS
        if ((flags & 0x0008) != 0) {
          o += 2; // WE_HAVE_A_SCALE
        } else if ((flags & 0x0040) != 0) {
          o += 4; // WE_HAVE_AN_X_AND_Y_SCALE
        } else if ((flags & 0x0080) != 0) {
          o += 8; // WE_HAVE_A_TWO_BY_TWO
        }
        if ((flags & 0x0020) == 0) break; // MORE_COMPONENTS
      }
    } on FontFormatException {
      // Truncated composite: keep the components read so far.
    }
    return out;
  }

  /// [glyphs] plus .notdef plus all composite components, recursively.
  /// IDs outside the font are ignored.
  Set<int> closure(Iterable<int> glyphs) {
    final keep = <int>{0};
    final work = <int>[];
    for (final g in glyphs) {
      if (g >= 0 && g < numGlyphs && keep.add(g)) work.add(g);
    }
    work.add(0);
    while (work.isNotEmpty) {
      final g = work.removeLast();
      for (final c in components(g)) {
        if (c < numGlyphs && keep.add(c)) work.add(c);
      }
    }
    return keep;
  }

  /// Builds the subset font file for [glyphs] (closure applied).
  ///
  /// [cmap] provides the character mapping written into the subset's `cmap`
  /// table; when null it is read from the font.
  Uint8List subset(Iterable<int> glyphs, {CmapTable? cmap}) {
    final keep = closure(glyphs);
    var maxGid = 0;
    for (final g in keep) {
      if (g > maxGid) maxGid = g;
    }
    final n = maxGid + 1;

    // glyf + loca
    final glyf = ByteWriter(1024);
    final newOffsets = Uint32List(n + 1);
    for (var g = 0; g < n; g++) {
      newOffsets[g] = glyf.length;
      if (keep.contains(g)) {
        final d = glyphData(g);
        if (d.isNotEmpty) {
          glyf.bytes(d);
          glyf.align(4);
        }
      }
    }
    newOffsets[n] = glyf.length;
    final shortLoca = glyf.length <= 0x1FFFE;
    final loca = ByteWriter((n + 1) * 4);
    for (var g = 0; g <= n; g++) {
      if (shortLoca) {
        loca.u16(newOffsets[g] >> 1);
      } else {
        loca.u32(newOffsets[g]);
      }
    }

    final tables = <String, Uint8List>{};
    tables['glyf'] = glyf.toBytes();
    tables['loca'] = loca.toBytes();

    // head
    final head = _copy('head')!;
    final hd = ByteData.sublistView(head);
    hd.setUint32(8, 0); // checkSumAdjustment, fixed below
    hd.setInt16(50, shortLoca ? 0 : 1);
    tables['head'] = head;

    // maxp
    final maxp = _copy('maxp')!;
    ByteData.sublistView(maxp).setUint16(4, n);
    tables['maxp'] = maxp;

    // hmtx + hhea
    final hhea = _copy('hhea');
    final hmtxR = sfnt.table('hmtx');
    if (hhea == null || hmtxR == null) {
      throw FontFormatException('missing hhea or hmtx table');
    }
    final oldNumH = ByteData.sublistView(hhea).getUint16(34);
    final adv = Uint16List(n);
    final lsb = Int16List(n);
    var lastAdv = 0;
    for (var g = 0; g < n; g++) {
      if (g < oldNumH) {
        if (hmtxR.inRange(4 * g, 4)) {
          lastAdv = hmtxR.u16(4 * g);
          lsb[g] = hmtxR.i16(4 * g + 2);
        }
      } else {
        final o = 4 * oldNumH + 2 * (g - oldNumH);
        if (hmtxR.inRange(o, 2)) lsb[g] = hmtxR.i16(o);
      }
      adv[g] = lastAdv;
    }
    var numH = n;
    while (numH > 1 && adv[numH - 1] == adv[numH - 2]) {
      numH--;
    }
    final hmtx = ByteWriter(4 * n);
    for (var g = 0; g < n; g++) {
      if (g < numH) hmtx.u16(adv[g]);
      hmtx.i16(lsb[g]);
    }
    tables['hmtx'] = hmtx.toBytes();
    ByteData.sublistView(hhea).setUint16(34, numH);
    tables['hhea'] = hhea;

    // Hinting and OS/2: copied verbatim.
    for (final tag in const ['cvt ', 'fpgm', 'prep', 'gasp', 'OS/2']) {
      final t = _copy(tag);
      if (t != null) tables[tag] = t;
    }

    tables['post'] = _post();
    final name = _name();
    if (name != null) tables['name'] = name;
    tables['cmap'] = buildCmapFormat4(cmap ?? CmapTable.parse(sfnt), keep);

    return assembleSfnt(0x00010000, tables);
  }

  Uint8List? _copy(String tag) {
    final b = sfnt.tableBytes(tag);
    return b == null ? null : Uint8List.fromList(b);
  }

  Uint8List _post() {
    final w = ByteWriter(32);
    final p = sfnt.table('post');
    w.u32(0x00030000);
    if (p != null && p.length >= 32) {
      for (var o = 4; o < 32; o += 4) {
        w.u32(p.u32(o));
      }
    } else {
      for (var i = 0; i < 7; i++) {
        w.u32(0);
      }
    }
    return w.toBytes();
  }

  /// A name table with only IDs 0–6 (copyright, family, subfamily, unique
  /// ID, full name, version, PostScript name).
  Uint8List? _name() {
    final r = sfnt.table('name');
    if (r == null) return null;
    try {
      final count = r.u16(2);
      final strOff = r.u16(4);
      final records = <(int, int, int, int, Uint8List)>[];
      for (var i = 0; i < count; i++) {
        final o = 6 + 12 * i;
        final nameId = r.u16(o + 6);
        if (nameId > 6) continue;
        final len = r.u16(o + 8);
        final off = r.u16(o + 10);
        if (!r.inRange(strOff + off, len)) continue;
        final s = Uint8List.sublistView(
          sfnt.bytes,
          r.base + strOff + off,
          r.base + strOff + off + len,
        );
        records.add((r.u16(o), r.u16(o + 2), r.u16(o + 4), nameId, s));
      }
      records.sort((a, b) {
        var c = a.$1.compareTo(b.$1);
        if (c == 0) c = a.$2.compareTo(b.$2);
        if (c == 0) c = a.$3.compareTo(b.$3);
        if (c == 0) c = a.$4.compareTo(b.$4);
        return c;
      });
      final w = ByteWriter();
      w.u16(0);
      w.u16(records.length);
      w.u16(6 + 12 * records.length);
      var off = 0;
      for (final rec in records) {
        w.u16(rec.$1);
        w.u16(rec.$2);
        w.u16(rec.$3);
        w.u16(rec.$4);
        w.u16(rec.$5.length);
        w.u16(off);
        off += rec.$5.length;
      }
      for (final rec in records) {
        w.bytes(rec.$5);
      }
      return w.toBytes();
    } on FontFormatException {
      return null;
    }
  }
}

/// A `cmap` table with one (3,1) format 4 subtable mapping the BMP code
/// points of [cmap] whose glyphs are in [keep].
Uint8List buildCmapFormat4(CmapTable cmap, Set<int> keep) {
  final cps = <int>[];
  cmap.mapping.forEach((cp, g) {
    if (cp < 0xFFFF && g != 0 && keep.contains(g)) cps.add(cp);
  });
  cps.sort();
  // Segments of consecutive code points with consecutive glyph IDs.
  final starts = <int>[];
  final ends = <int>[];
  final deltas = <int>[];
  for (final cp in cps) {
    final g = cmap.mapping[cp]!;
    final d = (g - cp) & 0xFFFF;
    if (ends.isNotEmpty && ends.last == cp - 1 && deltas.last == d) {
      ends[ends.length - 1] = cp;
    } else {
      // Keep the subtable under 64 KB.
      if (starts.length >= 8000) break;
      starts.add(cp);
      ends.add(cp);
      deltas.add(d);
    }
  }
  starts.add(0xFFFF);
  ends.add(0xFFFF);
  deltas.add(1);
  final segCount = starts.length;
  var searchRange = 1;
  var entrySelector = 0;
  while (searchRange * 2 <= segCount) {
    searchRange *= 2;
    entrySelector++;
  }
  searchRange *= 2;
  final sub = ByteWriter(16 + 8 * segCount);
  sub.u16(4);
  sub.u16(16 + 8 * segCount); // length
  sub.u16(0); // language
  sub.u16(segCount * 2);
  sub.u16(searchRange);
  sub.u16(entrySelector);
  sub.u16(segCount * 2 - searchRange);
  for (final e in ends) {
    sub.u16(e);
  }
  sub.u16(0); // reservedPad
  for (final s in starts) {
    sub.u16(s);
  }
  for (final d in deltas) {
    sub.u16(d);
  }
  for (var i = 0; i < segCount; i++) {
    sub.u16(0); // idRangeOffset
  }
  final w = ByteWriter();
  w.u16(0); // version
  w.u16(1); // numTables
  w.u16(3);
  w.u16(1);
  w.u32(12);
  w.bytes(sub.toBytes());
  return w.toBytes();
}

/// Assembles an sfnt file from [tables] (tag → data): sorted table
/// directory, 4-byte padding, table checksums and `head.checkSumAdjustment`.
Uint8List assembleSfnt(int sfntVersion, Map<String, Uint8List> tables) {
  final tags = tables.keys.toList()..sort();
  final numTables = tags.length;
  var searchRange = 1;
  var entrySelector = 0;
  while (searchRange * 2 <= numTables) {
    searchRange *= 2;
    entrySelector++;
  }
  searchRange *= 16;
  final w = ByteWriter(1024);
  w.u32(sfntVersion);
  w.u16(numTables);
  w.u16(searchRange);
  w.u16(entrySelector);
  w.u16(numTables * 16 - searchRange);
  var offset = 12 + 16 * numTables;
  final offsets = <String, int>{};
  for (final tag in tags) {
    final data = tables[tag]!;
    for (final c in tag.codeUnits) {
      w.u8(c);
    }
    w.u32(tableChecksum(data));
    w.u32(offset);
    w.u32(data.length);
    offsets[tag] = offset;
    offset += (data.length + 3) & ~3;
  }
  for (final tag in tags) {
    w.bytes(tables[tag]!);
    w.align(4);
  }
  final out = w.toBytes();
  final headOff = offsets['head'];
  if (headOff != null) {
    final adj = (0xB1B0AFBA - tableChecksum(out)) & 0xFFFFFFFF;
    ByteData.sublistView(out).setUint32(headOff + 8, adj);
  }
  return out;
}

/// The OpenType table checksum (sum of big-endian u32 words, zero-padded).
int tableChecksum(Uint8List data) {
  var sum = 0;
  final n = data.length;
  var i = 0;
  for (; i + 4 <= n; i += 4) {
    sum =
        (sum +
            ((data[i] << 24) |
                (data[i + 1] << 16) |
                (data[i + 2] << 8) |
                data[i + 3])) &
        0xFFFFFFFF;
  }
  if (i < n) {
    var last = 0;
    for (var k = 0; k < 4; k++) {
      last = (last << 8) | (i + k < n ? data[i + k] : 0);
    }
    sum = (sum + last) & 0xFFFFFFFF;
  }
  return sum;
}
