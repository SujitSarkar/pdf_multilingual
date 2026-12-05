// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
//
// Fills the systematic (generated) sections of the shaping corpora in
// test/corpus/ and writes test/corpus/edge_cases.json.
//
// Usage:
//   dart run tool/gen_corpus.dart          # rewrite generated sections
//   dart run tool/gen_corpus.dart --check  # exit 1 if anything is stale
//
// A corpus .txt file mixes hand-written text (natural words and sentences)
// with generated blocks delimited by
//
//   # @begin generated <id>
//   ...
//   # @end generated <id>
//
// Only the lines between the markers are rewritten; everything else is left
// untouched. The output is deterministic. The tool also validates every
// corpus line (length, no control characters, no trailing whitespace).

import 'dart:convert';
import 'dart:io';

const _corpusDir = 'test/corpus';
const _maxLineLength = 480;

void main(List<String> args) {
  final check = args.contains('--check');
  var stale = false;
  var errors = 0;
  final used = <String>{};

  final files =
      Directory(_corpusDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in files) {
    final old = file.readAsStringSync();
    final updated = _fillBlocks(file.path, old, used);
    errors += _validate(file.path, updated);
    if (updated != old) {
      stale = true;
      if (!check) {
        file.writeAsStringSync(updated);
        stdout.writeln('updated ${file.path}');
      } else {
        stderr.writeln('stale: ${file.path}');
      }
    }
  }

  final edge = File('$_corpusDir/edge_cases.json');
  final edgeJson = _edgeCasesJson();
  if (!edge.existsSync() || edge.readAsStringSync() != edgeJson) {
    stale = true;
    if (!check) {
      edge.writeAsStringSync(edgeJson);
      stdout.writeln('updated ${edge.path}');
    } else {
      stderr.writeln('stale: ${edge.path}');
    }
  }

  for (final id in _generators.keys) {
    if (!used.contains(id)) stderr.writeln('warning: generator $id unused');
  }

  var total = 0;
  for (final file in files) {
    final n = file
        .readAsLinesSync()
        .where((l) => l.isNotEmpty && !l.startsWith('#'))
        .length;
    total += n;
    stdout.writeln('${n.toString().padLeft(6)}  ${file.path}');
  }
  stdout.writeln('${total.toString().padLeft(6)}  total (.txt)');

  if (errors > 0) {
    stderr.writeln('$errors validation error(s)');
    exit(1);
  }
  if (check && stale) exit(1);
}

String _fillBlocks(String path, String content, Set<String> used) {
  final lines = content.split('\n');
  final out = <String>[];
  final begin = RegExp(r'^# @begin generated (\S+)$');
  // Generated lines already present earlier in the file are dropped, so
  // overlapping generators don't produce duplicate test strings.
  final seen = <String>{};
  for (var i = 0; i < lines.length; i++) {
    final m = begin.firstMatch(lines[i]);
    out.add(lines[i]);
    if (!lines[i].startsWith('#')) seen.add(lines[i]);
    if (m == null) continue;
    final id = m.group(1)!;
    final gen = _generators[id];
    if (gen == null) throw StateError('$path: unknown generator $id');
    used.add(id);
    final end = '# @end generated $id';
    var j = i + 1;
    while (j < lines.length && lines[j] != end) {
      j++;
    }
    if (j == lines.length) throw StateError('$path: missing "$end"');
    for (final l in gen()) {
      if (l.startsWith('#') || seen.add(l)) out.add(l);
    }
    out.add(end);
    i = j;
  }
  return out.join('\n');
}

int _validate(String path, String content) {
  var errors = 0;
  final lines = content.split('\n');
  final seen = <String, int>{};
  var hasFont = false;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('# font:')) hasFont = true;
    if (l.isEmpty || l.startsWith('#')) continue;
    void err(String msg) {
      stderr.writeln('$path:${i + 1}: $msg');
      errors++;
    }

    if (l.length > _maxLineLength) err('line too long (${l.length})');
    if (l != l.trimRight()) err('trailing whitespace');
    for (final r in l.runes) {
      if (r < 0x20 || r == 0x7F || (r >= 0x80 && r < 0xA0)) {
        err('control character U+${r.toRadixString(16)}');
      }
      if (r == 0x2028 || r == 0x2029 || r == 0xFEFF) {
        err('U+${r.toRadixString(16)} not allowed in .txt corpora');
      }
    }
    final prev = seen[l];
    if (prev != null) {
      stderr.writeln('$path:${i + 1}: note: duplicate of line $prev');
    } else {
      seen[l] = i + 1;
    }
  }
  if (!hasFont) {
    stderr.writeln('$path: missing "# font:" header');
    errors++;
  }
  return errors;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

String _s(List<int> cps) => String.fromCharCodes(cps);

List<int> _range(int from, int to, [Set<int> exclude = const {}]) => [
  for (var c = from; c <= to; c++)
    if (!exclude.contains(c)) c,
];

const _zwnj = 0x200C;
const _zwj = 0x200D;

/// Offsets of the consonants in the ISCII-parallel Indic blocks.
const _indicTranslit = <String, int>{
  'k': 0x15, 'kh': 0x16, 'g': 0x17, 'gh': 0x18, 'ng': 0x19, //
  'c': 0x1A, 'ch': 0x1B, 'j': 0x1C, 'jh': 0x1D, 'ny': 0x1E,
  'T': 0x1F, 'Th': 0x20, 'D': 0x21, 'Dh': 0x22, 'N': 0x23,
  't': 0x24, 'th': 0x25, 'd': 0x26, 'dh': 0x27, 'n': 0x28, 'nnn': 0x29,
  'p': 0x2A, 'ph': 0x2B, 'b': 0x2C, 'bh': 0x2D, 'm': 0x2E,
  'y': 0x2F, 'r': 0x30, 'rr': 0x31, 'l': 0x32, 'L': 0x33, 'LLL': 0x34,
  'v': 0x35, 'sh': 0x36, 'Sh': 0x37, 's': 0x38, 'h': 0x39,
  'R': 0x5C, 'Rh': 0x5D, 'Y': 0x5F,
};

/// `k+Sh+m` → KA VIRAMA SSA VIRAMA MA in the block starting at [base].
List<int> _conj(int base, String spec) {
  final parts = spec.split('+');
  final out = <int>[];
  for (var i = 0; i < parts.length; i++) {
    final off = _indicTranslit[parts[i]];
    if (off == null) throw ArgumentError('bad translit "${parts[i]}"');
    if (i > 0) out.add(base + 0x4D);
    out.add(base + off);
  }
  return out;
}

/// Consonant × vowel sign table, one combination per line.
List<String> _cv(List<int> consonants, List<int> vowels, {bool bare = false}) =>
    [
      for (final c in consonants) ...[
        if (bare) _s([c]),
        for (final v in vowels) _s([c, v]),
      ],
    ];

/// Natural text that needs invisible joiners: `|` becomes ZWNJ, `^` ZWJ.
String _zw(String s) => s.replaceAll('|', '\u200C').replaceAll('^', '\u200D');

List<int> _offs(int base, List<int> offsets) => [
  for (final o in offsets) base + o,
];

// ---------------------------------------------------------------------------
// Generators
// ---------------------------------------------------------------------------

final _generators = <String, List<String> Function()>{
  ..._bengaliGenerators(),
  ..._joinerTextGenerators(),
  ..._devanagariGenerators(),
  ..._otherIndicGenerators(),
  ..._southeastAsianGenerators(),
  ..._rtlGenerators(),
  ..._otherGenerators(),
};

// Bengali ------------------------------------------------------------------

const _bn = 0x0980;
final _bnConsonants = [
  ..._range(0x0995, 0x09B9, {0x09A9, 0x09B1, 0x09B3, 0x09B4, 0x09B5}),
  0x09DC, 0x09DD, 0x09DF, 0x09F0, 0x09F1, //
];
final _bnVowels = [
  0x09BE, 0x09BF, 0x09C0, 0x09C1, 0x09C2, 0x09C3, 0x09C4, //
  0x09C7, 0x09C8, 0x09CB, 0x09CC, 0x09E2, 0x09E3,
];
const _bnHasanta = 0x09CD;
const _bnRa = 0x09B0;

const _bnConjuncts = [
  'k+k', 'k+T', 'k+t', 'k+t+r', 'k+r', 'k+l', 'k+Sh', 'k+Sh+m', 'k+Sh+N', //
  'k+Sh+y', 'k+s', 'k+b', 'k+m', 'kh+y', 'g+dh', 'g+n', 'g+b', 'g+m', 'g+l',
  'g+r', 'gh+n', 'ng+k', 'ng+kh', 'ng+g', 'ng+gh', 'ng+k+Sh', 'c+c', 'c+ch',
  'c+ch+b', 'c+ny', 'j+j', 'j+jh', 'j+ny', 'j+b', 'j+r', 'ny+c', 'ny+ch',
  'ny+j', 'ny+jh', 'T+T', 'T+b', 'T+m', 'T+r', 'D+D', 'D+r', 'N+T', 'N+Th',
  'N+D', 'N+Dh', 'N+N', 'N+b', 'N+m', 't+t', 't+t+b', 't+th', 't+n', 't+b',
  't+m', 't+r', 'th+b', 'd+g', 'd+gh', 'd+d', 'd+dh', 'd+b', 'd+bh', 'd+m',
  'd+r', 'dh+n', 'dh+b', 'dh+m', 'n+T', 'n+Th', 'n+D', 'n+t', 'n+t+b',
  'n+t+r', 'n+t+y', 'n+th', 'n+d', 'n+d+b', 'n+dh', 'n+n', 'n+b', 'n+m',
  'n+s', 'p+T', 'p+t', 'p+n', 'p+p', 'p+l', 'p+s', 'p+r', 'ph+l', 'ph+T',
  'b+j', 'b+d', 'b+dh', 'b+b', 'b+l', 'b+r', 'bh+r', 'bh+y', 'm+n', 'm+p',
  'm+ph', 'm+b', 'm+bh', 'm+bh+r', 'm+m', 'm+l', 'm+r', 'l+k', 'l+g', 'l+T',
  'l+D', 'l+p', 'l+ph', 'l+b', 'l+m', 'l+l', 'sh+c', 'sh+ch', 'sh+n', 'sh+b',
  'sh+m', 'sh+r', 'sh+l', 'Sh+k', 'Sh+k+r', 'Sh+T', 'Sh+T+r', 'Sh+Th',
  'Sh+N', 'Sh+p', 'Sh+p+r', 'Sh+ph', 'Sh+m', 's+k', 's+k+r', 's+kh', 's+T',
  's+T+r', 's+t', 's+t+b', 's+t+r', 's+th', 's+n', 's+p', 's+p+r', 's+ph',
  's+b', 's+m', 's+l', 'h+N', 'h+n', 'h+b', 'h+m', 'h+r', 'h+l', 'h+y',
  'r+dh+b', 'r+t+y', 'r+sh+b', 'r+k+y', 'r+j+y', 'r+Sh+N', 'r+t+s+y',
];

Map<String, List<String> Function()> _bengaliGenerators() => {
  'bengali.cv': () => _cv(_bnConsonants, _bnVowels, bare: true),
  'bengali.modifiers': () => [
    for (final c in _bnConsonants) ...[
      _s([c, 0x0982]), // anusvara
      _s([c, 0x0981]), // candrabindu
    ],
    for (final c in _bnConsonants.take(12)) _s([c, 0x0983]), // visarga
    for (final c in _bnConsonants.take(12)) ...[
      _s([c, 0x09BE, 0x0981]),
      _s([c, 0x09BF, 0x0982]),
      _s([c, 0x09C1, 0x0981]),
      _s([c, 0x09C7, 0x0981]),
    ],
  ],
  'bengali.hasanta': () => [
    for (final c in _bnConsonants) _s([c, _bnHasanta]),
    for (final c in _bnConsonants.take(8)) ...[
      _s([c, _bnHasanta, _zwnj]),
      _s([c, _bnHasanta, _zwj]),
    ],
  ],
  'bengali.reph': () => [
    for (final c in _bnConsonants) _s([_bnRa, _bnHasanta, c]),
    for (final c in _bnConsonants.take(14)) ...[
      _s([_bnRa, _bnHasanta, c, 0x09BE]),
      _s([_bnRa, _bnHasanta, c, 0x09BF]),
      _s([_bnRa, _bnHasanta, c, 0x09C0]),
      _s([_bnRa, _bnHasanta, c, 0x09C7]),
      _s([_bnRa, _bnHasanta, c, 0x09CB]),
      _s([_bnRa, _bnHasanta, c, 0x0981]),
    ],
    // Reph with ya-phala and on conjuncts.
    for (final c in _bnConsonants.take(10))
      _s([_bnRa, _bnHasanta, c, _bnHasanta, 0x09AF]),
  ],
  'bengali.phala': () => [
    for (final x in [0x09AF, 0x09B0, 0x09AC, 0x09AE])
      for (final c in _bnConsonants) _s([c, _bnHasanta, x]),
    for (final c in _bnConsonants.take(12)) _s([c, _bnHasanta, 0x09B2]),
    for (final c in _bnConsonants.take(12)) ...[
      _s([c, _bnHasanta, 0x09AF, 0x09BE]), // ya-phala + aa (ক্যা)
      _s([c, _bnHasanta, 0x09B0, 0x09BF]), // ra-phala + i (ক্রি)
      _s([c, _bnHasanta, 0x09B0, 0x09C1]), // ra-phala + u (ক্রু)
      _s([c, _bnHasanta, 0x09B0, 0x09C7]), // ra-phala + e
      _s([c, _bnHasanta, 0x09AC, 0x09BF]), // ba-phala + i
    ],
  ],
  'bengali.nukta': () {
    const pairs = [
      (0x09DC, [0x09A1, 0x09BC]), // ড়
      (0x09DD, [0x09A2, 0x09BC]), // ঢ়
      (0x09DF, [0x09AF, 0x09BC]), // য়
    ];
    final vowels = [
      0x09BE, 0x09BF, 0x09C0, 0x09C1, 0x09C2, 0x09C3, //
      0x09C7, 0x09C8, 0x09CB, 0x09CC, 0x0982,
    ];
    return [
      for (final (composed, decomposed) in pairs) ...[
        _s([composed]),
        _s(decomposed),
        for (final v in vowels) ...[
          _s([composed, v]),
          _s([...decomposed, v]),
        ],
        _s([composed, _bnHasanta]),
        _s([...decomposed, _bnHasanta]),
        _s([0x0995, _bnHasanta, composed]),
        _s([0x0995, _bnHasanta, ...decomposed]),
      ],
      // Nukta on other consonants (rare but valid input).
      for (final c in [0x0995, 0x099C, 0x09AB, 0x09AC, 0x09B0]) _s([c, 0x09BC]),
    ];
  },
  'bengali.two_part': () => [
    for (final c in _bnConsonants) ...[
      _s([c, 0x09CB]), // ো composed
      _s([c, 0x09C7, 0x09BE]), // ে + া
    ],
    for (final c in _bnConsonants.take(16)) ...[
      _s([c, 0x09CC]), // ৌ composed
      _s([c, 0x09C7, 0x09D7]), // ে + ৗ
    ],
    for (final spec in ['k+Sh', 'n+t+r', 's+t+r', 'j+ny', 'k+r']) ...[
      _s([..._conj(_bn, spec), 0x09CB]),
      _s([..._conj(_bn, spec), 0x09C7, 0x09BE]),
      _s([..._conj(_bn, spec), 0x09CC]),
      _s([..._conj(_bn, spec), 0x09C7, 0x09D7]),
    ],
    _s([0x09B0, 0x09CD, 0x0995, 0x09C7, 0x09BE]), // র্কো decomposed
    _s([0x09B0, 0x09CD, 0x0995, 0x09CB]),
    _s([0x0995, 0x09CB, 0x0982]),
    _s([0x0995, 0x09C7, 0x09BE, 0x0982]),
  ],
  'bengali.conjuncts': () => [
    for (final spec in _bnConjuncts) ...[
      _s(_conj(_bn, spec)),
      _s([..._conj(_bn, spec), 0x09BF]),
    ],
    for (final spec in _bnConjuncts.take(40)) _s([..._conj(_bn, spec), 0x09C1]),
    for (final spec in _bnConjuncts.take(20)) _s([..._conj(_bn, spec), 0x09C7]),
    for (final spec in _bnConjuncts.take(15)) _s([..._conj(_bn, spec), 0x09C3]),
  ],
  'bengali.zwj_zwnj': () => [
    // Hasanta + ZWNJ: explicit (visible) hasanta, no conjunct.
    for (final spec in ['k+Sh', 'k+t', 'n+t', 's+t', 'j+ny', 'ng+k'])
      ...() {
        final p = spec.split('+');
        final a = _bn + _indicTranslit[p[0]]!;
        final b = _bn + _indicTranslit[p[1]]!;
        return [
          _s([a, _bnHasanta, _zwnj, b]),
          _s([a, _bnHasanta, _zwj, b]),
          _s([a, _zwnj, _bnHasanta, b]),
          _s([a, _zwj, _bnHasanta, b]),
        ];
      }(),
    _s([0x09B0, _zwj, _bnHasanta, 0x09AF]), // র\u200D্য (rafar + ya)
    _s([0x09B0, _zwj, _bnHasanta, 0x09AF, 0x09BE]), // র\u200D্যা
    _s([0x09B0, _zwj, _bnHasanta, 0x09AF, 0x09BE, 0x09AC]), // র\u200D্যাব
    _s([0x09B0, _bnHasanta, _zwj, 0x0995]),
    _s([0x09B0, _bnHasanta, _zwnj, 0x0995]),
    _s([0x09A4, _bnHasanta, _zwj]), // old khanda ta encoding
    _s([0x09A4, _bnHasanta, _zwj, 0x0995]),
    _s([0x09CE]), // ৎ
    _s([0x0995, 0x09CE]),
    _s([0x0995, _zwnj, 0x09BF]),
    _s([0x0995, _zwj, 0x09BF]),
    _s([0x0995, 0x09BF, _zwj]),
    _s([0x0995, _bnHasanta, 0x09AF, _zwnj]),
    _s([0x0995, _zwnj, _bnHasanta, 0x09AF]),
    _s([0x0995, _bnHasanta, _zwnj, 0x09AF]),
    _s([0x0995, _bnHasanta, _zwnj, 0x09B0]),
    _s([0x0995, _bnHasanta, _zwj, 0x09B0]),
    _s([0x09B6, _bnHasanta, _zwj, 0x099A]),
    _s([0x0995, _zwj]),
    _s([0x0995, _zwnj]),
    _s([0x0995, _zwnj, 0x0996]),
    _s([0x0995, _zwj, 0x0996]),
    _s([_zwj, 0x0995]),
    _s([_zwnj, 0x0995]),
  ],
  'bengali.broken': () => [
    _s([0x09BF]), // ি alone
    _s([0x09BE]),
    _s([0x09C7]),
    _s([0x09CB]),
    _s([0x09CD]),
    _s([0x0981]),
    _s([0x0982]),
    _s([0x0983]),
    _s([0x09BC]),
    _s([0x09D7]),
    _s([0x09BF, 0x0995]),
    _s([0x09CD, 0x0995]),
    _s([0x0995, 0x09BF, 0x09BF]), // double vowel sign
    _s([0x0995, 0x09BE, 0x09BE]),
    _s([0x0995, 0x09C7, 0x09C7]),
    _s([0x0995, 0x09C1, 0x09C1]),
    _s([0x0995, 0x09BE, 0x09BF]),
    _s([0x0995, 0x09BF, 0x09BE]),
    _s([0x0995, 0x09CD, 0x09CD]),
    _s([0x0995, 0x09CD, 0x09BF]),
    _s([0x0995, 0x0982, 0x09BF]),
    _s([0x0995, 0x09BC, 0x09BC]),
    _s([0x0995, 0x0020, 0x09BF]),
    _s([0x0985, 0x09BF]), // vowel letter + vowel sign
    _s([0x0985, 0x09CD]),
    _s([0x0986, 0x0981]),
    _s([0x09E6, 0x09BF]), // digit + vowel sign
    _s([0x25CC, 0x09BF]), // explicit dotted circle
    _s([0x25CC, 0x09CD]),
    _s([0x0995, 0x09BF, 0x09C7]),
    _s([0x09B0, 0x09CD]),
    _s([0x09B0, 0x09CD, 0x09BF]),
    _s([0x09B0, 0x09CD, 0x09CD, 0x0995]),
    _s([0x0995, 0x09CD, 0x09B7, 0x09CD, 0x09AE, 0x09CD]),
    _s([0x0995, 0x09CD, 0x0020, 0x09B7]),
    _s([0x0995, 0x09C7, 0x09D7, 0x09D7]),
    _s([0x09D7, 0x0995]),
    _s([0x0981, 0x0995, 0x09BE]),
  ],
  'bengali.digits': () => [
    _s(_range(0x09E6, 0x09EF)),
    for (final d in _range(0x09E6, 0x09EF)) _s([d, 0x09F3]),
    _s([0x09F3]),
    _s([0x09F3, 0x0020, 0x09E7, 0x09E8, 0x09E9]),
    '৳১,২৩,৪৫৬.৭৮',
    '১২,৫০০ টাকা',
    '৩১/১২/২০২৬',
    '১০০%',
    '২৫.৫০ ৳',
    '৳ ১০,০০,০০০/-',
    '০১৭১১-২২৩৩৪৪',
    '১ম, ২য়, ৩য়, ৪র্থ, ৫ম',
    _s(_range(0x09F4, 0x09FA)), // currency numerators, isshar
    _s([0x09FB, 0x09FC, 0x09FD, 0x09FE]),
    _s([0x0995, 0x09FE]), // sandhi mark
    _s([0x09BD, 0x0995]), // avagraha
    '১৫ই আগস্ট, ২১শে ফেব্রুয়ারি',
    'মোট: ৳৪৫,৬৭৮.৯০',
  ],
};

// Assamese, and natural text that needs ZWJ/ZWNJ ---------------------------

Map<String, List<String> Function()> _joinerTextGenerators() => {
  'assamese.rows': () {
    final basic = _range(0x0995, 0x09B9, {
      0x09A9, 0x09B0, 0x09B1, 0x09B3, 0x09B4, //
      0x09B5,
    });
    return [
      ..._cv([0x09F0, 0x09F1], _bnVowels, bare: true),
      for (final c in basic) _s([0x09F0, _bnHasanta, c]), // reph with ৰ
      for (final c in basic) _s([c, _bnHasanta, 0x09F0]), // ৰ-phala
      for (final c in basic.take(10)) _s([c, _bnHasanta, 0x09F1]),
      for (final c in basic.take(10)) _s([0x09F0, _bnHasanta, c, 0x09BF]),
    ];
  },
  'bengali.joiner_words': () => [
    _zw('র^্যাব'),
    _zw('র^্যালি'),
    _zw('র^্যাংকিং'),
    _zw('জসীমউদ্|দীন'),
    _zw('উদ্|ঘাটন'),
    _zw('সত্^'),
    _zw('র^্যাবের অভিযানে বিপুল পরিমাণ ভেজাল পণ্য জব্দ করা হয়েছে।'),
  ],
  'hindi.joiner_words': () => [
    _zw('क्^ष'),
    _zw('द्^ध'),
    _zw('र्^य'),
    _zw('सूर्^य'),
    _zw('क्|ष'),
    _zw('पद्|म'),
  ],
  'marathi.joiner_words': () => [
    _zw('दर्^या'),
    _zw('सर्^या'),
    _zw('तर्^हा'),
    _zw('बर्^याच'),
    _zw('वार्^याने झाडे हलत होती।'),
  ],
  'sinhala.words': () => [
    _zw('ශ්^රී ලංකාව'),
    _zw('ශ්^රී ලංකා ප්^රජාතාන්ත්^රික සමාජවාදී ජනරජය'),
    _zw('ව්^යාපාරය'),
    _zw('විද්^යාව'),
    _zw('අධ්^යාපනය'),
    _zw('ශිෂ්^යයා'),
    _zw('ප්^රදේශය'),
    _zw('ක්^රමය'),
    _zw('ද්^රව්^ය'),
    _zw('අප්^රේල්'),
    _zw('චන්ද්^රයා'),
    _zw('ධර්^මය'),
    _zw('කාර්^යාලය'),
    _zw('ගණකාධිකාරී කාර්^යාලයේ ගිණුම් වාර්තාව'),
    _zw('ක්^ෂේත්^රය'),
    _zw('ස්වාධීනත්වය'),
    _zw('සිංහල අලුත් අවුරුද්ද අප්^රේල් මාසයේදී සමරනු ලැබේ.'),
    _zw('ශ්^රී ලංකාවේ අගනුවර ශ්^රී ජයවර්ධනපුර කෝට්ටේ ය.'),
  ],
  'persian.zwnj': () => [
    _zw('می|روم'),
    _zw('نمی|دانم'),
    _zw('کتاب|ها'),
    _zw('خانه|ها'),
    _zw('بزرگ|تر'),
    _zw('صورت|حساب'),
    _zw('می|خواهم'),
    _zw('هم|اکنون'),
    _zw('تمام|شده'),
    _zw('ب|ب'),
    _zw('ب^ب'),
    _zw(
      'همه افراد بشر آزاد به دنیا می|آیند و از لحاظ حیثیت و '
      'حقوق با هم برابرند.',
    ),
    _zw('لطفاً صورت|حساب را تا پانزدهم آذر پرداخت کنید.'),
    _zw(
      'امروز مجموع فروش ۲۵٬۷۵۰ تومان بود و کتاب|ها به انبار '
      'رسیدند.',
    ),
    _zw('بچه|ها به مدرسه می|روند.'),
    _zw('من فارسی را دوست دارم و هر روز روزنامه می|خوانم.'),
  ],
  'urdu.zwnj': () => [
    _zw('نستعلیق|خط'),
    _zw('ہ|ے'),
    _zw('ب|ب'),
    _zw('ب^'),
    _zw('^ب'),
  ],
  'vietnamese.nfd': () => [
    for (final (b, m) in [
      ('a', [0x0302, 0x0301]), ('a', [0x0302, 0x0300]), //
      ('a', [0x0302, 0x0309]), ('a', [0x0302, 0x0303]),
      ('a', [0x0323, 0x0302]), ('a', [0x0306, 0x0301]),
      ('a', [0x0323, 0x0306]), ('e', [0x0302, 0x0301]),
      ('e', [0x0323, 0x0302]), ('o', [0x0302, 0x0303]),
      ('o', [0x031B, 0x0301]), ('o', [0x031B, 0x0323]),
      ('u', [0x031B, 0x0300]), ('u', [0x031B, 0x0303]),
      ('A', [0x0302, 0x0301]), ('E', [0x0302, 0x0303]),
      ('O', [0x031B, 0x0309]), ('U', [0x031B, 0x0301]),
      ('i', [0x0309]), ('y', [0x0303]),
    ])
      _s([b.codeUnitAt(0), ...m]),
    'Vi\u1EC7t Nam'.replaceAll('\u1EC7', 'e\u0323\u0302'),
    'Ti\u00EA\u0301ng Vi\u00EA\u0323t',
    'Ng\u01B0\u01A1\u0300i',
    'Nguye\u0302\u0303n',
  ],
};

// Devanagari ---------------------------------------------------------------

const _dv = 0x0900;
final _dvConsonants = _range(0x0915, 0x0939, {0x0929, 0x0931, 0x0934});
final _dvVowels = _offs(_dv, [
  0x3E, 0x3F, 0x40, 0x41, 0x42, 0x43, 0x45, 0x47, 0x48, 0x49, 0x4B, 0x4C, //
]);
const _dvConjuncts = [
  'k+Sh', 'k+t', 'k+r', 'k+y', 'k+v', 'kh+y', 'g+n', 'g+r', 'gh+r', 'ng+k', //
  'ng+g', 'c+c', 'c+ch', 'j+ny', 'j+j', 'j+v', 'ny+c', 'ny+j', 'T+T', 'T+Th',
  'D+D', 'D+Dh', 'N+T', 'N+D', 't+t', 't+r', 't+v', 't+y', 't+m', 't+n',
  'd+d', 'd+dh', 'd+v', 'd+y', 'd+m', 'd+bh', 'd+r', 'd+g', 'dh+y', 'n+t',
  'n+t+r', 'n+d', 'n+dh', 'n+n', 'n+y', 'p+t', 'p+r', 'p+l', 'b+r', 'bh+r',
  'm+p', 'm+b', 'm+bh', 'm+r', 'l+l', 'v+y', 'sh+c', 'sh+r', 'sh+v', 'sh+n',
  'Sh+T', 'Sh+Th', 'Sh+N', 's+t', 's+t+r', 's+th', 's+n', 's+p', 's+v',
  's+y', 'h+m', 'h+n', 'h+y', 'h+r', 'h+l', 'h+v', 'k+Sh+m', 'k+Sh+y',
  'r+y', 'r+v', 'r+t+y', 'r+dh+v', 'D+g', 'T+y', 'Th+y', 'Dh+y', 'k+k',
];

Map<String, List<String> Function()> _devanagariGenerators() => {
  'hindi.cv': () => _cv(_dvConsonants, _dvVowels, bare: true),
  'hindi.virama': () => [
    for (final c in _dvConsonants) _s([c, 0x094D]),
    for (final c in _dvConsonants.take(6)) _s([c, 0x094D, _zwnj]),
    for (final c in _dvConsonants.take(6)) _s([c, 0x094D, _zwj]),
  ],
  'hindi.reph': () => [
    for (final c in _dvConsonants) _s([0x0930, 0x094D, c]),
    for (final c in _dvConsonants.take(8)) ...[
      _s([0x0930, 0x094D, c, 0x093F]),
      _s([0x0930, 0x094D, c, 0x0940]),
      _s([0x0930, 0x094D, c, 0x0947, 0x0902]),
      _s([0x0930, 0x094D, c, 0x094B]),
    ],
  ],
  'hindi.rakar': () => [
    for (final c in _dvConsonants) _s([c, 0x094D, 0x0930]),
    for (final c in _dvConsonants.take(6)) _s([c, 0x094D, 0x0930, 0x093F]),
  ],
  'hindi.conjuncts': () => [
    for (final spec in _dvConjuncts) _s(_conj(_dv, spec)),
    for (final spec in _dvConjuncts.take(40)) _s([..._conj(_dv, spec), 0x093F]),
    for (final spec in _dvConjuncts.take(10)) _s([..._conj(_dv, spec), 0x0941]),
  ],
  'hindi.nukta': () {
    const pairs = [
      (0x0958, 0x0915), (0x0959, 0x0916), (0x095A, 0x0917), //
      (0x095B, 0x091C), (0x095C, 0x0921), (0x095D, 0x0922),
      (0x095E, 0x092B), (0x095F, 0x092F),
    ];
    return [
      for (final (composed, base) in pairs) ...[
        _s([composed]),
        _s([base, 0x093C]),
        _s([composed, 0x093F]),
        _s([base, 0x093C, 0x093F]),
        _s([composed, 0x094D, 0x0930]),
        _s([base, 0x093C, 0x094D, 0x0930]),
      ],
      _s([0x0929]), _s([0x0928, 0x093C]), //
      _s([0x0931]), _s([0x0930, 0x093C]),
      _s([0x0934]), _s([0x0933, 0x093C]),
    ];
  },
  'hindi.eyelash': () => [
    // Eyelash ra: RA + VIRAMA + ZWJ, and RRA + VIRAMA.
    _s([0x0930, 0x094D, _zwj]),
    for (final c in [0x092F, 0x0939, 0x0935, 0x0915, 0x0924]) ...[
      _s([0x0930, 0x094D, _zwj, c]),
      _s([0x0931, 0x094D, c]),
    ],
    _s([0x0938, 0x0942, 0x0930, 0x094D, _zwj, 0x092F]), // सूर्\u200Dय
    _s([0x0915, 0x0930, 0x094D, _zwnj, 0x092F]),
    _s([0x0915, 0x094D, _zwj, 0x0937]), // half form request
    _s([0x0915, 0x094D, _zwnj, 0x0937]),
  ],
  'hindi.broken': () => [
    _s([0x093F]), _s([0x094D]), _s([0x0902]), _s([0x093C]), //
    _s([0x0915, 0x093F, 0x093F]), _s([0x0915, 0x0947, 0x0947]),
    _s([0x0915, 0x094D, 0x094D]), _s([0x0905, 0x093F]),
    _s([0x0915, 0x0902, 0x093F]), _s([0x25CC, 0x093F]),
    _s([0x0930, 0x094D]), _s([0x093F, 0x0915]),
  ],
  'hindi.digits': () => [
    _s(_range(0x0966, 0x096F)),
    '₹१,२३,४५६.७८',
    '१५ अगस्त १९४७',
    'ॐ नमः शिवाय',
    '। ॥ ॰ ऽ',
  ],
};

// Other Indic --------------------------------------------------------------

/// Standard rows for an Indic script in block [base]: CV table, virama
/// row, reph row and one subjoined/post-base row, plus a conjunct list.
Map<String, List<String> Function()> _indicRows(
  String name,
  int base,
  List<int> consonants,
  List<int> vowelOffsets, {
  int? postBase,
  List<String> conjuncts = const [],
  bool reph = true,
}) {
  final virama = base + 0x4D;
  final ra = base + 0x30;
  final vowels = _offs(base, vowelOffsets);
  return {
    '$name.cv': () => _cv(consonants, vowels),
    '$name.virama': () => [
      for (final c in consonants) _s([c, virama]),
      if (reph)
        for (final c in consonants.take(20)) _s([ra, virama, c]),
      if (postBase != null)
        for (final c in consonants.take(16)) _s([c, virama, postBase]),
      for (final c in consonants.take(8)) _s([c, base + 0x3E]),
      for (final c in consonants.take(4)) ...[
        _s([c, virama, _zwnj, c]),
        _s([c, virama, _zwj, c]),
      ],
    ],
    if (conjuncts.isNotEmpty)
      '$name.conjuncts': () => [
        for (final spec in conjuncts) _s(_conj(base, spec)),
        for (final spec in conjuncts.take(12))
          _s([..._conj(base, spec), base + 0x3F]),
      ],
  };
}

Map<String, List<String> Function()> _otherIndicGenerators() => {
  // Gujarati
  ..._indicRows(
    'gujarati',
    0x0A80,
    _range(0x0A95, 0x0AB9, {0x0AA9, 0x0AB1, 0x0AB4}),
    [0x3F, 0x40, 0x41, 0x42, 0x43, 0x47, 0x48, 0x4B, 0x4C],
    postBase: 0x0AB0,
    conjuncts: [
      'k+Sh', 'j+ny', 't+r', 'd+d', 'd+y', 'd+v', 'n+t', 's+t', 's+t+r', //
      'sh+r', 'Sh+T', 'h+m', 'k+t', 'p+r', 'n+d', 'm+b', 'k+y', 'T+T',
      'D+D', 'd+r', 'h+y', 'sh+v', 'r+y',
    ],
  ),
  // Gurmukhi
  ..._indicRows(
    'gurmukhi',
    0x0A00,
    _range(0x0A15, 0x0A39, {0x0A29, 0x0A31, 0x0A34, 0x0A37}),
    [0x3F, 0x40, 0x41, 0x42, 0x47, 0x48, 0x4B, 0x4C],
    postBase: 0x0A30,
    reph: false,
  ),
  'gurmukhi.marks': () => [
    for (final c in [0x0A15, 0x0A17, 0x0A1A, 0x0A24, 0x0A2A, 0x0A2E]) ...[
      _s([0x0A71, c]), // addak before the doubled consonant
      _s([c, 0x0A70]), // tippi
      _s([c, 0x0A02]), // bindi
      _s([c, 0x0A41, 0x0A70]), // u + tippi
      _s([c, 0x0A3E, 0x0A02]), // aa + bindi
      _s([c, 0x0A40, 0x0A02]), // ii + bindi
      _s([c, 0x0A4D, 0x0A39]), // subjoined ha
      _s([c, 0x0A4D, 0x0A35]), // subjoined va
      _s([c, 0x0A4D, 0x0A2F]), // subjoined ya
    ],
    _s([0x0A2A, 0x0A71, 0x0A15, 0x0A3E]), // ਪੱਕਾ
    _s([0x0A38, 0x0A71, 0x0A24]), // ਸੱਤ
    _s([0x0A2E, 0x0A41, 0x0A70, 0x0A21, 0x0A3E]), // ਮੁੰਡਾ
    for (final (composed, base) in [
      (0x0A59, 0x0A16), (0x0A5A, 0x0A17), (0x0A5B, 0x0A1C), //
      (0x0A5E, 0x0A2B), (0x0A33, 0x0A32), (0x0A36, 0x0A38),
    ]) ...[
      _s([composed]),
      _s([base, 0x0A3C]),
      _s([composed, 0x0A3F]),
      _s([base, 0x0A3C, 0x0A3F]),
    ],
    _s([0x0A5C]), _s([0x0A5C, 0x0A40]), //
    _s([0x0A72, 0x0A3F]), _s([0x0A73, 0x0A41]), _s([0x0A74]),
    _s([0x0A75]), _s([0x0A15, 0x0A75]), _s([0x0A51]),
    _s(_range(0x0A66, 0x0A6F)),
    _s([0x0A71]), _s([0x0A70]), _s([0x0A3F]), // broken
  ],
  // Kannada
  ..._indicRows(
    'kannada',
    0x0C80,
    _range(0x0C95, 0x0CB9, {0x0CA9, 0x0CB1, 0x0CB4}),
    [0x3F, 0x40, 0x41, 0x42, 0x43, 0x46, 0x48, 0x4A, 0x4C],
    postBase: 0x0CAF,
    conjuncts: [
      'k+Sh', 'k+k', 'k+r', 'g+g', 'c+c', 'j+j', 'T+T', 'D+D', 'N+N', //
      't+t', 't+r', 'd+d', 'd+y', 'd+r', 'n+n', 'n+t', 'n+d', 'p+p',
      'p+r', 'b+b', 'm+m', 'm+b', 'y+y', 'l+l', 'L+L', 'sh+r', 'Sh+T',
      's+t', 's+t+r', 'j+ny', 'r+t', 'r+k+k',
    ],
  ),
  'kannada.decomposed': () => [
    for (final c in [0x0C95, 0x0C97, 0x0CA4, 0x0CAA, 0x0CAE]) ...[
      _s([c, 0x0CBF, 0x0CD5]), // ii decomposed
      _s([c, 0x0CC6, 0x0CD5]), // ee decomposed
      _s([c, 0x0CC6, 0x0CD6]), // ai decomposed
      _s([c, 0x0CC6, 0x0CC2]), // o decomposed
      _s([c, 0x0CC6, 0x0CC2, 0x0CD5]), // oo decomposed
      _s([c, 0x0C82]), _s([c, 0x0C83]),
    ],
    _s([0x0CB0, 0x0CCD, _zwj, 0x0C95]), // explicit arkavattu reph
    _s([0x0CF1, 0x0C95]), _s([0x0CF2]), _s([0x0CF3]),
    _s(_range(0x0CE6, 0x0CEF)),
  ],
  // Malayalam
  ..._indicRows(
    'malayalam',
    0x0D00,
    _range(0x0D15, 0x0D39, {0x0D29}),
    [0x3F, 0x40, 0x41, 0x42, 0x43, 0x46, 0x47, 0x48, 0x4A, 0x57],
    postBase: 0x0D2F,
    conjuncts: [
      'k+k', 'k+Sh', 'k+t', 'ng+ng', 'ng+k', 'c+c', 'j+j', 'ny+ny', //
      'ny+c', 'T+T', 'N+N', 'N+T', 't+t', 't+th', 'n+n', 'n+t', 'n+d',
      'n+m', 'p+p', 'm+m', 'm+p', 'y+y', 'l+l', 'v+v', 'L+L', 'sh+sh',
      's+s', 's+t', 'h+m', 'j+ny', 'rr+rr', 'k+r', 'p+r', 'd+r', 'k+l',
      'p+l', 'k+v', 't+v',
    ],
  ),
  'malayalam.chillu': () => [
    for (final c in _range(0x0D7A, 0x0D7F)) _s([c]), // atomic chillus
    for (final c in [0x0D23, 0x0D28, 0x0D30, 0x0D32, 0x0D33, 0x0D15])
      _s([c, 0x0D4D, _zwj]), // old chillu encoding
    _s([0x0D2A, 0x0D7B]), // പൻ
    _s([0x0D2A, 0x0D28, 0x0D4D, _zwj]),
    _s([0x0D05, 0x0D35, 0x0D7C]), // അവർ
    _s([0x0D05, 0x0D35, 0x0D30, 0x0D4D, _zwj]),
    _s([0x0D2E, 0x0D3E, 0x0D7D]),
    _s([0x0D35, 0x0D3E, 0x0D7E]),
    _s([0x0D4E, 0x0D15]), // dot reph
    _s([0x0D15, 0x0D3E, 0x0D4E, 0x0D24, 0x0D4D, 0x0D24, 0x0D3F]),
    _s([
      0x0D15, 0x0D3E, 0x0D30, 0x0D4D, 0x0D24, 0x0D4D, 0x0D24, //
      0x0D3F,
    ]),
    _s([0x0D30, 0x0D4D, 0x0D15]),
    _s([0x0D30, 0x0D4D, _zwj, 0x0D15]),
    for (final c in [0x0D15, 0x0D24, 0x0D2A, 0x0D2E]) ...[
      _s([c, 0x0D46, 0x0D3E]), // o decomposed
      _s([c, 0x0D47, 0x0D3E]), // oo decomposed
      _s([c, 0x0D46, 0x0D57]), // au decomposed
      _s([c, 0x0D4C]), // old au
      _s([c, 0x0D4B]), // oo composed
      _s([c, 0x0D4D, 0x0D30]), // ra sign (pre-base)
      _s([c, 0x0D4D, 0x0D30, 0x0D46]),
      _s([c, 0x0D4D, 0x0D35]), // va sign
      _s([c, 0x0D02]),
      _s([c, 0x0D41, 0x0D4D]), // samvruthokaram
    ],
    _s([0x0D3B, 0x0D15]), _s([0x0D15, 0x0D3C]), //
    _s(_range(0x0D66, 0x0D6F)),
  ],
  // Oriya
  ..._indicRows(
    'oriya',
    0x0B00,
    [
      ..._range(0x0B15, 0x0B39, {0x0B29, 0x0B31, 0x0B34}),
      0x0B5C, 0x0B5D, 0x0B5F, 0x0B71, //
    ],
    [0x3F, 0x40, 0x41, 0x42, 0x43, 0x47, 0x48, 0x4B, 0x4C],
    postBase: 0x0B5F,
    conjuncts: [
      'k+Sh', 'k+t', 'k+r', 'g+r', 'ng+k', 'c+c', 'j+j', 'j+ny', 'ny+c', //
      'T+T', 'D+D', 'N+T', 'N+D', 't+t', 't+r', 't+m', 'd+d', 'd+dh',
      'd+r', 'n+t', 'n+d', 'n+dh', 'p+t', 'p+r', 'm+p', 'm+b', 'l+p',
      'sh+r', 'Sh+T', 'Sh+N', 's+t', 's+t+r', 's+th', 's+p', 'h+m',
    ],
  ),
  'oriya.decomposed': () => [
    for (final c in [0x0B15, 0x0B17, 0x0B24, 0x0B2A, 0x0B2E]) ...[
      _s([c, 0x0B47, 0x0B56]), // ai decomposed
      _s([c, 0x0B47, 0x0B3E]), // o decomposed
      _s([c, 0x0B47, 0x0B57]), // au decomposed
      _s([c, 0x0B01]), _s([c, 0x0B02]), _s([c, 0x0B03]),
    ],
    _s([0x0B21, 0x0B3C]),
    _s([0x0B22, 0x0B3C]),
    _s([0x0B2F, 0x0B3C]),
    _s(_range(0x0B66, 0x0B6F)),
    _s([0x0B70]),
  ],
  // Tamil
  ..._indicRows(
    'tamil',
    0x0B80,
    _offs(0x0B80, [
      0x15, 0x19, 0x1A, 0x1C, 0x1E, 0x1F, 0x23, 0x24, 0x28, 0x29, 0x2A, //
      0x2E, 0x2F, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38,
      0x39,
    ]),
    [0x3E, 0x3F, 0x40, 0x41, 0x42, 0x46, 0x47, 0x48, 0x4A, 0x4B, 0x4C],
    reph: false,
  ),
  'tamil.special': () => [
    _s([0x0B95, 0x0BCD, 0x0BB7]), // க்ஷ
    _s([0x0B95, 0x0BCD, 0x0BB7, 0x0BBF]),
    _s([0x0B95, 0x0BCD, 0x0BB7, 0x0BC6]),
    _s([0x0B95, 0x0BCD, 0x0BB7, 0x0BCA]),
    _s([0x0BB8, 0x0BCD, 0x0BB0, 0x0BC0]), // ஸ்ரீ
    _s([0x0BB6, 0x0BCD, 0x0BB0, 0x0BC0]), // ஶ்ரீ
    _s([0x0B9C, 0x0BCD, 0x0B9E]),
    for (final c in _offs(0x0B80, [
      0x15, 0x24, 0x28, 0x2A, 0x2E, //
      0x2F, 0x30, 0x32, 0x35, 0x33,
    ])) ...[
      _s([c, 0x0BC6, 0x0BBE]), // ொ decomposed
      _s([c, 0x0BC7, 0x0BBE]), // ோ decomposed
      _s([c, 0x0BC6, 0x0BD7]), // ௌ decomposed
    ],
    _s([0x0B94]), _s([0x0B92, 0x0BD7]), // ஔ composed/decomposed
    _s([0x0B83]), _s([0x0B85, 0x0B83, 0x0BA4, 0x0BC1]),
    _s(_range(0x0BE6, 0x0BF2)),
    _s(_range(0x0BF3, 0x0BFA)),
    _s([0x0BCD]), _s([0x0BC6]), _s([0x0B95, 0x0BCD, 0x0BCD]),
  ],
  // Telugu
  ..._indicRows(
    'telugu',
    0x0C00,
    _range(0x0C15, 0x0C39, {0x0C29, 0x0C31, 0x0C34}),
    [0x3F, 0x40, 0x41, 0x42, 0x43, 0x46, 0x48, 0x4A, 0x4C],
    postBase: 0x0C2F,
    conjuncts: [
      'k+Sh', 'k+k', 'k+r', 'k+y', 'g+g', 'c+c', 'j+j', 'T+T', 'D+D', //
      'N+N', 't+t', 't+r', 't+y', 'd+d', 'd+y', 'd+r', 'n+n', 'n+t',
      'n+d', 'p+p', 'p+r', 'b+b', 'm+m', 'm+b', 'y+y', 'l+l', 'v+v',
      'sh+r', 'Sh+T', 's+t', 's+t+r', 'j+ny', 'r+t', 'n+t+r', 'k+t+r',
    ],
  ),
  'telugu.extra': () => [
    for (final c in [0x0C15, 0x0C17, 0x0C24, 0x0C2A, 0x0C2E]) ...[
      _s([c, 0x0C46, 0x0C56]), // ai decomposed
      _s([c, 0x0C01]), _s([c, 0x0C02]), _s([c, 0x0C03]),
      _s([c, 0x0C3E, 0x0C02]),
    ],
    _s([0x0C30, 0x0C4D, _zwj, 0x0C15]),
    _s([0x0C58]),
    _s([0x0C59]),
    _s([0x0C5A]),
    _s([0x0C5D]),
    _s(_range(0x0C66, 0x0C6F)),
    _s(_range(0x0C78, 0x0C7F)),
  ],
};

// Southeast Asian ----------------------------------------------------------

Map<String, List<String> Function()> _southeastAsianGenerators() => {
  'thai.combos': () => [
    for (final c in _range(0x0E01, 0x0E2E)) ...[
      _s([c, 0x0E34, 0x0E48]), // ิ่
      _s([c, 0x0E38]), // ุ
      _s([c, 0x0E33]), // ำ
    ],
    for (final c in [0x0E1B, 0x0E1D, 0x0E1F, 0x0E2C]) ...[
      _s([c, 0x0E48]), _s([c, 0x0E35, 0x0E49]), //
      _s([c, 0x0E37, 0x0E4A]), _s([c, 0x0E31, 0x0E4B]),
      _s([c, 0x0E4C]), _s([c, 0x0E47]),
    ],
    for (final c in [0x0E0D, 0x0E10, 0x0E0E, 0x0E0F, 0x0E24, 0x0E26]) ...[
      _s([c, 0x0E38]),
      _s([c, 0x0E39]),
      _s([c, 0x0E3A]),
    ],
    for (final c in [0x0E01, 0x0E19, 0x0E21, 0x0E1B]) ...[
      _s([c, 0x0E48, 0x0E33]), // tone + sara am
      _s([c, 0x0E49, 0x0E33]),
      _s([c, 0x0E4D, 0x0E32]), // nikhahit + sara aa (decomposed am)
      _s([c, 0x0E4D, 0x0E48, 0x0E32]),
    ],
    _s([0x0E24]), _s([0x0E24, 0x0E45]), _s([0x0E26]), //
    _s([0x0E26, 0x0E45]),
    for (final v in [0x0E40, 0x0E41, 0x0E42, 0x0E43, 0x0E44])
      _s([v, 0x0E01]), // pre-base vowels (logical order)
    _s([0x0E01, 0x0E48, 0x0E48]), _s([0x0E48]), _s([0x0E33]),
    _s([0x0E34, 0x0E01]),
  ],
  'lao.combos': () => [
    for (final c in [
      0x0E81, 0x0E82, 0x0E84, 0x0E87, 0x0E88, 0x0E8A, 0x0E8D, 0x0E94, //
      0x0E95, 0x0E96, 0x0E97, 0x0E99, 0x0E9A, 0x0E9B, 0x0E9C, 0x0E9D,
      0x0E9E, 0x0E9F, 0x0EA1, 0x0EA2, 0x0EA3, 0x0EA5, 0x0EA7, 0x0EAA,
      0x0EAB, 0x0EAD, 0x0EAE,
    ]) ...[
      _s([c, 0x0EB4, 0x0EC8]), // ິ່
      _s([c, 0x0EB8]), // ຸ
      _s([c, 0x0EB3]), // ຳ
      _s([c, 0x0EB1, 0x0EC9]), // ັ້
    ],
    _s([0x0EAB, 0x0EBC]), _s([0x0EAB, 0x0EBC, 0x0EB2]), //
    _s([0x0E81, 0x0EBD]), _s([0x0E81, 0x0ECD, 0x0EB2]),
    _s([0x0E81, 0x0EC8, 0x0EB3]), _s([0x0EDC]), _s([0x0EDD]),
    _s([0x0E9B, 0x0EBB, 0x0EC9]), _s([0x0E81, 0x0EBA]),
    _s(_range(0x0ED0, 0x0ED9)),
  ],
  'khmer.combos': () => [
    for (final c in [
      0x1780, 0x1782, 0x1784, 0x1789, 0x178A, 0x1794, 0x179A, 0x179F, //
    ])
      for (final v in _range(0x17B6, 0x17C5)) _s([c, v]),
    for (final c in _range(0x1780, 0x17A2)) _s([0x1780, 0x17D2, c]),
    for (final c in [0x1780, 0x1794, 0x179F, 0x178F]) ...[
      _s([c, 0x17D2, 0x179A]), // coeng ro (pre-base)
      _s([c, 0x17D2, 0x179A, 0x17C1]), // + e
      _s([c, 0x17D2, 0x179A, 0x17C4]), // + oo (split)
      _s([c, 0x17D2, 0x179A, 0x17B8]),
      _s([c, 0x17D2, 0x179C, 0x17B6]),
      _s([c, 0x17D2, 0x1799, 0x17BE]),
    ],
    _s([0x179F, 0x17D2, 0x178F, 0x17D2, 0x179A, 0x17B8]), // ស្ត្រី
    _s([0x1780, 0x17CC]), _s([0x1792, 0x1798, 0x17CC]), // robat
    _s([0x1780, 0x17CC, 0x1798]),
    _s([0x1780, 0x17C6]), _s([0x1780, 0x17C7]), _s([0x1780, 0x17C9]),
    _s([0x1780, 0x17CA]), _s([0x1794, 0x17C9, 0x17BB]),
    _s([0x1780, 0x17CB]), _s([0x1780, 0x17CD]), _s([0x1780, 0x17CE]),
    _s([0x1780, 0x17CF]), _s([0x1780, 0x17D0]), _s([0x1780, 0x17DD]),
    _s(_range(0x17E0, 0x17E9)), _s([0x17D4, 0x17D5, 0x17D6, 0x17DB]),
    _s([0x17C1]), _s([0x17D2, 0x1780]), _s([0x1780, 0x17C1, 0x17C1]),
  ],
  'myanmar.combos': () => [
    for (final c in _range(0x1000, 0x1020))
      for (final v in [0x102D, 0x102F, 0x1031, 0x103B, 0x103C]) _s([c, v]),
    for (final c in [0x1000, 0x1001, 0x1002, 0x1015, 0x1019, 0x101C]) ...[
      _s([c, 0x103B, 0x103D]), _s([c, 0x103C, 0x103D]), //
      _s([c, 0x103D, 0x103E]), _s([c, 0x103B, 0x103E]),
      _s([c, 0x103C, 0x1031, 0x102C]), _s([c, 0x103C, 0x102D, 0x102F]),
      _s([c, 0x1036]), _s([c, 0x1037]), _s([c, 0x1038]),
      _s([c, 0x103A]), _s([c, 0x1032]), _s([c, 0x102C, 0x103A]),
    ],
    for (final c in [0x1000, 0x1002, 0x1010, 0x1012, 0x1018, 0x101E])
      _s([0x1004, 0x103A, 0x1039, c]), // kinzi
    for (final (a, b) in [
      (0x1000, 0x1000), (0x1014, 0x1010), (0x1012, 0x1013), //
      (0x1019, 0x1018), (0x1015, 0x1015), (0x100B, 0x100C),
      (0x101E, 0x1010), (0x1005, 0x1005), (0x100F, 0x100D),
    ]) ...[
      _s([a, 0x1039, b]),
      _s([0x1000, a, 0x1039, b, 0x102C]),
    ],
    _s([0x103F]), _s([0x1025, 0x102E]), _s([0x1026]), //
    _s(_range(0x1040, 0x1049)), _s([0x104A, 0x104B]),
    _s([0x1031]), _s([0x103B]), _s([0x1000, 0x1031, 0x1031]),
  ],
};

// RTL ----------------------------------------------------------------------

/// Isolated, initial, medial and final contexts of [letter] next to the
/// dual-joining [joiner].
List<String> _joiningForms(List<int> letters, int joiner) => [
  for (final c in letters) ...[
    _s([c]),
    _s([c, joiner]),
    _s([joiner, c, joiner]),
    _s([joiner, c]),
  ],
];

Map<String, List<String> Function()> _rtlGenerators() => {
  'arabic.forms': () => _joiningForms([
    ..._range(0x0621, 0x063A),
    ..._range(0x0641, 0x064A),
  ], 0x0628),
  'arabic.marks': () => [
    for (final c in [0x0628, 0x0644, 0x0647, 0x0633]) ...[
      for (final m in _range(0x064B, 0x0652)) _s([c, m, 0x0628]),
      _s([c, 0x0651, 0x064E]), // shadda + fatha
      _s([c, 0x064E, 0x0651]), // fatha + shadda (reordered)
      _s([c, 0x0651, 0x0650]), // shadda + kasra
      _s([c, 0x0651, 0x064C]),
      _s([c, 0x0654, 0x064E]),
      _s([c, 0x0670]),
      _s([c, 0x0651, 0x0670]),
    ],
    _s([0x0644, 0x0627]),
    _s([0x0644, 0x0623]),
    _s([0x0644, 0x0625]),
    _s([0x0644, 0x0622]),
    _s([0x0628, 0x0644, 0x0627]),
    _s([0x0644, 0x064E, 0x0627]),
    _s([0x0644, 0x0651, 0x064E, 0x0627]),
    _s([0x0644, 0x0640, 0x0627]),
    _s([0x0644, _zwj, 0x0627]),
    _s([0x0644, _zwnj, 0x0627]),
    _s([0x0627, 0x0653]),
    _s([0x0627, 0x0654]),
    _s([0x0627, 0x0655]),
    _s([0x0648, 0x0654]),
    _s([0x064A, 0x0654]),
    _s([0x0647, 0x0654]),
    _s([0x0628, 0x0640, 0x0640, 0x0628]),
    _s([0x0640]),
    _s([0x0640, 0x064E]),
    _s([0x0628, 0x0640]),
    _s([0x0640, 0x0628]),
    _s([0x0628, _zwj]),
    _s([_zwj, 0x0628]),
    _s([_zwj, 0x0628, _zwj]),
    _s([0x0628, _zwnj, 0x0628]),
    _s([0x0628, _zwj, _zwnj, 0x0628]),
    _s([0x064E]),
    _s([0x0651]),
    _s([0x0628, 0x064E, 0x064E]),
    _s([0x0671, 0x0644, 0x0644, 0x0651, 0x064E, 0x0647, 0x0650]),
    _s(_range(0x0660, 0x0669)),
    _s(_range(0x06F0, 0x06F9)),
    _s([0x0661, 0x0662, 0x066B, 0x0665]),
    _s([0x066A, 0x066C]),
    _s([0x0600, 0x0661, 0x0662]),
    _s([0x060C, 0x061B, 0x061F]),
    _s([0x0628, 0x0020, 0x0028, 0x0628, 0x0029]),
    _s([0x06DD, 0x0661, 0x0662]),
    _s([0xFDF2]),
    _s([0xFEFB]),
  ],
  'persian.forms': () => _joiningForms([
    0x067E,
    0x0686,
    0x0698,
    0x06AF,
    0x06A9,
    0x06CC,
    0x06C0,
  ], 0x0628),
  'urdu.forms': () => _joiningForms([
    0x0679, 0x0688, 0x0691, 0x06BA, 0x06C1, 0x06BE, 0x06D2, 0x06D3, //
    0x067E, 0x0686, 0x06AF, 0x06A9, 0x06CC, 0x0627, 0x0644, 0x0645,
  ], 0x0628),
  'syriac.forms': () =>
      _joiningForms([0x0710, ..._range(0x0712, 0x072C)], 0x0712),
  'nko.forms': () => [
    for (final c in _range(0x07CA, 0x07EA)) ...[
      _s([c]),
      _s([0x07D3, c, 0x07D3]),
      _s([0x07D3, c]),
    ],
    for (final m in _range(0x07EB, 0x07F3)) _s([0x07CA, m]),
    _s([0x07CA, 0x07EB, 0x07F3]),
    _s([0x07D3, 0x07FA, 0x07D3]),
    _s(_range(0x07C0, 0x07C9)),
  ],
  'hebrew.points': () => [
    for (final c in [
      ..._range(0x05D0, 0x05EA, {
        0x05DA, 0x05DD, 0x05DF, 0x05E3, //
        0x05E5,
      }),
    ])
      for (final m in [
        [0x05B8], [0x05B7], [0x05B4], [0x05B9], [0x05BC, 0x05B8], //
      ])
        _s([c, ...m]),
    _s([0x05E9, 0x05C1]), _s([0x05E9, 0x05C2]), // shin/sin dot
    _s([0x05E9, 0x05BC, 0x05C1]), _s([0x05E9, 0x05C1, 0x05BC]),
    _s([0x05E9, 0x05BC, 0x05C1, 0x05B8]),
    _s([0x05D5, 0x05B9]), _s([0x05D5, 0x05BC]), _s([0xFB4B]),
    _s([0x05D1, 0x05BC, 0x05B0]), _s([0x05D1, 0x05B0, 0x05BC]),
    _s([0x05DA, 0x05B0]), _s([0x05DA, 0x05B8]), _s([0x05D7, 0x05B2]),
    _s([0x05D0, 0x05B1]), _s([0x05D0, 0x05B3]), _s([0x05D4, 0x05BB]),
    for (final a in [0x0591, 0x0596, 0x05A5, 0x05A3, 0x0592, 0x05AE])
      _s([0x05D1, 0x05B8, a]),
    _s([0x05D1, 0x05BC, 0x05B8, 0x0591, 0x05BD]),
    _s([0x05D0, 0x05B8, 0x05C3]), _s([0x05BE]), _s([0x05F0, 0x05F1]),
    _s([0x05F2, 0x05B7]), _s([0xFB2E]), _s([0xFB2A]), _s([0xFB1D]),
    _s([0x05B8]), _s([0x05D0, 0x05B8, 0x05B8]),
  ],
};

// Other scripts ------------------------------------------------------------

Map<String, List<String> Function()> _otherGenerators() => {
  'latin.combining': () => [
    for (final base in 'aeinouAOy'.runes)
      for (final m in [
        [0x0300], [0x0301], [0x0302], [0x0303], [0x0308], [0x030A], //
        [0x030C], [0x0323], [0x0327], [0x0328], [0x0302, 0x0301],
        [0x0323, 0x0302], [0x0308, 0x0304], [0x031B, 0x0309],
      ])
        _s([base, ...m]),
    _s([0x0069, 0x0307]),
    _s([0x0131, 0x0301]),
    _s([0x006A, 0x030C]),
    _s([0x0067, 0x0327]),
    _s([0x0041, 0x030A, 0x0301]),
    _s([0x0061, 0x0335]),
    _s([0x0061, 0x0338]),
    _s([0x006F, 0x0336]),
    _s([0x0061, 0x035C, 0x0062]),
    _s([0x0061, 0x0361, 0x0062]),
    _s([0x0065, 0x20DD]),
    _s([0x0041, 0x20E3]),
  ],
  'greek.combining': () => [
    for (final v in 'αεηιουωΑΩ'.runes)
      for (final m in [
        [0x0313], [0x0314], [0x0313, 0x0301], [0x0314, 0x0300], //
        [0x0313, 0x0342], [0x0345], [0x0314, 0x0342, 0x0345],
        [0x0308, 0x0301],
      ])
        _s([v, ...m]),
  ],
  'cyrillic.combining': () => [
    for (final v in 'аеиоуыэюяАЕИОУЫЭЮЯ'.runes) _s([v, 0x0301]),
    _s([0x0435, 0x0308]),
    _s([0x0438, 0x0306]),
    _s([0x0415, 0x0308]),
    _s([0x0438, 0x0300]),
    _s([0x0443, 0x0306]),
    _s([0x0456, 0x0308]),
    _s([0x0430, 0x0483]),
    _s([0x0430, 0x0487]),
  ],
  'armenian.alphabet': () => [
    _s(_range(0x0531, 0x0543)),
    _s(_range(0x0544, 0x0556)),
    _s(_range(0x0561, 0x0573)),
    _s(_range(0x0574, 0x0587)),
    _s(_range(0xFB13, 0xFB17)),
    _s([0x0574, 0x0576]),
    _s([0x0574, 0x0565]),
    _s([0x0574, 0x056B]),
    _s([0x057E, 0x0576]),
    _s([0x0574, 0x056D]),
    _s([0x0565, 0x0582]),
    _s([0x055B, 0x055C, 0x055D, 0x055E, 0x0589, 0x058A, 0x058F]),
  ],
  'georgian.alphabet': () => [
    _s(_range(0x10D0, 0x10E4)),
    _s(_range(0x10E5, 0x10FA)),
    _s(_range(0x10FB, 0x10FF)),
    _s(_range(0x1C90, 0x1CA4)),
    _s(_range(0x1CA5, 0x1CBA)),
    _s([0x1CBD, 0x1CBE, 0x1CBF]),
    _s(_range(0x10A0, 0x10C5)),
    _s(_range(0x2D00, 0x2D25)),
  ],
  'ethiopic.syllables': () {
    final cps = _range(0x1200, 0x135A, {
      0x1249, 0x124E, 0x124F, 0x1257, 0x1259, 0x125E, 0x125F, 0x1289, //
      0x128E, 0x128F, 0x12B1, 0x12B6, 0x12B7, 0x12BF, 0x12C1, 0x12C6,
      0x12C7, 0x12D7, 0x1311, 0x1316, 0x1317,
    });
    return [
      for (var i = 0; i < cps.length; i += 8)
        _s(cps.sublist(i, i + 8 > cps.length ? cps.length : i + 8)),
      _s(_range(0x1360, 0x1368)),
      _s(_range(0x1369, 0x137C)),
      _s([0x1200, 0x135D]),
      _s([0x1200, 0x135E]),
      _s([0x1200, 0x135F]),
    ];
  },
  'mongolian.forms': () => [
    for (final c in _range(0x1820, 0x1842)) ...[
      _s([c, 0x1820]), // initial
      _s([0x1820, c, 0x1820]), // medial
      _s([0x1820, c]), // final
    ],
    for (final c in [
      0x1820, 0x1821, 0x1824, 0x1828, 0x182D, 0x182C, //
      0x1833, 0x1836,
    ])
      for (final fvs in [0x180B, 0x180C, 0x180D, 0x180F]) ...[
        _s([c, fvs, 0x1820]),
        _s([0x1820, c, fvs]),
      ],
    _s([0x182C, 0x1820, 0x1837, 0x180E, 0x1820]), // MVS
    _s([
      0x182E, 0x1823, 0x1829, 0x182D, 0x1823, 0x182F, 0x202F, //
      0x1824, 0x1828,
    ]), // NNBSP suffix
    _s([0x1820, 0x1807, 0x1820]), _s([0x1800, 0x1802, 0x1803]),
    _s(_range(0x1810, 0x1819)),
  ],
  'tibetan.stacks': () => [
    for (final c in _range(0x0F40, 0x0F69, {
      0x0F48, 0x0F5C, 0x0F57, //
      0x0F4D, 0x0F52, 0x0F43, 0x0F69, 0x0F68,
    }))
      for (final v in [0x0F72, 0x0F74]) _s([c, v]),
    for (final c in [0x0F40, 0x0F42, 0x0F51, 0x0F56, 0x0F58, 0x0F62])
      for (final v in [0x0F7A, 0x0F7B, 0x0F7C, 0x0F7D]) _s([c, v]),
    for (final s in [
      0x0F90, 0x0F92, 0x0F94, 0x0F97, 0x0F99, 0x0F9F, //
      0x0FA1, 0x0FA3, 0x0FA6, 0x0FA8, 0x0FA9, 0x0FAB,
    ])
      _s([0x0F62, s]),
    for (final s in [
      0x0F90, 0x0F92, 0x0F94, 0x0F95, 0x0F97, 0x0F9F, //
      0x0FA1, 0x0FA4, 0x0FA6, 0x0FB7,
    ])
      _s([0x0F63, s]),
    for (final s in [
      0x0F90, 0x0F92, 0x0F94, 0x0F99, 0x0F9F, 0x0FA1, //
      0x0FA3, 0x0FA4, 0x0FA6, 0x0FA8, 0x0FA9,
    ])
      _s([0x0F66, s]),
    for (final c in [
      0x0F40, 0x0F41, 0x0F42, 0x0F54, 0x0F55, 0x0F56, //
      0x0F58,
    ])
      _s([c, 0x0FB1]),
    for (final c in [
      0x0F40, 0x0F41, 0x0F42, 0x0F4F, 0x0F51, 0x0F54, //
      0x0F55, 0x0F56, 0x0F66,
    ])
      _s([c, 0x0FB2]),
    for (final c in [0x0F40, 0x0F42, 0x0F56, 0x0F66, 0x0F5F, 0x0F62])
      _s([c, 0x0FB3]),
    for (final c in [
      0x0F40, 0x0F41, 0x0F42, 0x0F45, 0x0F49, 0x0F4F, //
      0x0F51, 0x0F59, 0x0F5A, 0x0F5E, 0x0F5F, 0x0F62, 0x0F63, 0x0F64,
      0x0F66, 0x0F67,
    ])
      _s([c, 0x0FAD]),
    _s([0x0F66, 0x0F90, 0x0FB1]),
    _s([0x0F66, 0x0F92, 0x0FB2]),
    _s([0x0F62, 0x0F92, 0x0FB1]),
    _s([0x0F66, 0x0F90, 0x0FB2, 0x0F74]),
    _s([0x0F56, 0x0F66, 0x0F92, 0x0FB2, 0x0F74, 0x0F56]),
    _s([0x0F40, 0x0F71]),
    _s([0x0F40, 0x0F71, 0x0F72]),
    _s([0x0F40, 0x0F71, 0x0F74]),
    _s([0x0F40, 0x0F7E]),
    _s([0x0F40, 0x0F7F]),
    _s([0x0F40, 0x0F80]),
    _s([0x0F40, 0x0F83]),
    _s([0x0F40, 0x0F82]),
    _s([0x0F40, 0x0F37]),
    _s([0x0F40, 0x0F39]),
    _s([0x0F00]),
    _s([0x0F04, 0x0F05, 0x0F0B, 0x0F0D, 0x0F0E]),
    _s(_range(0x0F20, 0x0F29)),
    _s([0x0F72]),
    _s([0x0F90]),
  ],
  'sinhala.combos': () {
    final cons = [
      ..._range(0x0D9A, 0x0DC6, {0x0DB2, 0x0DBC, 0x0DBE, 0x0DBF}),
    ];
    return [
      for (final c in cons)
        for (final v in [0x0DCF, 0x0DD2, 0x0DD4, 0x0DD9, 0x0DDC]) _s([c, v]),
      for (final c in cons.take(14)) ...[
        _s([c, 0x0DCA]), // al-lakuna
        _s([c, 0x0DCA, _zwj, 0x0DBA]), // yansaya
        _s([c, 0x0DCA, _zwj, 0x0DBB]), // rakaransaya
        _s([0x0DBB, 0x0DCA, _zwj, c]), // repaya
      ],
      for (final (a, b) in [
        (0x0D9A, 0x0DC2), (0x0D9C, 0x0DB0), (0x0DA7, 0x0DA8), //
        (0x0DAF, 0x0DB0), (0x0DB1, 0x0DAF), (0x0DB1, 0x0DB0),
        (0x0DAF, 0x0DC0), (0x0DB4, 0x0DB4), (0x0DAD, 0x0DC0),
        (0x0DB8, 0x0DB4), (0x0D9A, 0x0DC0),
      ]) ...[
        _s([a, _zwj, 0x0DCA, b]), // touching / conjunct
        _s([a, 0x0DCA, _zwj, b]),
        _s([a, 0x0DCA, b]),
      ],
      for (final c in [0x0D9A, 0x0DB4, 0x0DB8, 0x0DBB]) ...[
        _s([c, 0x0DD9, 0x0DCA]), _s([c, 0x0DDA]), // ේ composed/decomposed
        _s([c, 0x0DD9, 0x0DCF]), _s([c, 0x0DDC]), // ො
        _s([c, 0x0DD9, 0x0DCF, 0x0DCA]), _s([c, 0x0DDD]), // ෝ
        _s([c, 0x0DD9, 0x0DDF]), _s([c, 0x0DDE]), // ෞ
        _s([c, 0x0DDB]), _s([c, 0x0DD8]), _s([c, 0x0DF2]),
        _s([c, 0x0D82]), _s([c, 0x0D83]), _s([c, 0x0DD6]),
        _s([c, 0x0DD1]), _s([c, 0x0DD3]),
      ],
      _s([0x0DBB, 0x0DD4]), _s([0x0DBB, 0x0DD6]), _s([0x0DBD, 0x0DD4]),
      _s([0x0DC1, 0x0DCA, _zwj, 0x0DBB, 0x0DD3]), // ශ්\u200Dරී
      _s(_range(0x0DE6, 0x0DEF)), _s([0x0DF4]),
      _s([0x0DCA]), _s([0x0DD9]), _s([0x0D9A, 0x0DD9, 0x0DD9]),
    ];
  },
  'javanese.combos': () {
    final cons = [
      0xA9B2, 0xA9A4, 0xA995, 0xA9AB, 0xA98F, 0xA9A2, 0xA9A0, 0xA9B1, //
      0xA9AE, 0xA9AD, 0xA9A5, 0xA99D, 0xA997, 0xA9AA, 0xA99A, 0xA9A9,
      0xA992, 0xA9A7, 0xA99B, 0xA994,
    ];
    return [
      for (final c in cons)
        for (final v in [
          [0xA9B4], [0xA9B6], [0xA9B8], [0xA9BA], [0xA9BC], //
          [0xA9BA, 0xA9B4],
        ])
          _s([c, ...v]),
      for (final c in cons) _s([0xA98F, 0xA9C0, c]), // pasangan
      for (final c in cons.take(6)) ...[
        _s([c, 0xA9BF]), _s([c, 0xA9BE]), _s([c, 0xA9BD]), // medials
        _s([c, 0xA9C0]), _s([c, 0xA981]), _s([c, 0xA982]), _s([c, 0xA983]),
        _s([c, 0xA9BF, 0xA9B6]), _s([c, 0xA9BA, 0xA9BF]),
      ],
      _s([0xA9A0, 0xA9C0, 0xA9B1, 0xA9C0, 0xA9AB]),
      _s(_range(0xA9D0, 0xA9D9)), _s([0xA9C1, 0xA9C2, 0xA9C8, 0xA9C9]),
      _s([0xA9B6]), _s([0xA9C0]),
    ];
  },
  'balinese.combos': () {
    final cons = [
      0x1B33, 0x1B26, 0x1B18, 0x1B2D, 0x1B13, 0x1B24, 0x1B22, 0x1B32, //
      0x1B2F, 0x1B2E, 0x1B2B, 0x1B15, 0x1B29, 0x1B17, 0x1B27, 0x1B1A,
      0x1B2C, 0x1B1C,
    ];
    return [
      for (final c in cons)
        for (final v in [
          [0x1B35], [0x1B36], [0x1B38], [0x1B3E], [0x1B40], //
          [0x1B3E, 0x1B35],
        ])
          _s([c, ...v]),
      for (final c in cons) _s([0x1B13, 0x1B44, c]), // gantungan
      for (final c in cons.take(6)) ...[
        _s([c, 0x1B44]),
        _s([c, 0x1B00]),
        _s([c, 0x1B02]),
        _s([c, 0x1B03]),
        _s([c, 0x1B04]),
        _s([c, 0x1B42]),
        _s([c, 0x1B3A]),
        _s([c, 0x1B44, 0x1B2D]),
        _s([c, 0x1B44, 0x1B2C]),
      ],
      _s([0x1B05, 0x1B35]), _s([0x1B06]), _s([0x1B0B]),
      _s(_range(0x1B50, 0x1B59)), _s([0x1B5E, 0x1B5F]),
      _s([0x1B36]), _s([0x1B44]),
    ];
  },
};

// ---------------------------------------------------------------------------
// Edge cases (JSON, so any string can be represented)
// ---------------------------------------------------------------------------

String _edgeCasesJson() {
  final marks40 = [for (var i = 0; i < 40; i++) 0x0300 + (i % 0x15)];
  Map<String, Object?> c(
    String id,
    String text, {
    String? font,
    String? script,
    String? language,
    String? note,
    List<String>? features,
    String? direction,
  }) => {
    'id': id,
    'text': text,
    'font': ?font,
    'script': ?script,
    'language': ?language,
    'direction': ?direction,
    'features': ?features,
    'note': ?note,
  };
  const bn = 'NotoSansBengali-Regular.ttf';
  const ar = 'NotoSansArabic-Regular.ttf';
  final cases = [
    c('empty', ''),
    c('single_space', ' '),
    c('spaces', '   '),
    c('tab', '\t'),
    c('tab_between', 'a\tb'),
    c('cr_between', 'a\rb', note: 'U+000A cannot be fed to hb-shape'),
    c('nbsp', 'a\u00A0b'),
    c('narrow_nbsp', 'a\u202Fb'),
    c('zwsp', 'a\u200Bb'),
    c('zwnj_latin', 'a\u200Cb'),
    c('zwj_latin', 'a\u200Db'),
    c('word_joiner', 'a\u2060b'),
    c('soft_hyphen', 'co\u00ADop'),
    c('soft_hyphen_alone', '\u00AD'),
    c('bom_middle', 'a\uFEFFb'),
    c('bom_start', '\uFEFFab'),
    c('lrm_rlm', 'a\u200Eb\u200Fc'),
    c('bidi_embedding', '\u202Babc\u202C'),
    c('bidi_isolates', '\u2067abc\u2069 \u2066d\u2069 \u2068e\u2069'),
    c('line_separator', 'a\u2028b'),
    c('paragraph_separator', 'a\u2029b'),
    c('nel', 'a\u0085b'),
    c('nul', 'a\u0000b'),
    c('c0_controls', 'a\u0001\u0008\u001Fb'),
    c('del', 'a\u007Fb'),
    c('c1_controls', 'a\u0080\u009Fb'),
    c('cgj', 'a\u034F\u0301'),
    c('fi_ligature', 'office fifty'),
    c('fi_zwnj', 'f\u200Ci'),
    c('fi_zwj', 'f\u200Di'),
    c('fi_soft_hyphen', 'f\u00ADi'),
    c('liga_off', 'office', features: ['-liga']),
    c('kern_off', 'AVATAR To', features: ['-kern']),
    c('precomposed_fi', 'ﬁ'),
    c('angstrom_sign', 'Å'),
    c('e_acute_nfc', 'é'),
    c('e_acute_nfd', 'e\u0301'),
    c('i_dot_above', 'i\u0307'),
    c('leading_mark', '\u0301a'),
    c('only_marks', '\u0301\u0302\u0303'),
    c('marks_40', 'a${_s(marks40)}'),
    c('marks_100', 'a${'\u0301' * 100}'),
    c('marks_after_space', ' \u0301'),
    c('vs1_latin', 'a\uFE00'),
    c('vs16_heart', '❤\uFE0F'),
    c('vs15_heart', '❤\uFE0E'),
    c('vs16_digit', '1\uFE0F'),
    c('ivs', '葛\u{E0100}'),
    c('vs_alone', '\uFE0F'),
    c(
      'emoji_family_zwj',
      '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D'
          '\u{1F466}',
    ),
    c('emoji_flag', '\u{1F1E7}\u{1F1E9}\u{1F1FA}\u{1F1F3}'),
    c('emoji_skin_tone', '\u{1F44D}\u{1F3FD}'),
    c('emoji_keycap', '1\uFE0F\u20E3'),
    c(
      'emoji_tag_sequence',
      '\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}'
          '\u{E0074}\u{E007F}',
    ),
    c('surrogate_pairs', '\u{1D400}\u{1D401}\u{1D402} \u{10330}'),
    c('surrogate_pair_marks', '\u{1D400}\u0301\u0302'),
    c(
      'lone_high_surrogate',
      'a\uD800b',
      note: 'sent to HarfBuzz as U+FFFD (as hb_buffer_add_utf16 does)',
    ),
    c('lone_low_surrogate', 'a\uDC00b'),
    c('reversed_surrogates', '\uDC00\uD800'),
    c('lone_surrogate_end', 'ab\uD83D'),
    c('replacement_char', '�'),
    c('object_replacement', '￼'),
    c('unassigned_bmp', 'a\u0378b'),
    c('unassigned_astral', 'a\u{2FFFD}b'),
    c('noncharacters', '\uFDD0\uFFFE\uFFFF\u{10FFFF}'),
    c('pua_bmp', '\uE000\uF8FF'),
    c('pua_astral', '\u{F0000}\u{10FFFD}'),
    c('mixed_hello123', 'Hello123'),
    c('mixed_latin_arabic_digits', 'abc١٢٣'),
    c('long_word_400', 'a' * 400),
    c('long_mixed_word', 'Supercalifragilisticexpialidocious' * 10),
    c('vietnamese_nfd', 'Vie\u0323\u0302t Nam'),
    c('combining_double', 'a\u035Cb\u0361c'),
    c('enclosing_marks', 'a\u20DD b\u20DE'),
    // Bengali font.
    c(
      'bn_file_name',
      'ফাইল.pdf',
      font: bn,
      script: 'beng',
      language: 'bn',
      note: 'one run, one font: Latin part is .notdef in this font',
    ),
    c('bn_file_name_latin_font', 'ফাইল.pdf', script: 'latn'),
    c(
      'bn_mixed_underscore',
      'file_নাম.txt',
      font: bn,
      script: 'beng',
      language: 'bn',
    ),
    c('bn_hasanta_zwnj', 'ক্\u200Cষ', font: bn, script: 'beng', language: 'bn'),
    c('bn_hasanta_zwj', 'ক্\u200Dষ', font: bn, script: 'beng', language: 'bn'),
    c('bn_dotted_circle', '◌ি', font: bn, script: 'beng', language: 'bn'),
    c('bn_leading_hasanta', '্', font: bn, script: 'beng', language: 'bn'),
    c('bn_only_zwj', '\u200D', font: bn, script: 'beng', language: 'bn'),
    c(
      'bn_double_zwnj',
      '\u200C\u200C',
      font: bn,
      script: 'beng',
      language: 'bn',
    ),
    c('bn_marks_40', 'ক${'ি' * 40}', font: bn, script: 'beng', language: 'bn'),
    c(
      'bn_long_word',
      'অপ্রতিদ্বন্দ্বিতামূলক' * 8,
      font: bn,
      script: 'beng',
      language: 'bn',
    ),
    c('bn_nbsp', 'টাকা\u00A0৳', font: bn, script: 'beng', language: 'bn'),
    c('bn_zwsp', 'হিসাব\u200Bখাতা', font: bn, script: 'beng', language: 'bn'),
    c(
      'bn_soft_hyphen',
      'হিসাব\u00ADরক্ষক',
      font: bn,
      script: 'beng',
      language: 'bn',
    ),
    c(
      'bn_wrong_script_tag',
      'কি',
      font: bn,
      script: 'latn',
      language: 'bn',
      note: 'Bengali text shaped as Latin: no reordering',
    ),
    c(
      'bn_language_as',
      'ৰাজ্য ৱাৰ্ড',
      font: bn,
      script: 'beng',
      language: 'as',
    ),
    c(
      'bn_digits_in_latin',
      '১২৩ abc',
      font: bn,
      script: 'beng',
      language: 'bn',
    ),
    // Arabic font.
    c(
      'ar_zwj_isolated_lam',
      'ل\u200D',
      font: ar,
      script: 'arab',
      language: 'ar',
      direction: 'rtl',
    ),
    c(
      'ar_mixed_digits',
      'سعر 123 ريال',
      font: ar,
      script: 'arab',
      language: 'ar',
      direction: 'rtl',
    ),
    c(
      'ar_tatweel_only',
      'ـــ',
      font: ar,
      script: 'arab',
      language: 'ar',
      direction: 'rtl',
    ),
    c(
      'ar_marks_40',
      'ب${'َ' * 40}',
      font: ar,
      script: 'arab',
      language: 'ar',
      direction: 'rtl',
    ),
    c(
      'ar_as_ltr',
      'سلام',
      font: ar,
      script: 'arab',
      language: 'ar',
      direction: 'ltr',
      note: 'RTL script forced to LTR',
    ),
  ];
  final json = {
    'comment': [
      'Edge cases for the HarfBuzz goldens; generated by '
          'tool/gen_corpus.dart. Do not edit by hand.',
      'Each case is shaped as ONE run with one font and the given options '
          '(no itemization, no font fallback). U+000A is not representable '
          '(hb-shape splits input lines on it).',
    ],
    'font': 'NotoSans-Regular.ttf',
    'script': 'latn',
    'language': 'en',
    'direction': 'ltr',
    'cases': cases,
  };
  final b = StringBuffer('{\n');
  final keys = json.keys.toList();
  for (var i = 0; i < keys.length; i++) {
    final k = keys[i];
    final sep = i == keys.length - 1 ? '' : ',';
    if (k == 'cases') {
      b.writeln('  "cases": [');
      for (var j = 0; j < cases.length; j++) {
        b.writeln(
          '    ${_asciiJson(cases[j])}'
          '${j == cases.length - 1 ? '' : ','}',
        );
      }
      b.writeln('  ]$sep');
    } else {
      b.writeln('  ${jsonEncode(k)}: ${_asciiJson(json[k])}$sep');
    }
  }
  b.writeln('}');
  return b.toString();
}

/// JSON with every non-ASCII or invisible character escaped as \uXXXX, so
/// the edge cases are reviewable.
String _asciiJson(Object? value) {
  final s = jsonEncode(value);
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    if (u >= 0x20 && u < 0x7F) {
      b.writeCharCode(u);
    } else {
      b.write('\\u${u.toRadixString(16).padLeft(4, '0')}');
    }
  }
  return b.toString();
}
