// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:pdf_multilingual/src/widgets/paragraph_layout.dart';
import 'package:test/test.dart';

import '../pdf/support/fake_shaper.dart' show fontBytes;

void main() {
  final latin = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
  final arabic = MultilingualFont(fontBytes('NotoNaskhArabic-Regular.ttf'));
  final bengali = MultilingualFont(fontBytes('NotoSansBengali-Regular.ttf'));
  final thai = MultilingualFont(fontBytes('NotoSansThai-Regular.ttf'));

  ParagraphEngine engine(
    String text,
    List<MultilingualFont> fonts, {
    bool rtl = false,
    double size = 10,
    double letterSpacing = 0,
  }) => ParagraphEngine(
    text: text,
    baseRtl: rtl,
    styles: [
      MlStyleRange(
        0,
        text.length,
        MlRunStyle(fonts: fonts, fontSize: size, letterSpacing: letterSpacing),
      ),
    ],
  );

  String lineText(String text, MlLine l) =>
      text.substring(l.start, l.contentEnd);

  test('single line when it fits', () {
    final e = engine('Hello world', [latin]);
    final r = e.layout(maxWidth: 1000);
    expect(r.lines, hasLength(1));
    expect(r.lines.single.width, greaterThan(40));
    expect(r.lines.single.endsParagraph, isTrue);
  });

  test('wraps at spaces and never exceeds the width', () {
    const text = 'The quick brown fox jumps over the lazy dog again and again';
    final e = engine(text, [latin]);
    final r = e.layout(maxWidth: 80);
    expect(r.lines.length, greaterThan(2));
    for (final l in r.lines) {
      expect(l.width, lessThanOrEqualTo(80.0001));
      expect(lineText(text, l).startsWith(' '), isFalse);
    }
    // Lines cover the text exactly once.
    expect(r.lines.first.start, 0);
    for (var i = 1; i < r.lines.length; i++) {
      expect(r.lines[i].start, r.lines[i - 1].end);
    }
    expect(r.lines.last.end, text.length);
  });

  test('mandatory breaks split paragraphs, including empty lines', () {
    const text = 'one\n\ntwo';
    final r = engine(text, [latin]).layout(maxWidth: 1000);
    expect(r.lines, hasLength(3));
    expect(r.lines.map((l) => lineText(text, l)), ['one', '', 'two']);
    expect(r.lines.every((l) => l.endsParagraph), isTrue);
  });

  test('a word wider than the line is broken at grapheme boundaries', () {
    const text = 'Pneumonoultramicroscopicsilicovolcanoconiosis';
    final r = engine(text, [latin]).layout(maxWidth: 50);
    expect(r.lines.length, greaterThan(2));
    for (final l in r.lines) {
      expect(l.start, lessThan(l.end), reason: 'no empty lines');
    }
  });

  test('Bengali conjuncts are not split across lines', () {
    const text = 'ক্ষ্মক্ষ্মক্ষ্মক্ষ্মক্ষ্মক্ষ্মক্ষ্মক্ষ্ম';
    final r = engine(text, [bengali]).layout(maxWidth: 20);
    for (final l in r.lines.skip(1)) {
      // A line never starts with a virama or a combining sign.
      final cp = text.codeUnitAt(l.start);
      expect(cp, isNot(0x09CD));
    }
  });

  test('maxLines limits the number of lines', () {
    const text = 'a b c d e f g h i j k l m n o p q r s t u v w x y z';
    final r = engine(text, [latin], size: 20).layout(maxWidth: 40, maxLines: 2);
    expect(r.lines, hasLength(2));
  });

  test('softWrap false keeps one line per paragraph', () {
    const text = 'The quick brown fox jumps over the lazy dog';
    final r = engine(text, [latin]).layout(maxWidth: 30, softWrap: false);
    expect(r.lines, hasLength(1));
  });

  test('right-to-left: fragments in visual order, numbers stay LTR', () {
    const text = 'مرحبا 123 world';
    final e = engine(text, [arabic, latin], rtl: true);
    final line = e.layout(maxWidth: 1000).lines.single;
    // Visual order, left to right: "world", "123", Arabic.
    final frags = line.fragments;
    expect(frags.length, greaterThanOrEqualTo(2));
    final first = text.substring(frags.first.start, frags.first.end).trim();
    final last = text.substring(frags.last.start, frags.last.end).trim();
    expect(first, contains('world'));
    expect(last, contains('مرحبا'));
    expect(frags.last.level.isOdd, isTrue);
    for (var i = 1; i < frags.length; i++) {
      expect(frags[i].x, greaterThanOrEqualTo(frags[i - 1].x));
    }
  });

  test('right-to-left lines align right by default for start', () {
    const text = 'سلام';
    final r = engine(text, [
      arabic,
    ], rtl: true).layout(maxWidth: 300, align: MlAlign.start);
    final l = r.lines.single;
    expect(l.fragments.first.x + l.width, closeTo(300, 0.01));
  });

  test('justify stretches all but the last line to the full width', () {
    const text = 'The quick brown fox jumps over the lazy dog again and again';
    final r = engine(text, [
      latin,
    ]).layout(maxWidth: 100, align: MlAlign.justify);
    for (final l in r.lines.take(r.lines.length - 1)) {
      final extra = l.fragments.fold<double>(0, (a, f) => a + f.justifySpace);
      expect(extra, greaterThan(0));
    }
    final last = r.lines.last;
    expect(last.fragments.every((f) => f.justifySpace == 0), isTrue);
  });

  test('center alignment', () {
    final r = engine('abc', [
      latin,
    ]).layout(maxWidth: 200, align: MlAlign.center);
    final l = r.lines.single;
    expect(l.fragments.first.x, closeTo((200 - l.width) / 2, 0.01));
  });

  test('letter spacing widens Latin but not Arabic', () {
    double width(String t, MultilingualFont f, double ls) => engine(t, [
      f,
    ], letterSpacing: ls).layout(maxWidth: 1e9).lines.single.width;
    expect(width('abcd', latin, 2), greaterThan(width('abcd', latin, 0) + 6));
    expect(width('سلام', arabic, 2), closeTo(width('سلام', arabic, 0), 0.01));
  });

  test('font fallback picks a font per cluster', () {
    const text = 'abc বাংলা xyz';
    final line = engine(text, [
      latin,
      bengali,
    ]).layout(maxWidth: 1e9).lines.single;
    final fonts = {for (final f in line.fragments) f.font};
    expect(fonts, containsAll([latin, bengali]));
  });

  test('Thai breaks at zero-width spaces', () {
    const text = 'ภาษา​ไทย​ง่าย​มาก';
    final r = engine(text, [thai]).layout(maxWidth: 30);
    expect(r.lines.length, greaterThan(1));
    for (final l in r.lines.skip(1)) {
      expect(text.codeUnitAt(l.start - 1), 0x200B);
    }
  });

  test('runs are shaped with the script\'s shaper (same as shaping alone)', () {
    // Regression: the engine passed the Unicode Script property index as
    // the script, so every run fell back to the default shaper (Arabic
    // without joining, Indic without reordering).
    final tamil = MultilingualFont(fontBytes('NotoSansTamil-Regular.ttf'));
    final cases = {
      'يولد جميع الناس أحرارًا': arabic,
      'আমি বাংলায় গান গাই ক্ষুদিরাম': bengali,
      'யாதும் ஊரே யாவரும் கேளிர்': tamil,
    };
    cases.forEach((text, font) {
      final rtl = font == arabic;
      final line = engine(text, [
        font,
      ], rtl: rtl).layout(maxWidth: 1e9).lines.single;
      expect(line.fragments, hasLength(1), reason: text);
      final run = line.fragments.single.run;
      final alone = font.shape(
        text,
        direction: rtl ? Direction.rtl : Direction.ltr,
      );
      expect(run.glyphs, alone.glyphs, reason: text);
      expect(run.clusters, alone.clusters, reason: text);
    });
  });

  test('empty text yields one empty line', () {
    final r = engine('', [latin]).layout(maxWidth: 100);
    expect(r.lines.length, lessThanOrEqualTo(1));
  });

  test('layout is stable across repeated calls', () {
    final e = engine('Hello world again', [latin]);
    final a = e.layout(maxWidth: 50);
    final b = e.layout(maxWidth: 50);
    expect(a.lines.map((l) => l.end), b.lines.map((l) => l.end));
  });
}
