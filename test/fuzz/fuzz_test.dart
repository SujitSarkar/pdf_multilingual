// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Randomized robustness tests. A short run is part of the normal suite; the
// long run is tagged `fuzz` (nightly in CI):
//
//   dart test test/fuzz -t fuzz --run-skipped
//
// FUZZ_ITERATIONS and FUZZ_SEED override the defaults.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:pdf_multilingual/src/widgets/paragraph_layout.dart';
import 'package:test/test.dart';

import '../pdf/support/fake_shaper.dart' show fontBytes;

final _seed = int.tryParse(Platform.environment['FUZZ_SEED'] ?? '') ?? 20261205;
final _iterations =
    int.tryParse(Platform.environment['FUZZ_ITERATIONS'] ?? '') ?? 0;

const _fontNames = [
  'NotoSans-Regular.ttf',
  'NotoSansBengali-Regular.ttf',
  'NotoSansDevanagari-Regular.ttf',
  'NotoNaskhArabic-Regular.ttf',
  'NotoSansThai-Regular.ttf',
  'NotoSansKhmer-Regular.ttf',
  'NotoSansMyanmar-Regular.ttf',
  'NotoSansTamil-Regular.ttf',
  'NotoSansSinhala-Regular.ttf',
  'NotoSansHebrew-Regular.ttf',
  'TestCFF-Regular.otf',
];

// Code point ranges weighted towards complex scripts and tricky characters.
const _ranges = [
  (0x20, 0x7E),
  (0x0300, 0x036F),
  (0x0590, 0x05FF),
  (0x0600, 0x06FF),
  (0x0900, 0x097F),
  (0x0980, 0x09FF),
  (0x0B80, 0x0BFF),
  (0x0D80, 0x0DFF),
  (0x0E00, 0x0E7F),
  (0x1000, 0x109F),
  (0x1780, 0x17FF),
  (0x200B, 0x200F),
  (0x202A, 0x202E),
  (0x2066, 0x2069),
  (0xFE00, 0xFE0F),
  (0x1F300, 0x1F6FF),
  (0x1F3FB, 0x1F3FF),
  (0xE0100, 0xE01EF),
  (0x0A, 0x0A),
  (0x25CC, 0x25CC),
];

String randomText(Random r, int maxLen) {
  final sb = StringBuffer();
  final n = r.nextInt(maxLen + 1);
  for (var i = 0; i < n; i++) {
    final (a, b) = _ranges[r.nextInt(_ranges.length)];
    sb.writeCharCode(a + r.nextInt(b - a + 1));
  }
  // Occasionally a lone surrogate (invalid UTF-16).
  if (r.nextInt(20) == 0) sb.writeCharCode(0xD800 + r.nextInt(0x800));
  return sb.toString();
}

void checkRun(ShapedRun run, MultilingualFont font, String text) {
  final numGlyphs = font.otFont.numGlyphs;
  expect(run.glyphs.length, run.clusters.length);
  expect(run.xAdvances.length, run.glyphs.length);
  for (var i = 0; i < run.length; i++) {
    expect(run.glyphs[i], lessThan(numGlyphs), reason: 'glyph id in range');
    expect(run.clusters[i], lessThanOrEqualTo(text.length));
  }
}

void fuzzShaping(int iterations, int seed) {
  final r = Random(seed);
  final fonts = [for (final f in _fontNames) MultilingualFont(fontBytes(f))];
  for (var it = 0; it < iterations; it++) {
    final text = randomText(r, 40);
    final font = fonts[r.nextInt(fonts.length)];
    final dir = r.nextBool() ? null : Direction.values[r.nextInt(2)];
    final features = [
      if (r.nextInt(4) == 0) Feature.parse('liga=0'),
      if (r.nextInt(4) == 0) Feature.parse('smcp'),
      if (r.nextInt(8) == 0) Feature.parse('kern[2:5]=0'),
    ];
    final start = text.isEmpty ? 0 : r.nextInt(text.length + 1);
    final end =
        start + (text.length == start ? 0 : r.nextInt(text.length - start + 1));
    try {
      final run = font.shape(
        text,
        start: start,
        end: end,
        direction: dir,
        features: features,
      );
      checkRun(run, font, text);
    } catch (e) {
      fail(
        'seed $seed iteration $it: shaping ${_describe(text)} '
        '[$start,$end) with ${font.fontName} threw $e',
      );
    }
  }
}

void fuzzLayout(int iterations, int seed) {
  final r = Random(seed);
  final fonts = [for (final f in _fontNames) MultilingualFont(fontBytes(f))];
  for (var it = 0; it < iterations; it++) {
    final text = randomText(r, 120);
    final order = [...fonts]..shuffle(r);
    final styles = <MlStyleRange>[];
    var pos = 0;
    while (pos < text.length || styles.isEmpty) {
      final end = min(text.length, pos + 1 + r.nextInt(30));
      styles.add(
        MlStyleRange(
          pos,
          end,
          MlRunStyle(
            fonts: order.take(1 + r.nextInt(order.length)).toList(),
            fontSize: 4 + r.nextDouble() * 30,
            letterSpacing: r.nextInt(3) == 0 ? r.nextDouble() * 3 : 0,
          ),
        ),
      );
      pos = end;
      if (text.isEmpty) break;
    }
    try {
      final engine = ParagraphEngine(
        text: text,
        styles: styles,
        baseRtl: r.nextBool(),
      );
      final width = r.nextInt(5) == 0 ? 1.0 : 20 + r.nextDouble() * 400;
      final result = engine.layout(
        maxWidth: width,
        align: MlAlign.values[r.nextInt(MlAlign.values.length)],
        maxLines: r.nextInt(4) == 0 ? 1 + r.nextInt(3) : null,
      );
      var prevEnd = 0;
      for (final l in result.lines) {
        expect(l.start, prevEnd, reason: 'lines are contiguous');
        expect(l.end, greaterThanOrEqualTo(l.start));
        prevEnd = l.end;
      }
    } catch (e, s) {
      fail(
        'seed $seed iteration $it: layout of ${_describe(text)} threw $e\n$s',
      );
    }
  }
}

Future<void> fuzzDocuments(int iterations, int seed) async {
  final r = Random(seed);
  final fonts = [for (final f in _fontNames) MultilingualFont(fontBytes(f))];
  for (var it = 0; it < iterations; it++) {
    final doc = pw.Document(
      theme: MultilingualTheme.withFonts(
        base: fonts[0],
        fallback: fonts.sublist(1),
      ),
    );
    final paragraphs = [
      for (var i = 0; i < 1 + r.nextInt(6); i++) randomText(r, 200),
    ];
    doc.addPage(
      pw.MultiPage(
        textDirection: r.nextBool()
            ? pw.TextDirection.rtl
            : pw.TextDirection.ltr,
        build: (_) => [
          for (final p in paragraphs) MlParagraph(text: p),
          MlTableHelper.fromTextArray(
            data: [
              [randomText(r, 10), randomText(r, 10)],
            ],
          ),
        ],
      ),
    );
    try {
      final bytes = await doc.save();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    } catch (e, s) {
      fail(
        'seed $seed iteration $it: document threw $e\n$s\n'
        '${paragraphs.map(_describe).join('\n')}',
      );
    }
  }
}

/// Mutates font files: every failure must be a FontFormatException (from
/// the constructor) and shaping a font that loaded must not throw.
void fuzzFonts(int iterations, int seed) {
  final r = Random(seed);
  final originals = [for (final f in _fontNames) fontBytes(f)];
  for (var it = 0; it < iterations; it++) {
    final src = originals[r.nextInt(originals.length)];
    final bytes = Uint8List.fromList(src);
    final mutations = 1 + r.nextInt(20);
    for (var m = 0; m < mutations; m++) {
      bytes[r.nextInt(bytes.length)] = r.nextInt(256);
    }
    final data = r.nextInt(5) == 0
        ? Uint8List.sublistView(bytes, 0, r.nextInt(bytes.length))
        : bytes;
    MultilingualFont font;
    try {
      font = MultilingualFont(data);
    } on FontFormatException {
      continue;
    } catch (e, s) {
      fail('seed $seed iteration $it: loading a corrupted font threw $e\n$s');
    }
    final text = randomText(r, 20);
    try {
      font.shape(text);
    } on FontFormatException {
      // Lazily parsed tables may be found corrupt while shaping.
    } catch (e, s) {
      fail(
        'seed $seed iteration $it: shaping with a corrupted font threw '
        '$e\n$s',
      );
    }
  }
}

String _describe(String s) => s.runes
    .map((c) => 'U+${c.toRadixString(16).toUpperCase().padLeft(4, '0')}')
    .join(' ');

/// Regression: a corrupted GSUB lookup subtable count (1 -> 122) used to
/// make eager ligature parsing take minutes. Parsing now has a read budget,
/// like HarfBuzz's sanitizer.
void corruptSubtableCountFinishesQuickly() {
  final bytes = Uint8List.fromList(fontBytes('NotoSansMyanmar-Regular.ttf'));
  final d = ByteData.sublistView(bytes);
  final numTables = d.getUint16(4);
  var gsub = -1;
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + 16 * i;
    if (String.fromCharCodes(bytes, rec, rec + 4) == 'GSUB') {
      gsub = d.getUint32(rec + 8);
    }
  }
  final lookupList = gsub + d.getUint16(gsub + 8);
  final count = d.getUint16(lookupList);
  final sw = Stopwatch()..start();
  for (var l = 0; l < count; l++) {
    final lookup = lookupList + d.getUint16(lookupList + 2 + 2 * l);
    final copy = Uint8List.fromList(bytes);
    ByteData.sublistView(copy).setUint16(lookup + 4, 122);
    final font = MultilingualFont(copy);
    font.shape(
      '\u1000\u103A\u1004\u1039\u1000\u1031\u102C\u1037 '
      '\u101B\u1014\u103A\u1000\u102F\u1014\u103A',
    );
  }
  expect(
    sw.elapsed,
    lessThan(const Duration(seconds: 60)),
    reason: '$count corrupted variants',
  );
}

void main() {
  test(
    'corrupted subtable counts do not stall parsing',
    corruptSubtableCountFinishesQuickly,
  );

  group('quick', () {
    test('shaping random text', () => fuzzShaping(300, _seed));
    test('laying out random paragraphs', () => fuzzLayout(100, _seed + 1));
    test('building random documents', () => fuzzDocuments(5, _seed + 2));
    test('corrupted fonts', () => fuzzFonts(150, _seed + 3));
  });

  group('long', () {
    final n = _iterations > 0 ? _iterations : 20000;
    test(
      'shaping random text',
      () => fuzzShaping(n, _seed + 10),
      timeout: Timeout.none,
    );
    test(
      'laying out random paragraphs',
      () => fuzzLayout(n ~/ 10, _seed + 11),
      timeout: Timeout.none,
    );
    test(
      'building random documents',
      () => fuzzDocuments(n ~/ 200, _seed + 12),
      timeout: Timeout.none,
    );
    test(
      'corrupted fonts',
      () => fuzzFonts(n ~/ 4, _seed + 13),
      timeout: Timeout.none,
    );
  }, tags: ['fuzz']);
}
