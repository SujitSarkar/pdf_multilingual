// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf_multilingual/src/segment/grapheme.dart';
import 'package:pdf_multilingual/src/segment/line_break.dart';
import 'package:test/test.dart';

List<int> positions(String text, [LineBreaker b = const LineBreaker()]) => [
  for (final o in b.breaks(text)) o.position,
];

class _FixedSegmenter implements WordSegmenter {
  _FixedSegmenter(this.words);
  final List<int> words;
  @override
  Iterable<int> wordBoundaries(String text, int start, int end) =>
      words.where((p) => p > start && p < end);
}

void main() {
  group('graphemes', () {
    test('basics', () {
      expect(graphemeBoundaries(''), [0]);
      expect(graphemeBoundaries('ab'), [0, 1, 2]);
      expect(graphemeBoundaries('e\u0301x'), [0, 2, 3]);
      expect(graphemeBoundaries('\r\n'), [0, 2]);
      // Bengali conjunct: KA + VIRAMA + SSA is one cluster (GB9c).
      expect(graphemeBoundaries('ক্ষি'), [0, 4]);
      // Emoji ZWJ sequence and RI pairs.
      expect(graphemeBoundaries('👨\u200D👩\u200D👧x'), [0, 8, 9]);
      expect(graphemeBoundaries('🇧🇩🇯🇵🇺'), [0, 4, 8, 10]);
    });

    test('random access never splits a surrogate pair', () {
      const t = 'a😀b';
      expect(isGraphemeBoundary(t, 2), isFalse);
      expect(nextGraphemeBoundary(t, 1), 3);
      expect(previousGraphemeBoundary(t, 3), 1);
      expect(nextGraphemeBoundary(t, 2), 3);
      expect(previousGraphemeBoundary(t, 2), 1);
      expect(Graphemes.clusters(t).toList(), [(0, 1), (1, 3), (3, 4)]);
    });

    test('unpaired surrogates', () {
      expect(graphemeBoundaries('a\uD800\u0301b'), [0, 1, 3, 4]);
      expect(graphemeBoundaries('\uDC00\uD800'), [0, 1, 2]);
    });

    test('1M chars (performance)', () {
      final text = 'ক্ষি 👨\u200D👩\u200D👧 e\u0301 🇧🇩 ' * 50000;
      final sw = Stopwatch()..start();
      final b = graphemeBoundaries(text);
      sw.stop();
      expect(b.last, text.length);
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });

  group('line breaking', () {
    test('words and spaces', () {
      expect(positions(''), isEmpty);
      expect(positions('Hello world'), [6, 11]);
      expect(positions('Hello  world '), [7, 13]);
      expect(positions('state-of-the-art'), [6, 9, 13, 16]);
    });

    test('mandatory breaks', () {
      final b = const LineBreaker().breaks('a\nb\r\nc\u2028d');
      expect(b, [
        const LineBreakOpportunity(2, mandatory: true),
        const LineBreakOpportunity(5, mandatory: true),
        const LineBreakOpportunity(7, mandatory: true),
        const LineBreakOpportunity(8),
      ]);
      expect(const LineBreaker().breaks('a\n').last.mandatory, isTrue);
    });

    test('CJK and punctuation', () {
      // No break before 、 or 。 (CL); break between ideographs.
      expect(positions('日本語、テスト。'), [1, 2, 4, 5, 6, 8]);
    });

    test('Bengali: never inside a cluster; danda stays with the word', () {
      expect(positions('আমি বাংলায় গান গাই।'), [4, 12, 16, 20]);
    });

    test('Arabic and numbers', () {
      expect(positions('العدد 123.45 جديد'), [6, 13, 17]);
    });

    test('grapheme clusters are never split by default', () {
      // LB10 + LB18 allow a break between a space and a following mark.
      const t = 'a \u0301b';
      expect(positions(t, const LineBreaker(respectGraphemeClusters: false)), [
        2,
        4,
      ]);
      expect(positions(t), [4]);
    });

    test('SA without dictionary: one word; optional cluster breaks', () {
      const thai = 'สวัสดีครับ'; // Hello (polite)
      expect(positions(thai), [thai.length]);
      final atClusters = positions(
        thai,
        const LineBreaker(breakSaAtClusters: true),
      );
      final clusters = graphemeBoundaries(thai);
      expect(atClusters, clusters.sublist(1));
    });

    test('SA with a word segmenter', () {
      const thai = 'สวัสดีครับ';
      // สวัสดี | ครับ, plus a bogus position inside a cluster (ignored).
      final b = LineBreaker(wordSegmenter: _FixedSegmenter([6, 2]));
      expect(positions(thai, b), [6, thai.length]);
    });

    test('splitLineForPdf keeps whitespace on the preceding segment', () {
      expect(splitLineForPdf(''), isEmpty);
      expect(splitLineForPdf('Hello world'), ['Hello ', 'world']);
      expect(splitLineForPdf('a  b '), ['a  ', 'b ']);
      expect(splitLineForPdf('日本語'), ['日', '本', '語']);
      const mixed = 'আমি English বলি (১২৩)';
      expect(splitLineForPdf(mixed).join(), mixed);
      expect(splitLineForPdf(mixed), ['আমি ', 'English ', 'বলি ', '(১২৩)']);
    });

    test('unpaired surrogates never throw', () {
      expect(positions('a\uD800 b\uDC00'), [3, 5]);
    });

    test('1M chars (performance)', () {
      final text =
          'আমি বাংলায় গান গাই। Hello, world! 日本語、テスト。 (123.45%) ' * 20000;
      final sw = Stopwatch()..start();
      final b = const LineBreaker().breakFlags(text);
      sw.stop();
      expect(b[text.length], isNot(0));
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });
}
