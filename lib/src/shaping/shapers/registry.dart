// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// Shaper registry: picks the complex-script shaper for a run.
///
/// ## Adding (or replacing a placeholder with) a real shaper
///
/// 1. Port the HarfBuzz shaper into its own file in this directory, e.g.
///    `arabic.dart`, exposing a `const Shaper arabicShaper = Shaper(...)`.
///    Each HarfBuzz callback maps one-to-one onto a [Shaper] field:
///    `collect_features` / `override_features` receive the [ShapePlanner]
///    (add features to `planner.map`), `data_create` returns per-plan data
///    stored in `ShapePlan.data`, `preprocess_text` / `setup_masks` /
///    `postprocess_glyphs` receive `(plan, buffer, font)`, `decompose` /
///    `compose` work on code points, and `reorder_marks` sorts a mark run.
///    Per-glyph shaper scratch storage is `Buffer.shaperByte2` (HB
///    `ot_shaper_var_u8_category`) and `Buffer.shaperByte3` (HB
///    `ot_shaper_var_u8_auxiliary`); syllables use `Buffer.syllable`.
///    Shared helpers live in `syllabic.dart` (dotted-circle insertion,
///    syllable cutting) and `vowel_constraints.dart`
///    (`preprocessTextVowelConstraints`, the `preprocess_text` of the
///    Indic, Khmer, Myanmar and USE shapers).
/// 2. Point the matching constant below (e.g. [arabicShaper]) at the new
///    shaper instead of the placeholder, keeping [categorizeShaper]'s
///    routing exactly as HarfBuzz's `hb_ot_shaper_categorize`.
/// 3. Remove the script's file group from the "pending shaper" list in
///    `test/harfbuzz/hb_suite_test.dart` and make its HarfBuzz tests pass.
///
/// Placeholders have [Shaper.isPlaceholder] set and otherwise behave like
/// the default shaper.
library;

import '../ot_tag.dart';
import '../types.dart';
import 'arabic.dart';
import 'default.dart';
import 'hangul.dart';
import 'hebrew.dart';
import 'indic.dart';
import 'khmer.dart';
import 'myanmar.dart';
import 'shaper.dart';
import 'thai.dart';
import 'use.dart';

export 'arabic.dart';
export 'default.dart';
export 'hangul.dart' show hangulShaper;
export 'hebrew.dart' show hebrewShaper;
export 'indic.dart' show indicShaperImpl;
export 'khmer.dart' show khmerShaperImpl;
export 'myanmar.dart' show myanmarShaperImpl, myanmarZawgyiShaperImpl;
export 'syllabic.dart';
export 'thai.dart' show thaiShaper;
export 'use.dart' show universalShapingEngine;
export 'vowel_constraints.dart';

/// Arabic and Syriac.
const Shaper arabicShaper = hbOtShaperArabic;

/// Indic scripts (`_hb_ot_shaper_indic`).
const Shaper indicShaper = indicShaperImpl;

/// Khmer (`_hb_ot_shaper_khmer`).
const Shaper khmerShaper = khmerShaperImpl;

/// Myanmar (`_hb_ot_shaper_myanmar`).
const Shaper myanmarShaper = myanmarShaperImpl;

/// Myanmar Zawgyi (`Qaag`, `_hb_ot_shaper_myanmar_zawgyi`): disables all
/// automatic processing.
const Shaper myanmarZawgyiShaper = myanmarZawgyiShaperImpl;

/// Universal Shaping Engine.
const Shaper useShaper = universalShapingEngine;

final Set<int> _useScripts = {
  for (final s
      in ('Tibt Mong Sinh Buhd Hano Tglg Tagb Limb Tale Bugi Khar '
              'Sylo Tfng Bali Nkoo Phag Cham Kali Lepc Rjng Saur Sund Egyp Java '
              'Kthi Mtei Lana Tavt Batk Brah Mand Cakm Plrd Shrd Takr Dupl Gran '
              'Khoj Sind Mahj Mani Modi Hmng Phlp Sidd Tirh Ahom Mult Adlm Bhks '
              'Marc Newa Gonm Soyo Zanb Dogr Gong Rohg Maka Medf Sogo Sogd Elym '
              'Nand Hmnp Wcho Chrs Diak Kits Yezi Cpmn Ougr Tnsa Toto Vith Kawi '
              'Nagm Gara Gukh Krai Onao Sunu Todr Tutg Berf Sidt Tayo Tols Jurc '
              'Pcun Seal')
          .split(' '))
    tag4(s),
};

final Set<int> _indicScripts = {
  for (final s in 'Beng Deva Gujr Guru Knda Mlym Orya Taml Telu'.split(' '))
    tag4(s),
};

final int _arab = tag4('Arab');
final int _syrc = tag4('Syrc');
final int _thai = tag4('Thai');
final int _laoo = tag4('Laoo');
final int _hang = tag4('Hang');
final int _hebr = tag4('Hebr');
final int _khmr = tag4('Khmr');
final int _mymr = tag4('Mymr');
final int _qaag = tag4('Qaag');
final int _dflt = tag4('DFLT');
final int _latn = tag4('latn');
final int _mymrOt = tag4('mymr');

/// `hb_ot_shaper_categorize`: the shaper for ISO 15924 [script] (as a tag),
/// [direction], and the GSUB script tag that was chosen ([gsubScript]).
Shaper categorizeShaper(int script, Direction direction, int gsubScript) {
  if (script == _arab || script == _syrc) {
    if ((gsubScript != _dflt || script == _arab) && direction.isHorizontal) {
      return arabicShaper;
    }
    return defaultShaper;
  }
  if (script == _thai || script == _laoo) return thaiShaper;
  if (script == _hang) return hangulShaper;
  if (script == _hebr) return hebrewShaper;
  if (_indicScripts.contains(script)) {
    if (gsubScript == _dflt || gsubScript == _latn) return defaultShaper;
    if ((gsubScript & 0xFF) == 0x33 /* '3' */ ) return useShaper;
    return indicShaper;
  }
  if (script == _khmr) return khmerShaper;
  if (script == _mymr) {
    if (gsubScript == _dflt || gsubScript == _latn || gsubScript == _mymrOt) {
      return defaultShaper;
    }
    return myanmarShaper;
  }
  if (script == _qaag) return myanmarZawgyiShaper;
  if (_useScripts.contains(script)) {
    if (gsubScript == _dflt || gsubScript == _latn) return defaultShaper;
    return useShaper;
  }
  return defaultShaper;
}
