// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

@Tags(['conformance'])
library;

import 'package:pdf_multilingual/src/segment/grapheme.dart';
import 'package:test/test.dart';

import 'ucd_data.dart';

void main() {
  const path = 'auxiliary/GraphemeBreakTest.txt';
  final file = ucdFile(path);
  test('GraphemeBreakTest.txt', () {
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
      final got = graphemeBoundaries(text);
      // Random-access API must agree with the linear scan.
      final viaNext = <int>[0];
      while (viaNext.last < text.length) {
        viaNext.add(nextGraphemeBoundary(text, viaNext.last));
      }
      final viaPrev = <int>[text.length];
      while (viaPrev.last > 0) {
        viaPrev.add(previousGraphemeBoundary(text, viaPrev.last));
      }
      final viaIs = [
        for (var i = 0; i <= text.length; i++)
          if (isGraphemeBoundary(text, i)) i,
      ];
      final ok =
          got.join(',') == want.join(',') &&
          viaNext.join(',') == want.join(',') &&
          viaPrev.reversed.join(',') == want.join(',') &&
          viaIs.join(',') == want.join(',');
      if (ok) {
        pass++;
      } else if (failures.length < 20) {
        failures.add('$line\n  got $got next $viaNext is $viaIs want $want');
      }
    }
    print('GraphemeBreakTest.txt: $pass/$total');
    expect(failures, isEmpty, reason: failures.join('\n'));
    expect(pass, total);
  }, skip: file == null ? missingUcd(path) : false);
}
