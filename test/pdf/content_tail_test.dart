// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf/pdf.dart';
import 'package:pdf_multilingual/src/pdf/content_tail.dart';
import 'package:test/test.dart';

DrawStringState? _read(String content) {
  final s = PdfStream()..putString(content);
  return readDrawStringState(s);
}

void main() {
  group('readDrawStringState', () {
    test('reads what PdfGraphics.drawString writes', () {
      final st = _read(
        'q 1 0 0 1 0 0 cm BT /F1 12.5 Tf 0.3 Tc -2 Ts 10 20 Td [',
      )!;
      expect(st.fontSize, 12.5);
      expect(st.charSpace, 0.3);
      expect(st.rise, -2);
    });

    test('from a real drawString call', () {
      final doc = PdfDocument();
      final page = PdfPage(doc);
      final g = page.getGraphics();
      final font = _Recorder(doc);
      g.drawString(font, 17.25, 'x', 3, 4, charSpace: 0.125, rise: 1.5);
      final st = font.state!;
      expect(st.fontSize, 17.25);
      expect(st.charSpace, 0.125);
      expect(st.rise, 1.5);
    });

    test('number forms match double.parse', () {
      for (final n in [
        '0', '7', '-7', '+7', '.5', '5.', '-.25', '0.1', '123.456', //
        '0.000001', '99999.99999', '12345678901234567890.5',
        '1.0000000000000000000000001',
      ]) {
        expect(
          _read('BT /F1 $n Tf 0 0 Td [')!.fontSize,
          double.parse(n),
          reason: n,
        );
      }
    });

    test('defaults and the last BT wins', () {
      final st = _read('BT /F1 9 Tf 1 Tc ET BT /F2 11 Tf 2 2 Td [')!;
      expect(st.fontSize, 11);
      expect(st.charSpace, 0);
      expect(st.rise, 0);
      expect(
        _read('BT /F1 9 Tf 3 Tw 90 Tz 1 Tr 5 TL 1 0 0 1 0 0 Tm T* [')!.fontSize,
        9,
      );
    });

    test('comments (verbose mode) are skipped', () {
      final st = _read('BT % beginText()\n/F1 8 Tf % setFont\n0 0 Td [')!;
      expect(st.fontSize, 8);
    });

    test('anything else is not a drawString prologue', () {
      expect(_read(''), isNull);
      expect(_read('q Q'), isNull);
      expect(_read('BT 0 0 Td ['), isNull); // no Tf
      expect(_read('BT /F1 9 Tf 1 0 0 RG ['), isNull); // RG
      expect(_read('BT /F1 9 Tf - Tc ['), isNull); // bad number
      expect(_read('BT /F1 9 Tf 1..2 Tc ['), isNull);
      expect(_read('BT /F1 9 Tf Tfx ['), isNull);
      expect(_read('BT /F1 Tf ['), isNull); // Tf without a size
    });
  });
}

/// Records the text state putText sees.
final class _Recorder extends PdfFont {
  _Recorder(super.doc) : super.create(subtype: '/Type1');

  DrawStringState? state;

  @override
  String get fontName => 'Recorder';

  @override
  double get ascent => 0.8;

  @override
  double get descent => -0.2;

  @override
  int get unitsPerEm => 1000;

  @override
  PdfFontMetrics glyphMetrics(int charCode) => PdfFontMetrics.zero;

  @override
  bool isRuneSupported(int charCode) => true;

  @override
  void putText(PdfStream stream, String text) {
    state = readDrawStringState(stream);
    super.putText(stream, text);
  }
}
