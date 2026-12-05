// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf_multilingual/src/itemize/font_itemizer.dart';
import 'package:test/test.dart';

bool ascii(int cp) => cp >= 0x20 && cp <= 0x7E;
bool latinFull(int cp) => ascii(cp) || (cp >= 0x300 && cp <= 0x36F);
bool bengali(int cp) =>
    (cp >= 0x980 && cp <= 0x9FF) || cp == 0x20 || cp == 0x964 || cp == 0x965;
bool arabic(int cp) =>
    (cp >= 0x600 && cp <= 0x6FF) || cp == 0x20 || (cp >= 0x30 && cp <= 0x39);
bool emoji(int cp) => cp >= 0x1F000 || (cp >= 0x2600 && cp <= 0x27BF);

List<(String, int)> runs(
  String text,
  List<CoveragePredicate> fonts, {
  bool preferPreviousForCommon = false,
}) => [
  for (final r in itemizeFonts(
    text,
    fonts,
    preferPreviousForCommon: preferPreviousForCommon,
  ))
    (text.substring(r.start, r.end), r.fontIndex),
];

void main() {
  test('empty input', () {
    expect(itemizeFonts('', [ascii]), isEmpty);
    expect(itemizeFonts('abc', []), isEmpty);
  });

  test('Bengali + English + digits + punctuation', () {
    expect(runs('আমি Bangla 123, বলি।', [bengali, ascii]), [
      ('আমি ', 0),
      ('Bangla', 1),
      (' ', 0),
      ('123,', 1),
      (' বলি।', 0),
    ]);
    expect(
      runs('আমি Bangla 123, বলি।', [
        ascii,
        bengali,
      ], preferPreviousForCommon: true),
      [('আমি ', 1), ('Bangla 123, ', 0), ('বলি।', 1)],
    );
  });

  test('a cluster uses one font: the first covering all of it', () {
    // ASCII font lacks the combining acute; the cluster moves as a whole.
    expect(runs('ea\u0301e', [ascii, latinFull]), [
      ('e', 0),
      ('a\u0301', 1),
      ('e', 0),
    ]);
  });

  test('else the first font covering the base', () {
    // No font has both 'a' and the Bengali sign.
    expect(runs('aা', [bengali, ascii]), [('aা', 1)]);
  });

  test('else font 0, flagged uncovered', () {
    final r = itemizeFonts('a中b', [ascii, bengali]);
    expect(r, [
      const FontRun(0, 1, 0),
      const FontRun(1, 2, 0, covered: false),
      const FontRun(2, 3, 0),
    ]);
  });

  test('Arabic with numbers and brackets', () {
    expect(runs('العدد 123 (مثال)', [arabic, ascii]), [
      ('العدد 123 ', 0),
      ('(', 1),
      ('مثال', 0),
      (')', 1),
    ]);
  });

  test('ZWJ / ZWNJ / variation selectors never force a switch', () {
    // Bengali font does not claim ZWJ/ZWNJ; they are ignorable.
    expect(runs('ক্\u200Dষ ক্\u200Cষ', [bengali]), [
      ('ক্\u200Dষ ক্\u200Cষ', 0),
    ]);
    expect(runs('a❤\uFE0F', [ascii, emoji]), [('a', 0), ('❤\uFE0F', 1)]);
    // A stray ZWJ at the start takes the next cluster's font.
    expect(runs('\u200Dক', [ascii, bengali]), [('\u200Dক', 1)]);
    // Default ignorables alone take the previous font.
    expect(runs('ক\u00AD\u200Bক', [ascii, bengali]), [('ক\u00AD\u200Bক', 1)]);
  });

  test('emoji ZWJ sequences and modifiers stay whole', () {
    const family = '👨\u200D👩\u200D👧';
    expect(runs('hi $family👍🏽!', [ascii, emoji]), [
      ('hi ', 0),
      ('$family👍🏽', 1),
      ('!', 0),
    ]);
    // Regional indicator pairs.
    expect(runs('🇧🇩🇯🇵', [emoji]), [('🇧🇩🇯🇵', 0)]);
  });

  test('marks at text start', () {
    expect(runs('াক', [ascii, bengali]), [('াক', 1)]);
  });

  test('unpaired surrogates are looked up as U+FFFD, never throw', () {
    bool replacement(int cp) => cp == 0xFFFD;
    expect(runs('a\uD800b', [ascii, replacement]), [
      ('a', 0),
      ('\uD800', 1),
      ('b', 0),
    ]);
    expect(itemizeFonts('\uDC00\uDC00', [ascii]), [
      const FontRun(0, 2, 0, covered: false),
    ]);
  });

  test('sub-range', () {
    expect(itemizeFonts('xxকখyy', [ascii, bengali], start: 2, end: 4), [
      const FontRun(2, 4, 1),
    ]);
  });

  test('isDefaultIgnorable', () {
    for (final cp in [
      0xAD,
      0x34F,
      0x61C,
      0x200B,
      0x200C,
      0x200D,
      0x2060,
      0xFE0F,
      0xFEFF,
      0xE0001,
      0xE0100,
    ]) {
      expect(isDefaultIgnorable(cp), isTrue, reason: cp.toRadixString(16));
    }
    for (final cp in [0x20, 0x41, 0x985, 0x2010, 0x2070, 0xFFFD, 0x1F600]) {
      expect(isDefaultIgnorable(cp), isFalse, reason: cp.toRadixString(16));
    }
  });

  test('1M chars (performance)', () {
    const unit =
        'আমি Bangla 123, বলি। العدد (مثال) 👨\u200D👩\u200D👧 ea\u0301 ';
    final sb = StringBuffer();
    while (sb.length < 1000000) {
      sb.write(unit);
    }
    final text = sb.toString();
    final sw = Stopwatch()..start();
    final r = itemizeFonts(text, [bengali, arabic, latinFull, emoji]);
    sw.stop();
    expect(r.first.start, 0);
    expect(r.last.end, text.length);
    for (var i = 1; i < r.length; i++) {
      expect(r[i].start, r[i - 1].end);
    }
    expect(sw.elapsedMilliseconds, lessThan(5000));
  });
}
