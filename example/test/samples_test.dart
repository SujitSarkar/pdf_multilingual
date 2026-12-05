import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_multilingual_example/samples.dart';

void main() {
  final fonts = {
    for (final f in Directory('assets/fonts').listSync().whereType<File>())
      if (f.path.endsWith('.ttf'))
        f.uri.pathSegments.last.replaceAll('.ttf', ''): f.readAsBytesSync(),
  };

  for (final sample in samples) {
    test(sample.title, () async {
      final bytes = await sample.build(fonts);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
