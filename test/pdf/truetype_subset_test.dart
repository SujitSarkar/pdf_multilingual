// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import 'package:pdf_multilingual/src/opentype/sfnt.dart';
import 'package:pdf_multilingual/src/pdf/cmap.dart';
import 'package:pdf_multilingual/src/pdf/sfnt_info.dart';
import 'package:pdf_multilingual/src/pdf/truetype_subset.dart';
import 'package:test/test.dart';

import 'support/fake_shaper.dart';
import 'support/tools.dart';

/// [data] padded with zeros to a multiple of 4.
Uint8List pad4(Uint8List data) {
  final out = Uint8List((data.length + 3) & ~3);
  out.setRange(0, data.length, data);
  return out;
}

void main() {
  group('TrueTypeSubsetter', () {
    late Sfnt bengali;
    late TrueTypeSubsetter sub;
    late List<int> glyphs;

    setUpAll(() {
      bengali = loadSfnt('NotoSansBengali-Regular.ttf');
      sub = TrueTypeSubsetter(bengali);
      final cmap = CmapTable.parse(bengali);
      glyphs = [
        for (final r in 'আমি বাংলায় গান গাই'.runes) cmap.glyphOf(r),
        // conjunct/reph forms without code points
        132, 135, 398,
      ];
    });

    test('keeps glyph IDs and glyph data; unused glyphs are empty', () {
      final out = sub.subset(glyphs);
      final s2 = Sfnt.parse(out);
      final t2 = TrueTypeSubsetter(s2);
      final keep = sub.closure(glyphs);
      var maxGid = 0;
      for (final g in keep) {
        if (g > maxGid) maxGid = g;
      }
      expect(t2.numGlyphs, maxGid + 1);
      for (var g = 0; g < t2.numGlyphs; g++) {
        if (keep.contains(g)) {
          expect(t2.glyphData(g), pad4(sub.glyphData(g)), reason: 'glyph $g');
        } else {
          expect(t2.glyphData(g), isEmpty, reason: 'glyph $g');
        }
      }
      expect(out.length, lessThan(bengali.bytes.length ~/ 4));
    });

    test('keeps advances; drops layout tables; minimal name and post 3', () {
      final out = sub.subset(glyphs);
      final s2 = Sfnt.parse(out);
      final a = SfntInfo.parse(bengali);
      final b = SfntInfo.parse(s2);
      for (final g in sub.closure(glyphs)) {
        expect(b.advance(g), a.advance(g), reason: 'advance of $g');
      }
      expect(b.unitsPerEm, a.unitsPerEm);
      expect(b.postScriptName, a.postScriptName);
      for (final t in ['GSUB', 'GPOS', 'GDEF', 'kern', 'DSIG']) {
        expect(s2.has(t), isFalse, reason: t);
      }
      for (final t in [
        'head',
        'hhea',
        'hmtx',
        'maxp',
        'loca',
        'glyf',
        'post',
        'cmap',
        'name',
        'OS/2',
      ]) {
        expect(s2.has(t), isTrue, reason: t);
      }
      expect(s2.table('post')!.u32(0), 0x00030000);
      expect(s2.table('post')!.length, 32);
    });

    test('composite closure pulls in components', () {
      final latin = loadSfnt('NotoSans-Regular.ttf');
      final t = TrueTypeSubsetter(latin);
      final cmap = CmapTable.parse(latin);
      final aacute = cmap.glyphOf(0xE1); // á: composite of a + acute
      final comps = t.components(aacute);
      expect(comps, isNotEmpty);
      final keep = t.closure([aacute]);
      expect(keep, containsAll([0, aacute, ...comps]));
      final s2 = Sfnt.parse(t.subset([aacute]));
      final t2 = TrueTypeSubsetter(s2);
      for (final c in comps) {
        expect(t2.glyphData(c), pad4(t.glyphData(c)));
      }
      // A glyph that's neither requested nor a component is empty.
      expect(t2.glyphData(cmap.glyphOf(0x61) + 1), isEmpty);

      // Closure is recursive: find any composite whose component is itself
      // composite (if the font has one) and check the grandchildren.
      for (var g = 0; g < t.numGlyphs; g++) {
        for (final c in t.components(g)) {
          final gc = t.components(c);
          if (gc.isNotEmpty) {
            expect(t.closure([g]), containsAll(gc));
            return;
          }
        }
      }
    });

    test('loads in fontTools with valid checksums', () {
      final out = sub.subset(glyphs);
      final path = writeTemp('bn_subset.ttf', out);
      final res = fontTools(
        r'''
import sys
from fontTools.ttLib import TTFont
f = TTFont(sys.argv[1], checkChecksums=2)
f.ensureDecompiled()
print(f['maxp'].numGlyphs, f['hhea'].numberOfHMetrics, f['head'].indexToLocFormat)
# whole-file checksum must be 0xB1B0AFBA
data = open(sys.argv[1], 'rb').read()
data += b'\0' * ((4 - len(data) % 4) % 4)
s = 0
for i in range(0, len(data), 4):
    s = (s + int.from_bytes(data[i:i+4], 'big')) & 0xFFFFFFFF
print(hex(s))
print(sorted(f.keys()))
''',
        [path],
      );
      final lines = res.trim().split('\n');
      expect(lines[1], '0xb1b0afba');
      expect(lines[2], contains("'glyf'"));
      final ttx = runTool('ttx', ['-l', path]);
      expect(ttx.exitCode, 0);
      expect(ttx.stdout as String, contains('glyf'));
    }, skip: skipUnless(['ttx']));

    test('hmtx folds trailing equal advances', () {
      // A subset ending in glyphs that share one advance.
      final info = SfntInfo.parse(bengali);
      var g = 10;
      while (info.advance(g) != info.advance(g + 1)) {
        g++;
      }
      final s2 = Sfnt.parse(sub.subset([g, g + 1]));
      final numH = s2.table('hhea')!.u16(34);
      expect(numH, lessThanOrEqualTo(g + 1));
      final b = SfntInfo.parse(s2);
      expect(b.advance(g + 1), info.advance(g + 1));
      expect(b.advance(g), info.advance(g));
    });

    test('long loca when the glyph data is large', () {
      final all = List.generate(sub.numGlyphs, (i) => i);
      final s2 = Sfnt.parse(sub.subset(all));
      final glyfLen = s2.tables['glyf']!.length;
      expect(s2.table('head')!.i16(50), glyfLen > 0x1FFFE ? 1 : 0);
      final t2 = TrueTypeSubsetter(s2);
      for (var g = 0; g < sub.numGlyphs; g += 37) {
        expect(t2.glyphData(g), pad4(sub.glyphData(g)));
      }
    });

    test('cmap of the subset maps kept characters only', () {
      final s2 = Sfnt.parse(sub.subset(glyphs));
      final c2 = CmapTable.parse(s2);
      final c1 = CmapTable.parse(bengali);
      final keep = sub.closure(glyphs);
      for (final e in c2.mapping.entries) {
        expect(keep, contains(e.value));
        expect(c1.mapping[e.key], e.value);
      }
      expect(c2.glyphOf('আ'.runes.first), c1.glyphOf('আ'.runes.first));
    });
  });

  test('tableChecksum pads the last word', () {
    expect(tableChecksum(Uint8List.fromList([0, 0, 0, 1, 0x80])), 0x80000001);
  });
}
