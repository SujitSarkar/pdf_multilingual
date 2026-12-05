// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:io';

/// Directory holding the Unicode 18 UCD files used by conformance tests.
///
/// Taken from the `PDF_ML_UCD` environment variable, else
/// `~/.cache/pdf_multilingual/ucd`.
String get ucdDir {
  final env = Platform.environment['PDF_ML_UCD'];
  if (env != null && env.isNotEmpty) return env;
  final home =
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '.';
  return '$home/.cache/pdf_multilingual/ucd';
}

/// The UCD file at [relative] (e.g. `auxiliary/LineBreakTest.txt`), or null.
File? ucdFile(String relative) {
  final f = File('$ucdDir/$relative');
  return f.existsSync() ? f : null;
}

/// Skip reason for a missing UCD file.
String missingUcd(String relative) =>
    'UCD file $relative not found in $ucdDir. Download the Unicode 18 UCD '
    '(UCD.zip) there or set PDF_ML_UCD to its directory.';

/// Parses "÷ 0061 × 0308 ÷" break-test lines into code points and the
/// expected break flags (one per position, length = code points + 1).
(List<int>, List<bool>)? parseBreakTestLine(String line) {
  final hash = line.indexOf('#');
  final body = (hash >= 0 ? line.substring(0, hash) : line).trim();
  if (body.isEmpty) return null;
  final cps = <int>[];
  final breaks = <bool>[];
  for (final tok in body.split(RegExp(r'\s+'))) {
    if (tok == '÷') {
      breaks.add(true);
    } else if (tok == '×') {
      breaks.add(false);
    } else {
      cps.add(int.parse(tok, radix: 16));
    }
  }
  return (cps, breaks);
}
