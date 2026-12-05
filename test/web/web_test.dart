// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Runs on the VM and in the browser (dart test -p chrome --tags web): the
// shaping engine, Unicode data and PDF writer give the same results when
// compiled to JavaScript. Expected values are from hb-shape 15.2.0 on the
// fixture fonts.
@Tags(['web'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:test/test.dart';

import 'fixture_fonts.dart';

final _bn = MultilingualFont(base64Decode(bengaliFont));
final _ar = MultilingualFont(base64Decode(arabicFont));
final _la = MultilingualFont(base64Decode(latinFont));

const _isWeb = identical(0, 0.0);

Future<Uint8List> _document((String, int) input) async {
  final (text, rows) = input;
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(base: _la, fallback: [_bn, _ar]),
  );
  doc.addPage(
    pw.MultiPage(
      build: (c) => [
        MlHeader(level: 0, text: text),
        MlParagraph(text: '$text — مرحبا بالعالم 2026'),
        MlTableHelper.fromTextArray(
          context: c,
          headers: ['আমার', 'بالعالم'],
          data: [
            for (var i = 0; i < rows; i++) ['সোনার $i', 'مرحبا ١٢٣'],
          ],
        ),
      ],
    ),
  );
  return doc.save();
}

void main() {
  group('shaping', () {
    void expectRun(
      ShapedRun r, {
      required List<int> glyphs,
      required List<int> clusters,
      required List<int> advances,
      List<int>? xOffsets,
      List<int>? yOffsets,
    }) {
      expect(r.glyphs.toList(), glyphs);
      expect(r.clusters.toList(), clusters);
      expect(r.xAdvances.toList(), advances);
      if (xOffsets != null) expect(r.xOffsets.toList(), xOffsets);
      if (yOffsets != null) expect(r.yOffsets.toList(), yOffsets);
    }

    test('Bengali (Indic shaper)', () {
      expectRun(
        _bn.shape('আমার সোনার বাংলা'),
        glyphs: [5, 10, 16, 11, 2, 14, 19, 8, 16, 11, 2, 9, 16, 3, 12, 16],
        clusters: [0, 1, 1, 3, 4, 5, 5, 7, 7, 9, 10, 11, 11, 11, 14, 14],
        advances: [
          1159, 612, 266, 596, 260, 623, 1137, 602, //
          266, 596, 260, 596, 266, 438, 731, 266,
        ],
      );
      expectRun(
        _bn.shape('ক্ষ্মী র্কি স্ত্র'),
        glyphs: [24, 18, 2, 17, 21, 6, 1, 2, 50, 73],
        clusters: [0, 0, 6, 7, 7, 7, 7, 11, 12, 14],
        advances: [1037, 266, 260, 266, 0, 807, 0, 260, 667, 0],
        xOffsets: [0, 0, 0, 0, 424, 0, 0, 0, 0, -613],
        yOffsets: [0, 0, 0, 0, -3, 0, 0, 0, 0, -138],
      );
    });

    test('Arabic (joining, marks, RTL)', () {
      final r = _ar.shape('مرحبا بالعالم');
      expect(r.direction, Direction.rtl);
      expectRun(
        r,
        glyphs: [29, 24, 3, 18, 24, 3, 39, 9, 1, 3, 39, 8, 13, 15, 31],
        clusters: [12, 11, 10, 9, 8, 7, 6, 6, 5, 4, 3, 3, 2, 1, 0],
        advances: [
          528, 212, 253, 414, 212, 253, 0, 275, //
          221, 253, 0, 292, 636, 404, 456,
        ],
        xOffsets: [0, 0, 0, 0, 0, 0, 70, 0, 0, 0, 90, 0, 0, 0, 0],
        yOffsets: [0, 0, 0, 0, 0, 0, -31, 0, 0, 0, -31, 0, 0, 0, 0],
      );
    });

    test('Latin ligatures and features', () {
      expectRun(
        _la.shape('ffi Hello'),
        glyphs: [21, 1, 5, 7, 10, 10, 11],
        clusters: [0, 3, 4, 5, 6, 7, 8],
        advances: [946, 260, 741, 564, 258, 258, 605],
      );
      final off = _la.shape('ffi', features: [Feature.parse('-liga')]);
      expect(off.glyphs.length, 3);
    });
  });

  test('line breaking', () {
    expect(
      const LineBreaker()
          .breaks('আমার সোনার বাংলা Hello-world')
          .map((b) => b.position)
          .toList(),
      [5, 11, 17, 23, 28],
    );
  });

  test('a multi-page document builds and saves', () async {
    final pdf = await _document(('আমার সোনার বাংলা', 80));
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
    final s = latin1.decode(pdf);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(s).length, greaterThan(1));
    expect(s, contains('/Identity-H'));
  });

  test('MultilingualPdf.generate and PdfWorker', () async {
    expect(MultilingualPdf.usesIsolates, !_isWeb);
    final a = await MultilingualPdf.generate(_document, ('বাংলা', 3));
    expect(ascii.decode(a.sublist(0, 5)), '%PDF-');
    final worker = await PdfWorker.spawn();
    final b = await worker.run(_document, ('বাংলা', 3));
    final c = await worker.run(_document, ('আমার', 1));
    await worker.close();
    expect(worker.isClosed, isTrue);
    expect(b.length, greaterThan(1000));
    expect(c.length, greaterThan(1000));
  });
}
