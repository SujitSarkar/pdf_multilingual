// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
//
// Reports (and with --check enforces) the package size budget from PLAN.md §8:
// published archive <= 500 KB, generated Unicode tables <= 145 KB raw,
// lib/ Dart source <= 1.2 MB uncompressed, no bundled fonts.

import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final check = args.contains('--check');
  final failures = <String>[];

  // 1. Files that would be published (pub respects .pubignore and .gitignore).
  final result = Process.runSync(Platform.resolvedExecutable, [
    'pub',
    'publish',
    '--dry-run',
  ]);
  final out = '${result.stdout}\n${result.stderr}';
  final sizeMatch = RegExp(
    r'Total compressed archive size: ([\d.]+) (KB|MB)',
  ).firstMatch(out);
  double? archiveKb;
  if (sizeMatch != null) {
    archiveKb =
        double.parse(sizeMatch.group(1)!) *
        (sizeMatch.group(2) == 'MB' ? 1024 : 1);
  }
  stdout.writeln(
    'Published archive: ${archiveKb?.toStringAsFixed(1) ?? '?'} KB',
  );
  if (archiveKb == null) {
    failures.add(
      'could not read archive size from `dart pub publish --dry-run`',
    );
  } else if (archiveKb > 500) {
    failures.add('archive $archiveKb KB > 500 KB');
  }
  if (RegExp(r'\.(ttf|otf|ttc)\b').hasMatch(out)) {
    failures.add('a font file would be published');
  }

  // 2. Generated table payload.
  final tables = File('lib/src/unicode/tables.g.dart').readAsStringSync();
  var raw = 0;
  for (final m in RegExp(r"=\s*'([A-Za-z0-9+/=]+)';").allMatches(tables)) {
    raw += base64.decode(m.group(1)!).length;
  }
  stdout.writeln('Unicode tables: ${(raw / 1024).toStringAsFixed(1)} KB raw');
  if (raw > 145 * 1024) {
    failures.add('Unicode tables ${raw ~/ 1024} KB > 145 KB');
  }

  // 3. lib/ source size.
  var src = 0;
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is File && f.path.endsWith('.dart')) src += f.lengthSync();
  }
  stdout.writeln('lib/ Dart source: ${(src / 1024).toStringAsFixed(1)} KB');
  if (src > 1200 * 1024) {
    failures.add('lib/ source ${src ~/ 1024} KB > 1200 KB');
  }

  for (final f in failures) {
    stderr.writeln('BUDGET: $f');
  }
  if (check && failures.isNotEmpty) exit(1);
}
