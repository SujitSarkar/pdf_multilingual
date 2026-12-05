// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Self-test for the HarfBuzz goldens and test/support/golden_support.dart:
// every golden loads and matches its corpus, and hb-shape (if installed at
// the pinned version) still reproduces a random sample of the stored output.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import '../support/golden_support.dart';

void main() {
  final corpora = CorpusFile.loadAll();
  final goldens = {for (final g in GoldenFile.loadAll()) g.name: g};

  test('every corpus font has a golden file and every golden a corpus', () {
    final expected = {for (final c in corpora) ...c.goldenNames};
    expect(goldens.keys.toSet(), expected);
  });

  group('golden file', () {
    for (final corpus in corpora) {
      for (final font in corpus.fonts) {
        final name = corpus.goldenNameFor(font);
        test(name, () {
          final g = goldens[name];
          expect(g, isNotNull, reason: 'missing test/goldens/$name.json');
          g!;
          expect(g.harfbuzzVersion, pinnedHarfBuzzVersion);
          expect(g.corpus, corpus.path);
          expect(g.fontFile, font);
          expect(g.options, corpus.options);

          // As many entries as non-comment lines (counted independently of
          // CorpusFile), in the same order.
          expect(g.entries.length, _countInputs(corpus.path));
          for (var i = 0; i < g.entries.length; i++) {
            final e = g.entries[i];
            final c = corpus.entries[i];
            expect(e.text, c.text, reason: '${corpus.path} entry $i');
            expect(e.line, c.line, reason: '${corpus.path} entry $i');
            expect(e.id, c.id);
            _checkStructure(e);
          }

          // The fonts are the ones the goldens were made with.
          for (final MapEntry(key: file, value: sha)
              in g.fontSha256ByFile.entries) {
            final bytes = File('$defaultFontsDir/$file').readAsBytesSync();
            expect(sha256Hex(bytes), sha, reason: '$file changed');
          }
        });
      }
    }
  });

  group('compareGolden', () {
    final g = goldens['latin']!;
    final byText = {for (final e in g.entries) e.text: e.expected};

    test('reports 100% for a perfect shaper', () {
      final r = compareGolden(g, (font, text, options) => byText[text]!);
      expect(r.allPassed, isTrue);
      expect(r.total, g.entries.length);
      expect(r.passRate, 1.0);
    });

    test('reports mismatches with a readable diff', () {
      final victim = g.entries[3];
      final r = compareGolden(g, (font, text, options) {
        final e = byText[text]!;
        if (text != victim.text) return e;
        return ShapeResult(
          glyphs: [e.glyphs.first + 1, ...e.glyphs.skip(1)],
          clusters: e.clusters,
          xAdvances: e.xAdvances,
          yAdvances: e.yAdvances,
          xOffsets: e.xOffsets,
          yOffsets: [for (final y in e.yOffsets) y + 5],
        );
      });
      expect(r.mismatches, hasLength(1));
      expect(r.mismatches.single.fields, ['glyphs', 'yOffsets']);
      final report = r.report();
      expect(report, contains(victim.label));
      expect(report, contains(victim.text));
      expect(report, contains('expected'));
      expect(report, contains('U+'));
      expect(report, contains('!'));
    });

    test('reports shaper exceptions and length differences', () {
      var n = 0;
      final r = compareGolden(g, (font, text, options) {
        n++;
        if (n == 1) throw StateError('boom');
        if (n == 2) {
          return ShapeResult(
            glyphs: const [],
            clusters: const [],
            xAdvances: const [],
            yAdvances: const [],
            xOffsets: const [],
            yOffsets: const [],
          );
        }
        return byText[text]!;
      });
      expect(r.mismatches, hasLength(2));
      expect(r.mismatches[0].error.toString(), contains('boom'));
      expect(r.mismatches[1].fields, contains('length'));
      expect(r.report(maxMismatches: 1), contains('1 more'));
    });

    test('passes the font path and options through', () {
      final edge = goldens['edge_cases']!;
      final seen = <String>{};
      compareGolden(edge, (font, text, options) {
        expect(File(font).existsSync(), isTrue);
        expect(options, isNotNull);
        seen.add('${font.split('/').last} ${options!.script}');
        return byText[text] ?? edge.entries.first.expected;
      });
      expect(seen, contains('NotoSansBengali-Regular.ttf beng'));
      expect(seen, contains('NotoSans-Regular.ttf latn'));
    });
  });

  final hb = HbShape();
  final version = hb.version();
  final skip = version == null
      ? 'hb-shape not installed'
      : version != pinnedHarfBuzzVersion
      ? 'hb-shape is $version, goldens are pinned to '
            '$pinnedHarfBuzzVersion'
      : false;

  test('hb-shape reproduces a random sample of 50 golden entries', () {
    final all = [
      for (final g in goldens.values)
        for (final e in g.entries) e,
    ];
    // Fixed by default so the test is deterministic; set GOLDEN_SEED to
    // sample other entries.
    final seed =
        int.tryParse(Platform.environment['GOLDEN_SEED'] ?? '') ?? 20261205;
    final rnd = Random(seed);
    final sample = [for (var i = 0; i < 50; i++) all[rnd.nextInt(all.length)]];
    for (final e in sample) {
      final glyphs = hb.shapeOne(
        '$defaultFontsDir/${e.fontFile}',
        e.text,
        e.options,
      );
      final (actual, cpClusters) = hbGlyphsToResult(e.text, glyphs);
      final fields = diffFields(e.expected, actual, compareFlags: true);
      expect(
        fields,
        isEmpty,
        reason: 'seed $seed\n${GoldenMismatch(e, actual, fields).describe()}',
      );
      expect(cpClusters, e.codepointClusters, reason: e.text);
      expect(actual.flags, e.expected.flags, reason: e.text);
    }
  }, skip: skip);
}

/// Non-comment, non-empty lines of a .txt corpus, or cases of a .json one.
int _countInputs(String path) {
  final content = File(path).readAsStringSync();
  if (path.endsWith('.json')) {
    final json = jsonDecode(content) as Map<String, Object?>;
    return (json['cases']! as List<Object?>).length;
  }
  return content
      .split('\n')
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .length;
}

/// Internal consistency of one entry.
void _checkStructure(GoldenEntry e) {
  final r = e.expected;
  final n = r.length;
  expect(e.codepointClusters, hasLength(n));
  expect(r.flags, hasLength(n));
  if (e.text.isEmpty) {
    expect(n, 0);
    return;
  }
  expect(n, greaterThan(0), reason: e.text);
  final cpToUtf16 = codepointToUtf16Index(e.text);
  for (var i = 0; i < n; i++) {
    expect(r.clusters[i], cpToUtf16[e.codepointClusters[i]], reason: e.text);
    expect(r.clusters[i], lessThan(e.text.length), reason: e.text);
    expect(r.glyphs[i], greaterThanOrEqualTo(0));
  }
  // HarfBuzz output is monotonic in cluster order (increasing for LTR,
  // decreasing for RTL) at the default cluster level.
  for (var i = 1; i < n; i++) {
    if (e.options.isRtl) {
      expect(
        r.clusters[i],
        lessThanOrEqualTo(r.clusters[i - 1]),
        reason: e.text,
      );
    } else {
      expect(
        r.clusters[i],
        greaterThanOrEqualTo(r.clusters[i - 1]),
        reason: e.text,
      );
    }
  }
}
