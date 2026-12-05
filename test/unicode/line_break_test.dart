// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

@Tags(['conformance'])
library;

import 'package:pdf_multilingual/src/segment/line_break.dart';
import 'package:test/test.dart';

import 'ucd_data.dart';

void main() {
  const path = 'auxiliary/LineBreakTest.txt';
  final file = ucdFile(path);
  test('LineBreakTest.txt', () {
    // The default rules may break inside a grapheme cluster (e.g. LB10 +
    // LB18 before a mark after a space); the conformance test checks the
    // untailored algorithm, so turn the package's cluster protection off.
    // No other tailoring is needed (LB25 is the regex form since 15.1).
    const breaker = LineBreaker(respectGraphemeClusters: false);
    var pass = 0;
    var total = 0;
    final failures = <String>[];
    for (final line in file!.readAsLinesSync()) {
      final parsed = parseBreakTestLine(line);
      if (parsed == null) continue;
      final (cps, breaks) = parsed;
      total++;
      final text = String.fromCharCodes(cps);
      final want = <int>[];
      var u = 0;
      for (var i = 0; i <= cps.length; i++) {
        if (breaks[i]) want.add(u);
        if (i < cps.length) u += cps[i] > 0xFFFF ? 2 : 1;
      }
      final got = [for (final b in breaker.breaks(text)) b.position];
      if (got.join(',') == want.join(',')) {
        pass++;
      } else if (failures.length < 30) {
        failures.add('$line\n  got $got want $want');
      }
    }
    print('LineBreakTest.txt: $pass/$total');
    expect(failures, isEmpty, reason: failures.join('\n'));
    expect(pass, total);
  }, skip: file == null ? missingUcd(path) : false);
}
