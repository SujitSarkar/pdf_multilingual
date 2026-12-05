// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf_multilingual/src/pdf/shaped_pdf_font.dart';
import 'package:pdf_multilingual/src/shaping/types.dart';
import 'package:test/test.dart';

import 'support/content.dart';
import 'support/fake_shaper.dart';

String streamText(PdfStream s) => latin1.decode(s.output());

void main() {
  late PdfDocument doc;
  late ShapedPdfFont font;
  late FakeShaper fake;
  double width(int g) => font.info.advance(g) * 1000 / font.info.unitsPerEm;

  setUp(() {
    doc = PdfDocument();
    final sf = loadSfnt('NotoSans-Regular.ttf');
    fake = FakeShaper(sf);
    font = ShapedPdfFont(doc, sf, shaper: fake.call, coverage: fake.covers);
  });

  /// Expected origin of every glyph (text space units) for [run] at [size].
  List<(int, double, double)> expected(
    ShapedRun run,
    double size, {
    double rise = 0,
    double charSpace = 0,
  }) {
    final out = <(int, double, double)>[];
    var pen = 0.0;
    final k = size / run.unitsPerEm;
    for (var i = 0; i < run.length; i++) {
      out.add((
        run.glyphs[i],
        pen + run.xOffsets[i] * k,
        rise + run.yOffsets[i] * k,
      ));
      pen += run.xAdvances[i] * k;
      final lastOfCluster =
          i == run.length - 1 || run.clusters[i + 1] != run.clusters[i];
      if (lastOfCluster) pen += charSpace;
    }
    return out;
  }

  /// Checks every glyph of [exp] was drawn at its position. Other glyphs
  /// may only be the empty spacer that closes ActualText spans.
  void expectPlaced(Interpreted r, List<(int, double, double)> exp) {
    final runGids = {for (final e in exp) e.$1};
    final drawn = r.glyphs.where((p) => runGids.contains(p.gid)).toList();
    final extra = r.glyphs.where((p) => !runGids.contains(p.gid)).toList();
    for (final p in extra) {
      expect(font.info.advance(p.gid), anyOf(0, isPositive));
      expect(p.actualText, isNotNull, reason: 'spacer only inside spans');
    }
    expect(drawn.length, exp.length);
    // Order inside a cluster may differ from the run; match greedily.
    for (final (g, x, y) in exp) {
      final i = drawn.indexWhere(
        (p) => p.gid == g && (p.x - x).abs() < 0.01 && (p.y - y).abs() < 0.01,
      );
      expect(i, isNot(-1), reason: 'glyph $g at ($x, $y) in ${r.glyphs}');
      drawn.removeAt(i);
    }
  }

  group('putShapedRun', () {
    test('x/y offsets and multi-glyph clusters land where the run says', () {
      final a = fake.cmap.glyphOf(0x61);
      final b = fake.cmap.glyphOf(0x62);
      final acute = fake.cmap.glyphOf(0x301);
      final grave = fake.cmap.glyphOf(0x300);
      final r = buildRun(
        [a, acute, grave, b, a],
        clusters: [0, 0, 0, 3, 4],
        advances: [560, 0, 0, 610, 540], // kerning: last advance shortened
        xOffsets: [0, -300, -280, 15, 0],
        yOffsets: [0, 0, 180, 0, -40],
      );
      final s = PdfStream();
      font.putShapedRun(s, r, 'á̀ba', fontSize: 20);
      final text = streamText(s);
      final res = interpret(text, width, fontSize: 20);
      expectPlaced(res, expected(r, 20));
      expect(res.finalX, closeTo(r.advanceWidth * 20 / 1000, 0.01));
      expect(res.finalRise, 0);
      expect(res.ops.where((o) => o == 'Ts'), isNotEmpty);
      expect(text, isNot(endsWith('[')));
    });

    test('rise and Tc: marks keep their base, spacing between clusters', () {
      final a = fake.cmap.glyphOf(0x61);
      final acute = fake.cmap.glyphOf(0x301);
      final r = buildRun(
        [a, acute, a],
        clusters: [0, 0, 2],
        advances: [560, 0, 560],
        xOffsets: [0, -280, 0],
        yOffsets: [0, 120, 0],
      );
      final s = PdfStream();
      font.putShapedRun(s, r, 'áa', fontSize: 10, rise: 3, charSpace: 2);
      final res = interpret(
        streamText(s),
        width,
        fontSize: 10,
        rise: 3,
        charSpace: 2,
      );
      expectPlaced(res, expected(r, 10, rise: 3, charSpace: 2));
      expect(res.finalRise, 3, reason: 'rise restored to the base value');
    });

    test('empty run writes nothing', () {
      final s = PdfStream();
      font.putShapedRun(
        s,
        ShapedRun.empty(1000, Direction.ltr),
        '',
        fontSize: 12,
      );
      expect(s.offset, 0);
    });

    test('glyph IDs outside the font become .notdef', () {
      final s = PdfStream();
      font.putShapedRun(
        s,
        buildRun([60000], advances: [500]),
        'x',
        fontSize: 12,
      );
      expect(streamText(s), contains('<0000>'));
      expect(font.usedGlyphs, [0]);
    });

    test('10k glyphs', () {
      final text = List.filled(1000, 'abcdefghij').join();
      final r = fake(text);
      expect(r.length, 10000);
      final sw = Stopwatch()..start();
      final s = PdfStream();
      font.putShapedRun(s, r, text, fontSize: 12);
      sw.stop();
      final res = interpret(streamText(s), width, fontSize: 12);
      expect(res.glyphs.length, 10000);
      expect(res.finalX, closeTo(r.advanceWidth * 12 / 1000, 0.05));
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(font.toUnicodeMap.values.toSet(), 'abcdefghij'.split('').toSet());
    });
  });

  group('putText inside drawString', () {
    String drawString(String text, {String prologue = '/F1 12 Tf 0 Tc 3 Ts '}) {
      final s = PdfStream();
      s.putString('BT ${prologue}10 20 Td [');
      font.putText(s, text);
      s.putString(']TJ ET ');
      return streamText(s);
    }

    test('restores the rise drawString set and leaves a valid TJ', () {
      // Shaper with a raised mark.
      final a = fake.cmap.glyphOf(0x61);
      final acute = fake.cmap.glyphOf(0x301);
      final sf = loadSfnt('NotoSans-Regular.ttf');
      final f = ShapedPdfFont(
        doc,
        sf,
        shaper: (_) => buildRun(
          [a, acute],
          clusters: [0, 0],
          advances: [560, 0],
          xOffsets: [0, -280],
          yOffsets: [0, 200],
        ),
        coverage: (_) => true,
      );
      font = f;
      final out = drawString('á');
      final res = interpret(out, width);
      expect(res.finalRise, 3);
      final mark = res.glyphs.firstWhere((p) => p.gid == acute);
      expect(mark.y, closeTo(3 + 200 * 12 / 1000, 1e-6));
      expect(res.glyphs.firstWhere((p) => p.gid == a).y, 3);
      expect(out, contains('5.4 Ts'));
      expect(out, endsWith(']TJ ET '));
    });

    test('verbose prologue with comments is understood', () {
      final a = fake.cmap.glyphOf(0x61);
      final sf = loadSfnt('NotoSans-Regular.ttf');
      font = ShapedPdfFont(
        doc,
        sf,
        shaper: (_) =>
            buildRun([a, a], advances: [560, 560], yOffsets: [0, 100]),
        coverage: (_) => true,
      );
      final out = drawString(
        'aa',
        prologue: '   % beginText()\n/F1 12 Tf 0 Tc  % setFont\n',
      );
      final res = interpret(out, width);
      expect(res.glyphs[1].y, closeTo(1.2, 1e-6));
      expect(res.finalRise, 0);
    });

    test('without a drawString prologue, y offsets are dropped safely', () {
      final s = PdfStream();
      s.putString('[');
      font.putText(s, 'ab');
      s.putString(']TJ');
      final out = streamText(s);
      expect(out, isNot(contains('Ts')));
      expect(() => interpret(out, width, fontSize: 12), returnsNormally);
    });

    test('empty string', () {
      expect(drawString(''), 'BT /F1 12 Tf 0 Tc 3 Ts 10 20 Td []TJ ET ');
    });
  });

  group('text extraction decisions', () {
    test('reordered and many-to-many clusters get ActualText', () {
      // সেবা as HarfBuzz shapes it with Noto Sans Bengali: [e-sign, sa]
      // [ba, aa]; কি: [i-sign, ka]; র্ক: [ka, reph]; ক্ষ: one glyph.
      final sf = loadSfnt('NotoSansBengali-Regular.ttf');
      final runs = <String, ShapedRun>{
        'সেবা': buildRun(
          [398, 55, 47, 59],
          clusters: [0, 0, 2, 2],
          advances: [361, 623, 596, 266],
        ),
        'কি': buildRun([60, 25], clusters: [0, 0], advances: [266, 807]),
        'র্ক': buildRun(
          [25, 132],
          clusters: [0, 0],
          advances: [807, 0],
          xOffsets: [0, -361],
        ),
        'ক্ষ': buildRun([135], clusters: [0], advances: [859]),
      };
      final f = ShapedPdfFont(
        doc,
        sf,
        shaper: (t) => runs[t]!,
        coverage: (_) => true,
      );
      final at = <String, List<String?>>{};
      for (final w in runs.keys) {
        final s = PdfStream();
        f.putShapedRun(s, runs[w]!, w, fontSize: 10);
        final res = interpret(
          streamText(s),
          (g) => f.info.advance(g) * 1000 / f.info.unitsPerEm,
          fontSize: 10,
        );
        final gids = runs[w]!.glyphs.toSet();
        at[w] = [
          for (final p in res.glyphs)
            if (gids.contains(p.gid)) p.actualText,
        ];
      }
      expect(at['সেবা'], ['সে', 'সে', null, null]);
      expect(at['কি'], ['কি', 'কি']);
      // The reph (zero advance) sits in an empty-ActualText span.
      expect(at['র্ক'], ['র্ক', '']);
      expect(at['ক্ষ'], [null]);
      final map = f.toUnicodeMap;
      expect(map[135], 'ক্ষ', reason: 'ligature maps to its cluster');
      expect(map[55], 'স');
      expect(map[398], 'ে');
      expect(map[132], 'র্', reason: 'reph: best-effort fallback');
    });

    test('a glyph reused for different text falls back to ActualText', () {
      final s = PdfStream();
      // .notdef for two different missing characters.
      font.putShapedRun(s, buildRun([0], advances: [600]), '中', fontSize: 10);
      font.putShapedRun(s, buildRun([0], advances: [600]), '文', fontSize: 10);
      final out = streamText(s);
      expect(font.toUnicodeMap[0], '中');
      expect(out, contains('/ActualText<FEFF6587>'));
      expect(out, isNot(contains('/ActualText<FEFF4E2D>')));
    });

    test('code point clusters map supplementary characters correctly', () {
      final sf = loadSfnt('NotoSans-Regular.ttf');
      final a = fake.cmap.glyphOf(0x61);
      final b = fake.cmap.glyphOf(0x62);
      // 'a😀b': code point clusters 0, 1, 2 (UTF-16 would be 0, 1, 3).
      final r = buildRun(
        [a, 0, b],
        clusters: [0, 1, 2],
        advances: [500, 600, 500],
      );
      final f = ShapedPdfFont(
        doc,
        sf,
        shaper: (_) => r,
        coverage: (_) => true,
        clusterUnits: ClusterUnits.codePoints,
      );
      f.putShapedRun(PdfStream(), r, 'a😀b', fontSize: 10);
      expect(f.toUnicodeMap, {a: 'a', 0: '😀', b: 'b'});
    });

    test('non-monotone clusters: one span with the whole text', () {
      final a = fake.cmap.glyphOf(0x61);
      final b = fake.cmap.glyphOf(0x62);
      final r = buildRun([b, a], clusters: [1, 0], advances: [500, 500]);
      final s = PdfStream();
      font.putShapedRun(s, r, 'ab', fontSize: 10);
      final res = interpret(streamText(s), width, fontSize: 10);
      expect(
        res.glyphs
            .where((p) => p.gid == a || p.gid == b)
            .map((p) => p.actualText),
        ['ab', 'ab'],
      );
    });

    test('RTL clusters: base drawn first, text in visual order', () {
      final sf = loadSfnt('NotoSansArabic-Regular.ttf');
      // مَ: HarfBuzz visual order [fatha (dx 142, dy -100), meem].
      final r = buildRun(
        [370, 79],
        clusters: [0, 0],
        advances: [0, 525],
        xOffsets: [142, 0],
        yOffsets: [-100, 0],
        direction: Direction.rtl,
      );
      final f = ShapedPdfFont(doc, sf, shaper: (_) => r, coverage: (_) => true);
      final s = PdfStream();
      f.putShapedRun(s, r, 'مَ', fontSize: 10);
      final res = interpret(
        streamText(s),
        (g) => f.info.advance(g) * 1000 / f.info.unitsPerEm,
        fontSize: 10,
      );
      expect(res.glyphs.first.gid, 79);
      expect(res.glyphs.first.actualText, 'َم');
      // Without the trailing spacer glyph, positions match the run.
      final drawn = res.glyphs.where((p) => r.glyphs.contains(p.gid)).toList();
      expect(res.glyphs.length - drawn.length, lessThanOrEqualTo(1));
      expectPlaced(
        Interpreted(drawn, res.finalX, res.finalRise, res.ops),
        expected(r, 10),
      );
      expect(res.finalX, closeTo(5.25, 0.01));
    });
  });

  group('metrics', () {
    test('stringMetrics: shaped advance, ascent/descent box', () {
      final m = font.stringMetrics('ab');
      final adv =
          (font.info.advance(fake.cmap.glyphOf(0x61)) +
              font.info.advance(fake.cmap.glyphOf(0x62))) /
          font.info.unitsPerEm;
      expect(m.advanceWidth, closeTo(adv, 1e-9));
      expect(m.width, closeTo(adv, 1e-9));
      expect(m.ascent, font.ascent);
      expect(m.descent, font.descent);
      expect(m.top, font.descent);
      expect(m.bottom, font.ascent);
      expect(font.stringMetrics(''), PdfFontMetrics.zero);
    });

    test('letterSpacing is added between clusters only', () {
      final r = buildRun(
        [1, 2, 3],
        clusters: [0, 0, 2],
        advances: [500, 0, 500],
      );
      final f = ShapedPdfFont(
        doc,
        loadSfnt('NotoSans-Regular.ttf'),
        shaper: (_) => r,
        coverage: (_) => true,
      );
      expect(
        f.stringMetrics('x', letterSpacing: 0.1).advanceWidth,
        closeTo(1.0 + 0.1, 1e-9),
      );
    });

    test('glyphMetrics and isRuneSupported', () {
      final g = fake.cmap.glyphOf(0x41);
      expect(
        font.glyphMetrics(0x41).advanceWidth,
        font.info.advance(g) / font.info.unitsPerEm,
      );
      expect(font.isRuneSupported(0x41), isTrue);
      expect(font.isRuneSupported(0x4E2D), isFalse);
    });

    test('shapes each distinct string once (cache)', () {
      var calls = 0;
      final f = ShapedPdfFont(
        doc,
        loadSfnt('NotoSans-Regular.ttf'),
        shaper: (t) {
          calls++;
          return fake(t);
        },
        coverage: (_) => true,
      );
      f.stringMetrics('word');
      f.stringMetrics('word');
      final s = PdfStream()..putString('BT /F1 9 Tf 1 2 Td [');
      f.putText(s, 'word');
      expect(calls, 1);
    });
  });
}
