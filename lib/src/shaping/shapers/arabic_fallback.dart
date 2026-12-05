// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-arabic-fallback.hh, hb-ot-shaper-arabic-win1256.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// Arabic fallback shaping for fonts without usable GSUB `init`/`medi`/
/// `fina`/`isol`/`rlig` lookups.
///
/// Like HarfBuzz, lookups are synthesized from the font's cmap entries for
/// the Arabic Presentation Forms, or, for fonts that look Windows-1256
/// encoded, taken from a hand-written GSUB. They are serialized as real
/// OpenType subtables and run through the regular GSUB machinery.
library;

import 'dart:typed_data';

import '../../opentype/layout.dart';
import '../../opentype/reader.dart';
import '../buffer.dart';
import '../font_instance.dart';
import '../gsub.dart';
import '../gsubgpos.dart';
import '../ot_tag.dart';
import '../plan.dart';
import 'arabic_table.dart';

/// Features ordered the same as the [arabicShapingTable] columns, followed
/// by `rlig` (`arabic_fallback_features`).
final List<int> _fallbackFeatures = [
  for (final t in ['init', 'medi', 'fina', 'isol', 'rlig', 'rlig', 'rlig'])
    tag4(t),
];

/// One synthesized lookup: lookup props plus its parsed subtables.
final class _FallbackLookup {
  _FallbackLookup(this.props, this.accel);
  final int props;
  final LookupAccel accel;
}

/// `arabic_fallback_plan_t`.
final class ArabicFallbackPlan {
  ArabicFallbackPlan._();

  final List<int> _masks = [];
  final List<_FallbackLookup> _lookups = [];

  /// Number of lookups the plan applies.
  int get numLookups => _lookups.length;

  /// `arabic_fallback_plan_create`.
  factory ArabicFallbackPlan.create(ShapePlan plan, FontInstance font) {
    final fp = ArabicFallbackPlan._();
    // Try synthesizing GSUB table using Unicode Arabic Presentation Forms,
    // in case the font has cmap entries for the presentation-forms
    // characters.
    if (fp._initUnicode(plan, font)) return fp;
    // See if this looks like a Windows-1256-encoded font. If it does, use a
    // hand-coded GSUB table.
    if (fp._initWin1256(plan, font)) return fp;
    return fp;
  }

  bool _initUnicode(ShapePlan plan, FontInstance font) {
    for (var i = 0; i < _fallbackFeatures.length; i++) {
      final mask = plan.map.get1Mask(_fallbackFeatures[i]);
      if (mask == 0) continue;
      final lookup = _synthesizeLookup(font, i);
      if (lookup == null) continue;
      _masks.add(mask);
      _lookups.add(lookup);
    }
    return _lookups.isNotEmpty;
  }

  bool _initWin1256(ShapePlan plan, FontInstance font) {
    // Does this font look like it's Windows-1256-encoded?
    if (!(font.nominalGlyph(0x0627) == 199 /* ALEF */ &&
        font.nominalGlyph(0x0644) == 225 /* LAM */ &&
        font.nominalGlyph(0x0649) == 236 /* ALEF MAKSURA */ &&
        font.nominalGlyph(0x064A) == 237 /* YEH */ &&
        font.nominalGlyph(0x0652) == 250 /* SUKUN */ )) {
      return false;
    }
    for (final (tag, lookup) in _win1256Manifest()) {
      final mask = plan.map.get1Mask(tag);
      if (mask == 0) continue;
      _masks.add(mask);
      _lookups.add(lookup);
    }
    return _lookups.isNotEmpty;
  }

  /// `arabic_fallback_plan_shape`.
  void shape(FontInstance font, Buffer buffer) {
    final c = ApplyContext(0, font, buffer, font.face.gsub);
    for (var i = 0; i < _lookups.length; i++) {
      c.setLookupMask(_masks[i]);
      _substituteLookup(c, _lookups[i]);
    }
  }
}

/// `hb_ot_layout_substitute_lookup` (`apply_string` + `apply_forward`) for
/// a non-reverse GSUB lookup.
void _substituteLookup(ApplyContext c, _FallbackLookup lookup) {
  final buffer = c.buffer;
  if (buffer.len == 0 || c.lookupMask == 0) return;
  c.setLookupProps(lookup.props);
  final accel = lookup.accel;
  buffer.clearOutput();
  buffer.idx = 0;
  while (buffer.idx < buffer.len && buffer.successful) {
    final i = buffer.idx;
    var applied = false;
    if (accel.digest.mayHave(buffer.cp[i]) &&
        (buffer.mask[i] & c.lookupMask) != 0 &&
        c.checkGlyphProperty(i, c.lookupProps)) {
      applied = accel.apply(c);
    }
    if (!applied) buffer.nextGlyph();
  }
  buffer.sync();
}

_FallbackLookup? _synthesizeLookup(FontInstance font, int featureIndex) {
  if (featureIndex < 4) return _synthesizeSingle(font, featureIndex);
  switch (featureIndex) {
    case 4:
      return _synthesizeLigature(
        font,
        arabicLigature3Table,
        LookupFlag.ignoreMarks,
      );
    case 5:
      return _synthesizeLigature(
        font,
        arabicLigatureTable,
        LookupFlag.ignoreMarks,
      );
    default:
      return _synthesizeLigature(font, arabicLigatureMarkTable, 0);
  }
}

/// `arabic_fallback_synthesize_lookup_single`.
_FallbackLookup? _synthesizeSingle(FontInstance font, int featureIndex) {
  final pairs = <(int, int)>[];
  for (var u = arabicShapingTableFirst; u <= arabicShapingTableLast; u++) {
    final s =
        arabicShapingTable[(u - arabicShapingTableFirst) * 4 + featureIndex];
    if (s == 0) continue;
    final uGlyph = font.nominalGlyph(u);
    final sGlyph = font.nominalGlyph(s);
    if (uGlyph == null ||
        sGlyph == null ||
        uGlyph == sGlyph ||
        uGlyph > 0xFFFF ||
        sGlyph > 0xFFFF) {
      continue;
    }
    pairs.add((uGlyph, sGlyph));
  }
  if (pairs.isEmpty) return null;
  _stableSortBy(pairs, (p) => p.$1);
  final subtable = _singleSubst(
    [for (final p in pairs) p.$1],
    [for (final p in pairs) p.$2],
  );
  return _FallbackLookup(LookupFlag.ignoreMarks, LookupAccel([subtable]));
}

/// `arabic_fallback_synthesize_lookup_ligature`.
_FallbackLookup? _synthesizeLigature(
  FontInstance font,
  List<ArabicLigatureSet> table,
  int lookupFlags,
) {
  // Sort out the first-glyphs.
  final firsts = <(int, ArabicLigatureSet)>[];
  for (final set in table) {
    final g = font.nominalGlyph(set.first);
    if (g == null) continue;
    firsts.add((g, set));
  }
  _stableSortBy(firsts, (p) => p.$1);

  // Now that the first-glyphs are sorted, walk again, populate ligatures.
  final sets = <List<(int, List<int>)>>[];
  var numLigatures = 0;
  for (final (_, set) in firsts) {
    final ligs = <(int, List<int>)>[];
    for (final lig in set.ligatures) {
      final ligGlyph = font.nominalGlyph(lig.ligature);
      if (ligGlyph == null) continue;
      final comps = <int>[];
      var matched = true;
      for (final cu in lig.components) {
        final cg = cu == 0 ? null : font.nominalGlyph(cu);
        if (cg == null) {
          matched = false;
          break;
        }
        comps.add(cg);
      }
      if (!matched) continue;
      ligs.add((ligGlyph, comps));
      numLigatures++;
    }
    sets.add(ligs);
  }
  if (numLigatures == 0) return null;
  final subtable = _ligatureSubst([for (final f in firsts) f.$1], sets);
  return _FallbackLookup(lookupFlags, LookupAccel([subtable]));
}

/// `hb_stable_sort` by an integer key.
void _stableSortBy<T>(List<T> list, int Function(T) key) {
  for (var i = 1; i < list.length; i++) {
    final v = list[i];
    final k = key(v);
    var j = i;
    while (j > 0 && key(list[j - 1]) > k) {
      list[j] = list[j - 1];
      j--;
    }
    list[j] = v;
  }
}

// ---------------------------------------------------------------------------
// Subtable serialization (big-endian OpenType layout), parsed back through
// the regular GSUB subtable parser.

final class _Writer {
  final List<int> bytes = [];
  int get length => bytes.length;
  void u16(int v) => bytes
    ..add((v >> 8) & 0xFF)
    ..add(v & 0xFF);
  void setU16(int at, int v) {
    bytes[at] = (v >> 8) & 0xFF;
    bytes[at + 1] = v & 0xFF;
  }

  void coverage1(List<int> glyphs) {
    u16(1);
    u16(glyphs.length);
    glyphs.forEach(u16);
  }

  FontReader reader() =>
      FontReader(ByteData.sublistView(Uint8List.fromList(bytes)));
}

Subtable _parse(_Writer w, int type) {
  final s = parseGsubSubtable(w.reader(), type, 0);
  if (s == null) throw StateError('unparsable synthesized subtable');
  return s;
}

/// SingleSubstFormat2 over sorted [glyphs].
Subtable _singleSubst(List<int> glyphs, List<int> substitutes) {
  final w = _Writer()
    ..u16(2)
    ..u16(6 + 2 * substitutes.length)
    ..u16(substitutes.length);
  substitutes.forEach(w.u16);
  w.coverage1(glyphs);
  return _parse(w, 1);
}

/// LigatureSubstFormat1: one ligature set per (sorted) first glyph; each
/// ligature is `(ligatureGlyph, componentsAfterTheFirst)`.
Subtable _ligatureSubst(
  List<int> firstGlyphs,
  List<List<(int, List<int>)>> sets,
) {
  final w = _Writer()
    ..u16(1)
    ..u16(0) // coverage offset, patched below
    ..u16(sets.length);
  final setOffsetsAt = w.length;
  for (var i = 0; i < sets.length; i++) {
    w.u16(0);
  }
  for (var i = 0; i < sets.length; i++) {
    final setStart = w.length;
    w.setU16(setOffsetsAt + 2 * i, setStart);
    final ligs = sets[i];
    w.u16(ligs.length);
    final ligOffsetsAt = w.length;
    for (var j = 0; j < ligs.length; j++) {
      w.u16(0);
    }
    for (var j = 0; j < ligs.length; j++) {
      w.setU16(ligOffsetsAt + 2 * j, w.length - setStart);
      final (lig, comps) = ligs[j];
      w
        ..u16(lig)
        ..u16(comps.length + 1);
      comps.forEach(w.u16);
    }
  }
  w.setU16(2, w.length);
  w.coverage1(firstGlyphs);
  return _parse(w, 4);
}

// ---------------------------------------------------------------------------
// hb-ot-shaper-arabic-win1256.hh

List<(int, _FallbackLookup)>? _win1256Cache;

/// The manifest of the hand-coded Windows-1256 GSUB, in application order.
List<(int, _FallbackLookup)> _win1256Manifest() {
  final cached = _win1256Cache;
  if (cached != null) return cached;

  final initmedi = _singleSubst(
    [
      198,
      200,
      201,
      202,
      203,
      204,
      205,
      206,
      211,
      212,
      213,
      214,
      223,
      225,
      227,
      228,
      236,
      237,
    ],
    [162, 4, 5, 5, 6, 7, 9, 11, 13, 14, 15, 26, 140, 141, 142, 143, 154, 154],
  );
  final init = _singleSubst([218, 219, 221, 222, 229], [27, 30, 128, 131, 144]);
  final medi = _singleSubst([218, 219, 221, 222, 229], [28, 31, 129, 138, 149]);
  final fina = _singleSubst(
    [194, 195, 197, 198, 199, 201, 204, 205, 206, 218, 219, 229, 236, 237],
    [2, 1, 3, 181, 0, 159, 8, 10, 12, 29, 127, 152, 160, 156],
  );
  final medifinaLamAlef = _singleSubst(
    [165, 178, 180, 252],
    [170, 179, 185, 255],
  );
  final lamAlefLigatures = _ligatureSubst(
    [225],
    [
      [
        (165, [199]),
        (178, [195]),
        (180, [194]),
        (252, [197]),
      ],
    ],
  );
  final shaddaLigatures = _ligatureSubst(
    [248],
    [
      [
        (172, [243]),
        (173, [245]),
        (175, [246]),
      ],
    ],
  );

  const ignoreMarks = LookupFlag.ignoreMarks;
  final initLookup = _FallbackLookup(
    ignoreMarks,
    LookupAccel([initmedi, init]),
  );
  final mediLookup = _FallbackLookup(
    ignoreMarks,
    LookupAccel([initmedi, medi, medifinaLamAlef]),
  );
  final finaLookup = _FallbackLookup(
    ignoreMarks,
    LookupAccel([fina, medifinaLamAlef]),
  );
  final rligLookup = _FallbackLookup(
    ignoreMarks,
    LookupAccel([lamAlefLigatures]),
  );
  final rligMarksLookup = _FallbackLookup(0, LookupAccel([shaddaLigatures]));

  return _win1256Cache = [
    (tag4('rlig'), rligLookup),
    (tag4('init'), initLookup),
    (tag4('medi'), mediLookup),
    (tag4('fina'), finaLookup),
    (tag4('rlig'), rligMarksLookup),
  ];
}
