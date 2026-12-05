// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Runs HarfBuzz's own in-house shaping tests
/// (`test/shape/data/in-house/tests/*.tests`) against the Dart port.
///
/// The HarfBuzz source tree is looked up in `$HB_SRC`, falling back to
/// `~/.cache/pdf_multilingual/harfbuzz_src/harfbuzz-15.2.0`. The suite is
/// skipped when it is not there.
///
/// Every test line is classified as pass, fail, skip (needs a backend this
/// port does not have: AAT, CoreText, DirectWrite, Uniscribe, FreeType font
/// functions, color fonts, synthetic bold/slant) or pending (needs a shaper
/// that is still a placeholder). Failures must be listed in
/// `test/harfbuzz/known_failures.txt` (`file.tests:line`), otherwise the
/// test fails.
library;

import 'dart:convert';
import 'dart:io';

import 'package:pdf_multilingual/src/opentype/font.dart';
import 'package:pdf_multilingual/src/shaping/ot_tag.dart';
import 'package:pdf_multilingual/src/shaping/serialize.dart';
import 'package:pdf_multilingual/src/shaping/shape.dart';
import 'package:pdf_multilingual/src/shaping/shapers/registry.dart';
import 'package:pdf_multilingual/src/shaping/types.dart';
import 'package:test/test.dart';

String get _hbSrc {
  final env = Platform.environment['HB_SRC'];
  if (env != null && env.isNotEmpty) return env;
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  return '$home/.cache/pdf_multilingual/harfbuzz_src/harfbuzz-15.2.0';
}

/// File groups that need backends this port does not implement.
const _skipGroups = [
  'aat-', 'coretext', 'directwrite', 'uniscribe', 'macos', 'color-fonts', //
  'graphite2', 'kbts',
];

/// File groups whose shaper is still a placeholder.
// A file group is pending while the shaper it exercises is a placeholder,
// so porting a shaper (and pointing registry.dart at it) is enough to make
// its tests count.
final _pendingGroups = [
  if (arabicShaper.isPlaceholder) ...['arabic-', 'mongolian-'],
  if (indicShaper.isPlaceholder) 'indic-',
  if (khmerShaper.isPlaceholder) 'khmer-',
  if (myanmarShaper.isPlaceholder) 'myanmar-',
  if (useShaper.isPlaceholder) ...['use-', 'use.', 'sinhala', 'tibetan-'],
  if ([
    indicShaper,
    khmerShaper,
    myanmarShaper,
    useShaper,
  ].any((s) => s.isPlaceholder))
    'vowel-constraint',
];

enum _Status { pass, fail, skip, pending }

final class _Result {
  _Result(this.file, this.line, this.status, [this.detail = '']);
  final String file;
  final int line;
  final _Status status;
  final String detail;
}

final class _Case {
  _Case(this.fontPath, this.options, this.unicodes, this.expected);
  final String fontPath;
  final List<String> options;
  final String unicodes;
  final String expected;
}

List<int> _parseUnicodes(String s) {
  final out = <int>[];
  for (var t in s.split(RegExp(r'[\s,;]+'))) {
    t = t.trim();
    if (t.isEmpty) continue;
    if (t.startsWith('U+') || t.startsWith('u+')) {
      t = t.substring(2);
    } else if (t.startsWith('0x') || t.startsWith('0X')) {
      t = t.substring(2);
    }
    out.add(int.parse(t, radix: 16));
  }
  return out;
}

final Map<String, OtFont> _fontCache = {};

OtFont _loadFont(String path, int index) => _fontCache.putIfAbsent(
  '$path#$index',
  () => OtFont(File(path).readAsBytesSync(), index: index),
);

/// Runs one test case; returns null on pass, or a reason string.
/// Throws [_SkipCase] for unsupported options.
String? _runCase(_Case c, void Function(String) onPending) {
  var direction = '';
  String? script;
  String? language;
  var features = <Feature>[];
  var variations = <Variation>[];
  int? sizeX, sizeY;
  var xPpem = 0, yPpem = 0;
  var ptem = 0.0;
  var clusterLevel = 0;
  var glyphNames = true, positions = true, clusters = true, advances = true;
  var showFlags = false, showExtents = false;
  var bot = false, eot = false;
  var preserveDi = false, removeDi = false;
  var unsafeToConcat = false, tatweel = false;
  var invisible = 0, notFound = 0, notFoundVs = ShapeOptions.invalidCodepoint;
  var faceIndex = 0;
  var utf8Clusters = false;
  var before = <int>[], after = <int>[];

  final opts = <(String, String?)>[];
  for (var i = 0; i < c.options.length; i++) {
    final o = c.options[i];
    final eq = o.indexOf('=');
    if (eq > 0) {
      opts.add((o.substring(0, eq), o.substring(eq + 1)));
    } else {
      opts.add((o, null));
    }
  }
  const takesValue = {
    '--direction', '--script', '--language', '--features', '--variations', //
    '--font-size', '--font-ppem', '--font-ptem', '--cluster-level',
    '--unicodes-before', '--unicodes-after', '--invisible-glyph',
    '--not-found-glyph', '--not-found-variation-selector-glyph',
    '--face-index', '--font-funcs', '--shaper', '--shapers',
    '--named-instance', '--font-slant', '--font-bold', '--face-loader',
  };
  for (var i = 0; i < opts.length; i++) {
    var (name, value) = opts[i];
    if (value == null && takesValue.contains(name)) {
      if (i + 1 < opts.length) {
        value = opts[++i].$1;
        if (opts[i].$2 != null) value = '$value=${opts[i].$2}';
      }
    }
    final v = value ?? '';
    switch (name) {
      case '--direction':
        direction = v;
      case '--script':
        script = v;
      case '--language':
        language = v;
      case '--features':
        features = [
          for (final f in v.split(','))
            if (f.trim().isNotEmpty) Feature.parse(f),
        ];
      case '--variations':
        variations = [
          for (final f in v.split(','))
            if (f.trim().isNotEmpty) Variation.parse(f),
        ];
      case '--font-size':
        if (v == 'upem') break;
        final p = v.split(RegExp(r'[ ,]+'));
        sizeX = double.parse(p[0]).truncate();
        sizeY = p.length > 1 ? double.parse(p[1]).truncate() : sizeX;
      case '--font-ppem':
        final p = v.split(RegExp(r'[ ,]+'));
        xPpem = int.parse(p[0]);
        yPpem = p.length > 1 ? int.parse(p[1]) : xPpem;
      case '--font-ptem':
        ptem = double.parse(v);
      case '--cluster-level':
        clusterLevel = int.parse(v);
      case '--no-glyph-names':
        glyphNames = false;
      case '--no-positions':
        positions = false;
      case '--no-clusters':
        clusters = false;
      case '--no-advances':
        advances = false;
      case '--ned':
        clusters = false;
        advances = false;
      case '--show-flags':
        showFlags = true;
      case '--show-extents':
        showExtents = true;
      case '--bot':
        bot = true;
      case '--eot':
        eot = true;
      case '--preserve-default-ignorables':
        preserveDi = true;
      case '--remove-default-ignorables':
        removeDi = true;
      case '--unsafe-to-concat':
        unsafeToConcat = true;
      case '--safe-to-insert-tatweel':
        tatweel = true;
      case '--verify':
        break;
      case '--invisible-glyph':
        invisible = int.parse(v);
      case '--not-found-glyph':
        notFound = int.parse(v);
      case '--not-found-variation-selector-glyph':
        notFoundVs = int.parse(v);
      case '--face-index':
        faceIndex = int.parse(v);
      case '--utf8-clusters':
        utf8Clusters = true;
      case '--unicodes-before':
        before = _parseUnicodes(v);
      case '--unicodes-after':
        after = _parseUnicodes(v);
      case '--font-funcs':
        if (v != 'ot') throw _SkipCase('font-funcs=$v');
      case '--shaper':
      case '--shapers':
        if (!v.split(',').contains('ot')) throw _SkipCase('shaper=$v');
      case '--face-loader':
        if (v != 'ot') throw _SkipCase('face-loader=$v');
      case '--font-slant':
      case '--font-bold':
      case '--named-instance':
        throw _SkipCase('$name not supported');
      default:
        throw _SkipCase('unknown option $name');
    }
  }

  final font = _loadFont(c.fontPath, faceIndex);
  final cps = _parseUnicodes(c.unicodes);
  List<int>? clusterValues;
  if (utf8Clusters) {
    clusterValues = [];
    var off = 0;
    for (final u in cps) {
      clusterValues.add(off);
      off += u < 0x80
          ? 1
          : u < 0x800
          ? 2
          : u < 0x10000
          ? 3
          : 4;
    }
  }
  final options = ShapeOptions(
    direction: direction.isEmpty ? null : Direction.parse(direction),
    script: script == null ? null : scriptFromString(script),
    language: language,
    features: features,
    variations: variations,
    clusterLevel: clusterLevel,
    bot: bot,
    eot: eot,
    preserveDefaultIgnorables: preserveDi,
    removeDefaultIgnorables: removeDi,
    unsafeToConcat: unsafeToConcat,
    safeToInsertTatweel: tatweel,
    invisibleGlyph: invisible,
    notFoundGlyph: notFound,
    notFoundVariationSelectorGlyph: notFoundVs,
    fontSizeX: sizeX,
    fontSizeY: sizeY,
    xPpem: xPpem,
    yPpem: yPpem,
    ptem: ptem,
  );

  final run = shapeCodepoints(
    font,
    cps,
    options: options,
    clusters: clusterValues,
    preContext: before,
    postContext: after,
  );

  final shaper = shaperFor(font, cps, options);
  if (shaper.isPlaceholder) onPending(shaper.name);

  if (c.expected == '*') return null;
  final got = serializeGlyphsText(
    font,
    run,
    options: options,
    glyphNames: glyphNames,
    clusters: clusters,
    positions: positions,
    advances: advances,
    showFlags: showFlags,
    showExtents: showExtents,
  );
  if (got == c.expected) return null;
  if (got.contains('gid')) {
    final a = _toGlyphIds(font, got);
    final b = _toGlyphIds(font, c.expected);
    if (a != null && b != null && a == b) return null;
  }
  return 'expected ${c.expected}\n     got $got';
}

final class _SkipCase implements Exception {
  _SkipCase(this.reason);
  final String reason;
}

final Map<OtFont, Map<String, int>> _nameMaps = {};

/// Replaces glyph names by glyph ids (like `hb-shape --glyphs
/// --no-glyph-names`), or null if a name is unknown.
String? _toGlyphIds(OtFont font, String s) {
  final names = _nameMaps.putIfAbsent(font, () {
    final m = <String, int>{};
    for (var g = 0; g < font.numGlyphs; g++) {
      final n = font.glyphName(g);
      if (n != null) m.putIfAbsent(n, () => g);
    }
    return m;
  });
  if (!s.startsWith('[') || !s.endsWith(']')) return null;
  final body = s.substring(1, s.length - 1);
  if (body.isEmpty) return s;
  final out = <String>[];
  for (final item in body.split('|')) {
    final m = RegExp(r'^([^=@+#<]*)(.*)$').firstMatch(item)!;
    final name = m.group(1)!;
    int? g = names[name];
    if (g == null && name.startsWith('gid')) {
      g = int.tryParse(name.substring(3));
    }
    g ??= int.tryParse(name);
    if (g == null) return null;
    out.add('$g${m.group(2)}');
  }
  return '[${out.join('|')}]';
}

Set<String> _loadKnownFailures() {
  final f = File('test/harfbuzz/known_failures.txt');
  if (!f.existsSync()) return {};
  return {
    for (var l in f.readAsLinesSync())
      if ((l = l.split('#').first.trim()).isNotEmpty) l,
  };
}

List<_Result> _runFile(File file) {
  final name = file.uri.pathSegments.last;
  final results = <_Result>[];
  final dir = file.parent.path;
  final groupSkip = _skipGroups.any(name.startsWith);
  final groupPending = _pendingGroups.any(name.startsWith);
  var shapersOk = true;
  var fontFuncsOk = true;
  final lines = file.readAsLinesSync();
  for (var ln = 0; ln < lines.length; ln++) {
    var line = lines[ln];
    final lineNo = ln + 1;
    if (line.startsWith('#')) continue;
    line = line.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('@')) {
      final d = line.split('#').first.trim().substring(1);
      final eq = d.indexOf('=');
      if (eq > 0) {
        final key = d.substring(0, eq).trim();
        final values = d
            .substring(eq + 1)
            .split(',')
            .map((e) => e.trim())
            .toList();
        bool supported(List<String> supportedValues) => key.endsWith('-')
            ? supportedValues.any((v) => !values.contains(v))
            : values.any(supportedValues.contains);
        if (key.startsWith('shaper')) shapersOk = supported(const ['ot']);
        if (key.startsWith('font-funcs')) fontFuncsOk = supported(const ['ot']);
      }
      continue;
    }
    final parts = line.split(';');
    if (parts.length != 4) continue;
    var fontFile = parts[0];
    if (fontFile.startsWith('/') || fontFile.startsWith('"/')) {
      final at = fontFile.split('@');
      fontFile = at[0];
      if (!File(fontFile).existsSync()) {
        results.add(_Result(name, lineNo, _Status.skip, 'system font missing'));
        continue;
      }
      results.add(_Result(name, lineNo, _Status.skip, 'system font'));
      continue;
    }
    final fontPath = '$dir/$fontFile';
    if (groupSkip || !shapersOk || !fontFuncsOk) {
      results.add(_Result(name, lineNo, _Status.skip, 'backend not supported'));
      continue;
    }
    final c = _Case(
      fontPath,
      parts[1].split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList(),
      parts[2],
      parts[3],
    );
    String? pending;
    try {
      final r = _runCase(c, (s) => pending = s);
      if (groupPending || pending != null) {
        results.add(
          _Result(
            name,
            lineNo,
            _Status.pending,
            r == null ? 'passes' : 'pending shaper ${pending ?? name}',
          ),
        );
      } else if (r == null) {
        results.add(_Result(name, lineNo, _Status.pass));
      } else {
        results.add(_Result(name, lineNo, _Status.fail, r));
      }
    } on _SkipCase catch (e) {
      results.add(_Result(name, lineNo, _Status.skip, e.reason));
    } catch (e, st) {
      if (groupPending || pending != null) {
        results.add(_Result(name, lineNo, _Status.pending, 'exception $e'));
      } else {
        results.add(_Result(name, lineNo, _Status.fail, 'exception $e\n$st'));
      }
    }
  }
  return results;
}

void main() {
  final testsDir = Directory('$_hbSrc/test/shape/data/in-house/tests');
  final available = testsDir.existsSync();

  test(
    'HarfBuzz in-house shaping suite',
    () {
      final files =
          testsDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.tests'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      final known = _loadKnownFailures();
      final all = <_Result>[];
      final table = StringBuffer()
        ..writeln(
          'file                                   pass  fail  skip  pending',
        );
      final totals = [0, 0, 0, 0];
      for (final f in files) {
        final rs = _runFile(f);
        all.addAll(rs);
        final counts = [0, 0, 0, 0];
        for (final r in rs) {
          counts[r.status.index]++;
        }
        for (var i = 0; i < 4; i++) {
          totals[i] += counts[i];
        }
        table.writeln(
          '${f.uri.pathSegments.last.padRight(38)} '
          '${counts[0].toString().padLeft(4)}  ${counts[1].toString().padLeft(4)}  '
          '${counts[2].toString().padLeft(4)}  ${counts[3].toString().padLeft(7)}',
        );
      }
      table.writeln(
        '${'TOTAL'.padRight(38)} ${totals[0].toString().padLeft(4)}  '
        '${totals[1].toString().padLeft(4)}  ${totals[2].toString().padLeft(4)}  '
        '${totals[3].toString().padLeft(7)}',
      );
      print(table);
      final unexpected = [
        for (final r in all)
          if (r.status == _Status.fail &&
              !known.contains('${r.file}:${r.line}'))
            r,
      ];
      final verbose = Platform.environment['HB_SUITE_VERBOSE'] != null;
      if (verbose || unexpected.isNotEmpty) {
        for (final r in unexpected.take(verbose ? 1000 : 40)) {
          print('FAIL ${r.file}:${r.line}\n  ${r.detail}');
        }
      }
      final dump = Platform.environment['HB_SUITE_DUMP'];
      if (dump != null) {
        File(dump).writeAsStringSync(
          const JsonEncoder.withIndent(' ').convert([
            for (final r in all)
              {
                'file': r.file,
                'line': r.line,
                'status': r.status.name,
                'detail': r.detail,
              },
          ]),
        );
      }
      final fixed = [
        for (final k in known)
          if (!all.any(
            (r) => '${r.file}:${r.line}' == k && r.status == _Status.fail,
          ))
            k,
      ];
      if (fixed.isNotEmpty) {
        print(
          'Known failures that no longer fail (remove them): ${fixed.join(', ')}',
        );
      }
      expect(
        unexpected.map((r) => '${r.file}:${r.line}'),
        isEmpty,
        reason: 'unexpected HarfBuzz suite failures',
      );
    },
    skip: available ? false : 'HarfBuzz sources not found at $_hbSrc',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
