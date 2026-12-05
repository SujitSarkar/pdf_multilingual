// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Renders the example app's sample documents to the images in screenshots/
// (shown in README.md and on pub.dev). Needs pdftoppm (poppler) and cwebp.
//
//   dart run tool/screenshots.dart
//
// Each image is the top of the first page of a real PDF built by
// example/lib/samples.dart with the fonts in example/assets/fonts.

import 'dart:io';
import 'dart:typed_data';

// The example is its own package, which this package can't depend on.
// ignore: avoid_relative_lib_imports
import '../example/lib/samples.dart';

const _dpi = 110;

/// Output name, builder, and how much of the page height to keep.
const _shots = [
  ('bengali_invoice', bengaliInvoice, 0.52),
  ('arabic_urdu_rtl', arabicReport, 0.48),
  ('many_languages', manyLanguages, 0.58),
];

Future<void> main() async {
  final fonts = <String, Uint8List>{
    for (final f in Directory('example/assets/fonts').listSync())
      if (f is File && f.path.endsWith('.ttf'))
        f.uri.pathSegments.last.replaceAll('.ttf', ''): f.readAsBytesSync(),
  };
  final out = Directory('screenshots')..createSync();
  final tmp = Directory.systemTemp.createTempSync('pdf_ml_shots');
  for (final (name, build, keep) in _shots) {
    final pdf = File('${tmp.path}/$name.pdf')
      ..writeAsBytesSync(await build(fonts));
    // A4 at _dpi: 8.27 x 11.69 in.
    final w = (8.27 * _dpi).round();
    final h = (11.69 * _dpi * keep).round();
    _run('pdftoppm', [
      '-png', '-r', '$_dpi', '-f', '1', '-l', '1', '-singlefile', //
      '-aa', 'yes', '-aaVector', 'yes',
      '-x', '0', '-y', '0', '-W', '$w', '-H', '$h',
      pdf.path, '${tmp.path}/$name',
    ]);
    final webp = '${out.path}/$name.webp';
    _run('cwebp', ['-quiet', '-q', '90', '${tmp.path}/$name.png', '-o', webp]);
    stdout.writeln('$webp (${File(webp).lengthSync() ~/ 1024} KB)');
  }
  tmp.deleteSync(recursive: true);
}

void _run(String exe, List<String> args) {
  final r = Process.runSync(exe, args);
  if (r.exitCode != 0) {
    stderr.writeln('$exe failed: ${r.stderr}');
    exit(1);
  }
}
