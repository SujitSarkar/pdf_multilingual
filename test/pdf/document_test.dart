// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

@Tags(['slow'])
library;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/src/opentype/sfnt.dart';
import 'package:pdf_multilingual/src/pdf/shaped_pdf_font.dart';
import 'package:pdf_multilingual/src/pdf/truetype_subset.dart';
import 'package:test/test.dart';

import 'support/fake_shaper.dart';
import 'support/tools.dart';

/// Drops bidi controls and collapses whitespace.
String norm(String s) => s
    .replaceAll(RegExp(r'[\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String noSpace(String s) => norm(s).replaceAll(' ', '');

String hex4(int g) => g.toRadixString(16).padLeft(4, '0');

void main() {
  final skip = skipUnless([
    'qpdf',
    'pdftotext',
    'pdffonts',
    'pdftoppm',
    'mutool',
    'hb-shape',
    'ttx',
  ]);

  group('pw.Text with ShapedPdfFont', () {
    const samples = {
      'NotoSansBengali-Regular.ttf': 'সেবা কি র্ক ক্ষ আমি বাংলায় গান গাই',
      'NotoSansDevanagari-Regular.ttf': 'हिन्दी में क्षत्रिय र्क कि',
      'NotoSansThai-Regular.ttf': 'สวัสดี น้ำ ภาษาไทย',
      'NotoSans-Regular.ttf': 'Hello wörld, fiancé!',
    };

    late String path;
    late Map<String, HbShaper> shapers;

    setUpAll(() async {
      shapers = {for (final f in samples.keys) f: HbShaper('$fontsDir/$f')};
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          build: (c) => pw.Column(
            children: [
              for (final e in samples.entries)
                pw.Text(
                  e.value,
                  style: pw.TextStyle(
                    fontSize: 18,
                    font: TestShapedFont(
                      fontBytes(e.key),
                      shaper: shapers[e.key]!.call,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      path = await saveDoc(doc, 'ptext.pdf');
    });

    test('is valid and embeds tagged CID subsets', () {
      final (ok, out) = qpdfCheck(path);
      expect(ok, isTrue, reason: out);
      final fonts = pdffonts(path);
      expect(fonts, hasLength(samples.length));
      for (final f in fonts) {
        expect(f.$1, matches(RegExp(r'^[A-Z]{6}\+Noto')));
        expect(f.$2, 'CID TrueType');
        expect(f.$3, isTrue, reason: 'embedded');
      }
    }, skip: skip);

    test('poppler extracts the logical text', () {
      final lines = norm(pdftotext(path));
      for (final t in samples.values) {
        expect(lines, contains(t));
      }
    }, skip: skip);

    test('MuPDF extracts the logical text', () {
      // MuPDF doesn't infer spaces between pw.Text's separately drawn words
      // in Indic and Thai text (same with pdf's own TtfFont), so compare
      // without spaces there.
      final out = mutoolText(path);
      for (final t in samples.values) {
        expect(noSpace(out), contains(noSpace(t)));
      }
      expect(norm(out), contains(samples['NotoSans-Regular.ttf']));
    }, skip: skip);

    test('renders non-blank pages in poppler and MuPDF', () {
      expect(inkRatio(path), greaterThan(0.001));
      expect(mutoolInkRatio(path), greaterThan(0.001));
    }, skip: skip);

    test('content stream holds the shaped glyph IDs', () {
      final content = contentStreams(path).toLowerCase();
      final bn = shapers['NotoSansBengali-Regular.ttf']!;
      // ক্ষ conjunct and the reph form have no code point of their own.
      final ksha = bn('ক্ষ').glyphs.single;
      final reph = bn('র্ক').glyphs.last;
      expect(content, contains('<${hex4(ksha)}>'));
      expect(content, contains(hex4(reph)));
      // সে: e-sign drawn before sa, inside an ActualText span.
      final se = bn('সেবা');
      expect(
        content,
        contains(
          '/actualtext<feff09b809c7>>>bdc [<${hex4(se.glyphs[0])}${hex4(se.glyphs[1])}',
        ),
      );
    }, skip: skip);

    test('embedded subsets load in fontTools', () {
      final files = embeddedFontFiles(path);
      expect(files, hasLength(samples.length));
      for (var i = 0; i < files.length; i++) {
        final p = writeTemp('embedded_$i.ttf', files[i]);
        final out = fontTools(
          r'''
import sys
from fontTools.ttLib import TTFont
f = TTFont(sys.argv[1], checkChecksums=2)
f.ensureDecompiled()
print(f['maxp'].numGlyphs)
''',
          [p],
        );
        expect(int.parse(out.trim()), greaterThan(1));
        expect(Sfnt.parse(files[i]).has('GSUB'), isFalse);
      }
    }, skip: skip);
    // On the group too: setUpAll runs even when every test is skipped.
  }, skip: skip);

  group('runs drawn by a layout engine (drawShapedRun)', () {
    test('Arabic and Hebrew RTL lines extract in logical order', () async {
      const lines = [
        ('NotoSansArabic-Regular.ttf', 'مرحبا بالعالم لا إله'),
        ('NotoSansArabic-Regular.ttf', 'مَرحبا بالعالم'),
        ('NotoNaskhArabic-Regular.ttf', 'بسم الله الرحمن الرحيم'),
        ('NotoSansHebrew-Regular.ttf', 'שלום עולם'),
        ('NotoSansHebrew-Regular.ttf', 'שָׁלוֹם עולם'),
      ];
      final doc = PdfDocument();
      final page = PdfPage(doc);
      final g = page.getGraphics();
      final fonts = <String, ShapedPdfFont>{};
      var y = 760.0;
      for (final (file, text) in lines) {
        final sh = HbShaper('$fontsDir/$file');
        final f = fonts[file] ??= ShapedPdfFont(
          doc,
          loadSfnt(file),
          shaper: sh.call,
          coverage: (_) => true,
        );
        final run = sh(text);
        expect(run.direction.isBackward, isTrue);
        f.drawShapedRun(g, run, text, fontSize: 20, x: 40, y: y);
        y -= 40;
      }
      final path = await savePdf(doc, 'rtl.pdf');
      expect(qpdfCheck(path).$1, isTrue);
      final pop = norm(pdftotext(path));
      final mu = norm(mutoolText(path));
      for (final (_, text) in lines) {
        expect(pop, contains(text), reason: 'poppler');
      }
      // MuPDF: right letters and marks in the right order; it inserts
      // spaces inside Hebrew words with niqqud.
      for (final (_, text) in lines.take(4)) {
        expect(mu, contains(text), reason: 'MuPDF');
      }
      expect(noSpace(mu), contains(noSpace(lines[4].$2)));
      expect(inkRatio(path), greaterThan(0.001));
    }, skip: skip);

    test('LTR lines with spaces extract exactly in both viewers', () async {
      const lines = [
        (
          'NotoSansBengali-Regular.ttf',
          'সেবা কি র্ক ক্ষ কর্মী সর্বোচ্চ কর্তৃপক্ষ আমি বাংলায় গান গাই',
        ),
        ('NotoSerifBengali-Regular.ttf', 'কর্মী সেবা কিন্তু অর্থনীতি'),
        (
          'NotoSansDevanagari-Regular.ttf',
          'हिन्दी में क्षत्रिय धर्म कर्म र्क कि',
        ),
        ('NotoSansTamil-Regular.ttf', 'தமிழ் கொ கோ'),
        ('NotoSansMalayalam-Regular.ttf', 'മലയാളം ക്ഷ'),
        ('NotoSansSinhala-Regular.ttf', 'සිංහල'),
        ('NotoSansKhmer-Regular.ttf', 'ភាសាខ្មែរ'),
        ('NotoSansMyanmar-Regular.ttf', 'မြန်မာ'),
        ('NotoSansThai-Regular.ttf', 'สวัสดี น้ำ ภาษาไทย'),
      ];
      final doc = PdfDocument();
      final page = PdfPage(doc);
      final g = page.getGraphics();
      var y = 760.0;
      for (final (file, text) in lines) {
        final sh = HbShaper('$fontsDir/$file');
        final f = ShapedPdfFont(
          doc,
          loadSfnt(file),
          shaper: sh.call,
          coverage: (_) => true,
        );
        f.drawShapedRun(g, sh(text), text, fontSize: 18, x: 40, y: y);
        y -= 40;
      }
      final path = await savePdf(doc, 'ltr_lines.pdf');
      expect(qpdfCheck(path).$1, isTrue);
      final pop = norm(pdftotext(path));
      final mu = norm(mutoolText(path));
      for (final (_, text) in lines) {
        expect(pop, contains(text), reason: 'poppler');
        expect(mu, contains(text), reason: 'MuPDF');
      }
    }, skip: skip);

    test('hand-built run with offsets and stacked marks', () async {
      final sf = loadSfnt('NotoSans-Regular.ttf');
      final fake = FakeShaper(sf);
      final a = fake.cmap.glyphOf(0x61);
      final acute = fake.cmap.glyphOf(0x301);
      final dot = fake.cmap.glyphOf(0x323);
      final run = buildRun(
        [a, acute, acute, dot, a],
        clusters: [0, 0, 0, 0, 4],
        advances: [561, 0, 0, 0, 561],
        xOffsets: [0, -400, -400, -380, 0],
        yOffsets: [0, 0, 250, 0, 0],
      );
      const text = 'a\u0323\u0301\u0301a';
      final doc = PdfDocument();
      final page = PdfPage(doc, pageFormat: const PdfPageFormat(200, 100));
      final f = ShapedPdfFont(
        doc,
        sf,
        shaper: fake.call,
        coverage: fake.covers,
      );
      f.drawShapedRun(
        page.getGraphics(),
        run,
        text,
        fontSize: 40,
        x: 20,
        y: 30,
        rise: 2,
      );
      final path = await savePdf(doc, 'marks.pdf');
      expect(qpdfCheck(path).$1, isTrue);
      expect(norm(pdftotext(path)), text);
      expect(norm(mutoolText(path)), text);
      final content = contentStreams(path);
      expect(content, contains('2 Ts'));
      expect(content, contains('12 Ts'), reason: 'rise 2 + 250/1000*40');
      expect(inkRatio(path), greaterThan(0.005));
    }, skip: skip);
  });

  test('mixed with Helvetica and pdf TtfFont in one document', () async {
    final doc = pw.Document();
    final ttf = pw.TtfFont(
      fontBytes('NotoSans-Regular.ttf').buffer.asByteData(),
    );
    final bn = TestShapedFont(
      fontBytes('NotoSansBengali-Regular.ttf'),
      shaper: HbShaper('$fontsDir/NotoSansBengali-Regular.ttf').call,
    );
    doc.addPage(
      pw.Page(
        build: (c) => pw.Column(
          children: [
            pw.Text(
              'Plain Helvetica text',
              style: pw.TextStyle(font: pw.Font.helvetica()),
            ),
            pw.Text('TrueType from pdf', style: pw.TextStyle(font: ttf)),
            pw.Text('আমি বাংলায় গান গাই', style: pw.TextStyle(font: bn)),
            pw.Text(
              'Helvetica again',
              style: pw.TextStyle(font: pw.Font.helvetica()),
            ),
          ],
        ),
      ),
    );
    final path = await saveDoc(doc, 'mixed.pdf');
    expect(qpdfCheck(path).$1, isTrue);
    final fonts = pdffonts(path);
    expect(fonts.map((f) => f.$2), containsAll(['Type 1', 'CID TrueType']));
    final out = norm(pdftotext(path));
    for (final t in [
      'Plain Helvetica text',
      'TrueType from pdf',
      'আমি বাংলায় গান গাই',
      'Helvetica again',
    ]) {
      expect(out, contains(t));
    }
    expect(noSpace(mutoolText(path)), contains('আমিবাংলায়গানগাই'));
  }, skip: skip);

  test(
    'multi-page document embeds one subset with the union of glyphs',
    () async {
      final bnBytes = fontBytes('NotoSansBengali-Regular.ttf');
      final sh = HbShaper('$fontsDir/NotoSansBengali-Regular.ttf');
      final font = TestShapedFont(bnBytes, shaper: sh.call);
      const pages = ['আমি বাংলায় গান গাই', 'ক্ষমা করো', 'র্ক কি সেবা'];
      final doc = pw.Document();
      for (final t in pages) {
        doc.addPage(
          pw.Page(
            build: (c) =>
                pw.Text(t, style: pw.TextStyle(font: font, fontSize: 24)),
          ),
        );
      }
      final path = await saveDoc(doc, 'multipage.pdf');
      expect(qpdfCheck(path).$1, isTrue);
      expect(font.built, hasLength(1), reason: 'one PdfFont per document');
      final fonts = pdffonts(path);
      expect(fonts, hasLength(1));
      final files = embeddedFontFiles(path);
      expect(files, hasLength(1));
      final sub = TrueTypeSubsetter(Sfnt.parse(files.single));
      final orig = TrueTypeSubsetter(Sfnt.parse(bnBytes));
      final space = sh(' ').glyphs.single;
      for (final t in pages) {
        for (final g in sh(t).glyphs.where((g) => g != space)) {
          expect(sub.glyphData(g), isNotEmpty, reason: 'glyph $g of "$t"');
          expect(
            sub.glyphData(g).sublist(0, orig.glyphData(g).length),
            orig.glyphData(g),
          );
        }
      }
      final out = norm(pdftotext(path));
      for (final t in pages) {
        expect(out, contains(t));
      }
    },
    skip: skip,
  );

  test('very long text (10k glyphs) across pages', () async {
    final words = [
      for (var i = 0; i < 2000; i++) 'w${i.toString().padLeft(4, '0')}',
    ];
    final text = words.join(' '); // ~10k glyphs
    final font = TestShapedFont(fontBytes('NotoSans-Regular.ttf'));
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        build: (c) => [
          for (var i = 0; i < words.length; i += 50)
            pw.Text(
              words.sublist(i, i + 50).join(' '),
              style: pw.TextStyle(font: font),
            ),
        ],
      ),
    );
    expect(text.length, greaterThan(9999));
    final path = await saveDoc(doc, 'long.pdf');
    expect(qpdfCheck(path).$1, isTrue);
    final out = norm(pdftotext(path));
    expect(out, startsWith('w0000 w0001'));
    expect(out, contains('w1999'));
    expect(out.split(' ').where((w) => w.startsWith('w')).length, 2000);
    expect(pdffonts(path), hasLength(1));
  }, skip: skip);

  test('empty strings and missing characters (.notdef)', () async {
    // Coverage claims everything, so pw.Text hands all text to this font.
    final font = TestShapedFont(
      fontBytes('NotoSansBengali-Regular.ttf'),
      coverage: (_) => true,
    );
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        build: (c) => pw.Column(
          children: [
            pw.Text('', style: pw.TextStyle(font: font)),
            pw.Text('ক 中 😀 文', style: pw.TextStyle(font: font)),
          ],
        ),
      ),
    );
    final path = await saveDoc(doc, 'notdef.pdf');
    expect(qpdfCheck(path).$1, isTrue);
    final built = font.built.single;
    expect(built.usedGlyphs, contains(0));
    // Neither viewer puts spaces between CJK characters.
    expect(noSpace(pdftotext(path)), 'ক中😀文');
    expect(noSpace(mutoolText(path)), 'ক中😀文');
    expect(inkRatio(path), greaterThan(0));

    // An empty run through the low-level API.
    final d2 = PdfDocument();
    final page = PdfPage(d2);
    final f = ShapedPdfFont(
      d2,
      loadSfnt('NotoSans-Regular.ttf'),
      shaper: (t) => FakeShaper(loadSfnt('NotoSans-Regular.ttf'))(t),
      coverage: (_) => true,
    );
    f.drawShapedRun(
      page.getGraphics(),
      FakeShaper(f.sfnt)(''),
      '',
      fontSize: 12,
      x: 10,
      y: 10,
    );
    final p2 = await savePdf(d2, 'empty.pdf');
    expect(qpdfCheck(p2).$1, isTrue);
  }, skip: skip);
}
