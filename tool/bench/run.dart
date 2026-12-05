// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Benchmarks B1–B5 from PLAN.md §6.5 (B2 is compared with upstream pdf on
// the same document).
//
//   dart run tool/bench/run.dart            # print results
//   dart run tool/bench/run.dart --check    # also fail if a budget is missed
//   dart run tool/bench/run.dart --full     # full-size documents (slow)
//   dart run tool/bench/run.dart --json out.json
//
// The default sizes are scaled down (1/10) so CI finishes quickly; ratios,
// not absolute times, are checked, so the budgets hold at either size.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';

const _fonts = 'test/fonts';
Uint8List _font(String name) => File('$_fonts/$name').readAsBytesSync();

final results = <String, Object>{};
final failures = <String>[];

Future<void> main(List<String> args) async {
  final check = args.contains('--check');
  final full = args.contains('--full');
  final jsonIndex = args.indexOf('--json');
  final scale = full ? 10 : 1;

  final latinBytes = _font('NotoSans-Regular.ttf');
  final bengaliBytes = _font('NotoSansBengali-Regular.ttf');
  final arabicBytes = _font('NotoNaskhArabic-Regular.ttf');

  // B1: Latin report, upstream TtfFont vs MultilingualFont.
  final b1Pages = 100 * scale;
  final upstream = await _time(
    () => _latinReport(pw.Font.ttf(ByteData.sublistView(latinBytes)), b1Pages),
  );
  final ours = await _time(
    () => _latinReport(MultilingualFont(latinBytes), b1Pages),
  );
  final b1Ratio = ours / upstream;
  _report('B1 Latin report ($b1Pages pages)', {
    'upstream_ms': upstream,
    'multilingual_ms': ours,
    'ratio': b1Ratio,
  });
  _budget('B1', b1Ratio <= 1.3, 'ratio ${b1Ratio.toStringAsFixed(2)} > 1.3');

  // B2: Bengali ledger with tables, against upstream TtfFont on the same
  // document (upstream draws one glyph per character, so its output is
  // wrong, but the layout work is the same). The ledger is a series of
  // 50-row tables: one pw.Table spanning many pages is quadratic in
  // upstream pdf whatever the font.
  final b2Rows = 2000 * scale;
  final upstreamLedger = await _time(
    () => _bengaliLedger(
      pw.ThemeData.withFont(
        base: pw.Font.ttf(ByteData.sublistView(bengaliBytes)),
        fontFallback: [pw.Font.ttf(ByteData.sublistView(latinBytes))],
      ),
      b2Rows,
    ),
  );
  var b2Pages = 0;
  final ledger = await _time(() async {
    b2Pages = await _bengaliLedger(
      MultilingualTheme.withFonts(
        base: MultilingualFont(bengaliBytes),
        fallback: [MultilingualFont(latinBytes)],
      ),
      b2Rows,
    );
  });
  final b2Ratio = ledger / upstreamLedger;
  _report('B2 Bengali ledger ($b2Rows rows, $b2Pages pages)', {
    'upstream_ms': upstreamLedger,
    'multilingual_ms': ledger,
    'ratio': b2Ratio,
    'ms_per_page': ledger / b2Pages,
  });
  _budget('B2', b2Ratio <= 1.5, 'ratio ${b2Ratio.toStringAsFixed(2)} > 1.5');

  // B3: mixed MlText in a worker isolate; the main isolate must stay
  // responsive (no event-loop gap over 16 ms).
  final b3Pages = 30 * scale;
  var maxGap = 0;
  var last = DateTime.now().microsecondsSinceEpoch;
  final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
    final now = DateTime.now().microsecondsSinceEpoch;
    final gap = (now - last) ~/ 1000;
    if (gap > maxGap) maxGap = gap;
    last = now;
  });
  final sw = Stopwatch()..start();
  await MultilingualPdf.generate(_mixedDocument, (
    bengaliBytes,
    arabicBytes,
    latinBytes,
    b3Pages,
  ));
  sw.stop();
  timer.cancel();
  _report('B3 mixed MlText ($b3Pages pages, in isolate)', {
    'ms': sw.elapsedMilliseconds,
    'max_main_isolate_gap_ms': maxGap,
  });
  _budget('B3', maxGap <= 16, 'main isolate gap $maxGap ms > 16');

  // B4: shaping throughput on unique words.
  final words = _uniqueWords(10000 * scale);
  final shapers = {
    'bengali': MultilingualFont(bengaliBytes, shapeCacheSize: 1),
    'arabic': MultilingualFont(arabicBytes, shapeCacheSize: 1),
  };
  final b4 = <String, Object>{};
  for (final e in shapers.entries) {
    final list = words[e.key]!;
    final s = Stopwatch()..start();
    for (final w in list) {
      e.value.shape(w);
    }
    s.stop();
    b4['${e.key}_words_per_s'] = (list.length / (s.elapsedMicroseconds / 1e6))
        .round();
  }
  _report('B4 shaping (${words['bengali']!.length} unique words/script)', b4);

  // B5: many one-page invoices through one PdfWorker.
  final invoices = 200 * scale;
  final worker = await PdfWorker.spawn();
  final s5 = Stopwatch()..start();
  await worker.run(_setFonts, (bengaliBytes, latinBytes));
  for (var i = 0; i < invoices; i++) {
    await worker.run(_invoice, i);
  }
  s5.stop();
  final parses = await worker.run(_parseCount, 0);
  await worker.close();
  _report('B5 invoices through PdfWorker ($invoices)', {
    'ms': s5.elapsedMilliseconds,
    'per_invoice_ms': s5.elapsedMilliseconds / invoices,
    'font_parses': parses[0],
  });
  _budget('B5', parses[0] == 2, 'fonts parsed ${parses[0]} times, expected 2');

  if (jsonIndex >= 0 && jsonIndex + 1 < args.length) {
    File(
      args[jsonIndex + 1],
    ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(results));
  }
  if (check && failures.isNotEmpty) {
    stderr.writeln('Budgets missed:\n  ${failures.join('\n  ')}');
    exit(1);
  }
}

Future<int> _time(Future<void> Function() f) async {
  await f(); // warm-up (JIT, font parsing caches)
  final s = Stopwatch()..start();
  await f();
  return s.elapsedMilliseconds;
}

void _report(String name, Map<String, Object> values) {
  results[name] = values;
  stdout.writeln(name);
  values.forEach(
    (k, v) => stdout.writeln('  $k: ${v is double ? v.toStringAsFixed(2) : v}'),
  );
}

void _budget(String name, bool ok, String message) {
  if (!ok) failures.add('$name: $message');
}

const _lorem =
    'Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed '
    'do eiusmod tempor incididunt ut labore et dolore magna aliqua. ';

Future<void> _latinReport(pw.Font font, int pages) async {
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font));
  doc.addPage(
    pw.MultiPage(
      build: (_) => [
        for (var i = 0; i < pages * 6; i++)
          pw.Paragraph(text: '$i. ${_lorem * 3}'),
      ],
    ),
  );
  await doc.save();
}

Future<int> _bengaliLedger(pw.ThemeData theme, int rows) async {
  final doc = pw.Document(theme: theme);
  const items = ['চাল', 'ডাল', 'তেল', 'চিনি', 'লবণ', 'আটা', 'ময়দা', 'সবজি'];
  const chunk = 50;
  doc.addPage(
    pw.MultiPage(
      build: (context) => [
        for (var c = 0; c < rows; c += chunk)
          pw.TableHelper.fromTextArray(
            context: context,
            headers: ['ক্রমিক', 'পণ্য', 'পরিমাণ', 'মূল্য'],
            data: [
              for (var i = c; i < rows && i < c + chunk; i++)
                [
                  '$i',
                  items[i % items.length],
                  '${i % 50} কেজি',
                  '৳ ${(i * 37) % 10000}',
                ],
            ],
          ),
      ],
    ),
  );
  await doc.save();
  return doc.document.pdfPageList.pages.length;
}

Future<Uint8List> _mixedDocument(
  (Uint8List, Uint8List, Uint8List, int) input,
) async {
  final (bn, ar, la, pages) = input;
  final bengali = MultilingualFont(bn);
  final arabic = MultilingualFont(ar);
  final latin = MultilingualFont(la);
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(
      base: latin,
      fallback: [bengali, arabic],
    ),
  );
  doc.addPage(
    pw.MultiPage(
      build: (_) => [
        for (var i = 0; i < pages * 8; i++) ...[
          MlParagraph(
            text:
                '$i. বাংলা ভাষা ও সাহিত্য — Bengali language and '
                'literature — اللغة العربية وآدابها. ',
          ),
          MlParagraph(
            text: 'مرحبا بالعالم 2026 Hello আমার সোনার বাংলা',
            textDirection: pw.TextDirection.rtl,
          ),
        ],
      ],
    ),
  );
  return doc.save();
}

Map<String, List<String>> _uniqueWords(int n) {
  // Syllable combinations give many distinct, realistic words.
  const bnC = [
    'ক',
    'খ',
    'গ',
    'চ',
    'জ',
    'ট',
    'ত',
    'দ',
    'ন',
    'প',
    'ব',
    'ম',
    'র',
    'ল',
    'স',
    'হ',
    'ক্ষ',
    'স্ত',
    'ন্ত',
  ];
  const bnV = ['', 'া', 'ি', 'ী', 'ু', 'ে', 'ো', 'ৌ', '্র', 'র্'];
  const arC = [
    'ب',
    'ت',
    'ج',
    'د',
    'ر',
    'س',
    'ع',
    'ف',
    'ق',
    'ك',
    'ل',
    'م',
    'ن',
    'ه',
    'و',
    'ي',
  ];
  final bn = <String>{};
  final ar = <String>{};
  var i = 0;
  while (bn.length < n || ar.length < n) {
    final a = i % bnC.length, b = (i ~/ bnC.length) % bnV.length;
    final c = (i ~/ (bnC.length * bnV.length)) % bnC.length;
    final d = (i ~/ (bnC.length * bnV.length * bnC.length)) % bnC.length;
    if (bn.length < n) bn.add('${bnC[a]}${bnV[b]}${bnC[c]}${bnC[d]}');
    final x = i % arC.length, y = (i ~/ arC.length) % arC.length;
    final z = (i ~/ (arC.length * arC.length)) % arC.length;
    final w = (i ~/ (arC.length * arC.length * arC.length)) % arC.length;
    if (ar.length < n) ar.add('${arC[x]}${arC[y]}${arC[z]}${arC[w]}');
    i++;
  }
  return {'bengali': bn.toList(), 'arabic': ar.toList()};
}

// Worker state for B5: fonts are parsed once and reused by every job.
MultilingualFont? _bengali;
MultilingualFont? _latin;
int _parses = 0;

Future<Uint8List> _setFonts((Uint8List, Uint8List) fonts) async {
  _bengali = MultilingualFont(fonts.$1);
  _latin = MultilingualFont(fonts.$2);
  _parses += 2;
  return Uint8List(0);
}

Future<Uint8List> _parseCount(int _) async => Uint8List.fromList([_parses]);

Future<Uint8List> _invoice(int n) {
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(base: _bengali!, fallback: [_latin!]),
  );
  doc.addPage(
    pw.Page(
      build: (context) => pw.Column(
        children: [
          pw.Header(level: 1, text: 'চালান নং $n'),
          pw.TableHelper.fromTextArray(
            context: context,
            headers: ['পণ্য', 'মূল্য'],
            data: [
              ['চাল', '৳ ${n * 3}'],
              ['ডাল', '৳ ${n * 2}'],
            ],
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
