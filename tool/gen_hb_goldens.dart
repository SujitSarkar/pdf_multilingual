// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
//
// Generates the HarfBuzz shaping goldens test/goldens/<name>.json from the
// corpora in test/corpus/ by running `hb-shape`.
//
// Usage:
//   dart run tool/gen_hb_goldens.dart [options] [corpus-name ...]
//
// Options:
//   --allow-hb-version   run even if hb-shape is not the pinned version
//   --hb-shape=PATH      hb-shape executable (default: hb-shape on PATH)
//   --check              don't write; exit 1 if any golden is out of date
//   --verify=N           re-shape N lines per golden one at a time and
//                        check they match the batch output (default 25)
//
// With no corpus names, every corpus is processed. Each corpus .txt is shaped
// once per "# font:" header line; the first font writes <name>.json, the
// others <name>__<font stem>.json. Output is deterministic.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../test/support/golden_support.dart';

void main(List<String> args) {
  var allowVersion = false;
  var check = false;
  var verify = 25;
  var exe = 'hb-shape';
  final names = <String>[];
  for (final a in args) {
    if (a == '--allow-hb-version') {
      allowVersion = true;
    } else if (a == '--check') {
      check = true;
    } else if (a.startsWith('--verify=')) {
      verify = int.parse(a.substring('--verify='.length));
    } else if (a.startsWith('--hb-shape=')) {
      exe = a.substring('--hb-shape='.length);
    } else if (a.startsWith('-')) {
      stderr.writeln('unknown option $a');
      exit(2);
    } else {
      names.add(a);
    }
  }

  final hb = HbShape(executable: exe);
  final version = hb.version();
  if (version == null) {
    stderr.writeln('hb-shape not found or not runnable ($exe)');
    exit(2);
  }
  if (version != pinnedHarfBuzzVersion) {
    if (!allowVersion) {
      stderr.writeln(
        'hb-shape is HarfBuzz $version but the goldens are '
        'pinned to $pinnedHarfBuzzVersion. Install the pinned version or '
        'pass --allow-hb-version (and update pinnedHarfBuzzVersion in '
        'test/support/golden_support.dart if you mean to re-pin).',
      );
      exit(2);
    }
    stderr.writeln(
      'warning: using HarfBuzz $version, pinned is '
      '$pinnedHarfBuzzVersion',
    );
  }

  var corpora = CorpusFile.loadAll();
  if (names.isNotEmpty) {
    corpora = corpora.where((c) => names.contains(c.name)).toList();
    final missing = names
        .where((n) => !corpora.any((c) => c.name == n))
        .toList();
    if (missing.isNotEmpty) {
      stderr.writeln('unknown corpus: ${missing.join(', ')}');
      exit(2);
    }
  }

  var stale = 0;
  final fontCache = <String, (String, int)>{};
  (String, int) fontInfo(String file) => fontCache.putIfAbsent(file, () {
    final bytes = File('$defaultFontsDir/$file').readAsBytesSync();
    return (sha256Hex(bytes), readUpem(bytes));
  });

  for (final corpus in corpora) {
    for (final font in corpus.fonts) {
      final goldenName = corpus.goldenNameFor(font);
      final sw = Stopwatch()..start();
      final shaped = _shapeCorpus(hb, corpus, font);
      final verified = _verifySample(hb, corpus, font, shaped, verify);
      final json = _encodeGolden(
        version: version,
        corpus: corpus,
        font: font,
        shaped: shaped,
        fontInfo: fontInfo,
      );
      final path = '$defaultGoldenDir/$goldenName.json';
      final file = File(path);
      final same = file.existsSync() && file.readAsStringSync() == json;
      if (!same) stale++;
      if (check) {
        if (!same) stderr.writeln('stale: $path');
      } else if (!same) {
        file.writeAsStringSync(json);
      }
      stdout.writeln(
        '${same ? 'unchanged' : (check ? 'STALE' : 'wrote')} '
        '$path: ${shaped.length} entries, ${json.length ~/ 1024} KiB, '
        '$verified verified one-by-one, ${sw.elapsedMilliseconds} ms',
      );
    }
  }
  if (check && stale > 0) exit(1);
}

/// Shapes every entry of [corpus] with [font] (for the primary font, JSON
/// corpora may override the font per entry).
List<(CorpusEntry, String, List<HbGlyph>)> _shapeCorpus(
  HbShape hb,
  CorpusFile corpus,
  String font,
) {
  final primary = font == corpus.fonts.first;
  String fontOf(CorpusEntry e) => primary ? e.fontFile : font;
  if (corpus.path.endsWith('.json')) {
    // Few entries, arbitrary characters (U+0000, lone surrogates): one
    // hb-shape call per entry with --unicodes.
    return [
      for (final e in corpus.entries)
        (
          e,
          fontOf(e),
          hb.shapeOne('$defaultFontsDir/${fontOf(e)}', e.text, e.options),
        ),
    ];
  }
  // One batch call: one input line per entry, one output line per entry.
  final glyphs = hb.shapeLines('$defaultFontsDir/$font', [
    for (final e in corpus.entries) e.text,
  ], corpus.options);
  return [
    for (var i = 0; i < corpus.entries.length; i++)
      (corpus.entries[i], font, glyphs[i]),
  ];
}

/// Re-shapes up to [n] deterministic random entries one at a time and checks
/// the batch output for them, which confirms the line correspondence.
int _verifySample(
  HbShape hb,
  CorpusFile corpus,
  String font,
  List<(CorpusEntry, String, List<HbGlyph>)> shaped,
  int n,
) {
  if (corpus.path.endsWith('.json') || n <= 0) return 0;
  final rnd = Random(corpus.name.codeUnits.fold<int>(17, (a, b) => a * 31 + b));
  final idx = List<int>.generate(shaped.length, (i) => i)..shuffle(rnd);
  final pick = idx.take(n).toList()..sort();
  for (final i in pick) {
    final (e, f, batch) = shaped[i];
    final single = hb.shapeOne('$defaultFontsDir/$f', e.text, e.options);
    final a = jsonEncode([for (final g in batch) _glyphKey(g)]);
    final b = jsonEncode([for (final g in single) _glyphKey(g)]);
    if (a != b) {
      throw StateError(
        '${corpus.path}:${e.line}: batch and single shaping '
        'differ for "${e.text}"\nbatch:  $a\nsingle: $b',
      );
    }
  }
  return pick.length;
}

List<int> _glyphKey(HbGlyph g) => [
  g.glyph,
  g.cluster,
  g.xAdvance,
  g.yAdvance,
  g.xOffset,
  g.yOffset,
  g.flags,
];

String _encodeGolden({
  required String version,
  required CorpusFile corpus,
  required String font,
  required List<(CorpusEntry, String, List<HbGlyph>)> shaped,
  required (String, int) Function(String) fontInfo,
}) {
  final (sha, upem) = fontInfo(font);
  final usedFonts = {for (final (_, f, _) in shaped) f}.toList()..sort();
  final isJson = corpus.path.endsWith('.json');
  final header = <String, Object?>{
    'format': goldenFormatVersion,
    'generator': 'tool/gen_hb_goldens.dart',
    'harfbuzz': version,
    'corpus': corpus.path,
    'font': {'file': font, 'sha256': sha, 'upem': upem},
    if (usedFonts.length > 1 || usedFonts.first != font)
      'fonts': {
        for (final f in usedFonts)
          f: {'sha256': fontInfo(f).$1, 'upem': fontInfo(f).$2},
      },
    'options': corpus.options.toJson(),
    'hbArgs': [...HbShape.outputArgs, ...corpus.options.toHbArgs()],
    'clusterConvention': clusterConvention,
    'entryCount': shaped.length,
  };
  final b = StringBuffer('{\n');
  header.forEach((k, v) {
    b.writeln('  ${jsonEncode(k)}: ${jsonEncode(v)},');
  });
  b.writeln('  "entries": [');
  for (var i = 0; i < shaped.length; i++) {
    final (e, f, glyphs) = shaped[i];
    final (result, cpClusters) = hbGlyphsToResult(e.text, glyphs);
    final entry = <String, Object?>{
      'line': e.line,
      if (e.id != null) 'id': e.id,
      'text': e.text,
      if (isJson) 'unicodes': describeCodepoints(e.text),
      if (f != font) 'font': f,
      if (e.options != corpus.options) 'options': e.options.toJson(),
      'glyphs': result.glyphs,
      'clusters': result.clusters,
      'codepointClusters': cpClusters,
      'xAdvances': result.xAdvances,
      'yAdvances': result.yAdvances,
      'xOffsets': result.xOffsets,
      'yOffsets': result.yOffsets,
      'flags': result.flags,
    };
    b.writeln('    ${jsonEncode(entry)}${i == shaped.length - 1 ? '' : ','}');
  }
  b
    ..writeln('  ]')
    ..writeln('}');
  return b.toString();
}
