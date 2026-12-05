// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Runs the external PDF/font tools used to verify output: qpdf, poppler
/// (pdftotext, pdffonts, pdftoppm), mupdf (mutool) and fontTools.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

final _tmp = Directory.systemTemp.createTempSync('pdf_multilingual_pdf_test');

/// Whether [tool] can be run.
bool hasTool(String tool) {
  try {
    final r = Process.runSync('which', [tool]);
    return r.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// A reason to skip, or null when all [tools] are installed.
String? skipUnless(List<String> tools) {
  final missing = [
    for (final t in tools)
      if (!hasTool(t)) t,
  ];
  return missing.isEmpty ? null : 'missing tools: ${missing.join(', ')}';
}

/// Writes [bytes] to a fresh temp file with [name] and returns its path.
String writeTemp(String name, List<int> bytes) {
  final f = File('${_tmp.path}/$name');
  f.writeAsBytesSync(bytes);
  return f.path;
}

ProcessResult runTool(String exe, List<String> args) {
  final r = Process.runSync(
    exe,
    args,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  return r;
}

/// The Python interpreter that has fontTools (from the `ttx` script's
/// shebang), or null.
String? fontToolsPython() {
  for (final cand in ['/opt/homebrew/bin/python3', 'python3']) {
    try {
      final r = Process.runSync(cand, ['-c', 'import fontTools']);
      if (r.exitCode == 0) return cand;
    } on ProcessException {
      // try next
    }
  }
  final which = Process.runSync('which', ['ttx']);
  if (which.exitCode != 0) return null;
  final path = (which.stdout as String).trim();
  final first = File(path).readAsLinesSync().first;
  if (!first.startsWith('#!')) return null;
  return first.substring(2).trim().split(' ').first;
}

/// Runs a fontTools Python [script] with [args]; returns stdout.
String fontTools(String script, List<String> args) {
  final py = fontToolsPython();
  if (py == null) throw StateError('fontTools not found');
  final r = runTool(py, ['-c', script, ...args]);
  if (r.exitCode != 0) {
    throw StateError('fontTools failed: ${r.stderr}');
  }
  return r.stdout as String;
}

/// Saves [doc] (uncompressed when [deflate] is false, so content streams
/// can be inspected) and returns the file path.
Future<String> saveDoc(pw.Document doc, String name) async {
  final bytes = await doc.save();
  return writeTemp(name, bytes);
}

/// Saves a raw [PdfDocument].
Future<String> savePdf(PdfDocument doc, String name) async {
  final bytes = await doc.save();
  return writeTemp(name, bytes);
}

/// `qpdf --check` result: (ok, output).
(bool, String) qpdfCheck(String path) {
  final r = runTool('qpdf', ['--check', path]);
  return (r.exitCode == 0, '${r.stdout}${r.stderr}');
}

/// Text extracted by poppler.
String pdftotext(String path, {bool raw = false}) {
  final r = runTool('pdftotext', [if (raw) '-raw', '-enc', 'UTF-8', path, '-']);
  if (r.exitCode != 0) throw StateError('pdftotext: ${r.stderr}');
  return r.stdout as String;
}

/// Text extracted by mupdf.
String mutoolText(String path) {
  final r = runTool('mutool', ['draw', '-q', '-F', 'txt', '-o', '-', path]);
  if (r.exitCode != 0) throw StateError('mutool: ${r.stderr}');
  return r.stdout as String;
}

/// `pdffonts` rows: list of (name, type, embedded).
List<(String, String, bool)> pdffonts(String path) {
  final r = runTool('pdffonts', [path]);
  if (r.exitCode != 0) throw StateError('pdffonts: ${r.stderr}');
  final lines = const LineSplitter().convert(r.stdout as String);
  final out = <(String, String, bool)>[];
  for (final l in lines.skip(2)) {
    final parts = l.trim().split(RegExp(r'\s+'));
    if (parts.length < 7) continue;
    // name type... encoding emb sub uni object ID
    final n = parts.length;
    final emb = parts[n - 5] == 'yes';
    out.add((parts[0], parts.sublist(1, n - 6).join(' '), emb));
  }
  return out;
}

/// Renders page [page] (1-based) with poppler at [dpi]; returns the
/// fraction of non-white pixels.
double inkRatio(String path, {int page = 1, int dpi = 50}) {
  final out = '${_tmp.path}/render_${DateTime.now().microsecondsSinceEpoch}';
  final r = runTool('pdftoppm', [
    '-gray',
    '-r',
    '$dpi',
    '-f',
    '$page',
    '-l',
    '$page',
    '-singlefile',
    path,
    out,
  ]);
  if (r.exitCode != 0) throw StateError('pdftoppm: ${r.stderr}');
  return _pgmInk(File('$out.pgm').readAsBytesSync());
}

/// Renders page [page] with mupdf; returns the fraction of non-white pixels.
double mutoolInkRatio(String path, {int page = 1, int dpi = 50}) {
  final out = '${_tmp.path}/mu_${DateTime.now().microsecondsSinceEpoch}.pgm';
  final r = runTool('mutool', [
    'draw',
    '-q',
    '-r',
    '$dpi',
    '-c',
    'gray',
    '-o',
    out,
    path,
    '$page',
  ]);
  if (r.exitCode != 0) throw StateError('mutool draw: ${r.stderr}');
  return _pgmInk(File(out).readAsBytesSync());
}

/// Renders with poppler and returns the PGM pixels (width, height, data).
(int, int, Uint8List) renderGray(String path, {int page = 1, int dpi = 72}) {
  final out = '${_tmp.path}/g_${DateTime.now().microsecondsSinceEpoch}';
  final r = runTool('pdftoppm', [
    '-gray',
    '-r',
    '$dpi',
    '-f',
    '$page',
    '-l',
    '$page',
    '-singlefile',
    path,
    out,
  ]);
  if (r.exitCode != 0) throw StateError('pdftoppm: ${r.stderr}');
  return parsePgm(File('$out.pgm').readAsBytesSync());
}

/// Renders with mupdf and returns the PGM pixels.
(int, int, Uint8List) renderGrayMupdf(
  String path, {
  int page = 1,
  int dpi = 72,
}) {
  final out = '${_tmp.path}/mg_${DateTime.now().microsecondsSinceEpoch}.pgm';
  final r = runTool('mutool', [
    'draw',
    '-q',
    '-r',
    '$dpi',
    '-c',
    'gray',
    '-o',
    out,
    path,
    '$page',
  ]);
  if (r.exitCode != 0) throw StateError('mutool draw: ${r.stderr}');
  return parsePgm(File(out).readAsBytesSync());
}

(int, int, Uint8List) parsePgm(Uint8List b) {
  var pos = 0;
  String token() {
    while (true) {
      while (b[pos] == 0x20 ||
          b[pos] == 0x0A ||
          b[pos] == 0x0D ||
          b[pos] == 0x09) {
        pos++;
      }
      if (b[pos] == 0x23) {
        while (b[pos] != 0x0A) {
          pos++;
        }
        continue;
      }
      break;
    }
    final s = pos;
    while (b[pos] != 0x20 &&
        b[pos] != 0x0A &&
        b[pos] != 0x0D &&
        b[pos] != 0x09) {
      pos++;
    }
    return String.fromCharCodes(b, s, pos);
  }

  final magic = token();
  if (magic != 'P5') throw StateError('not a binary PGM');
  final w = int.parse(token());
  final h = int.parse(token());
  token(); // maxval
  pos++;
  return (w, h, Uint8List.sublistView(b, pos, pos + w * h));
}

double _pgmInk(Uint8List b) {
  final (w, h, px) = parsePgm(b);
  var ink = 0;
  for (final p in px) {
    if (p < 128) ink++;
  }
  return ink / (w * h);
}

/// The decompressed content streams of all pages, via `qpdf --qdf`.
String contentStreams(String path) {
  final out = '${_tmp.path}/qdf_${DateTime.now().microsecondsSinceEpoch}.pdf';
  final r = runTool('qpdf', ['--qdf', '--object-streams=disable', path, out]);
  if (r.exitCode != 0 && r.exitCode != 3) {
    throw StateError('qpdf --qdf: ${r.stderr}');
  }
  return latin1.decode(File(out).readAsBytesSync());
}

/// The embedded font programs (FontFile/FontFile2/FontFile3 streams),
/// decoded, in object order. Uses `qpdf --json`.
List<Uint8List> embeddedFontFiles(String path) {
  final r = runTool('qpdf', [
    '--json',
    '--json-stream-data=inline',
    '--decode-level=generalized',
    path,
  ]);
  if (r.exitCode != 0 && r.exitCode != 3) {
    throw StateError('qpdf --json: ${r.stderr}');
  }
  final json = jsonDecode(r.stdout as String) as Map<String, Object?>;
  final objects = (json['qpdf'] as List<Object?>)[1] as Map<String, Object?>;
  final refs = <String>[];
  for (final v in objects.values) {
    if (v is! Map<String, Object?>) continue;
    final value = v['value'];
    if (value is Map<String, Object?> && value['/Type'] == '/FontDescriptor') {
      for (final k in ['/FontFile', '/FontFile2', '/FontFile3']) {
        final ref = value[k];
        if (ref is String) refs.add(ref);
      }
    }
  }
  int num(String ref) => int.parse(ref.split(' ').first);
  refs.sort((a, b) => num(a).compareTo(num(b)));
  final out = <Uint8List>[];
  for (final ref in refs) {
    final obj = objects['obj:$ref'] as Map<String, Object?>?;
    final stream = obj?['stream'] as Map<String, Object?>?;
    final data = stream?['data'] as String?;
    if (data != null) out.add(base64.decode(data));
  }
  return out;
}
