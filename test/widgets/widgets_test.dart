// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Fast, tool-free tests of the Ml* widgets: the widget trees they build
// (what goes where, which style, which alignment and direction) and that
// documents using them lay out and save. The slow coverage matrix checks
// the same widgets end to end with poppler, qpdf and MuPDF.

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:test/test.dart';

import '../pdf/support/fake_shaper.dart' show fontBytes;

final _latin = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
final _arabic = MultilingualFont(fontBytes('NotoNaskhArabic-Regular.ttf'));
final _bengali = MultilingualFont(fontBytes('NotoSansBengali-Regular.ttf'));
final _theme = MultilingualTheme.withFonts(
  base: _latin,
  fallback: [_arabic, _bengali],
);

/// A layout context with [_theme] and [dir], as a page build sees it.
Future<pw.Context> _context({
  pw.TextDirection dir = pw.TextDirection.ltr,
  pw.ThemeData? theme,
}) async {
  late pw.Context ctx;
  final doc = pw.Document(theme: theme ?? _theme);
  doc.addPage(
    pw.Page(
      textDirection: dir,
      build: (c) {
        ctx = c;
        return pw.SizedBox();
      },
    ),
  );
  await doc.save();
  return ctx;
}

/// Lays [build] out in a document and returns the saved PDF.
Future<Uint8List> _save(
  List<pw.Widget> Function(pw.Context) build, {
  bool multiPage = false,
  pw.TextDirection dir = pw.TextDirection.ltr,
}) {
  final doc = pw.Document(theme: _theme, compress: false);
  if (multiPage) {
    doc.addPage(pw.MultiPage(textDirection: dir, build: build));
  } else {
    doc.addPage(
      pw.Page(
        textDirection: dir,
        build: (c) => pw.Column(children: build(c)),
      ),
    );
  }
  return doc.save();
}

String _text(MlText t) => (t.text as pw.TextSpan).text!;
pw.TextStyle? _style(MlText t) => (t.text as pw.TextSpan).style;

/// The widget a table cell (Container → child) holds.
pw.Widget _cell(pw.Table table, int row, int col) {
  pw.Widget w = table.children[row].children[col];
  while (w is pw.Container) {
    w = w.child!;
  }
  return w;
}

int _pages(Uint8List pdf) =>
    RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(pdf)).length;

void main() {
  group('MlTableHelper.fromTextArray', () {
    test('headers and cells become MlText with theme styles', () async {
      final c = await _context();
      final t = MlTableHelper.fromTextArray(
        context: c,
        headers: ['Name', 42],
        data: [
          ['Rice', 1.5],
          ['أحمد', 'চাল'],
        ],
      );
      expect(t.children, hasLength(3));
      final h = _cell(t, 0, 1) as MlText;
      expect(_text(h), '42');
      expect(_style(h), pw.Theme.of(c).tableHeader);
      expect(h.textAlign, pw.TextAlign.center); // Alignment.center
      final d = _cell(t, 1, 1) as MlText;
      expect(_text(d), '1.5');
      expect(_style(d), pw.Theme.of(c).tableCell);
      expect(d.textAlign, pw.TextAlign.left); // Alignment.topLeft
      expect(_text(_cell(t, 2, 0) as MlText), 'أحمد');
    });

    test('formats, alignments, odd styles and builders', () async {
      final c = await _context();
      const even = pw.TextStyle(fontSize: 9);
      const odd = pw.TextStyle(fontSize: 11);
      const special = pw.TextStyle(fontSize: 20);
      final marker = pw.SizedBox(width: 3);
      final t = MlTableHelper.fromTextArray(
        context: c,
        headers: ['a', 'b', 'c'],
        data: [
          [1, 2, 3],
          [4, 5, marker],
          [7, 8, 9],
        ],
        headerFormat: (col, v) => 'H$v',
        cellFormat: (col, v) => '<$v>',
        cellAlignments: {0: pw.Alignment.centerRight},
        headerAlignments: {2: pw.Alignment.centerLeft},
        cellStyle: even,
        oddCellStyle: odd,
        textStyleBuilder: (col, v, row) => v == 8 ? special : null,
        cellBuilder: (col, v, row) => v == 9 ? pw.SizedBox(width: 9) : null,
        headerDirection: pw.TextDirection.rtl,
      );
      final h0 = _cell(t, 0, 0) as MlText;
      expect(_text(h0), 'Ha');
      expect(h0.textDirection, pw.TextDirection.rtl);
      expect((_cell(t, 0, 2) as MlText).textAlign, pw.TextAlign.left);
      final r1 = _cell(t, 1, 0) as MlText;
      expect(_text(r1), '<1>');
      expect(r1.textAlign, pw.TextAlign.right);
      expect(r1.textDirection, isNull);
      expect(_style(r1), even);
      expect(_style(_cell(t, 2, 1) as MlText), odd);
      expect(_cell(t, 2, 2), same(marker)); // widgets pass through
      expect(_style(_cell(t, 3, 1) as MlText), special);
      expect(_cell(t, 3, 2), isA<pw.SizedBox>()); // cellBuilder
      expect(_style(_cell(t, 3, 0) as MlText), even);
    });

    test(
      'headerCount without headers, and cellDecoration gets the data',
      () async {
        final seen = <(int, Object?, int)>[];
        final data = [
          ['h1', 'h2'],
          ['x', 7],
        ];
        final t = MlTableHelper.fromTextArray(
          data: data,
          headerCount: 1,
          headerStyle: const pw.TextStyle(fontSize: 14),
          cellDecoration: (i, v, row) {
            seen.add((i, v, row));
            return const pw.BoxDecoration();
          },
        );
        final h = _cell(t, 0, 0) as MlText;
        expect(_style(h)!.fontSize, 14);
        expect(h.textAlign, pw.TextAlign.center);
        expect(_text(_cell(t, 1, 1) as MlText), '7');
        final pdf = await _save((_) => [t]);
        expect(_pages(pdf), 1);
        expect(seen, contains((1, 7, 1)));
        expect(seen, contains((0, 'x', 1)));
      },
    );

    test('a right-to-left table is mirrored', () async {
      final seen = <(int, Object?)>[];
      final t = MlTableHelper.fromTextArray(
        headers: ['الاسم', 'المدينة', 'المبلغ'],
        data: [
          ['أحمد', 'القاهرة', 120],
          ['Omar', 'London'], // short row: padded
        ],
        tableDirection: pw.TextDirection.rtl,
        columnWidths: {0: const pw.FixedColumnWidth(150)},
        tableWidth: pw.TableWidth.min,
        cellAlignments: {2: pw.Alignment.centerLeft},
        cellDecoration: (i, v, row) {
          seen.add((i, v));
          return const pw.BoxDecoration();
        },
      );
      // Reading order is right to left: the first column is visually last.
      expect(_text(_cell(t, 0, 2) as MlText), 'الاسم');
      expect(_text(_cell(t, 0, 0) as MlText), 'المبلغ');
      final name = _cell(t, 1, 2) as MlText;
      expect(_text(name), 'أحمد');
      expect(name.textAlign, pw.TextAlign.right); // topLeft mirrored: start
      expect(name.textDirection, pw.TextDirection.rtl);
      final amount = _cell(t, 1, 0) as MlText;
      expect(amount.textAlign, pw.TextAlign.right); // centerLeft mirrored
      expect(_cell(t, 2, 0), isA<pw.SizedBox>());

      final pdf = await _save((_) => [t]);
      expect(_pages(pdf), 1);
      final first = t.children[1].children[2];
      final last = t.children[1].children[0];
      expect(first.box!.left, greaterThan(last.box!.left));
      expect(first.box!.width, closeTo(150, 0.01)); // columnWidths key 0
      expect(seen, contains((0, 'أحمد'))); // reading-order index, raw data
      expect(seen, contains((2, 120)));
    });

    test('ambient right-to-left direction mirrors too', () async {
      final c = await _context(dir: pw.TextDirection.rtl);
      final t = MlTableHelper.fromTextArray(
        context: c,
        data: [
          ['a', 'b'],
        ],
        headerCount: 0,
      );
      expect(_text(_cell(t, 0, 1) as MlText), 'a');
      final ltr = MlTableHelper.fromTextArray(
        context: c,
        data: [
          ['a', 'b'],
        ],
        headerCount: 0,
        tableDirection: pw.TextDirection.ltr,
      );
      expect(_text(_cell(ltr, 0, 0) as MlText), 'a');
    });

    test('lays out across pages in a MultiPage', () async {
      final pdf = await _save(
        (c) => [
          MlTableHelper.fromTextArray(
            context: c,
            headers: ['#', 'পণ্য', 'الاسم'],
            data: [
              for (var i = 0; i < 120; i++) ['$i', 'চাল $i', 'أحمد $i'],
            ],
          ),
        ],
        multiPage: true,
      );
      expect(_pages(pdf), greaterThan(1));
    });
  });

  group('content widgets', () {
    test('MlHeader uses the level style and MlText', () async {
      final c = await _context();
      final theme = pw.Theme.of(c);
      for (final (level, style) in [
        (0, theme.header0),
        (1, theme.header1),
        (2, theme.header2),
        (3, theme.header3),
        (4, theme.header4),
        (5, theme.header5),
      ]) {
        final h = MlHeader(level: level, text: 'Title $level').build(c);
        expect(h, isA<pw.Header>());
        final header = h as pw.Header;
        expect(header.title, 'Title $level');
        final t = header.child! as MlText;
        expect(_style(t), style);
      }
      final custom =
          MlHeader(
                text: 'x',
                title: 'outline',
                textStyle: const pw.TextStyle(fontSize: 30),
                textDirection: pw.TextDirection.rtl,
              ).build(c)
              as pw.Header;
      expect(custom.title, 'outline');
      expect((custom.child! as MlText).textDirection, pw.TextDirection.rtl);
      final child = pw.SizedBox();
      expect(
        (MlHeader(child: child, title: 't').build(c) as pw.Header).child,
        same(child),
      );
    });

    test('MlParagraph spans pages and is justified', () async {
      final c = await _context();
      final p = MlParagraph(text: 'abc').build(c) as pw.Container;
      final t = p.child! as MlText;
      expect(t.textAlign, pw.TextAlign.justify);
      expect(t.overflow, pw.TextOverflow.span);
      expect(_style(t), pw.Theme.of(c).paragraphStyle);
      final long = 'আমি বাংলায় গান গাই। مرحبا بالعالم. Hello world. ' * 400;
      final pdf = await _save(
        (_) => [
          MlParagraph(text: long),
          MlParagraph(
            text: long,
            textDirection: pw.TextDirection.rtl,
            style: const pw.TextStyle(fontSize: 8),
          ),
        ],
        multiPage: true,
      );
      expect(_pages(pdf), greaterThan(2));
    });

    test('MlBullet puts the bullet on the start side', () async {
      final ltr = await _context();
      final rtl = await _context(dir: pw.TextDirection.rtl);

      /// Lays out what [bullet] builds in [dir] and returns the x of the
      /// bullet dot and of the text, and the text alignment.
      Future<(double, double, pw.TextAlign?)> place(
        MlBullet bullet,
        pw.Context ctx,
        pw.TextDirection dir,
      ) async {
        final built = bullet.build(ctx) as pw.Container;
        final d = built.child! as pw.Directionality;
        final row = d.child as pw.Row;
        final dot = row.children[0] as pw.Container;
        final body = row.children[1] as pw.Expanded;
        final doc = pw.Document(theme: _theme);
        doc.addPage(pw.Page(textDirection: dir, build: (_) => built));
        await doc.save();
        final t = body.child is MlText
            ? (body.child as MlText).textAlign
            : null;
        return (dot.box!.left, body.box!.left, t);
      }

      final (lDot, lText, lAlign) = await place(
        MlBullet(text: 'one'),
        ltr,
        pw.TextDirection.ltr,
      );
      expect(lDot, lessThan(lText));
      expect(lAlign, pw.TextAlign.left);

      final (rDot, rText, rAlign) = await place(
        MlBullet(text: 'واحد'),
        rtl,
        pw.TextDirection.rtl,
      );
      expect(rDot, greaterThan(rText));
      expect(rAlign, pw.TextAlign.right); // left means start

      // An explicit direction wins over the ambient one, both ways.
      final (fDot, fText, _) = await place(
        MlBullet(text: 'x', textDirection: pw.TextDirection.rtl),
        ltr,
        pw.TextDirection.ltr,
      );
      expect(fDot, greaterThan(fText));
      final (gDot, gText, _) = await place(
        MlBullet(text: 'x', textDirection: pw.TextDirection.ltr),
        rtl,
        pw.TextDirection.rtl,
      );
      expect(gDot, lessThan(gText));

      // The bullet margin is mirrored too.
      final rm =
          ((((MlBullet(text: 'x').build(rtl) as pw.Container).child!
                                  as pw.Directionality)
                              .child
                          as pw.Row)
                      .children[0]
                  as pw.Container)
              .margin!
              .resolve(pw.TextDirection.ltr);
      expect(rm.right, greaterThan(rm.left));
      expect(
        await place(MlBullet(), ltr, pw.TextDirection.ltr),
        isA<(double, double, pw.TextAlign?)>(),
      );
    });

    test('MlWatermark', () async {
      final c = await _context();
      final w = MlWatermark.text('DRAFT খসড়া').build(c) as pw.Watermark;
      expect(w.angle, closeTo(0.785, 0.001));
      expect(_style(w.child as MlText)!.color, PdfColors.grey200);
      final child = pw.SizedBox();
      final plain = MlWatermark(child: child, angle: 1).build(c);
      expect((plain as pw.Watermark).child, same(child));
      expect(plain.angle, 1);
    });

    test('MlTableOfContent lists the outline', () async {
      final doc = pw.Document(theme: _theme, compress: false);
      doc.addPage(
        pw.Page(
          build: (_) => pw.Column(
            children: [
              MlHeader(level: 0, text: 'প্রথম অধ্যায়'),
              MlHeader(level: 1, text: 'الفصل الثاني'),
            ],
          ),
        ),
      );
      late pw.Widget toc;
      late pw.Widget tocRtl;
      doc.addPage(
        pw.Page(
          build: (c) {
            toc = MlTableOfContent().build(c);
            tocRtl = MlTableOfContent(
              textDirection: pw.TextDirection.rtl,
            ).build(c);
            return pw.Column(children: [MlTableOfContent()]);
          },
        ),
      );
      final pdf = await doc.save();
      expect(_pages(pdf), 2);
      expect((toc as pw.Column).children, hasLength(2));
      expect(tocRtl, isA<pw.Directionality>());
    });
  });

  group('charts', () {
    Future<Uint8List> chart(pw.TextDirection dir) => _save(
      (_) => [
        pw.SizedBox(
          height: 200,
          child: pw.Chart(
            title: MlText('Sales বিক্রি'),
            grid: pw.CartesianGrid(
              xAxis: pw.FixedAxis(
                [0, 1, 2],
                buildLabel: MlChartLabels.axis(
                  format: (v) => v == 1 ? 'চাল' : '$v',
                  textDirection: dir,
                ),
              ),
              yAxis: pw.FixedAxis([
                0,
                50,
                100,
              ], buildLabel: MlChartLabels.axis()),
            ),
            datasets: [
              pw.BarDataSet(
                legend: 'মোট',
                data: const [pw.PointChartValue(1, 40)],
              ),
              pw.LineDataSet(
                legend: 'المبلغ',
                data: const [pw.PointChartValue(2, 80)],
              ),
              pw.LineDataSet(data: const [pw.PointChartValue(0, 10)]),
            ],
            overlay: MlChartLegend(
              textDirection: dir,
              direction: pw.Axis.horizontal,
            ),
          ),
        ),
        pw.SizedBox(
          height: 150,
          child: pw.Chart(
            grid: pw.PieGrid(),
            datasets: [
              pw.PieDataSet(
                value: 60,
                color: PdfColors.blue,
                legendWidget: MlChartLabels.pie(
                  'ষাট',
                  textAlign: pw.TextAlign.center,
                ),
              ),
              pw.PieDataSet(value: 40, color: PdfColors.red, legend: '40'),
            ],
            overlay: MlChartLegend(),
          ),
        ),
      ],
      dir: dir,
    );

    test('legend, axis and pie labels lay out (LTR and RTL)', () async {
      expect(_pages(await chart(pw.TextDirection.ltr)), 1);
      expect(_pages(await chart(pw.TextDirection.rtl)), 1);
    });

    test('labels are MlText', () {
      final axis =
          MlChartLabels.axis(
                format: (v) => 'v$v',
                style: const pw.TextStyle(fontSize: 6),
                textDirection: pw.TextDirection.rtl,
              )(3)
              as MlText;
      expect(_text(axis), 'v3');
      expect(_style(axis)!.fontSize, 6);
      expect(axis.textDirection, pw.TextDirection.rtl);
      expect(_text(MlChartLabels.axis()(1.5) as MlText), '1.5');
      final pie = MlChartLabels.pie('x', textAlign: pw.TextAlign.right);
      expect((pie as MlText).textAlign, pw.TextAlign.right);
    });
  });

  group('MlTextField', () {
    test('writes a text field with a shaped appearance', () async {
      final pdf = await _save(
        (_) => [
          MlTextField(
            name: 'name',
            value: 'সুজিত সরকার',
            width: 200,
            height: 20,
            maxLength: 40,
            alternateName: 'Full name',
            fieldFlags: {PdfFieldFlags.multiline},
            textAlign: pw.TextAlign.center,
          ),
          MlTextField(
            name: 'arabic',
            value: 'مرحبا',
            defaultValue: 'مرحبا',
            textDirection: pw.TextDirection.rtl,
            textStyle: const pw.TextStyle(fontSize: 10),
          ),
          MlTextField(name: 'empty'),
          MlTextField(name: 'child', child: pw.SizedBox(width: 50, height: 9)),
        ],
      );
      final s = String.fromCharCodes(pdf);
      expect(RegExp(r'/FT\s*/Tx').allMatches(s).length, 4);
      expect(s, contains('/AcroForm'));
      expect(s, contains('(name)'));
      expect(s, contains('/AP'));
      expect(s, contains('/MaxLen 40'));
    });
  });

  group('MultilingualTheme', () {
    test('withFonts sets every variant and the fallback', () {
      final bold = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
      final t = MultilingualTheme.withFonts(
        base: _latin,
        bold: bold,
        fallback: [_bengali],
        fontSize: 13,
        lineSpacing: 2,
        textAlign: pw.TextAlign.right,
      );
      final s = t.defaultTextStyle;
      expect(s.fontNormal, same(_latin));
      expect(s.fontBold, same(bold));
      expect(s.fontItalic, same(_latin));
      expect(s.fontBoldItalic, same(bold));
      expect(s.fontFallback, [_bengali]);
      expect(s.fontSize, 13);
      expect(s.lineSpacing, 2);
      expect(t.textAlign, pw.TextAlign.right);

      final plain = MultilingualTheme.withFonts(base: _latin);
      expect(plain.defaultTextStyle.fontBold, same(_latin));
    });

    test('apply puts the fonts in every text style of a theme', () {
      final italic = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
      final t = MultilingualTheme.apply(
        pw.ThemeData.base(),
        base: _bengali,
        italic: italic,
        fallback: [_latin],
      );
      for (final s in [
        t.defaultTextStyle,
        t.paragraphStyle,
        t.bulletStyle,
        t.header0,
        t.header3,
        t.header5,
        t.tableHeader,
        t.tableCell,
      ]) {
        expect(s.fontNormal, same(_bengali));
        expect(s.fontItalic, same(italic));
        expect(s.fontBoldItalic, same(italic));
        expect(s.fontFallback, [_latin]);
      }
      // Sizes of the original theme are kept.
      expect(t.header0.fontSize, pw.ThemeData.base().header0.fontSize);
    });
  });
}
