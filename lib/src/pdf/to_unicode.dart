// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:convert';
import 'dart:typed_data';

/// Builds a ToUnicode CMap (PDF 32000-1 §9.10.3) for a font whose character
/// codes are 2-byte CIDs equal to glyph IDs (`Identity-H`).
///
/// [map] maps glyph ID → Unicode text. A target may hold several code
/// points (ligatures, conjuncts) and supplementary-plane characters, which
/// are written as UTF-16BE surrogate pairs. Empty targets are skipped.
///
/// Output is compact: runs of consecutive glyph IDs whose targets are
/// consecutive (same length, only the last UTF-16 unit incrementing, no
/// carry out of its low byte, same high byte of the glyph ID) become
/// `bfrange` entries; everything else is `bfchar`. Each block holds at most
/// 100 entries, as the spec requires.
Uint8List buildToUnicodeCMap(Map<int, String> map) {
  final gids =
      map.keys
          .where((g) => g >= 0 && g <= 0xFFFF && map[g]!.isNotEmpty)
          .toList()
        ..sort();
  final ranges = <(int, int, List<int>)>[]; // first gid, last gid, dst units
  final chars = <(int, List<int>)>[];

  var i = 0;
  while (i < gids.length) {
    final g0 = gids[i];
    final u0 = map[g0]!.codeUnits;
    var j = i + 1;
    while (j < gids.length) {
      final g = gids[j];
      final k = j - i;
      if (g != g0 + k || (g >> 8) != (g0 >> 8)) break;
      final u = map[g]!.codeUnits;
      if (u.length != u0.length) break;
      var same = true;
      for (var t = 0; t < u.length - 1; t++) {
        if (u[t] != u0[t]) {
          same = false;
          break;
        }
      }
      final last0 = u0[u0.length - 1];
      if (!same ||
          u[u.length - 1] != last0 + k ||
          (last0 & 0xFF) + k > 0xFF ||
          _isSurrogate(u[u.length - 1])) {
        break;
      }
      j++;
    }
    if (j - i >= 2) {
      ranges.add((g0, gids[j - 1], u0));
    } else {
      chars.add((g0, u0));
    }
    i = j;
  }

  final sb = StringBuffer()
    ..write(
      '/CIDInit /ProcSet findresource begin\n'
      '12 dict begin\n'
      'begincmap\n'
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n'
      '/CMapName /Adobe-Identity-UCS def\n'
      '/CMapType 2 def\n'
      '1 begincodespacerange\n'
      '<0000> <FFFF>\n'
      'endcodespacerange\n',
    );
  for (var b = 0; b < chars.length; b += 100) {
    final end = b + 100 < chars.length ? b + 100 : chars.length;
    sb.write('${end - b} beginbfchar\n');
    for (var k = b; k < end; k++) {
      sb
        ..write('<')
        ..write(_hex4(chars[k].$1))
        ..write('> <')
        ..write(_hexUnits(chars[k].$2))
        ..write('>\n');
    }
    sb.write('endbfchar\n');
  }
  for (var b = 0; b < ranges.length; b += 100) {
    final end = b + 100 < ranges.length ? b + 100 : ranges.length;
    sb.write('${end - b} beginbfrange\n');
    for (var k = b; k < end; k++) {
      final r = ranges[k];
      sb
        ..write('<')
        ..write(_hex4(r.$1))
        ..write('> <')
        ..write(_hex4(r.$2))
        ..write('> <')
        ..write(_hexUnits(r.$3))
        ..write('>\n');
    }
    sb.write('endbfrange\n');
  }
  sb.write(
    'endcmap\n'
    'CMapName currentdict /CMap defineresource pop\n'
    'end\n'
    'end\n',
  );
  return Uint8List.fromList(latin1.encode(sb.toString()));
}

bool _isSurrogate(int u) => u >= 0xD800 && u <= 0xDFFF;

String _hex4(int v) => v.toRadixString(16).toUpperCase().padLeft(4, '0');

String _hexUnits(List<int> units) {
  final sb = StringBuffer();
  for (final u in units) {
    sb.write(_hex4(u));
  }
  return sb.toString();
}

/// Parses the `bfchar`/`bfrange` sections of a ToUnicode CMap produced by
/// [buildToUnicodeCMap] (or any CMap using the same syntax) back into a
/// glyph ID → text map. Intended for tests and diagnostics.
Map<int, String> parseToUnicodeCMap(String cmap) {
  final out = <int, String>{};
  final hex = RegExp(r'<([0-9A-Fa-f]*)>');
  String units(String h) {
    final codes = <int>[];
    for (var i = 0; i + 4 <= h.length; i += 4) {
      codes.add(int.parse(h.substring(i, i + 4), radix: 16));
    }
    return String.fromCharCodes(codes);
  }

  var mode = '';
  for (final line in const LineSplitter().convert(cmap)) {
    final t = line.trim();
    if (t.endsWith('beginbfchar')) {
      mode = 'char';
      continue;
    }
    if (t.endsWith('beginbfrange')) {
      mode = 'range';
      continue;
    }
    if (t == 'endbfchar' || t == 'endbfrange') {
      mode = '';
      continue;
    }
    final m = hex.allMatches(t).map((e) => e.group(1)!).toList();
    if (mode == 'char' && m.length == 2) {
      out[int.parse(m[0], radix: 16)] = units(m[1]);
    } else if (mode == 'range' && m.length == 3) {
      final a = int.parse(m[0], radix: 16);
      final b = int.parse(m[1], radix: 16);
      final base = units(m[2]).codeUnits;
      for (var g = a; g <= b; g++) {
        final u = List.of(base);
        u[u.length - 1] += g - a;
        out[g] = String.fromCharCodes(u);
      }
    }
  }
  return out;
}
