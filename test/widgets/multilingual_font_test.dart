// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:test/test.dart';

import '../pdf/support/fake_shaper.dart' show fontBytes, fontsDir;
import '../pdf/support/tools.dart';

void main() {
  final bytes = fontBytes('NotoSansBengali-Regular.ttf');

  group('construction', () {
    test('accepts Uint8List, ByteData and List<int>', () {
      expect(MultilingualFont(bytes).unitsPerEm, 1000);
      expect(MultilingualFont(ByteData.sublistView(bytes)).unitsPerEm, 1000);
      expect(MultilingualFont(bytes.toList()).unitsPerEm, 1000);
    });

    test('rejects other types and malformed data', () {
      expect(() => MultilingualFont('font.ttf'), throwsArgumentError);
      expect(
        () => MultilingualFont(Uint8List(0)),
        throwsA(isA<FontFormatException>()),
      );
      expect(
        () => MultilingualFont(Uint8List.fromList(List.filled(64, 7))),
        throwsA(isA<FontFormatException>()),
      );
      final truncated = Uint8List.sublistView(bytes, 0, 2000);
      expect(
        () => MultilingualFont(truncated),
        throwsA(isA<FontFormatException>()),
      );
    });

    test('rejects malformed feature strings', () {
      expect(
        () => MultilingualFont(bytes, features: ['not a feature!']),
        throwsFormatException,
      );
    });

    test('loads CFF and CFF CID-keyed OpenType fonts', () {
      for (final name in ['TestCFF-Regular.otf', 'TestCFFCID-Regular.otf']) {
        final f = MultilingualFont(File('$fontsDir/$name').readAsBytesSync());
        expect(f.covers(0x41), isTrue, reason: name);
        expect(f.shape('A').length, 1);
      }
    });
  });

  group('metrics', () {
    final f = MultilingualFont(bytes);
    test('vertical metrics are sensible fractions of the em', () {
      expect(f.ascent, inInclusiveRange(0.6, 1.5));
      expect(f.descent, inInclusiveRange(-0.8, 0));
      expect(f.underlinePosition, lessThan(0));
      expect(f.underlineThickness, greaterThan(0));
    });

    test('fontName is a valid PDF name', () {
      expect(f.fontName, matches(RegExp(r'^[!-~]+$')));
      expect(f.fontName, isNot(contains(' ')));
    });
  });

  group('covers', () {
    final f = MultilingualFont(bytes);
    test('Bengali letters, not Arabic', () {
      expect(f.covers(0x0995), isTrue); // ক
      expect(f.covers(0x0627), isFalse); // ا
    });
    test('default-ignorables are always covered', () {
      expect(f.covers(0x200D), isTrue); // ZWJ
      expect(f.covers(0x200C), isTrue); // ZWNJ
      expect(f.covers(0xFE0F), isTrue); // VS16
    });
  });

  group('shape', () {
    final f = MultilingualFont(bytes);
    test('Bengali conjunct forms fewer glyphs than characters', () {
      final run = f.shape('ক্ষ');
      expect(run.length, lessThan(3));
      expect(run.direction, Direction.ltr);
    });

    test('clusters index into the text', () {
      const text = 'আমি বাংলা';
      final run = f.shape(text);
      for (final c in run.clusters) {
        expect(c, lessThan(text.length));
      }
    });

    test('results are cached and identical for repeated input', () {
      final a = f.shape('বাংলা');
      final b = f.shape('বাংলা');
      expect(identical(a, b), isTrue);
    });

    test('cache is bounded', () {
      final small = MultilingualFont(bytes, shapeCacheSize: 4);
      final first = small.shape('ক');
      for (final s in ['খ', 'গ', 'ঘ', 'ঙ', 'চ']) {
        small.shape(s);
      }
      expect(identical(small.shape('ক'), first), isFalse);
    });

    test('features can turn ligatures off', () {
      final latin = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
      expect(
        latin.shape('ffi').length,
        lessThanOrEqualTo(
          latin.shape('ffi', features: [Feature.parse('liga=0')]).length,
        ),
      );
    });

    test('empty string', () {
      expect(f.shape('').length, 0);
    });
  });

  group('in pdf widgets', () {
    final skip = skipUnless(['qpdf', 'pdftotext', 'pdffonts']);

    test('pw.Text with a MultilingualFont produces searchable text', () async {
      const text = 'আমি বাংলায় গান গাই ক্ষুদিরাম';
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          build: (_) =>
              pw.Text(text, style: pw.TextStyle(font: MultilingualFont(bytes))),
        ),
      );
      final path = await saveDoc(doc, 'mf_text.pdf');
      final (ok, out) = qpdfCheck(path);
      expect(ok, isTrue, reason: out);
      expect(pdftotext(path).trim(), text);
      final fonts = pdffonts(path);
      expect(fonts, isNotEmpty);
      expect(fonts.every((f) => f.$3), isTrue, reason: 'all embedded');
      expect(fonts.first.$2, contains('CID'));
    }, skip: skip);

    test('one font object per document even if used on many pages', () async {
      final f = MultilingualFont(bytes);
      final doc = pw.Document();
      for (var i = 0; i < 5; i++) {
        doc.addPage(
          pw.Page(
            build: (_) => pw.Text('পৃষ্ঠা $i', style: pw.TextStyle(font: f)),
          ),
        );
      }
      final path = await saveDoc(doc, 'mf_pages.pdf');
      final names = {for (final r in pdffonts(path)) r.$1};
      expect(names, hasLength(1));
    }, skip: skip);

    test('the same font can be used in two documents', () async {
      final f = MultilingualFont(bytes);
      for (var i = 0; i < 2; i++) {
        final doc = pw.Document();
        doc.addPage(
          pw.Page(
            build: (_) => pw.Text('বাংলা', style: pw.TextStyle(font: f)),
          ),
        );
        final out = await doc.save();
        expect(out.length, greaterThan(1000));
      }
    });

    test('pw.Text with right-to-left text asserts in debug mode', () async {
      final arabic = MultilingualFont(fontBytes('NotoNaskhArabic-Regular.ttf'));
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          textDirection: pw.TextDirection.rtl,
          build: (_) => pw.Text('مرحبا', style: pw.TextStyle(font: arabic)),
        ),
      );
      var asserts = false;
      assert(asserts = true);
      if (asserts) {
        await expectLater(doc.save(), throwsA(isA<AssertionError>()));
      } else {
        expect((await doc.save()).length, greaterThan(1000));
      }
    });
  });
}
