// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf_multilingual/src/pdf/cff_subset.dart';
import 'package:pdf_multilingual/src/pdf/cmap.dart';
import 'package:pdf_multilingual/src/pdf/shaped_pdf_font.dart';
import 'package:test/test.dart';

import 'support/fake_shaper.dart';
import 'support/tools.dart';

const _inspect = r'''
import sys, json
from fontTools.cffLib import CFFFontSet
f = CFFFontSet()
f.decompile(open(sys.argv[1], 'rb'), None)
top = f.topDictIndex[0]
cs = top.CharStrings
out = {'n': len(top.charset), 'cid': hasattr(top, 'ROS'),
       'charset': list(top.charset),
       'subrs': len(getattr(top.Private, 'Subrs', [])) if hasattr(top, 'Private') else None,
       'gsubrs': len(f.GlobalSubrs), 'programs': []}
for name in top.charset:
    c = cs[name]
    raw = c.bytecode.hex()
    c.decompile()  # must parse
    out['programs'].append(raw)
if out['cid']:
    out['CIDCount'] = top.CIDCount
    out['fdselect'] = list(top.FDSelect)
    out['fds'] = len(top.FDArray)
print(json.dumps(out))
''';

Map<String, Object?> inspectCff(List<int> cff, String name) {
  final path = writeTemp(name, cff);
  return jsonDecode(fontTools(_inspect, [path])) as Map<String, Object?>;
}

/// Draws "BBBB" (solid rectangles in the test fonts) large and returns the
/// fraction of ink on the page in poppler and MuPDF. A fallback font
/// (Helvetica "B") inks far less.
Future<(double, double, String)> renderBlocks(String font) async {
  final doc = PdfDocument();
  final page = PdfPage(doc, pageFormat: const PdfPageFormat(260, 80));
  final sf = loadSfnt(font);
  final sh = FakeShaper(sf);
  final f = ShapedPdfFont(doc, sf, shaper: sh.call, coverage: sh.covers);
  f.drawShapedRun(
    page.getGraphics(),
    sh('BBBB'),
    'BBBB',
    fontSize: 100,
    x: 10,
    y: 10,
  );
  final path = await savePdf(doc, '${font}_blocks.pdf');
  final mu = runTool('mutool', [
    'draw',
    '-q',
    '-o',
    '/dev/null',
    '-F',
    'png',
    path,
  ]);
  return (
    inkRatio(path, dpi: 36),
    mutoolInkRatio(path, dpi: 36),
    '${mu.stderr}',
  );
}

void main() {
  final skip = skipUnless(['ttx', 'pdftoppm', 'mutool', 'pdffonts', 'qpdf']);

  group('CffSubsetter name-keyed', () {
    late CffSubsetter sub;
    late List<int> keep;
    setUpAll(() {
      final sf = loadSfnt('TestCFF-Regular.otf');
      sub = CffSubsetter(sf.tableBytes('CFF ')!);
      final cmap = CmapTable.parse(sf);
      keep = [cmap.glyphOf(0x41), cmap.glyphOf(0x45), cmap.glyphOf(0x46)];
    });

    test('keeps charstrings and subrs, blanks the rest, truncates', () {
      expect(sub.isCidKeyed, isFalse);
      final out = sub.subset(keep);
      final info = inspectCff(out, 'nk.cff');
      final maxGid = keep.reduce((a, b) => a > b ? a : b);
      expect(info['n'], maxGid + 1);
      expect(info['cid'], false);
      expect(info['subrs'], 1);
      expect(info['gsubrs'], 1);
      final programs = (info['programs']! as List).cast<String>();
      String hex(List<int> b) =>
          b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
      for (var g = 0; g <= maxGid; g++) {
        if (g == 0 || keep.contains(g)) {
          expect(programs[g], hex(sub.charString(g)), reason: 'glyph $g');
        } else {
          expect(programs[g], '0e', reason: 'glyph $g is endchar');
        }
      }
      // Charset (glyph names) preserved for kept glyphs.
      final charset = (info['charset']! as List).cast<String>();
      expect(charset.sublist(0, 3), ['.notdef', 'space', 'A']);
    }, skip: skip);
  });

  group('CffSubsetter CID-keyed', () {
    test('rewrites the charset to identity (CID == GID), keeps FDSelect', () {
      final sf = loadSfnt('TestCFFCID-Regular.otf');
      final sub = CffSubsetter(sf.tableBytes('CFF ')!);
      expect(sub.isCidKeyed, isTrue);
      final src = inspectCff(sf.tableBytes('CFF ')!, 'cid_src.cff');
      final srcCharset = (src['charset']! as List).cast<String>();
      expect(srcCharset[1], 'cid00101', reason: 'fixture has CID != GID');

      final cmap = CmapTable.parse(sf);
      final keep = [cmap.glyphOf(0x42), cmap.glyphOf(0x45)];
      final out = sub.subset(keep);
      final info = inspectCff(out, 'cid.cff');
      final n = info['n']! as int;
      expect(n, keep.reduce((a, b) => a > b ? a : b) + 1);
      final charset = (info['charset']! as List).cast<String>();
      for (var g = 1; g < n; g++) {
        expect(charset[g], 'cid${g.toString().padLeft(5, '0')}');
      }
      expect(info['CIDCount'], n);
      expect(info['fds'], 2);
      final srcSel = (src['fdselect']! as List).cast<int>();
      expect((info['fdselect']! as List).cast<int>(), srcSel.sublist(0, n));
    }, skip: skip);
  });

  group('CFF in PDF', () {
    for (final (font, type) in [
      ('TestCFF-Regular.otf', 'CID Type 0C'),
      ('TestCFFCID-Regular.otf', 'CID Type 0C'),
      ('TestCFF2-Regular.otf', 'CID Type 0C (OT)'),
    ]) {
      test('$font embeds as $type and renders in poppler and MuPDF', () async {
        final (pop, mu, muErr) = await renderBlocks(font);
        expect(muErr, isNot(contains('error')));
        expect(muErr, isNot(contains('non-embedded')));
        // Four solid 480x700-unit blocks fill about half the page.
        expect(pop, greaterThan(0.35), reason: 'poppler ink');
        expect(mu, greaterThan(0.35), reason: 'MuPDF ink');

        final doc = PdfDocument();
        final page = PdfPage(doc, pageFormat: const PdfPageFormat(400, 100));
        final sf = loadSfnt(font);
        final sh = FakeShaper(sf);
        final f = ShapedPdfFont(doc, sf, shaper: sh.call, coverage: sh.covers);
        f.drawShapedRun(
          page.getGraphics(),
          sh('ABEF HO'),
          'ABEF HO',
          fontSize: 30,
          x: 10,
          y: 30,
        );
        final path = await savePdf(doc, '${font}_text.pdf');
        expect(qpdfCheck(path).$1, isTrue, reason: qpdfCheck(path).$2);
        final fonts = pdffonts(path);
        expect(fonts, hasLength(1));
        expect(fonts.single.$1, matches(RegExp(r'^[A-Z]{6}\+TestCFF')));
        expect(fonts.single.$2, type);
        expect(fonts.single.$3, isTrue);
        expect(pdftotext(path).trim(), 'ABEF HO');
        expect(mutoolText(path).trim(), 'ABEF HO');
      }, skip: skip);
    }
  });
}
