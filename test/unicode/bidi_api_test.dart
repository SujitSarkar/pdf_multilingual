// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf_multilingual/src/bidi/bidi.dart';
import 'package:test/test.dart';

List<(String, int)> visual(BidiParagraph p, [int start = 0, int? end]) => [
      for (final r in p.visualRuns(start, end ?? p.text.length))
        (p.text.substring(r.start, r.end), r.level),
    ];

void main() {
  test('empty text', () {
    final p = BidiParagraph.resolve('');
    expect(p.baseLevel, 0);
    expect(p.visualRuns(0, 0), isEmpty);
    expect(p.visualToLogical(0, 0), isEmpty);
    expect(BidiParagraph.resolve('', baseLevel: 1).baseLevel, 1);
  });

  test('auto direction (P2/P3) and default level', () {
    expect(BidiParagraph.resolve('abc אבג').baseLevel, 0);
    expect(BidiParagraph.resolve('אבג abc').baseLevel, 1);
    expect(BidiParagraph.resolve('123 !').baseLevel, 0);
    expect(BidiParagraph.resolve('123 !', defaultLevel: 1).baseLevel, 1);
    // Isolates are skipped by P2.
    expect(BidiParagraph.resolve('\u2067abc\u2069אבג').baseLevel, 1);
    expect(() => BidiParagraph.resolve('a', baseLevel: 2), throwsArgumentError);
  });

  test('mixed LTR paragraph with RTL and numbers', () {
    final p = BidiParagraph.resolve('abc אבג 123 def');
    expect(visual(p), [
      ('abc ', 0),
      ('123', 2),
      ('אבג ', 1), // The space between R and EN resolves to R (N1).
      (' def', 0),
    ]);
  });

  test('RTL paragraph, trailing whitespace reset by L1', () {
    final p = BidiParagraph.resolve('שלום world  ', baseLevel: 1);
    expect(visual(p), [
      ('  ', 1),
      ('world', 2),
      ('שלום ', 1),
    ]);
    expect(p.lineLevels(0, p.text.length).last, 1);
  });

  test('per-line runs', () {
    const text = 'abc אבג דהו xyz';
    final p = BidiParagraph.resolve(text);
    // Line 1: "abc אבג " (trailing space reset to 0 by L1).
    expect(visual(p, 0, 8), [('abc ', 0), ('אבג', 1), (' ', 0)]);
    expect(visual(p, 8, text.length), [('דהו', 1), (' xyz', 0)]);
  });

  test('brackets are mirrored and paired (N0)', () {
    expect(mirroredCodepoint(0x28), 0x29);
    expect(mirroredCodepoint(0x5B), 0x5D);
    expect(mirroredCodepoint(0x41), 0x41);
    final p = BidiParagraph.resolve('אבג (abc) דהו');
    final lv = p.lineLevels(0, p.text.length);
    // Brackets take the embedding direction (R): level 1.
    expect(lv[4], 1);
    expect(lv[8], 1);
    expect(isRtlLevel(lv[4]), isTrue);
  });

  test('ZWJ and other BN keep the level of their neighbours', () {
    const text = 'abc ل\u200Dا def';
    final p = BidiParagraph.resolve(text);
    expect(p.levels[5], 1); // ZWJ inside the Arabic run.
    expect(visual(p), [('abc ', 0), ('ل\u200Dا', 1), (' def', 0)]);
  });

  test('surrogate pairs share levels and stay ordered', () {
    // Adlam (RTL, supplementary plane).
    const text = 'a 𞤀𞤁 b';
    final p = BidiParagraph.resolve(text);
    expect(p.levels[2], p.levels[3]);
    expect(p.levels[2], 1);
    final v2l = p.visualToLogical(0, text.length);
    final visualText = String.fromCharCodes([
      for (final i in v2l) text.codeUnitAt(i),
    ]);
    expect(visualText, 'a 𞤁𞤀 b');
    final l2v = p.logicalToVisual(0, text.length);
    for (var v = 0; v < v2l.length; v++) {
      expect(l2v[v2l[v]], v);
    }
  });

  test('unpaired surrogates do not throw', () {
    final p = BidiParagraph.resolve('\uD800אבג\uDC00');
    expect(p.levels.length, 5);
    expect(p.visualRuns(0, 5), isNotEmpty);
  });

  test('multiple paragraphs (P1) get their own level', () {
    const text = 'abc\u2029אבג\nxyz';
    final p = BidiParagraph.resolve(text);
    expect(p.paragraphs.length, 3);
    expect([for (final q in p.paragraphs) q.level], [0, 1, 0]);
    expect(p.paragraphLevelAt(5), 1);
    expect(p.paragraphs[1].start, 4);
    expect(p.paragraphs[1].end, 8);
    final forced = BidiParagraph.resolve(text, baseLevel: 1);
    expect([for (final q in forced.paragraphs) q.level], [1, 1, 1]);
  });

  test('explicit embeddings and the depth limit', () {
    final deep = '${'\u202B' * 200}a${'\u202C' * 200}';
    final p = BidiParagraph.resolve(deep);
    expect(p.levels[200], lessThanOrEqualTo(maxBidiDepth + 1));
    final iso = '${'\u2067' * 200}a${'\u2069' * 200}';
    expect(BidiParagraph.resolve(iso).levels[200], lessThanOrEqualTo(126));
  });

  test('reorderRuns', () {
    expect(BidiResolver.reorderRuns([0, 1, 1, 2, 0]), [0, 3, 2, 1, 4]);
    expect(BidiResolver.reorderRuns([1, 1, 1]), [2, 1, 0]);
  });

  test('100k-character paragraph is fast (linear)', () {
    // Worst cases for naive implementations: many brackets, many isolates,
    // long neutral runs, deep nesting.
    final sb = StringBuffer();
    while (sb.length < 100000) {
      sb.write('abc (אבג [123] \u2068דהו (x)\u2069) ');
    }
    sb.write('(' * 20000);
    sb.write('\u2068' * 5000);
    sb.write('a');
    final text = sb.toString();
    final sw = Stopwatch()..start();
    final p = BidiParagraph.resolve(text);
    final runs = p.visualRuns(0, text.length);
    sw.stop();
    expect(runs, isNotEmpty);
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });
}
