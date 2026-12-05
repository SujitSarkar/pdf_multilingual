// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Unit tests of the OpenType shaping port: option parsing, tags, buffer
// helpers, shaper routing, syllabic and vowel-constraint helpers, CFF, and
// the string / code point shaping APIs. Expected values come from hb-shape
// 15.2.0 on the fonts in test/fonts.

@TestOn('vm')
library;

import 'dart:io';

import 'package:pdf_multilingual/src/opentype/font.dart';
import 'package:pdf_multilingual/src/shaping/buffer.dart';
import 'package:pdf_multilingual/src/shaping/ot_tag.dart';
import 'package:pdf_multilingual/src/shaping/serialize.dart';
import 'package:pdf_multilingual/src/shaping/shape.dart';
import 'package:pdf_multilingual/src/shaping/shapers/registry.dart';
import 'package:pdf_multilingual/src/shaping/types.dart';
import 'package:pdf_multilingual/src/shaping/unicode_funcs.dart' as uf;
import 'package:test/test.dart';

OtFont _font(String name) => OtFont(File('test/fonts/$name').readAsBytesSync());

List<int> _glyphs(ShapedRun r) => r.glyphs.toList();
List<int> _clusters(ShapedRun r) => r.clusters.toList();
List<int> _advances(ShapedRun r) => r.xAdvances.toList();

Buffer _buffer(List<int> cps, String script) {
  final b = Buffer();
  for (var i = 0; i < cps.length; i++) {
    b.add(cps[i], i);
  }
  for (var i = 0; i < b.len; i++) {
    uf.setUnicodeProps(b, i);
  }
  b.script = scriptFromString(script);
  return b;
}

List<int> _cps(Buffer b) => [for (var i = 0; i < b.len; i++) b.cp[i]];

void main() {
  group('options', () {
    test('Feature.parse', () {
      final liga = Feature.parse('-liga');
      expect(liga.tag, tag4('liga'));
      expect(liga.value, 0);
      expect(liga.start, 0);
      expect(liga.end, Feature.globalEnd);

      final kern = Feature.parse('kern[1:3]=0');
      expect(kern.tag, tag4('kern'));
      expect(kern.value, 0);
      expect(kern.start, 1);
      expect(kern.end, 3);

      expect(Feature.parse('ss01=2').value, 2);
      expect(Feature.parse('+smcp').value, 1);
    });

    test('Variation.parse and Direction.parse', () {
      final v = Variation.parse('wght=700');
      expect(v.tag, tag4('wght'));
      expect(v.value, 700);
      expect(Direction.parse('rtl'), Direction.rtl);
      expect(Direction.parse('TTB'), Direction.ttb);
      expect(Direction.parse('x'), isNull);
      expect(Direction.rtl.isHorizontal, isTrue);
    });
  });

  group('tags', () {
    test('script from string', () {
      expect(scriptFromString('deva'), tag4('Deva'));
      expect(scriptFromString('Latn'), tag4('Latn'));
      expect(scriptIsRtl(tag4('Arab')), isTrue);
      expect(scriptIsRtl(tag4('Latn')), isFalse);
    });

    test('OpenType tags for script and language', () {
      final (scripts, langs) = otTagsFromScriptAndLanguage(tag4('Deva'), 'hi');
      expect(scripts, [tag4('dev3'), tag4('dev2'), tag4('deva')]);
      expect(langs, [tag4('HIN ')]);
      final (s2, l2) = otTagsFromScriptAndLanguage(tag4('Latn'), null);
      expect(s2, [tag4('latn')]);
      expect(l2, isEmpty);
    });
  });

  group('buffer', () {
    test('mergeClusters and reverse', () {
      final b = _buffer([0x61, 0x62, 0x63, 0x64], 'latn');
      b.mergeClusters(1, 3);
      expect([for (var i = 0; i < b.len; i++) b.cluster[i]], [0, 1, 1, 3]);
      b.reverse();
      expect(_cps(b), [0x64, 0x63, 0x62, 0x61]);
    });

    test('output buffer round trip', () {
      final b = _buffer([0x61, 0x62], 'latn');
      b.clearOutput();
      b.idx = 0;
      b.nextGlyph();
      b.outputGlyph(0x78);
      b.nextGlyph();
      b.sync();
      expect(_cps(b), [0x61, 0x78, 0x62]);
    });
  });

  group('shaper registry', () {
    final dflt = tag4('DFLT');
    test('routes like hb_ot_shaper_categorize', () {
      expect(
        categorizeShaper(tag4('Thai'), Direction.ltr, tag4('thai')),
        same(thaiShaper),
      );
      expect(
        categorizeShaper(tag4('Hebr'), Direction.rtl, tag4('hebr')),
        same(hebrewShaper),
      );
      expect(
        categorizeShaper(tag4('Hang'), Direction.ltr, tag4('hang')),
        same(hangulShaper),
      );
      expect(
        categorizeShaper(tag4('Latn'), Direction.ltr, tag4('latn')),
        same(defaultShaper),
      );
      expect(
        categorizeShaper(tag4('Deva'), Direction.ltr, tag4('dev2')),
        same(indicShaper),
      );
      expect(
        categorizeShaper(tag4('Deva'), Direction.ltr, dflt),
        same(defaultShaper),
      );
      expect(
        categorizeShaper(tag4('Deva'), Direction.ltr, tag4('dev3')),
        same(useShaper),
      );
      expect(
        categorizeShaper(tag4('Arab'), Direction.rtl, dflt),
        same(arabicShaper),
      );
      expect(
        categorizeShaper(tag4('Syrc'), Direction.rtl, dflt),
        same(defaultShaper),
      );
      expect(
        categorizeShaper(tag4('Mymr'), Direction.ltr, tag4('mym2')),
        same(myanmarShaper),
      );
      expect(
        categorizeShaper(tag4('Bali'), Direction.ltr, tag4('bali')),
        same(useShaper),
      );
    });

    test('placeholders are flagged', () {
      for (final s in [
        arabicShaper,
      ]) {
        expect(s.isPlaceholder, isTrue, reason: s.name);
      }
      for (final s in [defaultShaper, hebrewShaper, hangulShaper, thaiShaper]) {
        expect(s.isPlaceholder, isFalse, reason: s.name);
      }
      expect(useShaper.isPlaceholder, isFalse, reason: useShaper.name);
      for (final s in [indicShaper, khmerShaper, myanmarShaper, myanmarZawgyiShaper]) {
        expect(s.isPlaceholder, isFalse, reason: s.name);
      }
    });

    test('shaperFor picks the plan shaper', () {
      expect(
        shaperFor(_font('NotoSansThai-Regular.ttf'), [0x0E01]).name,
        'thai',
      );
      expect(shaperFor(_font('NotoSans-Regular.ttf'), [0x61]).name, 'default');
    });
  });

  group('vowel constraints', () {
    List<int> run(List<int> cps, String script, {int flags = 0}) {
      final b = _buffer(cps, script)..flags = flags;
      preprocessTextVowelConstraints(null, b, null);
      return _cps(b);
    }

    test('inserts a dotted circle in look-alike vowel sequences', () {
      expect(run([0x0905, 0x093E], 'deva'), [0x0905, 0x25CC, 0x093E]);
      expect(run([0x0B85, 0x0BC2], 'taml'), [0x0B85, 0x25CC, 0x0BC2]);
      expect(run([0x0930, 0x094D, 0x0907], 'deva'), [
        0x0930,
        0x094D,
        0x25CC,
        0x0907,
      ]);
    });

    test('default ignorables are transparent', () {
      expect(run([0x0905, 0x200D, 0x093E], 'deva'), [
        0x0905,
        0x200D,
        0x25CC,
        0x093E,
      ]);
    });

    test('leaves other sequences and scripts alone', () {
      expect(run([0x0905, 0x0915], 'deva'), [0x0905, 0x0915]);
      expect(run([0x0905, 0x093E], 'latn'), [0x0905, 0x093E]);
      expect(
        run(
          [0x0905, 0x093E],
          'deva',
          flags: BufferFlags.doNotInsertDottedCircle,
        ),
        [0x0905, 0x093E],
      );
    });
  });

  group('syllabic', () {
    test('recordSyllableCut splits over-long syllables', () {
      final b = _buffer(List.filled(70, 0x0915), 'deva');
      const syllable = (1 << 4) | 2;
      for (var i = 0; i < b.len; i++) {
        b.setSyllable(i, syllable);
      }
      recordSyllableCut(b, 0, maxSyllableLength);
      for (var i = 0; i < b.len; i++) {
        expect(b.cluster[i], 0);
        expect(b.syllable(i), i < 64 ? (2 << 4) | 2 : syllable);
      }
      // Short syllables are untouched.
      final c = _buffer([0x0915, 0x093F], 'deva');
      recordSyllableCut(c, 0, 2);
      expect([c.cluster[0], c.cluster[1]], [0, 1]);
    });
  });

  group('CFF', () {
    test('glyph names and extents (CFF, CFF2, CID)', () {
      final cff = _font('TestCFF-Regular.otf');
      final cff2 = _font('TestCFF2-Regular.otf');
      final cid = _font('TestCFFCID-Regular.otf');
      expect(cff.cff!.isValid, isTrue);
      expect(cff.glyphName(2), 'A');
      expect(cff.glyphName(0), '.notdef');
      expect(cid.cff!.glyphName(2), isNull);
      for (final f in [cff, cff2, cid]) {
        final e = f.glyphExtents(2, const [], 1, 1)!;
        expect(
          [e.xBearing, e.yBearing, e.width, e.height],
          [20, 700, 560, -700],
        );
        final n = f.glyphExtents(0, const [], 1, 1)!;
        expect(
          [n.xBearing, n.yBearing, n.width, n.height],
          [50, 700, 400, -700],
        );
      }
    });

    test('serializes like hb-shape', () {
      final f = _font('TestCFF-Regular.otf');
      final r = shapeString(f, 'Ab');
      expect(serializeGlyphsText(f, r), '[A=0+600|.notdef=1+500]');
      expect(serializeGlyphsText(f, r, glyphNames: false), '[2=0+600|0=1+500]');
    });
  });

  group('shapeString / shapeCodepoints', () {
    final noto = _font('NotoSans-Regular.ttf');

    test('UTF-16 clusters across a surrogate pair', () {
      final r = shapeString(noto, 'Ta\u{1F600}x');
      expect(_glyphs(r), [55, 68, 0, 91]);
      expect(_clusters(r), [0, 1, 2, 4]);
      expect(_advances(r), [476, 561, 600, 529]);
    });

    test('sub-range keeps clusters relative to the whole string', () {
      final r = shapeString(noto, 'xTay', start: 1, end: 3);
      expect(_glyphs(r), [55, 68]);
      expect(_clusters(r), [1, 2]);
    });

    test('features', () {
      expect(_glyphs(shapeString(noto, 'fi')), [1654]);
      final off = shapeString(noto, 'fi', features: [Feature.parse('-liga')]);
      expect(_advances(off), [344, 258]);
      expect(_clusters(off), [0, 1]);
    });

    test('code point API with explicit clusters', () {
      final r = shapeCodepoints(
        noto,
        [0x54, 0x61],
        clusters: [10, 20],
        options: const ShapeOptions(bot: true),
      );
      expect(_glyphs(r), [55, 68]);
      expect(_clusters(r), [10, 20]);
    });

    test('RTL with marks (Hebrew shaper)', () {
      final he = _font('NotoSansHebrew-Regular.ttf');
      final r = shapeString(he, 'שָׁלוֹם');
      expect(r.direction, Direction.rtl);
      expect(_glyphs(r), [23, 46, 124, 55, 79, 100, 96]);
      expect(_clusters(r), [6, 4, 4, 3, 0, 0, 0]);
      expect(_advances(r), [684, 0, 291, 522, 0, 0, 730]);
      expect(r.xOffsets.toList(), [0, 82, -10, 0, 227, 539, 0]);
    });
  });
}
