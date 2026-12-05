// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
//
// Fails when line coverage of lib/src (generated files excluded) is below a
// threshold. Usage: dart run tool/coverage_gate.dart coverage/lcov.info 90

import 'dart:io';

void main(List<String> args) {
  final file = File(args.isNotEmpty ? args[0] : 'coverage/lcov.info');
  final threshold = args.length > 1 ? double.parse(args[1]) : 90.0;
  var found = 0;
  var hit = 0;
  String? current;
  final perFile = <String, (int, int)>{};
  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      current = line.substring(3);
    } else if (line.startsWith('DA:') && current != null) {
      if (!current.contains('lib/src/') || current.endsWith('.g.dart')) {
        continue;
      }
      final count = int.parse(line.split(',')[1]);
      found++;
      if (count > 0) hit++;
      final (f, h) = perFile[current] ?? (0, 0);
      perFile[current] = (f + 1, h + (count > 0 ? 1 : 0));
    }
  }
  final pct = found == 0 ? 0.0 : 100.0 * hit / found;
  final worst = perFile.entries.toList()
    ..sort(
      (a, b) => (a.value.$2 / a.value.$1).compareTo(b.value.$2 / b.value.$1),
    );
  for (final e in worst.take(10)) {
    final p = 100.0 * e.value.$2 / e.value.$1;
    stdout.writeln('${p.toStringAsFixed(1).padLeft(6)}%  ${e.key}');
  }
  stdout.writeln(
    'Line coverage: ${pct.toStringAsFixed(2)}% ($hit/$found), '
    'threshold $threshold%',
  );
  if (pct < threshold) exit(1);
}
