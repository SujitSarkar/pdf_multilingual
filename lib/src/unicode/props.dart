// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Unicode character properties used by shaping, bidi and segmentation.
///
/// All lookups are O(1) trie reads on lazily decoded tables generated from
/// the Unicode Character Database (see `tool/gen_unicode.dart`).
library;

import 'dart:typed_data';

import 'tables.g.dart';
import 'trie.dart';

export 'tables.g.dart'
    show
        BidiClassValue,
        EastAsianWidthValue,
        GeneralCategoryValue,
        GraphemeBreakValue,
        JoiningTypeValue,
        LineBreakValue,
        ScriptValue,
        bidiClassNames,
        generalCategoryNames,
        lineBreakNames,
        scriptNames,
        unicodeVersion;

typedef GC = GeneralCategoryValue;

final CodePointTrie _gc = CodePointTrie(generalCategoryTrie);
final CodePointTrie _ccc = CodePointTrie(combiningClassTrie);
final CodePointTrie _script = CodePointTrie(scriptTrie);
final CodePointTrie _scx = CodePointTrie(scriptExtensionsTrie);
final CodePointTrie _bidi = CodePointTrie(bidiClassTrie);
final CodePointTrie _lb = CodePointTrie(lineBreakTrie);
final CodePointTrie _ea = CodePointTrie(eastAsianWidthTrie);
final CodePointTrie _seg = CodePointTrie(segmentationTrie);
final CodePointTrie _jt = CodePointTrie(joiningTypeTrie);

/// General_Category as a [GeneralCategoryValue] constant.
int generalCategory(int cp) => _gc[cp];

/// Canonical_Combining_Class (0..254).
int combiningClass(int cp) => _ccc[cp];

/// Script as a [ScriptValue] constant.
int script(int cp) => _script[cp];

/// Bidi_Class as a [BidiClassValue] constant.
int bidiClass(int cp) => _bidi[cp];

/// Line_Break as a [LineBreakValue] constant.
int lineBreak(int cp) => _lb[cp];

/// East_Asian_Width as an [EastAsianWidthValue] constant.
int eastAsianWidth(int cp) => _ea[cp];

/// Grapheme_Cluster_Break as a [GraphemeBreakValue] constant.
int graphemeBreak(int cp) => _seg[cp] & 0x1F;

/// Indic_Conjunct_Break: 0 none, 1 Linker, 2 Consonant, 3 Extend.
int indicConjunctBreak(int cp) => (_seg[cp] >> 5) & 3;

/// Extended_Pictographic.
bool isExtendedPictographic(int cp) => _seg[cp] & 0x80 != 0;

/// Joining_Type as a [JoiningTypeValue] constant.
int joiningType(int cp) => _jt[cp] & 7;

/// Default_Ignorable_Code_Point (DerivedCoreProperties).
bool isDefaultIgnorable(int cp) => _jt[cp] & 8 != 0;

/// ISO 15924 code for a [ScriptValue] (e.g. `Beng`).
String scriptCode(int script) => scriptNames[script];

/// ISO 15924 code as a big-endian 32-bit tag (HarfBuzz `hb_script_t`).
int scriptTag(int script) {
  final s = scriptNames[script];
  return (s.codeUnitAt(0) << 24) |
      (s.codeUnitAt(1) << 16) |
      (s.codeUnitAt(2) << 8) |
      s.codeUnitAt(3);
}

final Map<String, int> _scriptByCode = {
  for (var i = 0; i < scriptNames.length; i++) scriptNames[i]: i,
};

/// [ScriptValue] for an ISO 15924 code (case-insensitive), or null.
int? scriptFromCode(String code) {
  if (code.length != 4) return null;
  final norm = code[0].toUpperCase() + code.substring(1).toLowerCase();
  return _scriptByCode[norm];
}

final List<List<int>> _scxSets = [
  for (final s in scriptExtensionSets)
    s.isEmpty
        ? const <int>[]
        : List<int>.unmodifiable(s.split(' ').map((c) => _scriptByCode[c]!)),
];

/// Script_Extensions as a list of [ScriptValue]s. Falls back to `[script]`.
List<int> scriptExtensions(int cp) {
  final i = _scx[cp];
  return i == 0 ? [_script[cp]] : _scxSets[i];
}

bool _isMarkGc(int gc) => gc == GC.Mn || gc == GC.Mc || gc == GC.Me;

/// Whether [cp] is a combining mark (Mn, Mc or Me).
bool isMark(int cp) => _isMarkGc(_gc[cp]);

// ---------------------------------------------------------------------------
// Mirroring and brackets.

final Int32List _mirror = decodePackedInts(bidiMirroringPairs);
final Int32List _brackets = decodePackedInts(bidiBrackets);

int _findPair(Int32List list, int stride, int cp) {
  var lo = 0;
  var hi = list.length ~/ stride - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final v = list[mid * stride];
    if (v == cp) return mid * stride;
    if (v < cp) {
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return -1;
}

/// Bidi_Mirroring_Glyph of [cp], or [cp] itself.
int mirror(int cp) {
  final i = _findPair(_mirror, 2, cp);
  return i < 0 ? cp : _mirror[i + 1];
}

/// Bidi_Paired_Bracket of [cp], or -1 if it is not a paired bracket.
int pairedBracket(int cp) {
  final i = _findPair(_brackets, 3, cp);
  return i < 0 ? -1 : _brackets[i + 1];
}

/// Bidi_Paired_Bracket_Type: 0 none, 1 open, 2 close.
int pairedBracketType(int cp) {
  final i = _findPair(_brackets, 3, cp);
  return i < 0 ? 0 : _brackets[i + 2];
}

// ---------------------------------------------------------------------------
// Canonical decomposition / composition (one step, HarfBuzz semantics).

final Int32List _decomp = decodePackedInts(canonicalDecompositions);
final Int32List _comp = decodePackedInts(canonicalCompositions);

const int _sBase = 0xAC00;
const int _lBase = 0x1100;
const int _vBase = 0x1161;
const int _tBase = 0x11A7;
const int _lCount = 19;
const int _vCount = 21;
const int _tCount = 28;
const int _nCount = _vCount * _tCount;
const int _sCount = _lCount * _nCount;

/// One-step canonical decomposition of [ab].
///
/// Returns null when [ab] does not decompose. Otherwise returns `(a, b)`,
/// where `b == 0` for singleton decompositions. Hangul syllables decompose
/// algorithmically into LV + T or L + V.
(int, int)? decompose(int ab) {
  final si = ab - _sBase;
  if (si >= 0 && si < _sCount) {
    final ti = si % _tCount;
    if (ti != 0) return (ab - ti, _tBase + ti);
    return (_lBase + si ~/ _nCount, _vBase + (si % _nCount) ~/ _tCount);
  }
  final i = _findPair(_decomp, 3, ab);
  if (i < 0) return null;
  return (_decomp[i + 1], _decomp[i + 2]);
}

/// Canonical composition of `a` + `b`, or null. Includes Hangul.
int? compose(int a, int b) {
  // Hangul LV / LVT.
  if (a >= _lBase &&
      a < _lBase + _lCount &&
      b >= _vBase &&
      b < _vBase + _vCount) {
    return _sBase + ((a - _lBase) * _vCount + (b - _vBase)) * _tCount;
  }
  final si = a - _sBase;
  if (si >= 0 &&
      si < _sCount &&
      si % _tCount == 0 &&
      b > _tBase &&
      b < _tBase + _tCount) {
    return a + (b - _tBase);
  }
  var lo = 0;
  var hi = _comp.length ~/ 3 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final ma = _comp[mid * 3];
    final mb = _comp[mid * 3 + 1];
    final cmp = ma != a ? ma - a : mb - b;
    if (cmp == 0) return _comp[mid * 3 + 2];
    if (cmp < 0) {
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Arabic presentation forms.

final Map<int, List<int>> _apf = () {
  final list = decodePackedInts(arabicPresentationForms);
  final map = <int, List<int>>{};
  var i = 0;
  while (i < list.length) {
    final cp = list[i];
    final n = list[i + 1];
    map[cp] = List<int>.unmodifiable(list.sublist(i + 2, i + 2 + n));
    i += 2 + n;
  }
  return map;
}();

/// Whether [cp] is in an Arabic Presentation Forms block.
bool isArabicPresentationForm(int cp) =>
    (cp >= 0xFB50 && cp <= 0xFDFF) || (cp >= 0xFE70 && cp <= 0xFEFF);

/// Base letters for an Arabic presentation form (compatibility
/// decomposition), or null if [cp] is not one.
List<int>? arabicPresentationFormBase(int cp) => _apf[cp];
