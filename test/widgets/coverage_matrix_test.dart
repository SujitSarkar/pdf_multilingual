// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// The widget coverage matrix (PLAN.md §3.8): every widget that shows text,
// for every script family. Each document is checked with qpdf, its text is
// extracted with poppler and compared with the input, and its pages are
// rendered to make sure glyphs are drawn.
@Tags(['slow'])
library;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:test/test.dart';

import '../pdf/support/fake_shaper.dart' show fontBytes;
import '../pdf/support/tools.dart';

/// Removes bidi controls and all whitespace, for comparing extracted text.
String squash(String s) => s
    .replaceAll(
      RegExp('[\\u200B-\\u200F\\u202A-\\u202E\\u2066-\\u2069\\uFEFF]'),
      '',
    )
    .replaceAll(RegExp(r'\s+'), '');

final class Family {
  const Family(this.name, this.font, this.rtl, this.noSpaces, this.samples);
  final String name;
  final String font;
  final bool rtl;
  final bool noSpaces;

  /// [title, paragraph, cell1, cell2, cell3, cell4]
  final List<String> samples;
}

const families = [
  Family('Bengali', 'NotoSansBengali-Regular.ttf', false, false, [
    'বার্ষিক প্রতিবেদন',
    'আমি বাংলায় গান গাই। ক্ষুদিরাম, স্বাধীনতা, র্ক্য, জ্ঞান, কৌশল।',
    'নাম',
    'পরিমাণ',
    'চাল',
    '১২০',
  ]),
  Family('Devanagari', 'NotoSansDevanagari-Regular.ttf', false, false, [
    'वार्षिक रिपोर्ट',
    'सभी मनुष्यों को गौरव और अधिकारों के मामले में स्वतन्त्रता प्राप्त है।',
    'नाम',
    'राशि',
    'क्षत्रिय',
    '१२०',
  ]),
  Family('Tamil', 'NotoSansTamil-Regular.ttf', false, false, [
    'ஆண்டு அறிக்கை',
    'யாதும் ஊரே யாவரும் கேளிர், தீதும் நன்றும் பிறர்தர வாரா.',
    'பெயர்',
    'தொகை',
    'கொள்கை',
    '௧௨௦',
  ]),
  Family('Arabic', 'NotoNaskhArabic-Regular.ttf', true, false, [
    'التقرير السنوي',
    'يولد جميع الناس أحرارًا متساوين في الكرامة والحقوق.',
    'الاسم',
    'المبلغ',
    'أحمد',
    '١٢٠',
  ]),
  Family('Hebrew', 'NotoSansHebrew-Regular.ttf', true, false, [
    'דוח שנתי',
    'כל בני האדם נולדו בני חורין ושווים בערכם ובזכויותיהם.',
    'שם',
    'סכום',
    'דוד',
    '120',
  ]),
  Family('Thai', 'NotoSansThai-Regular.ttf', false, true, [
    'รายงานประจำปี',
    'มนุษย์​ทั้งหลาย​เกิด​มา​มี​อิสระ​และ​เสมอภาค​กัน',
    'ชื่อ',
    'จำนวน',
    'น้ำ',
    '๑๒๐',
  ]),
  Family('Khmer', 'NotoSansKhmer-Regular.ttf', false, true, [
    'របាយការណ៍ប្រចាំឆ្នាំ',
    'មនុស្ស​ទាំងអស់​កើត​មក​មាន​សេរីភាព​និង​សមភាព',
    'ឈ្មោះ',
    'ចំនួន',
    'ស្ត្រី',
    '១២០',
  ]),
  Family('Latin', 'NotoSans-Regular.ttf', false, false, [
    'Annual report',
    'All human beings are born free and equal in dignity — ﬁne, café, naïve.',
    'Name',
    'Amount',
    'Ærøskøbing',
    '120',
  ]),
];

void main() {
  final skip = skipUnless(['qpdf', 'pdftotext', 'pdftoppm']);
  final latin = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));

  for (final f in families) {
    group(f.name, () {
      final font = MultilingualFont(fontBytes(f.font));
      final theme = MultilingualTheme.withFonts(base: font, fallback: [latin]);
      final dir = f.rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr;
      final s = f.samples;
      // Scripts with spaces and LTR use the plain pdf widgets (Tier 1);
      // the others use the Ml* mirrors (Tier 2).
      final tier1 = !f.rtl && !f.noSpaces;

      Future<String> build(
        String name,
        List<pw.Widget> Function(pw.Context) body, {
        bool multiPage = true,
      }) async {
        final doc = pw.Document(theme: theme);
        if (multiPage) {
          doc.addPage(
            pw.MultiPage(
              textDirection: dir,
              footer: (c) =>
                  pw.Footer(title: MlText('${s[0]} ${c.pageNumber}')),
              build: body,
            ),
          );
        } else {
          doc.addPage(
            pw.Page(
              textDirection: dir,
              build: (c) => pw.Column(children: body(c)),
            ),
          );
        }
        return saveDoc(doc, '${f.name}_$name.pdf');
      }

      void expectValid(String path, Iterable<String> expected) {
        final (ok, out) = qpdfCheck(path);
        expect(ok, isTrue, reason: out);
        final text = squash(pdftotext(path));
        for (final e in expected) {
          expect(text, contains(squash(e)), reason: 'extracted: $text');
        }
        expect(inkRatio(path), greaterThan(0.0005), reason: 'nothing drawn');
      }

      test('Text / MlText', () async {
        final path = await build(
          'text',
          (_) => [
            if (tier1) pw.Text(s[1]) else MlText(s[1]),
            if (tier1)
              pw.RichText(text: pw.TextSpan(text: s[0]))
            else
              MlRichText(text: MlTextSpan(text: s[0])),
            MlRichText(
              text: MlTextSpan(
                children: [
                  MlTextSpan(
                    text: s[2],
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  MlTextSpan(text: ' '),
                  MlTextSpan(
                    text: s[3],
                    style: const pw.TextStyle(
                      decoration: pw.TextDecoration.underline,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
        expectValid(path, [s[1], s[2], s[3]]);
      }, skip: skip);

      test('Table and TableHelper', () async {
        final path = await build(
          'table',
          (c) => [
            if (tier1)
              pw.TableHelper.fromTextArray(
                context: c,
                headers: [s[2], s[3]],
                data: [
                  [s[4], s[5]],
                ],
              )
            else
              MlTableHelper.fromTextArray(
                context: c,
                headers: [s[2], s[3]],
                data: [
                  [s[4], s[5]],
                ],
                headerDirection: dir,
                tableDirection: dir,
              ),
            pw.Table(
              border: pw.TableBorder.all(),
              children: [
                pw.TableRow(children: [MlText(s[4]), MlText(s[5])]),
              ],
            ),
          ],
        );
        expectValid(path, [s[2], s[3], s[4], s[5]]);
      }, skip: skip);

      test('Header, Paragraph, Bullet, Footer', () async {
        final path = await build(
          'content',
          (_) => [
            if (tier1) ...[
              pw.Header(level: 0, text: s[0]),
              pw.Paragraph(text: s[1]),
              pw.Bullet(text: s[4]),
            ] else ...[
              MlHeader(level: 0, text: s[0], textDirection: dir),
              MlParagraph(text: s[1], textDirection: dir),
              MlBullet(text: s[4], textDirection: dir),
            ],
          ],
        );
        expectValid(path, [s[0], s[1], s[4], '${s[0]} 1']);
      }, skip: skip);

      test('Table of contents', () async {
        // As with pw.TableOfContent, the outline only exists once the pages
        // with headers are built, so the contents page comes after them.
        final doc = pw.Document(theme: theme);
        doc.addPage(
          pw.Page(
            textDirection: dir,
            build: (_) => MlHeader(level: 0, text: s[0], textDirection: dir),
          ),
        );
        doc.addPage(
          pw.Page(
            textDirection: dir,
            build: (_) =>
                pw.Column(children: [MlTableOfContent(textDirection: dir)]),
          ),
        );
        final path = await saveDoc(doc, '${f.name}_toc.pdf');
        expectValid(path, [s[0]]);
        // The title appears twice: in the header and in the contents.
        final text = squash(pdftotext(path));
        expect(squash(s[0]).allMatches(text).length, 2, reason: text);
      }, skip: skip);

      test('Chart legend and axis labels', () async {
        final path = await build(
          'chart',
          (_) => [
            pw.SizedBox(
              height: 200,
              child: pw.Chart(
                title: MlText(s[0]),
                grid: pw.CartesianGrid(
                  xAxis: pw.FixedAxis(
                    [0, 1, 2],
                    buildLabel: MlChartLabels.axis(
                      format: (v) => v == 1 ? s[4] : '$v',
                    ),
                  ),
                  yAxis: pw.FixedAxis([0, 50, 100]),
                ),
                datasets: [
                  pw.BarDataSet(
                    legend: s[2],
                    data: const [
                      pw.PointChartValue(1, 40),
                      pw.PointChartValue(2, 80),
                    ],
                  ),
                ],
                overlay: MlChartLegend(textDirection: dir),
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
                    legendWidget: MlChartLabels.pie(s[3]),
                  ),
                  pw.PieDataSet(
                    value: 40,
                    color: PdfColors.orange,
                    legend: '40',
                  ),
                ],
              ),
            ),
          ],
          multiPage: false,
        );
        expectValid(path, [s[0], s[2], s[3], s[4]]);
      }, skip: skip);

      test('Form field appearance and watermark', () async {
        final path = await build(
          'form',
          (_) => [
            MlTextField(
              name: 'field',
              value: s[4],
              width: 200,
              height: 20,
              textDirection: dir,
            ),
            pw.SizedBox(
              height: 200,
              child: MlWatermark.text(s[0], textDirection: dir),
            ),
          ],
          multiPage: false,
        );
        final (ok, out) = qpdfCheck(path);
        expect(ok, isTrue, reason: out);
        expect(squash(pdftotext(path)), contains(squash(s[4])));
        // Poppler's reading order breaks on diagonal text; MuPDF extracts
        // the 45° watermark in order.
        expect(squash(mutoolText(path)), contains(squash(s[0])));
      }, skip: skipUnless(['qpdf', 'pdftotext', 'mutool']));
    });
  }

  test('a long paragraph flows across pages in MultiPage', () async {
    final font = MultilingualFont(fontBytes('NotoSansBengali-Regular.ttf'));
    const sentence = 'বাংলা ভাষা দক্ষিণ এশিয়ার বঙ্গ অঞ্চলের মানুষের ভাষা। ';
    final doc = pw.Document(
      theme: MultilingualTheme.withFonts(base: font, fallback: [latin]),
    );
    doc.addPage(
      pw.MultiPage(
        build: (_) => [MlParagraph(text: List.filled(400, sentence).join())],
      ),
    );
    final path = await saveDoc(doc, 'span.pdf');
    final (ok, out) = qpdfCheck(path);
    expect(ok, isTrue, reason: out);
    final pages = RegExp(
      r'/Type\s*/Page\b',
    ).allMatches(contentStreams(path)).length;
    expect(pages, greaterThan(3));
    final text = squash(pdftotext(path));
    expect(RegExp(squash(sentence)).allMatches(text).length, 400);
  }, skip: skipUnless(['qpdf', 'pdftotext']));

  test('pages are identical when built twice (deterministic output)', () async {
    Future<List<int>> make() {
      final font = MultilingualFont(fontBytes('NotoSansBengali-Regular.ttf'));
      final doc = pw.Document(
        theme: MultilingualTheme.withFonts(base: font),
        compress: false,
      );
      doc.addPage(pw.Page(build: (_) => pw.Text('আমি বাংলায় গান গাই')));
      return doc.save();
    }

    final a = await make();
    final b = await make();
    // Ignore the document ID and creation date.
    String strip(List<int> x) => String.fromCharCodes(x)
        .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '')
        .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '');
    expect(strip(a), strip(b));
  });

  test('fonts are subset: only used glyphs are embedded', () async {
    final bytes = fontBytes('NotoSansBengali-Regular.ttf');
    final font = MultilingualFont(bytes);
    final doc = pw.Document(theme: MultilingualTheme.withFonts(base: font));
    doc.addPage(pw.Page(build: (_) => pw.Text('আমি')));
    final out = await doc.save();
    expect(out.length, lessThan(bytes.length ~/ 3));
  });

  test('PdfColor and theme styles are preserved', () {
    final font = MultilingualFont(fontBytes('NotoSans-Regular.ttf'));
    final base = pw.ThemeData.base().copyWith(
      defaultTextStyle: const pw.TextStyle(fontSize: 13, color: PdfColors.red),
    );
    final t = MultilingualTheme.apply(base, base: font);
    expect(t.defaultTextStyle.font, same(font));
    expect(t.defaultTextStyle.fontSize, 13);
    expect(t.defaultTextStyle.color, PdfColors.red);
    expect(t.tableHeader.font, same(font));
    expect(t.header0.font, same(font));
  });
}
