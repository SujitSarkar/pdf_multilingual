// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:convert';

import 'package:pdf_multilingual/src/pdf/to_unicode.dart';
import 'package:test/test.dart';

String cmapOf(Map<int, String> m) => latin1.decode(buildToUnicodeCMap(m));

void main() {
  group('buildToUnicodeCMap', () {
    test('single, multi-code-point and supplementary targets round-trip', () {
      final m = {
        3: 'A',
        7: 'ক্ষ', // conjunct: 3 code points
        9: 'ffi',
        12: '😀', // U+1F600 -> surrogate pair
        13: '𝐀b', // supplementary + BMP
      };
      final cmap = cmapOf(m);
      expect(cmap, contains('<0003> <0041>'));
      expect(cmap, contains('<0007> <099509CD09B7>'));
      expect(cmap, contains('<000C> <D83DDE00>'));
      expect(parseToUnicodeCMap(cmap), m);
    });

    test('has the CMap boilerplate and the 2-byte codespace', () {
      final cmap = cmapOf({1: 'a'});
      expect(cmap, startsWith('/CIDInit /ProcSet findresource begin'));
      expect(cmap, contains('/CMapType 2 def'));
      expect(
        cmap,
        contains('1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange'),
      );
      expect(cmap.trim(), endsWith('end'));
    });

    test('consecutive glyphs with consecutive targets become bfrange', () {
      final m = {
        for (var g = 10; g < 36; g++) g: String.fromCharCode(0x41 + g - 10),
      };
      final cmap = cmapOf(m);
      expect(
        cmap,
        contains('1 beginbfrange\n<000A> <0023> <0041>\nendbfrange'),
      );
      expect(cmap, isNot(contains('beginbfchar')));
      expect(parseToUnicodeCMap(cmap), m);
    });

    test('ranges never cross a glyph high byte or a target low-byte carry', () {
      final m = {
        for (var g = 0xF0; g < 0x110; g++) g: String.fromCharCode(0x4E00 + g),
        for (var g = 0x200; g < 0x210; g++)
          g: String.fromCharCode(0x30F8 + g - 0x200),
      };
      final cmap = cmapOf(m);
      final ranges = RegExp(
        r'<([0-9A-F]{4})> <([0-9A-F]{4})> <([0-9A-F]+)>',
      ).allMatches(cmap).toList();
      for (final r in ranges) {
        final a = int.parse(r.group(1)!, radix: 16);
        final b = int.parse(r.group(2)!, radix: 16);
        final dst = r.group(3)!;
        final last = int.parse(dst.substring(dst.length - 4), radix: 16);
        expect(a >> 8, b >> 8, reason: 'range ${r.group(0)} crosses high byte');
        expect(
          (last & 0xFF) + (b - a),
          lessThanOrEqualTo(0xFF),
          reason: 'range ${r.group(0)} carries',
        );
      }
      expect(parseToUnicodeCMap(cmap), m);
    });

    test('at most 100 entries per block', () {
      // Non-consecutive targets force bfchar entries.
      final m = {
        for (var g = 1; g <= 250; g++)
          g * 2: String.fromCharCode(0x100 + g * 3),
      };
      final cmap = cmapOf(m);
      final counts = RegExp(
        r'(\d+) beginbfchar',
      ).allMatches(cmap).map((e) => int.parse(e.group(1)!)).toList();
      expect(counts, [100, 100, 50]);
      expect(parseToUnicodeCMap(cmap), m);

      final r = {for (var g = 0; g < 256 * 150; g += 2) g: 'x'};
      final rc = cmapOf(r);
      for (final e in RegExp(r'(\d+) begin(bfchar|bfrange)').allMatches(rc)) {
        expect(int.parse(e.group(1)!), lessThanOrEqualTo(100));
      }
    });

    test('skips empty targets and is empty-safe', () {
      final cmap = cmapOf({1: '', 2: 'x'});
      expect(parseToUnicodeCMap(cmap), {2: 'x'});
      expect(parseToUnicodeCMap(cmapOf({})), isEmpty);
    });
  });
}
