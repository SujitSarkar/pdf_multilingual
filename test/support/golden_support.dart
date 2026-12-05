// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Support code for the HarfBuzz shaping goldens in `test/goldens/`.
///
/// This file is shared by `tool/gen_hb_goldens.dart` (which writes the
/// goldens) and by the tests (which read them), so it must not import
/// `package:test` or anything under `lib/`.
///
/// Main entry points:
///  * [CorpusFile.load] / [CorpusFile.loadAll]: read `test/corpus/*`.
///  * [GoldenFile.load] / [GoldenFile.loadAll]: read `test/goldens/*.json`.
///  * [compareGolden]: run a [GoldenShaper] over a golden file and get a
///    [GoldenComparison] with a readable diff report.
///  * [HbShape]: run the `hb-shape` command line tool.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The HarfBuzz version the goldens were generated with.
const pinnedHarfBuzzVersion = '15.2.0';

/// Version of the golden JSON layout. Bump when the layout changes.
const goldenFormatVersion = 1;

const defaultCorpusDir = 'test/corpus';
const defaultGoldenDir = 'test/goldens';
const defaultFontsDir = 'test/fonts';

/// How clusters are stored in the goldens (also written into every file).
const clusterConvention =
    'clusters: UTF-16 code unit index into text (Dart String index) of the '
    'first code point of the glyph\'s cluster; codepointClusters: the same '
    'cluster as a Unicode code point (rune) index, which is what hb-shape '
    'prints by default. Glyphs are in HarfBuzz output order (visual order, '
    'so RTL runs are reversed). Advances and offsets are in font units '
    '(hb-shape default scale = upem).';

// ---------------------------------------------------------------------------
// Options and results
// ---------------------------------------------------------------------------

/// Shaping options for one golden entry, mirroring the hb-shape options used.
class ShapeOptions {
  const ShapeOptions({
    required this.script,
    required this.language,
    required this.direction,
    this.features = const [],
    this.bot = true,
    this.eot = true,
  });

  factory ShapeOptions.fromJson(Map<String, Object?> json) => ShapeOptions(
    script: json['script']! as String,
    language: json['language']! as String,
    direction: json['direction']! as String,
    features: [
      for (final f in (json['features'] as List<Object?>? ?? const []))
        f! as String,
    ],
    bot: json['bot'] as bool? ?? true,
    eot: json['eot'] as bool? ?? true,
  );

  /// ISO 15924 script tag as HarfBuzz spells it, e.g. `beng`, `arab`.
  final String script;

  /// BCP 47 language tag, e.g. `bn`, `ur`.
  final String language;

  /// `ltr` or `rtl` (HarfBuzz also knows `ttb`/`btt`).
  final String direction;

  /// Features in hb-shape syntax (`kern`, `-liga`, `ss01=1`). Empty means
  /// HarfBuzz defaults.
  final List<String> features;

  /// Text is the beginning of a paragraph (HB_BUFFER_FLAG_BOT). Affects for
  /// example dotted-circle insertion before a leading combining mark.
  final bool bot;

  /// Text is the end of a paragraph (HB_BUFFER_FLAG_EOT).
  final bool eot;

  bool get isRtl => direction == 'rtl';

  ShapeOptions copyWith({
    String? script,
    String? language,
    String? direction,
    List<String>? features,
    bool? bot,
    bool? eot,
  }) => ShapeOptions(
    script: script ?? this.script,
    language: language ?? this.language,
    direction: direction ?? this.direction,
    features: features ?? this.features,
    bot: bot ?? this.bot,
    eot: eot ?? this.eot,
  );

  /// Stable key order.
  Map<String, Object?> toJson() => {
    'script': script,
    'language': language,
    'direction': direction,
    'features': features,
    'bot': bot,
    'eot': eot,
  };

  /// hb-shape arguments for these options (not including output format).
  List<String> toHbArgs() => [
    '--script=$script',
    '--language=$language',
    '--direction=$direction',
    if (features.isNotEmpty) '--features=${features.join(',')}',
    if (bot) '--bot',
    if (eot) '--eot',
  ];

  @override
  bool operator ==(Object other) =>
      other is ShapeOptions &&
      other.script == script &&
      other.language == language &&
      other.direction == direction &&
      other.bot == bot &&
      other.eot == eot &&
      _listEq(other.features, features);

  @override
  int get hashCode =>
      Object.hash(script, language, direction, bot, eot, features.join(','));

  @override
  String toString() => jsonEncode(toJson());
}

/// The output of a shaper, in the same units as the goldens.
///
/// [clusters] are UTF-16 code unit indices into the shaped Dart String.
class ShapeResult {
  ShapeResult({
    required this.glyphs,
    required this.clusters,
    required this.xAdvances,
    required this.yAdvances,
    required this.xOffsets,
    required this.yOffsets,
    this.flags,
  }) {
    final n = glyphs.length;
    if (clusters.length != n ||
        xAdvances.length != n ||
        yAdvances.length != n ||
        xOffsets.length != n ||
        yOffsets.length != n ||
        (flags != null && flags!.length != n)) {
      throw ArgumentError('ShapeResult arrays must all have length $n');
    }
  }

  /// Builds a result from a record, for shapers that return records.
  factory ShapeResult.fromRecord(
    (
      List<int> glyphs,
      List<int> clusters,
      List<int> xAdvances,
      List<int> yAdvances,
      List<int> xOffsets,
      List<int> yOffsets,
    )
    r,
  ) => ShapeResult(
    glyphs: r.$1,
    clusters: r.$2,
    xAdvances: r.$3,
    yAdvances: r.$4,
    xOffsets: r.$5,
    yOffsets: r.$6,
  );

  final List<int> glyphs;
  final List<int> clusters;
  final List<int> xAdvances;
  final List<int> yAdvances;
  final List<int> xOffsets;
  final List<int> yOffsets;

  /// HarfBuzz glyph flags (1 = unsafe-to-break, 2 = unsafe-to-concat,
  /// 4 = safe-to-insert-tatweel), or null if the shaper doesn't report them.
  final List<int>? flags;

  int get length => glyphs.length;
}

/// A shaping function under test. [fontPath] is a path to the font file,
/// [text] the full string to shape as one run, [options] the golden's
/// options (never null when called by [compareGolden]).
typedef GoldenShaper =
    ShapeResult Function(String fontPath, String text, ShapeOptions? options);

// ---------------------------------------------------------------------------
// Corpus files
// ---------------------------------------------------------------------------

/// One input string of a corpus.
class CorpusEntry {
  CorpusEntry({
    required this.line,
    required this.text,
    required this.fontFile,
    required this.options,
    this.id,
  });

  /// 1-based line number in a `.txt` corpus, or 1-based case index in a
  /// `.json` corpus.
  final int line;

  /// Case id (JSON corpora only).
  final String? id;
  final String text;

  /// Font file name (relative to the fonts directory). For `.txt` corpora
  /// this is the primary font; see [CorpusFile.fonts].
  final String fontFile;
  final ShapeOptions options;
}

/// A corpus: `test/corpus/<name>.txt` or `test/corpus/<name>.json`.
///
/// `.txt` format: UTF-8, one test string per line. Lines starting with `#`
/// are comments and blank lines are ignored. The leading comment block is
/// the header and may contain `# key: value` lines:
///
/// ```text
/// # font: NotoSansBengali-Regular.ttf     (repeatable; first = primary)
/// # script: beng
/// # language: bn
/// # direction: ltr
/// # features: kern,-liga                 (optional)
/// # bot: true / # eot: true              (optional, default true)
/// ```
///
/// `.json` format: `{"font", "script", "language", "direction", "cases":
/// [{"id", "text", optional "font"/"script"/"language"/"direction"/
/// "features"/"note"}]}`; used for strings a text line can't hold.
class CorpusFile {
  CorpusFile._(this.name, this.path, this.fonts, this.options, this.entries);

  static CorpusFile load(String path) {
    final name = _stem(path);
    if (path.endsWith('.json')) return _loadJson(name, path);
    return _loadTxt(name, path);
  }

  /// All corpora in [dir], sorted by file name.
  static List<CorpusFile> loadAll([String dir = defaultCorpusDir]) {
    final files =
        Directory(dir)
            .listSync()
            .whereType<File>()
            // '/' on every platform, as golden files record corpus paths.
            .map((f) => f.path.replaceAll(r'\', '/'))
            .where((p) => p.endsWith('.txt') || p.endsWith('.json'))
            .toList()
          ..sort();
    return [for (final f in files) load(f)];
  }

  /// Corpus name (file name without extension).
  final String name;
  final String path;

  /// Font files the corpus is shaped with. A golden file is generated for
  /// each; see [goldenNameFor].
  final List<String> fonts;

  /// File-level options.
  final ShapeOptions options;

  /// The input strings, in file order.
  final List<CorpusEntry> entries;

  /// Golden file name (without `.json`) for [font]: the corpus name for the
  /// primary font, `<name>__<font stem>` for the others.
  String goldenNameFor(String font) =>
      font == fonts.first ? name : '${name}__${_stem(font)}';

  List<String> get goldenNames => [for (final f in fonts) goldenNameFor(f)];

  static CorpusFile _loadTxt(String name, String path) {
    // CRLF too, in case a checkout converted line endings.
    final lines = File(path).readAsStringSync().split(RegExp(r'\r?\n'));
    final fonts = <String>[];
    final header = <String, String>{};
    var inHeader = true;
    final raw = <(int, String)>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('#')) {
        if (inHeader) {
          final m = RegExp(r'^#\s*([a-z-]+):\s*(.*?)\s*$').firstMatch(line);
          if (m != null) {
            final key = m.group(1)!;
            if (key == 'font') {
              fonts.add(m.group(2)!);
            } else {
              header[key] = m.group(2)!;
            }
          }
        }
        continue;
      }
      if (line.isEmpty) continue;
      inHeader = false;
      raw.add((i + 1, line));
    }
    if (fonts.isEmpty) throw FormatException('$path: no "# font:" header');
    final options = _optionsFromMap(header, path);
    return CorpusFile._(name, path, fonts, options, [
      for (final (line, text) in raw)
        CorpusEntry(
          line: line,
          text: text,
          fontFile: fonts.first,
          options: options,
        ),
    ]);
  }

  static CorpusFile _loadJson(String name, String path) {
    final json =
        jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
    final font = json['font']! as String;
    final options = _optionsFromMap(json, path);
    final cases = json['cases']! as List<Object?>;
    final entries = <CorpusEntry>[];
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i]! as Map<String, Object?>;
      final o = <String, Object?>{...options.toJson(), ...c};
      entries.add(
        CorpusEntry(
          line: i + 1,
          id: c['id']! as String,
          text: c['text']! as String,
          fontFile: c['font'] as String? ?? font,
          options: _optionsFromMap(o, path),
        ),
      );
    }
    return CorpusFile._(name, path, [font], options, entries);
  }

  static ShapeOptions _optionsFromMap(Map<String, Object?> m, String path) {
    String req(String k) {
      final v = m[k];
      if (v is! String || v.isEmpty) {
        throw FormatException('$path: missing "$k"');
      }
      return v;
    }

    bool flag(String k) {
      final v = m[k];
      if (v == null) return true;
      if (v is bool) return v;
      return v == 'true';
    }

    final f = m['features'];
    final features = switch (f) {
      null => const <String>[],
      String s => [
        for (final x in s.split(',')) ...[if (x.trim().isNotEmpty) x.trim()],
      ],
      List<Object?> l => [for (final x in l) x! as String],
      _ => throw FormatException('$path: bad "features"'),
    };
    return ShapeOptions(
      script: req('script'),
      language: req('language'),
      direction: req('direction'),
      features: features,
      bot: flag('bot'),
      eot: flag('eot'),
    );
  }
}

// ---------------------------------------------------------------------------
// Golden files
// ---------------------------------------------------------------------------

/// One expected shaping result.
class GoldenEntry {
  GoldenEntry({
    required this.line,
    required this.text,
    required this.fontFile,
    required this.options,
    required this.expected,
    required this.codepointClusters,
    this.id,
  });

  /// Corpus line number (1-based) or JSON case index (1-based).
  final int line;
  final String? id;
  final String text;
  final String fontFile;
  final ShapeOptions options;

  /// Expected output; [ShapeResult.clusters] are UTF-16 indices and
  /// [ShapeResult.flags] are HarfBuzz glyph flags.
  final ShapeResult expected;

  /// Expected clusters as code point (rune) indices.
  final List<int> codepointClusters;

  String get label => id != null ? '#$line ($id)' : 'line $line';
}

/// A parsed `test/goldens/<name>.json`.
class GoldenFile {
  GoldenFile._({
    required this.name,
    required this.path,
    required this.harfbuzzVersion,
    required this.corpus,
    required this.fontFile,
    required this.fontSha256,
    required this.upem,
    required this.fontSha256ByFile,
    required this.options,
    required this.entries,
  });

  static GoldenFile load(String path) {
    final json =
        jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
    final format = json['format'];
    if (format != goldenFormatVersion) {
      throw FormatException('$path: unsupported golden format $format');
    }
    final font = json['font']! as Map<String, Object?>;
    final fontFile = font['file']! as String;
    final options = ShapeOptions.fromJson(
      json['options']! as Map<String, Object?>,
    );
    final entries = <GoldenEntry>[];
    for (final e in json['entries']! as List<Object?>) {
      final m = e! as Map<String, Object?>;
      List<int> ints(String k) => [
        for (final v in m[k]! as List<Object?>) v! as int,
      ];
      final text = m['text']! as String;
      entries.add(
        GoldenEntry(
          line: m['line']! as int,
          id: m['id'] as String?,
          text: text,
          fontFile: m['font'] as String? ?? fontFile,
          options: m['options'] == null
              ? options
              : ShapeOptions.fromJson(m['options']! as Map<String, Object?>),
          codepointClusters: ints('codepointClusters'),
          expected: ShapeResult(
            glyphs: ints('glyphs'),
            clusters: ints('clusters'),
            xAdvances: ints('xAdvances'),
            yAdvances: ints('yAdvances'),
            xOffsets: ints('xOffsets'),
            yOffsets: ints('yOffsets'),
            flags: ints('flags'),
          ),
        ),
      );
    }
    final fonts = json['fonts'] as Map<String, Object?>?;
    return GoldenFile._(
      name: _stem(path),
      path: path,
      harfbuzzVersion: json['harfbuzz']! as String,
      corpus: json['corpus']! as String,
      fontFile: fontFile,
      fontSha256: font['sha256']! as String,
      upem: font['upem']! as int,
      fontSha256ByFile: {
        fontFile: font['sha256']! as String,
        if (fonts != null)
          for (final MapEntry(:key, :value) in fonts.entries)
            key: (value! as Map<String, Object?>)['sha256']! as String,
      },
      options: options,
      entries: entries,
    );
  }

  /// All goldens in [dir], sorted by file name.
  static List<GoldenFile> loadAll([String dir = defaultGoldenDir]) {
    final files =
        Directory(dir)
            .listSync()
            .whereType<File>()
            // '/' on every platform, as golden files record corpus paths.
            .map((f) => f.path.replaceAll(r'\', '/'))
            .where((p) => p.endsWith('.json'))
            .toList()
          ..sort();
    return [for (final f in files) load(f)];
  }

  final String name;
  final String path;
  final String harfbuzzVersion;

  /// Corpus path, e.g. `test/corpus/bengali.txt`.
  final String corpus;

  /// Default font file name; entries may override it ([GoldenEntry.fontFile]).
  final String fontFile;
  final String fontSha256;
  final int upem;

  /// SHA-256 of every font file used by the entries (including [fontFile]).
  final Map<String, String> fontSha256ByFile;

  /// Default options; entries may override them ([GoldenEntry.options]).
  final ShapeOptions options;
  final List<GoldenEntry> entries;
}

// ---------------------------------------------------------------------------
// Comparison
// ---------------------------------------------------------------------------

/// One entry whose shaping output differs from the golden.
class GoldenMismatch {
  GoldenMismatch(this.entry, this.actual, this.fields, [this.error]);

  final GoldenEntry entry;

  /// Null when the shaper threw ([error] is set).
  final ShapeResult? actual;

  /// Names of the fields that differ (`length`, `glyphs`, `clusters`, ...).
  final List<String> fields;
  final Object? error;

  /// Multi-line, human-readable description with a glyph-by-glyph table.
  String describe() {
    final b = StringBuffer()
      ..writeln('${entry.label}: ${entry.text}')
      ..writeln('  code points: ${describeCodepoints(entry.text)}')
      ..writeln('  font: ${entry.fontFile}  options: ${entry.options}');
    if (error != null) {
      b.writeln('  shaper threw: $error');
      return b.toString();
    }
    b.writeln('  differs in: ${fields.join(', ')}');
    b.write(diffShapeResults(entry.expected, actual!));
    return b.toString();
  }
}

/// Result of [compareGolden].
class GoldenComparison {
  GoldenComparison(this.golden, this.total, this.mismatches);

  final GoldenFile golden;
  final int total;
  final List<GoldenMismatch> mismatches;

  int get passed => total - mismatches.length;
  bool get allPassed => mismatches.isEmpty;
  double get passRate => total == 0 ? 1 : passed / total;

  /// Summary plus the first [maxMismatches] mismatches in detail.
  String report({int maxMismatches = 10}) {
    final pct = (passRate * 100).toStringAsFixed(2);
    final b = StringBuffer()
      ..writeln(
        '${golden.name}: $passed/$total exact matches ($pct%), '
        'font ${golden.fontFile}, HarfBuzz ${golden.harfbuzzVersion}',
      );
    for (final m in mismatches.take(maxMismatches)) {
      b
        ..writeln()
        ..write(m.describe());
    }
    if (mismatches.length > maxMismatches) {
      b.writeln(
        '\n... and ${mismatches.length - maxMismatches} more '
        'mismatches: '
        '${mismatches.skip(maxMismatches).take(30).map((m) => m.entry.label).join(', ')}'
        '${mismatches.length - maxMismatches > 30 ? ', ...' : ''}',
      );
    }
    return b.toString();
  }
}

/// Runs [shaper] over every entry of [golden] (or those accepted by
/// [where]) and compares glyphs, clusters, advances and offsets exactly.
/// Flags are compared only with [compareFlags] and when the shaper returns
/// them. Exceptions thrown by the shaper are reported as mismatches.
GoldenComparison compareGolden(
  GoldenFile golden,
  GoldenShaper shaper, {
  String fontsDir = defaultFontsDir,
  bool compareFlags = false,
  bool Function(GoldenEntry entry)? where,
}) {
  final mismatches = <GoldenMismatch>[];
  var total = 0;
  for (final e in golden.entries) {
    if (where != null && !where(e)) continue;
    total++;
    ShapeResult actual;
    try {
      actual = shaper('$fontsDir/${e.fontFile}', e.text, e.options);
    } catch (err, st) {
      mismatches.add(GoldenMismatch(e, null, const ['exception'], '$err\n$st'));
      continue;
    }
    final fields = diffFields(e.expected, actual, compareFlags: compareFlags);
    if (fields.isNotEmpty) mismatches.add(GoldenMismatch(e, actual, fields));
  }
  return GoldenComparison(golden, total, mismatches);
}

/// Names of the fields in which [actual] differs from [expected].
List<String> diffFields(
  ShapeResult expected,
  ShapeResult actual, {
  bool compareFlags = false,
}) {
  final out = <String>[];
  if (expected.length != actual.length) out.add('length');
  if (!_listEq(expected.glyphs, actual.glyphs)) out.add('glyphs');
  if (!_listEq(expected.clusters, actual.clusters)) out.add('clusters');
  if (!_listEq(expected.xAdvances, actual.xAdvances)) out.add('xAdvances');
  if (!_listEq(expected.yAdvances, actual.yAdvances)) out.add('yAdvances');
  if (!_listEq(expected.xOffsets, actual.xOffsets)) out.add('xOffsets');
  if (!_listEq(expected.yOffsets, actual.yOffsets)) out.add('yOffsets');
  if (compareFlags &&
      expected.flags != null &&
      actual.flags != null &&
      !_listEq(expected.flags!, actual.flags!)) {
    out.add('flags');
  }
  return out;
}

/// Glyph-by-glyph table of expected vs actual; differing rows marked `!`.
String diffShapeResults(ShapeResult expected, ShapeResult actual) {
  String cell(ShapeResult r, int i) => i >= r.length
      ? '-'
      : 'g=${r.glyphs[i]} cl=${r.clusters[i]} '
            'adv=${r.xAdvances[i]},${r.yAdvances[i]} '
            'off=${r.xOffsets[i]},${r.yOffsets[i]}';
  final n = expected.length > actual.length ? expected.length : actual.length;
  final rows = <(String, String, String)>[];
  for (var i = 0; i < n; i++) {
    final e = cell(expected, i);
    final a = cell(actual, i);
    rows.add((e == a ? ' ' : '!', e, a));
  }
  var w = 'expected'.length;
  for (final r in rows) {
    if (r.$2.length > w) w = r.$2.length;
  }
  final b = StringBuffer()
    ..writeln('     #  ${'expected'.padRight(w)}  actual');
  for (var i = 0; i < rows.length; i++) {
    final (mark, e, a) = rows[i];
    b.writeln('  $mark ${i.toString().padLeft(3)}  ${e.padRight(w)}  $a');
  }
  return b.toString();
}

/// `U+0995 U+09CD U+09B7` for [text] (lone surrogates shown as is).
String describeCodepoints(String text) => text.runes
    .map((r) => 'U+${r.toRadixString(16).toUpperCase().padLeft(4, '0')}')
    .join(' ');

// ---------------------------------------------------------------------------
// hb-shape
// ---------------------------------------------------------------------------

/// One glyph as printed by `hb-shape --output-format=json --show-flags`.
class HbGlyph {
  HbGlyph(
    this.glyph,
    this.cluster,
    this.xAdvance,
    this.yAdvance,
    this.xOffset,
    this.yOffset,
    this.flags,
  );

  factory HbGlyph.fromJson(Map<String, Object?> m) => HbGlyph(
    m['g']! as int,
    m['cl']! as int,
    m['ax']! as int,
    m['ay']! as int,
    m['dx']! as int,
    m['dy']! as int,
    m['fl'] as int? ?? 0,
  );

  final int glyph;

  /// Code point index (hb-shape's default "char index" clusters).
  final int cluster;
  final int xAdvance;
  final int yAdvance;
  final int xOffset;
  final int yOffset;
  final int flags;
}

/// Thin wrapper around the `hb-shape` executable.
class HbShape {
  HbShape({this.executable = 'hb-shape'});

  final String executable;

  /// Arguments that select the output format; shared by all invocations.
  static const outputArgs = [
    '--no-glyph-names',
    '--output-format=json',
    '--show-flags',
  ];

  /// The HarfBuzz version (`15.2.0`), or null if hb-shape can't be run.
  String? version() {
    try {
      final r = Process.runSync(executable, ['--version']);
      if (r.exitCode != 0) return null;
      final m = RegExp(
        r'HarfBuzz\)\s+(\d+\.\d+\.\d+)',
      ).firstMatch(r.stdout as String);
      return m?.group(1);
    } on ProcessException {
      return null;
    }
  }

  /// Shapes each of [texts] separately (one hb-shape process, one line per
  /// text via `--text-file`). Texts must not contain U+000A. Lone
  /// surrogates are sent as U+FFFD, as hb_buffer_add_utf16 would do.
  List<List<HbGlyph>> shapeLines(
    String fontPath,
    List<String> texts,
    ShapeOptions options,
  ) {
    if (texts.isEmpty) return const [];
    for (final t in texts) {
      if (t.contains('\n')) {
        throw ArgumentError('hb-shape input cannot contain U+000A: $t');
      }
    }
    final tmp = Directory.systemTemp.createTempSync('hb_goldens_');
    try {
      final input = File('${tmp.path}/input.txt');
      // utf8.encode replaces lone surrogates with U+FFFD.
      input.writeAsBytesSync(utf8.encode('${texts.join('\n')}\n'));
      final args = [
        ...outputArgs,
        ...options.toHbArgs(),
        '--text-file=${input.path}',
        fontPath,
      ];
      final r = Process.runSync(
        executable,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      if (r.exitCode != 0) {
        throw StateError(
          'hb-shape failed (${r.exitCode}): ${r.stderr}\n'
          'args: $args',
        );
      }
      final out = (r.stdout as String).split('\n');
      if (out.isNotEmpty && out.last.isEmpty) out.removeLast();
      if (out.length != texts.length) {
        throw StateError(
          'hb-shape printed ${out.length} lines for '
          '${texts.length} inputs (args: $args)',
        );
      }
      final result = <List<HbGlyph>>[];
      for (var i = 0; i < out.length; i++) {
        final line = out[i];
        final glyphs = line.isEmpty
            ? <HbGlyph>[]
            : [
                for (final g in jsonDecode(line) as List<Object?>)
                  HbGlyph.fromJson(g! as Map<String, Object?>),
              ];
        final n = texts[i].runes.length;
        for (final g in glyphs) {
          if (g.cluster < 0 || g.cluster >= n) {
            throw StateError(
              'hb-shape line ${i + 1}: cluster ${g.cluster} '
              'out of range for ${texts[i]} ($n code points); '
              'input/output lines are misaligned',
            );
          }
        }
        result.add(glyphs);
      }
      return result;
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  /// Shapes one text, passing it as code points (`--unicodes`). This also
  /// handles U+0000, which `--text-file` mangles. U+000A is not allowed
  /// (hb-shape splits lines on it); lone surrogates are sent as U+FFFD.
  List<HbGlyph> shapeOne(String fontPath, String text, ShapeOptions options) {
    if (text.contains('\n')) {
      throw ArgumentError('hb-shape input cannot contain U+000A: $text');
    }
    if (text.isEmpty) return const [];
    final cps = [
      for (final r in text.runes)
        (r >= 0xD800 && r <= 0xDFFF ? 0xFFFD : r).toRadixString(16),
    ];
    final args = [
      ...outputArgs,
      ...options.toHbArgs(),
      '--unicodes=${cps.join(',')}',
      fontPath,
    ];
    final r = Process.runSync(
      executable,
      args,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (r.exitCode != 0) {
      throw StateError(
        'hb-shape failed (${r.exitCode}): ${r.stderr}\n'
        'args: $args',
      );
    }
    final out = (r.stdout as String).trimRight();
    final lines = out.split('\n');
    if (lines.length != 1) {
      throw StateError('hb-shape printed ${lines.length} lines for one input');
    }
    final glyphs = [
      for (final g in jsonDecode(out) as List<Object?>)
        HbGlyph.fromJson(g! as Map<String, Object?>),
    ];
    final n = cps.length;
    for (final g in glyphs) {
      if (g.cluster < 0 || g.cluster >= n) {
        throw StateError('cluster ${g.cluster} out of range for $text');
      }
    }
    return glyphs;
  }
}

/// Converts hb-shape glyphs for [text] to a [ShapeResult] with UTF-16
/// clusters, plus the code point clusters.
(ShapeResult, List<int>) hbGlyphsToResult(String text, List<HbGlyph> glyphs) {
  final cpToUtf16 = codepointToUtf16Index(text);
  return (
    ShapeResult(
      glyphs: [for (final g in glyphs) g.glyph],
      clusters: [for (final g in glyphs) cpToUtf16[g.cluster]],
      xAdvances: [for (final g in glyphs) g.xAdvance],
      yAdvances: [for (final g in glyphs) g.yAdvance],
      xOffsets: [for (final g in glyphs) g.xOffset],
      yOffsets: [for (final g in glyphs) g.yOffset],
      flags: [for (final g in glyphs) g.flags],
    ),
    [for (final g in glyphs) g.cluster],
  );
}

/// Maps a code point (rune) index to the UTF-16 index where it starts.
/// The list has one extra element: the string length.
List<int> codepointToUtf16Index(String text) {
  final out = <int>[];
  var i = 0;
  while (i < text.length) {
    out.add(i);
    final c = text.codeUnitAt(i);
    if (c >= 0xD800 &&
        c <= 0xDBFF &&
        i + 1 < text.length &&
        (text.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
      i += 2;
    } else {
      i += 1;
    }
  }
  out.add(text.length);
  return out;
}

// ---------------------------------------------------------------------------
// Misc
// ---------------------------------------------------------------------------

/// Units per em from a TrueType/OpenType font's `head` table.
int readUpem(Uint8List font) {
  final bd = ByteData.sublistView(font);
  final numTables = bd.getUint16(4);
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + 16 * i;
    final tag = String.fromCharCodes(font.sublist(rec, rec + 4));
    if (tag == 'head') return bd.getUint16(bd.getUint32(rec + 8) + 18);
  }
  throw const FormatException('no head table');
}

/// SHA-256 of [data] as lowercase hex (no package:crypto dependency).
String sha256Hex(List<int> data) {
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  final h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final bitLen = data.length * 8;
  final padded = Uint8List(((data.length + 9 + 63) ~/ 64) * 64)
    ..setAll(0, data);
  padded[data.length] = 0x80;
  final pbd = ByteData.sublistView(padded)
    ..setUint32(padded.length - 8, bitLen ~/ 0x100000000)
    ..setUint32(padded.length - 4, bitLen & 0xffffffff);
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;
  final w = List<int>.filled(64, 0);
  for (var off = 0; off < padded.length; off += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = pbd.getUint32(off + 4 * i);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3];
    var e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }
  return h.map((x) => x.toRadixString(16).padLeft(8, '0')).join();
}

String _stem(String path) {
  final base = path.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  return dot < 0 ? base : base.substring(0, dot);
}

bool _listEq(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
