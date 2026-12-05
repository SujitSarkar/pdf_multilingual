// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-indic.cc, hb-ot-shaper-indic.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../font_instance.dart';
import '../map.dart';
import '../normalize.dart';
import '../ot_tag.dart';
import '../plan.dart';
import '../unicode_funcs.dart' as uf;
import 'indic_common.dart';
import 'shaper.dart';
import 'syllabic.dart';
import 'vowel_constraints.dart';
import 'would_substitute.dart';

// Buffer var allocations.
int _cat(Buffer b, int i) => b.shaperByte2(i); // indic_category()
void _setCat(Buffer b, int i, int v) => b.setShaperByte2(i, v);
int _pos(Buffer b, int i) => b.shaperByte3(i); // indic_position()
void _setPos(Buffer b, int i, int v) => b.setShaperByte3(i, v);

void _setIndicProperties(Buffer b, int i) {
  final type = indicGetCategories(b.cp[i]);
  _setCat(b, i, type & 0xFF);
  _setPos(b, i, type >> 8);
}

bool _isOneOf(Buffer b, int i, int flags) {
  // If it ligated, all bets are off.
  if (b.ligated(i)) return false;
  return (flagUnsafe(_cat(b, i)) & flags) != 0;
}

// We treat Vowels and placeholders as if they were consonants. This is safe
// because Vowels cannot happen in a consonant syllable. The plus side however
// is, we can call the consonant syllable logic from the vowel syllable
// function and get it all right!
final int _consonantFlagsIndic =
    flag(ICat.C) |
    flag(ICat.CS) |
    flag(ICat.Ra) |
    flag(ICat.CM) |
    flag(ICat.V) |
    flag(ICat.PLACEHOLDER) |
    flag(ICat.DOTTEDCIRCLE);

bool _isConsonant(Buffer b, int i) => _isOneOf(b, i, _consonantFlagsIndic);

final int _joinerFlags = flag(ICat.ZWJ) | flag(ICat.ZWNJ);

bool _isJoiner(Buffer b, int i) => _isOneOf(b, i, _joinerFlags);

bool _isHalant(Buffer b, int i) => _isOneOf(b, i, flag(ICat.H));

/// `hb_indic_would_substitute_feature_t`.
final class _WouldSubstituteFeature {
  _WouldSubstituteFeature(OtMap map, int featureTag, this.zeroContext)
    : lookups = _stageLookups(map, featureTag);

  final List<int> lookups;
  final bool zeroContext;

  bool wouldSubstitute(List<int> glyphs, FontInstance font, Buffer buffer) {
    if (!buffer.successful) return false;
    for (final l in lookups) {
      if (lookupWouldSubstitute(font, l, glyphs, zeroContext, buffer)) {
        return true;
      }
    }
    return false;
  }

  /// `map->get_stage_lookups (0, map->get_feature_stage (0, feature_tag))`.
  static List<int> _stageLookups(OtMap map, int featureTag) {
    FeatureMap? feature;
    for (final f in map.features) {
      if (f.tag == featureTag) {
        feature = f;
        break;
      }
    }
    if (feature == null) return const [];
    final stage = feature.stage[0];
    final stages = map.stages[0];
    final lookups = map.lookups[0];
    if (stage > stages.length) return const [];
    final start = stage != 0 ? stages[stage - 1].lastLookup : 0;
    final end = stage < stages.length
        ? stages[stage].lastLookup
        : lookups.length;
    return [for (var i = start; i < end; i++) lookups[i].index];
  }
}

// Indic configurations.

// reph_position_t
const int _rephPosAfterMain = OtPos.afterMain;
const int _rephPosBeforeSub = OtPos.beforeSub;
const int _rephPosAfterSub = OtPos.afterSub;
const int _rephPosBeforePost = OtPos.beforePost;
const int _rephPosAfterPost = OtPos.afterPost;

// reph_mode_t
const int _rephModeImplicit = 0; // Reph formed out of initial Ra,H sequence.
const int _rephModeExplicit =
    1; // Reph formed out of initial Ra,H,ZWJ sequence.
const int _rephModeLogRepha = 2; // Encoded Repha character, needs reordering.

// blwf_mode_t
const int _blwfModePreAndPost =
    0; // Below-forms applied to pre-base and post-base.
const int _blwfModePostOnly = 1; // Below-forms applied to post-base only.

/// `indic_config_t`.
final class _IndicConfig {
  const _IndicConfig(
    this.script,
    this.hasOldSpec,
    this.virama,
    this.rephPos,
    this.rephMode,
    this.blwfMode,
  );
  final String? script;
  final bool hasOldSpec;
  final int virama;
  final int rephPos;
  final int rephMode;
  final int blwfMode;
}

const List<_IndicConfig> _indicConfigs = [
  // Default. Should be first.
  _IndicConfig(
    null,
    false,
    0,
    _rephPosBeforePost,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Deva',
    true,
    0x094D,
    _rephPosBeforePost,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Beng',
    true,
    0x09CD,
    _rephPosAfterSub,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Guru',
    true,
    0x0A4D,
    _rephPosBeforeSub,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Gujr',
    true,
    0x0ACD,
    _rephPosBeforePost,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Orya',
    true,
    0x0B4D,
    _rephPosAfterMain,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Taml',
    true,
    0x0BCD,
    _rephPosAfterPost,
    _rephModeImplicit,
    _blwfModePreAndPost,
  ),
  _IndicConfig(
    'Telu',
    true,
    0x0C4D,
    _rephPosAfterPost,
    _rephModeExplicit,
    _blwfModePostOnly,
  ),
  _IndicConfig(
    'Knda',
    true,
    0x0CCD,
    _rephPosAfterPost,
    _rephModeImplicit,
    _blwfModePostOnly,
  ),
  _IndicConfig(
    'Mlym',
    true,
    0x0D4D,
    _rephPosAfterMain,
    _rephModeLogRepha,
    _blwfModePreAndPost,
  ),
];

final int _scriptDeva = tag4('Deva');
final int _scriptKnda = tag4('Knda');
final int _scriptMlym = tag4('Mlym');
final int _scriptTaml = tag4('Taml');

/// `indic_features`: (tag, flags).
final List<(int, int)> _indicFeatures = [
  // Basic features. These features are applied in order, one at a time,
  // after initial_reordering, constrained to the syllable.
  (tag4('nukt'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('akhn'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('rphf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('rkrf'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('pref'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('blwf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('abvf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('half'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('pstf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('vatu'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('cjct'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  // Other features. These features are applied all at once, after
  // final_reordering, constrained to the syllable. Default Bengali font in
  // Windows for example has intermixed lookups for init,pres,abvs,blws
  // features.
  (tag4('init'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('pres'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('abvs'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('blws'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('psts'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
  (tag4('haln'), FeatureFlags.globalManualJoiners | FeatureFlags.perSyllable),
];

// Must be in the same order as the indic_features array.
const int _indicRphf = 2;
const int _indicPref = 4;
const int _indicBlwf = 5;
const int _indicAbvf = 6;
const int _indicHalf = 7;
const int _indicPstf = 8;
const int _indicInit = 11;
const int _indicNumFeatures = 17;
const int _indicBasicFeatures = _indicInit;

final int _locl = tag4('locl');
final int _ccmp = tag4('ccmp');
final int _liga = tag4('liga');
final int _rphf = tag4('rphf');
final int _pref = tag4('pref');
final int _blwf = tag4('blwf');
final int _pstf = tag4('pstf');
final int _vatu = tag4('vatu');

void _collectFeaturesIndic(ShapePlanner planner) {
  final map = planner.map;

  // Do this before any lookups have been applied.
  map.addGsubPause(_setupSyllablesIndic);

  map.enableFeature(_locl, FeatureFlags.perSyllable);
  // The Indic specs do not require ccmp, but we apply it here since if
  // there is a use of it, it's typically at the beginning.
  map.enableFeature(_ccmp, FeatureFlags.perSyllable);

  var i = 0;
  map.addGsubPause(_initialReorderingIndic);

  for (; i < _indicBasicFeatures; i++) {
    map.addFeature(_indicFeatures[i].$1, _indicFeatures[i].$2);
    map.addGsubPause(null);
  }

  map.addGsubPause(_finalReorderingIndic);

  for (; i < _indicNumFeatures; i++) {
    map.addFeature(_indicFeatures[i].$1, _indicFeatures[i].$2);
  }
}

void _overrideFeaturesIndic(ShapePlanner planner) {
  planner.map.disableFeature(_liga);
  // Don't need syllables anymore, use stop to free buffer var.
  planner.map.addGsubPause(clearSyllableVar);
}

/// `indic_shape_plan_t`.
final class _IndicShapePlan {
  _IndicShapePlan(
    this.config,
    this.isOldSpec,
    this.rphf,
    this.pref,
    this.blwf,
    this.pstf,
    this.vatu,
    this.maskArray,
  );

  final _IndicConfig config;
  final bool isOldSpec;
  int viramaGlyph = -1;
  final _WouldSubstituteFeature rphf;
  final _WouldSubstituteFeature pref;
  final _WouldSubstituteFeature blwf;
  final _WouldSubstituteFeature pstf;
  final _WouldSubstituteFeature vatu;
  final List<int> maskArray;

  /// `load_virama_glyph`: returns the virama glyph, or 0.
  int loadViramaGlyph(FontInstance font) {
    var glyph = viramaGlyph;
    if (glyph == -1) {
      glyph = 0;
      if (config.virama != 0) glyph = font.nominalGlyph(config.virama) ?? 0;
      // Technically speaking, the spec says we should apply 'locl' to
      // virama too. Maybe one day...
      viramaGlyph = glyph;
    }
    return glyph;
  }
}

Object? _dataCreateIndic(ShapePlan plan) {
  var config = _indicConfigs[0];
  for (var i = 1; i < _indicConfigs.length; i++) {
    if (plan.script == tag4(_indicConfigs[i].script!)) {
      config = _indicConfigs[i];
      break;
    }
  }

  final isOldSpec =
      config.hasOldSpec && (plan.map.chosenScript[0] & 0xFF) != 0x32 /* '2' */;

  // Use zero-context would_substitute() matching for new-spec of the main
  // Indic scripts, and scripts with one spec only, but not for old-specs.
  // The new-spec for all dual-spec scripts says zero-context matching
  // happens.
  //
  // However, testing with Malayalam shows that old and new spec both allow
  // context. Testing with Bengali new-spec however shows that it doesn't.
  // So, the heuristic here is the way it is. It should *only* be changed,
  // as we discover more cases of what Windows does. DON'T TOUCH OTHERWISE.
  final zeroContext = !isOldSpec && plan.script != _scriptMlym;
  return _IndicShapePlan(
    config,
    isOldSpec,
    _WouldSubstituteFeature(plan.map, _rphf, zeroContext),
    _WouldSubstituteFeature(plan.map, _pref, zeroContext),
    _WouldSubstituteFeature(plan.map, _blwf, zeroContext),
    _WouldSubstituteFeature(plan.map, _pstf, zeroContext),
    _WouldSubstituteFeature(plan.map, _vatu, zeroContext),
    [
      for (final (tag, flags) in _indicFeatures)
        (flags & FeatureFlags.global) != 0 ? 0 : plan.map.get1Mask(tag),
    ],
  );
}

int _consonantPositionFromFace(
  _IndicShapePlan indicPlan,
  int consonant,
  int virama,
  FontInstance font,
  Buffer buffer,
) {
  // For old-spec, the order of glyphs is Consonant,Virama, whereas for
  // new-spec, it's Virama,Consonant. However, some broken fonts (like Free
  // Sans) simply copied lookups from old-spec to new-spec without
  // modification. And oddly enough, Uniscribe seems to respect those
  // lookups. Eg. in the sequence U+0924,U+094D,U+0930, Uniscribe finds base
  // at 0. The font however, only has lookups matching 930,94D in 'blwf', not
  // the expected 94D,930 (with new-spec table). As such, we simply match
  // both sequences. Seems to work.
  //
  // Vatu is done as well, for:
  // https://github.com/harfbuzz/harfbuzz/issues/1587
  final g01 = [virama, consonant];
  final g12 = [consonant, virama];
  if (indicPlan.blwf.wouldSubstitute(g01, font, buffer) ||
      indicPlan.blwf.wouldSubstitute(g12, font, buffer) ||
      indicPlan.vatu.wouldSubstitute(g01, font, buffer) ||
      indicPlan.vatu.wouldSubstitute(g12, font, buffer)) {
    return OtPos.belowC;
  }
  if (indicPlan.pstf.wouldSubstitute(g01, font, buffer) ||
      indicPlan.pstf.wouldSubstitute(g12, font, buffer)) {
    return OtPos.postC;
  }
  if (indicPlan.pref.wouldSubstitute(g01, font, buffer) ||
      indicPlan.pref.wouldSubstitute(g12, font, buffer)) {
    return OtPos.postC;
  }
  return OtPos.baseC;
}

void _setupMasksIndic(ShapePlan plan, Buffer buffer, FontInstance font) {
  // We cannot setup masks here. We save information about characters and
  // setup masks later on in a pause-callback.
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    _setIndicProperties(buffer, i);
  }
}

bool _setupSyllablesIndic(ShapePlan plan, FontInstance font, Buffer buffer) {
  findSyllablesIndic(buffer);
  foreachSyllable(buffer, (start, end) {
    recordSyllableCut(buffer, start, end);
    buffer.unsafeToBreak(start, end);
  });
  return false;
}

void _updateConsonantPositionsIndic(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
) {
  final indicPlan = plan.data! as _IndicShapePlan;
  final virama = indicPlan.loadViramaGlyph(font);
  if (virama != 0) {
    final count = buffer.len;
    for (var i = 0; i < count; i++) {
      if (_pos(buffer, i) == OtPos.baseC) {
        final consonant = buffer.cp[i];
        _setPos(
          buffer,
          i,
          _consonantPositionFromFace(
            indicPlan,
            consonant,
            virama,
            font,
            buffer,
          ),
        );
      }
    }
  }
}

/// Stable sort of `[start, end)` by position (`hb_stable_sort` with
/// `compare_indic_order`); no cluster merging.
void _stableSortByPosition(Buffer buffer, int start, int end) {
  for (var i = start + 1; i < end; i++) {
    final p = _pos(buffer, i);
    var j = i;
    while (j > start && _pos(buffer, j - 1) > p) {
      j--;
    }
    if (j != i) moveInfo(buffer, i, j);
  }
}

// Rules from:
// https://docs.microsoft.com/en-us/typography/script-development/devanagari

void _initialReorderingConsonantSyllable(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  int start,
  int end,
) {
  final indicPlan = plan.data! as _IndicShapePlan;
  final config = indicPlan.config;
  final maskArray = indicPlan.maskArray;

  // https://github.com/harfbuzz/harfbuzz/issues/435#issuecomment-335560167
  // For compatibility with legacy usage in Kannada,
  // Ra+h+ZWJ must behave like Ra+ZWJ+h...
  if (buffer.script == _scriptKnda &&
      start + 3 <= end &&
      _isOneOf(buffer, start, flag(ICat.Ra)) &&
      _isOneOf(buffer, start + 1, flag(ICat.H)) &&
      _isOneOf(buffer, start + 2, flag(ICat.ZWJ))) {
    buffer.mergeClusters(start + 1, start + 3);
    buffer.swapInfo(start + 1, start + 2);
  }

  // 1. Find base consonant:
  //
  // The shaping engine finds the base consonant of the syllable, using the
  // following algorithm: starting from the end of the syllable, move
  // backwards until a consonant is found that does not have a below-base or
  // post-base form (post-base forms have to follow below-base forms), or
  // that is not a pre-base-reordering Ra, or arrive at the first consonant.
  // The consonant stopped at will be the base.
  //
  //   o If the syllable starts with Ra + Halant (in a script that has Reph)
  //     and has more than one consonant, Ra is excluded from candidates for
  //     base consonants.

  var base = end;
  var hasReph = false;

  {
    // -> If the syllable starts with Ra + Halant (in a script that has Reph)
    //    and has more than one consonant, Ra is excluded from candidates for
    //    base consonants.
    var limit = start;
    if (maskArray[_indicRphf] != 0 &&
        start + 3 <= end &&
        ((config.rephMode == _rephModeImplicit &&
                !_isJoiner(buffer, start + 2)) ||
            (config.rephMode == _rephModeExplicit &&
                _cat(buffer, start + 2) == ICat.ZWJ))) {
      // See if it matches the 'rphf' feature.
      final glyphs = [
        buffer.cp[start],
        buffer.cp[start + 1],
        config.rephMode == _rephModeExplicit ? buffer.cp[start + 2] : 0,
      ];
      if (indicPlan.rphf.wouldSubstitute(glyphs.sublist(0, 2), font, buffer) ||
          (config.rephMode == _rephModeExplicit &&
              indicPlan.rphf.wouldSubstitute(glyphs, font, buffer))) {
        limit += 2;
        while (limit < end && _isJoiner(buffer, limit)) {
          limit++;
        }
        base = start;
        hasReph = true;
      }
    } else if (config.rephMode == _rephModeLogRepha &&
        _cat(buffer, start) == ICat.Repha) {
      limit += 1;
      while (limit < end && _isJoiner(buffer, limit)) {
        limit++;
      }
      base = start;
      hasReph = true;
    }

    {
      // -> starting from the end of the syllable, move backwards
      var i = end;
      var seenBelow = false;
      do {
        i--;
        // -> until a consonant is found
        if (_isConsonant(buffer, i)) {
          // -> that does not have a below-base or post-base form
          // (post-base forms have to follow below-base forms),
          if (_pos(buffer, i) != OtPos.belowC &&
              (_pos(buffer, i) != OtPos.postC || seenBelow)) {
            base = i;
            break;
          }
          if (_pos(buffer, i) == OtPos.belowC) seenBelow = true;

          // -> or that is not a pre-base-reordering Ra,
          //
          // IMPLEMENTATION NOTES:
          //
          // Our pre-base-reordering Ra's are marked POS_POST_C, so will be
          // skipped by the logic above already.

          // -> or arrive at the first consonant. The consonant stopped at
          // will be the base.
          base = i;
        } else {
          // A ZWJ after a Halant stops the base search, and requests an
          // explicit half form.
          // A ZWJ before a Halant, requests a subjoined form instead, and
          // hence search continues. This is particularly important for
          // Bengali sequence Ra,H,Ya that should form Ya-Phalaa by
          // subjoining Ya.
          if (start < i &&
              _cat(buffer, i) == ICat.ZWJ &&
              _cat(buffer, i - 1) == ICat.H) {
            break;
          }
        }
      } while (i > limit);
    }

    // -> If the syllable starts with Ra + Halant (in a script that has Reph)
    //    and has more than one consonant, Ra is excluded from candidates for
    //    base consonants.
    //
    //  Only do this for unforced Reph. (ie. not for Ra,H,ZWJ.
    if (hasReph && base == start && limit - base <= 2) {
      // Have no other consonant, so Reph is not formed and Ra becomes base.
      hasReph = false;
    }
  }

  // 2. Decompose and reorder Matras: the normalize() routine has already
  // decomposed matras for us, so we don't need to worry about that.

  // 3. Reorder marks to canonical order: the normalize() routine already did
  // this for us.

  // Reorder characters

  for (var i = start; i < base; i++) {
    final p = _pos(buffer, i);
    _setPos(buffer, i, p < OtPos.preC ? p : OtPos.preC);
  }

  if (base < end) _setPos(buffer, base, OtPos.baseC);

  // Handle beginning Ra
  if (hasReph) _setPos(buffer, start, OtPos.raToBecomeReph);

  // For old-style Indic script tags, move the first post-base Halant after
  // last consonant.
  //
  // Reports suggest that in some scripts Uniscribe does this only if there
  // is *not* a Halant after last consonant already. We know that is the
  // case for Kannada, while it reorders unconditionally in other scripts,
  // eg. Malayalam, Bengali, and Devanagari. We don't currently know about
  // other scripts, so we block Kannada.
  //
  // Kannada test case:
  // U+0C9A,U+0CCD,U+0C9A,U+0CCD
  // With some versions of Lohit Kannada.
  // https://bugs.freedesktop.org/show_bug.cgi?id=59118
  //
  // Malayalam test case:
  // U+0D38,U+0D4D,U+0D31,U+0D4D,U+0D31,U+0D4D
  // With lohit-ttf-20121122/Lohit-Malayalam.ttf
  //
  // Bengali test case:
  // U+0998,U+09CD,U+09AF,U+09CD
  // With Windows XP vrinda.ttf
  // https://github.com/harfbuzz/harfbuzz/issues/1073
  //
  // Devanagari test case:
  // U+091F,U+094D,U+0930,U+094D
  // With chandas.ttf
  // https://github.com/harfbuzz/harfbuzz/issues/1071
  if (indicPlan.isOldSpec) {
    final disallowDoubleHalants = buffer.script == _scriptKnda;
    for (var i = base + 1; i < end; i++) {
      if (_cat(buffer, i) == ICat.H) {
        int j;
        for (j = end - 1; j > i; j--) {
          if (_isConsonant(buffer, j) ||
              (disallowDoubleHalants && _cat(buffer, j) == ICat.H)) {
            break;
          }
        }
        if (_cat(buffer, j) != ICat.H && j > i) {
          // Move Halant to after last consonant.
          moveInfo(buffer, i, j);
        }
        break;
      }
    }
  }

  // Attach misc marks to previous char to move with them.
  {
    var lastPos = OtPos.start;
    final miscFlags =
        _joinerFlags |
        flag(ICat.N) |
        flag(ICat.RS) |
        flag(ICat.CM) |
        flag(ICat.H);
    for (var i = start; i < end; i++) {
      if ((flagUnsafe(_cat(buffer, i)) & miscFlags) != 0) {
        _setPos(buffer, i, lastPos);
        if (_cat(buffer, i) == ICat.H && _pos(buffer, i) == OtPos.preM) {
          // Uniscribe doesn't move the Halant with Left Matra.
          // TEST: U+092B,U+093F,U+094D
          // We follow.
          for (var j = i; j > start; j--) {
            if (_pos(buffer, j - 1) != OtPos.preM) {
              _setPos(buffer, i, _pos(buffer, j - 1));
              break;
            }
          }
        }
      } else if (_pos(buffer, i) != OtPos.smvd) {
        if (_cat(buffer, i) == ICat.MPst &&
            i > start &&
            _cat(buffer, i - 1) == ICat.SM) {
          _setPos(buffer, i - 1, _pos(buffer, i));
        }
        lastPos = _pos(buffer, i);
      }
    }
  }
  // For post-base consonants let them own anything before them since the
  // last consonant or matra.
  {
    var last = base;
    for (var i = base + 1; i < end; i++) {
      if (_isConsonant(buffer, i)) {
        for (var j = last + 1; j < i; j++) {
          if (_pos(buffer, j) < OtPos.smvd) _setPos(buffer, j, _pos(buffer, i));
        }
        last = i;
      } else if ((flagUnsafe(_cat(buffer, i)) &
              (flag(ICat.M) | flag(ICat.MPst))) !=
          0) {
        last = i;
      }
    }
  }

  {
    // Use syllable() for sort accounting temporarily.
    final syllable = buffer.syllable(start);
    for (var i = start; i < end; i++) {
      buffer.setSyllable(i, i - start);
    }

    // Sit tight, rock 'n roll!
    _stableSortByPosition(buffer, start, end);

    // Find base again; also flip left-matra sequence.
    var firstLeftMatra = end;
    var lastLeftMatra = end;
    base = end;
    for (var i = start; i < end; i++) {
      if (_pos(buffer, i) == OtPos.baseC) {
        base = i;
        break;
      } else if (_pos(buffer, i) == OtPos.preM) {
        if (firstLeftMatra == end) firstLeftMatra = i;
        lastLeftMatra = i;
      }
    }
    // https://github.com/harfbuzz/harfbuzz/issues/3863
    if (firstLeftMatra < lastLeftMatra) {
      // No need to merge clusters, handled later.
      buffer.reverseRange(firstLeftMatra, lastLeftMatra + 1);
      // Reverse back nuktas, etc.
      var i = firstLeftMatra;
      for (var j = i; j <= lastLeftMatra; j++) {
        if ((flagUnsafe(_cat(buffer, j)) & (flag(ICat.M) | flag(ICat.MPst))) !=
            0) {
          buffer.reverseRange(i, j + 1);
          i = j + 1;
        }
      }
    }

    // Things are out-of-control for post base positions, they may shuffle
    // around like crazy. In old-spec mode, we move halants around, so in
    // that case merge all clusters after base. Otherwise, check the sort
    // order and merge as needed.
    // For pre-base stuff, we handle cluster issues in final reordering.
    //
    // See https://github.com/harfbuzz/harfbuzz/issues/2272
    if (indicPlan.isOldSpec || end - start > 127) {
      buffer.mergeClusters(base, end);
    } else {
      // Note! syllable() is a one-byte field.
      for (var i = base; i < end; i++) {
        if (buffer.syllable(i) != 255) {
          var min = i;
          var max = i;
          var j = start + buffer.syllable(i);
          while (j != i) {
            if (j < min) min = j;
            if (j > max) max = j;
            final next = start + buffer.syllable(j);
            buffer.setSyllable(j, 255); // So we don't process j later again.
            j = next;
          }
          buffer.mergeClusters(base > min ? base : min, max + 1);
        }
      }
    }

    // Put syllable back in.
    for (var i = start; i < end; i++) {
      buffer.setSyllable(i, syllable);
    }
  }

  // Setup masks now

  {
    int mask;

    // Reph
    for (
      var i = start;
      i < end && _pos(buffer, i) == OtPos.raToBecomeReph;
      i++
    ) {
      buffer.mask[i] |= maskArray[_indicRphf];
    }

    // Pre-base
    mask = maskArray[_indicHalf];
    if (!indicPlan.isOldSpec && config.blwfMode == _blwfModePreAndPost) {
      mask |= maskArray[_indicBlwf];
    }
    for (var i = start; i < base; i++) {
      buffer.mask[i] |= mask;
    }
    // Base
    mask = 0;
    if (base < end) buffer.mask[base] |= mask;
    // Post-base
    mask =
        maskArray[_indicBlwf] | maskArray[_indicAbvf] | maskArray[_indicPstf];
    for (var i = base + 1; i < end; i++) {
      buffer.mask[i] |= mask;
    }
  }

  if (indicPlan.isOldSpec && buffer.script == _scriptDeva) {
    // Old-spec eye-lash Ra needs special handling. From the spec:
    //
    // "The feature 'below-base form' is applied to consonants having
    // below-base forms and following the base consonant. The exception is
    // vattu, which may appear below half forms as well as below the base
    // glyph. The feature 'below-base form' will be applied to all such
    // occurrences of Ra as well."
    //
    // Test case: U+0924,U+094D,U+0930,U+094d,U+0915
    // with Sanskrit 2003 font.
    //
    // However, note that Ra,Halant,ZWJ is the correct way to request eyelash
    // form of Ra, so we wouldbn't inhibit it in that sequence.
    //
    // Test case: U+0924,U+094D,U+0930,U+094d,U+200D,U+0915
    for (var i = start; i + 1 < base; i++) {
      if (_cat(buffer, i) == ICat.Ra &&
          _cat(buffer, i + 1) == ICat.H &&
          (i + 2 == base || _cat(buffer, i + 2) != ICat.ZWJ)) {
        buffer.mask[i] |= maskArray[_indicBlwf];
        buffer.mask[i + 1] |= maskArray[_indicBlwf];
      }
    }
  }

  const prefLen = 2;
  if (maskArray[_indicPref] != 0 && base + prefLen < end) {
    // Find a Halant,Ra sequence and mark it for pre-base-reordering
    // processing.
    for (var i = base + 1; i + prefLen - 1 < end; i++) {
      final glyphs = [for (var j = 0; j < prefLen; j++) buffer.cp[i + j]];
      if (indicPlan.pref.wouldSubstitute(glyphs, font, buffer)) {
        for (var j = 0; j < prefLen; j++) {
          buffer.mask[i++] |= maskArray[_indicPref];
        }
        break;
      }
    }
  }

  // Apply ZWJ/ZWNJ effects
  for (var i = start + 1; i < end; i++) {
    if (_isJoiner(buffer, i)) {
      final nonJoiner = _cat(buffer, i) == ICat.ZWNJ;
      var j = i;

      do {
        j--;

        // ZWJ/ZWNJ should disable CJCT. They do that by simply being there,
        // since we don't skip them for the CJCT feature (ie. F_MANUAL_ZWJ)

        // A ZWNJ disables HALF.
        if (nonJoiner) buffer.mask[j] &= ~maskArray[_indicHalf];
      } while (j > start && !_isConsonant(buffer, j));
    }
  }
}

void _initialReorderingStandaloneCluster(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  int start,
  int end,
) {
  // We treat placeholder/dotted-circle as if they are consonants, so we
  // should just chain...
  _initialReorderingConsonantSyllable(plan, font, buffer, start, end);
}

void _initialReorderingSyllableIndic(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  int start,
  int end,
) {
  final syllableType = buffer.syllable(start) & 0x0F;
  switch (syllableType) {
    // We made the vowels look like consonants. So let's call the consonant
    // logic!
    case IndicSyllableType.vowelSyllable:
    case IndicSyllableType.consonantSyllable:
      _initialReorderingConsonantSyllable(plan, font, buffer, start, end);
    // We already inserted dotted-circles, so just call the
    // standalone_cluster.
    case IndicSyllableType.brokenCluster:
    case IndicSyllableType.standaloneCluster:
      _initialReorderingStandaloneCluster(plan, font, buffer, start, end);
    case IndicSyllableType.symbolCluster:
    case IndicSyllableType.nonIndicCluster:
      break;
  }
}

bool _initialReorderingIndic(ShapePlan plan, FontInstance font, Buffer buffer) {
  var ret = false;

  _updateConsonantPositionsIndic(plan, font, buffer);
  if (insertDottedCircles(
    font,
    buffer,
    IndicSyllableType.brokenCluster,
    ICat.DOTTEDCIRCLE,
    rephaCategory: ICat.Repha,
    dottedCirclePosition: OtPos.end,
  )) {
    ret = true;
  }

  foreachSyllable(buffer, (start, end) {
    // locl, ccmp, or inserted dotted-circles may have pushed a piece over
    // the limit again; final reordering needs to see the same pieces.
    recordSyllableCut(buffer, start, end);
    _initialReorderingSyllableIndic(plan, font, buffer, start, end);
  });

  return ret;
}

void _finalReorderingSyllableIndic(
  ShapePlan plan,
  Buffer buffer,
  int start,
  int end,
) {
  final indicPlan = plan.data! as _IndicShapePlan;
  final maskArray = indicPlan.maskArray;

  // This function relies heavily on halant glyphs. Lots of ligation and
  // possibly multiple substitutions happened prior to this phase, and that
  // might have messed up our properties. Recover from a particular case of
  // that where we're fairly sure that a class of I_Cat(H) is desired but
  // has been lost.
  //
  // We don't call load_virama_glyph(), since we know it's already loaded.
  final viramaGlyph = indicPlan.viramaGlyph;
  if (viramaGlyph != 0) {
    for (var i = start; i < end; i++) {
      if (buffer.cp[i] == viramaGlyph &&
          buffer.ligated(i) &&
          buffer.multiplied(i)) {
        // This will make sure that this glyph passes is_halant() test.
        _setCat(buffer, i, ICat.H);
        buffer.clearLigatedAndMultiplied(i);
      }
    }
  }

  // 4. Final reordering:
  //
  // After the localized forms and basic shaping forms GSUB features have
  // been applied (see below), the shaping engine performs some final glyph
  // reordering before applying all the remaining font features to the
  // entire syllable.

  var tryPref = maskArray[_indicPref] != 0;

  // Find base again
  int base;
  for (base = start; base < end; base++) {
    if (_pos(buffer, base) >= OtPos.baseC) {
      if (tryPref && base + 1 < end) {
        for (var i = base + 1; i < end; i++) {
          if ((buffer.mask[i] & maskArray[_indicPref]) != 0) {
            if (!(buffer.substituted(i) && buffer.ligatedAndDidntMultiply(i))) {
              // Ok, this was a 'pref' candidate but didn't form any.
              // Base is around here...
              base = i;
              while (base < end && _isHalant(buffer, base)) {
                base++;
              }
              if (base < end) _setPos(buffer, base, OtPos.baseC);

              tryPref = false;
            }
            break;
          }
        }
        if (base == end) break;
      }
      // For Malayalam, skip over unformed below- (but NOT post-) forms.
      if (buffer.script == _scriptMlym) {
        for (var i = base + 1; i < end; i++) {
          while (i < end && _isJoiner(buffer, i)) {
            i++;
          }
          if (i == end || !_isHalant(buffer, i)) break;
          i++; // Skip halant.
          while (i < end && _isJoiner(buffer, i)) {
            i++;
          }
          if (i < end &&
              _isConsonant(buffer, i) &&
              _pos(buffer, i) == OtPos.belowC) {
            base = i;
            _setPos(buffer, base, OtPos.baseC);
          }
        }
      }

      if (start < base && _pos(buffer, base) > OtPos.baseC) base--;
      break;
    }
  }
  if (base == end &&
      start < base &&
      _isOneOf(buffer, base - 1, flag(ICat.ZWJ))) {
    base--;
  }
  if (base < end) {
    while (start < base &&
        _isOneOf(buffer, base, flag(ICat.N) | flag(ICat.H))) {
      base--;
    }
  }

  //   o Reorder matras:
  //
  //     If a pre-base matra character had been reordered before applying
  //     basic features, the glyph can be moved closer to the main consonant
  //     based on whether half-forms had been formed. Actual position for the
  //     matra is defined as “after last standalone halant glyph, after
  //     initial matra position and before the main consonant”. If ZWJ or
  //     ZWNJ follow this halant, position is moved after it.
  //
  // IMPLEMENTATION NOTES:
  //
  // It looks like the last sentence is wrong. Testing, with Windows 7
  // Uniscribe and Devanagari shows that the behavior is best described as:
  //
  // "If ZWJ follows this halant, matra is NOT repositioned after this
  //  halant. If ZWNJ follows this halant, position is moved after it."
  //
  // Test case, with Adobe Devanagari or Nirmala UI:
  //
  //   U+091F,U+094D,U+200C,U+092F,U+093F
  //   (Matra moves to the middle, after ZWNJ.)
  //
  //   U+091F,U+094D,U+200D,U+092F,U+093F
  //   (Matra does NOT move, stays to the left.)
  //
  // https://github.com/harfbuzz/harfbuzz/issues/1070

  // Otherwise there can't be any pre-base matra characters.
  if (start + 1 < end && start < base) {
    // If we lost track of base, alas, position before last thingy.
    var newPos = base == end ? base - 2 : base - 1;

    // Malayalam / Tamil do not have "half" forms or explicit virama forms.
    // The glyphs formed by 'half' are Chillus or ligated explicit viramas.
    // We want to position matra after them.
    if (buffer.script != _scriptMlym && buffer.script != _scriptTaml) {
      search:
      while (true) {
        while (newPos > start &&
            !_isOneOf(
              buffer,
              newPos,
              flag(ICat.M) | flag(ICat.MPst) | flag(ICat.H),
            )) {
          newPos--;
        }

        // If we found no Halant we are done.
        // Otherwise only proceed if the Halant does
        // not belong to the Matra itself!
        if (_isHalant(buffer, newPos) && _pos(buffer, newPos) != OtPos.preM) {
          if (newPos + 1 < end) {
            // -> If ZWJ follows this halant, matra is NOT repositioned after
            // this halant.
            if (_cat(buffer, newPos + 1) == ICat.ZWJ) {
              // Keep searching.
              if (newPos > start) {
                newPos--;
                continue search;
              }
            }
            // -> If ZWNJ follows this halant, position is moved after it.
            //
            // IMPLEMENTATION NOTES:
            //
            // This is taken care of by the state-machine. A Halant,ZWNJ is a
            // terminating sequence for a consonant syllable; any pre-base
            // matras occurring after it will belong to the subsequent
            // syllable.
          }
        } else {
          newPos = start; // No move.
        }
        break;
      }
    }

    if (start < newPos && _pos(buffer, newPos) != OtPos.preM) {
      // Now go see if there's actually any matras...
      for (var i = newPos; i > start; i--) {
        if (_pos(buffer, i - 1) == OtPos.preM) {
          final oldPos = i - 1;
          // Shouldn't actually happen.
          if (oldPos < base && base <= newPos) base--;

          moveInfo(buffer, oldPos, newPos);

          // Note: this merge_clusters() is intentionally *after* the
          // reordering. Indic matra reordering is special and tricky...
          buffer.mergeClusters(newPos, end < base + 1 ? end : base + 1);

          newPos--;
        }
      }
    } else {
      for (var i = start; i < base; i++) {
        if (_pos(buffer, i) == OtPos.preM) {
          buffer.mergeClusters(i, end < base + 1 ? end : base + 1);
          break;
        }
      }
    }
  }

  //   o Reorder reph:
  //
  //     Reph’s original position is always at the beginning of the syllable,
  //     (i.e. it is not reordered at the character reordering stage).
  //     However, it will be reordered according to the basic-forms shaping
  //     results. Possible positions for reph, depending on the script, are;
  //     after main, before post-base consonant forms, and after post-base
  //     consonant forms.

  // Two cases:
  //
  // - If repha is encoded as a sequence of characters (Ra,H or Ra,H,ZWJ),
  //   then we should only move it if the sequence ligated to the repha form.
  //
  // - If repha is encoded separately and in the logical position, we should
  //   only move it if it did NOT ligate. If it ligated, it's probably the
  //   font trying to make it work without the reordering.
  if (start + 1 < end &&
      _pos(buffer, start) == OtPos.raToBecomeReph &&
      ((_cat(buffer, start) == ICat.Repha) !=
          buffer.ligatedAndDidntMultiply(start))) {
    final newRephPos = _findNewRephPos(indicPlan, buffer, start, end, base);

    // Move
    buffer.mergeClusters(start, newRephPos + 1);
    moveInfo(buffer, start, newRephPos);

    if (start < base && base <= newRephPos) base--;
  }

  //   o Reorder pre-base-reordering consonants:
  //
  //     If a pre-base-reordering consonant is found, reorder it according to
  //     the following rules:

  // Otherwise there can't be any pre-base-reordering Ra.
  if (tryPref && base + 1 < end) {
    for (var i = base + 1; i < end; i++) {
      if ((buffer.mask[i] & maskArray[_indicPref]) != 0) {
        //       1. Only reorder a glyph produced by substitution during
        //          application of the <pref> feature. (Note that a font may
        //          shape a Ra consonant with the feature generally but block
        //          it in certain contexts.)
        //
        // Note: We just check that something got substituted. We don't
        // check that the <pref> feature actually did it...
        //
        // Reorder pref only if it ligated.
        if (buffer.ligatedAndDidntMultiply(i)) {
          //       2. Try to find a target position the same way as for
          //          pre-base matra. If it is found, reorder pre-base
          //          consonant glyph.
          //
          //       3. If position is not found, reorder immediately before
          //          main consonant.

          var newPos = base;
          // Malayalam / Tamil do not have "half" forms or explicit virama
          // forms. The glyphs formed by 'half' are Chillus or ligated
          // explicit viramas. We want to position matra after them.
          if (buffer.script != _scriptMlym && buffer.script != _scriptTaml) {
            while (newPos > start &&
                !_isOneOf(
                  buffer,
                  newPos - 1,
                  flag(ICat.M) | flag(ICat.MPst) | flag(ICat.H),
                )) {
              newPos--;
            }
          }

          if (newPos > start && _isHalant(buffer, newPos - 1)) {
            // -> If ZWJ or ZWNJ follow this halant, position is moved after
            // it.
            if (newPos < end && _isJoiner(buffer, newPos)) newPos++;
          }

          {
            final oldPos = i;

            buffer.mergeClusters(newPos, oldPos + 1);
            moveInfo(buffer, oldPos, newPos);

            if (newPos <= base && base < oldPos) base++;
          }
        }

        break;
      }
    }
  }

  // Apply 'init' to the Left Matra if it's a word start.
  if (_pos(buffer, start) == OtPos.preM) {
    var previousCategory = Gc.spaceSeparator;
    if (start != 0) {
      previousCategory = buffer.generalCategory(start - 1);
    } else if (buffer.context0.isNotEmpty) {
      previousCategory = uf.generalCategory(buffer.context0[0]);
    }

    if ((flagUnsafe(previousCategory) &
            flagRange(Gc.format, Gc.nonSpacingMark)) ==
        0) {
      buffer.mask[start] |= maskArray[_indicInit];
    } else if (start != 0) {
      buffer.unsafeToBreak(start - 1, start + 1);
    }
  }
}

/// Steps 1-6 of reph reordering; returns the new reph position.
int _findNewRephPos(
  _IndicShapePlan indicPlan,
  Buffer buffer,
  int start,
  int end,
  int base,
) {
  final rephPos = indicPlan.config.rephPos;

  // Steps 2 and 5: target position is after the first explicit halant glyph
  // between the first post-reph consonant and last main consonant. If ZWJ
  // or ZWNJ are following this halant, position is moved after it.
  int? afterFirstHalant() {
    var newRephPos = start + 1;
    while (newRephPos < base && !_isHalant(buffer, newRephPos)) {
      newRephPos++;
    }
    if (newRephPos < base && _isHalant(buffer, newRephPos)) {
      // ->If ZWJ or ZWNJ are following this halant, position is moved after
      // it.
      if (newRephPos + 1 < base && _isJoiner(buffer, newRephPos + 1)) {
        newRephPos++;
      }
      return newRephPos;
    }
    return null;
  }

  //       1. If reph should be positioned after post-base consonant forms,
  //          proceed to step 5.
  if (rephPos != _rephPosAfterPost) {
    //       2. If the reph repositioning class is not after post-base: target
    //          position is after the first explicit halant glyph between the
    //          first post-reph consonant and last main consonant. If ZWJ or
    //          ZWNJ are following this halant, position is moved after it. If
    //          such position is found, this is the target position.
    //          Otherwise, proceed to the next step.
    //
    //          Note: in old-implementation fonts, where classifications were
    //          fixed in shaping engine, there was no case where reph position
    //          will be found on this step.
    final p2 = afterFirstHalant();
    if (p2 != null) return p2;

    //       3. If reph should be repositioned after the main consonant: find
    //          the first consonant not ligated with main, or find the first
    //          consonant that is not a potential pre-base-reordering Ra.
    if (rephPos == _rephPosAfterMain) {
      var newRephPos = base;
      while (newRephPos + 1 < end &&
          _pos(buffer, newRephPos + 1) <= OtPos.afterMain) {
        newRephPos++;
      }
      if (newRephPos < end) return newRephPos;
    }

    //       4. If reph should be positioned before post-base consonant, find
    //          first post-base classified consonant not ligated with main. If
    //          no consonant is found, the target position should be before
    //          the first matra, syllable modifier sign or vedic sign.
    //
    // This is our take on what step 4 is trying to say (and failing, BADLY).
    if (rephPos == _rephPosAfterSub) {
      var newRephPos = base;
      while (newRephPos + 1 < end &&
          (flagUnsafe(_pos(buffer, newRephPos + 1)) &
                  (flag(OtPos.postC) |
                      flag(OtPos.afterPost) |
                      flag(OtPos.smvd))) ==
              0) {
        newRephPos++;
      }
      if (newRephPos < end) return newRephPos;
    }
  }

  //       5. If no consonant is found in steps 3 or 4, move reph to a
  //          position immediately before the first post-base matra, syllable
  //          modifier sign or vedic sign that has a reordering class after
  //          the intended reph position. For example, if the reordering
  //          position for reph is post-main, it will skip above-base matras
  //          that also have a post-main position.
  {
    // Copied from step 2.
    final p5 = afterFirstHalant();
    if (p5 != null) return p5;
  }
  // See https://github.com/harfbuzz/harfbuzz/issues/2298#issuecomment-615318654

  //       6. Otherwise, reorder reph to the end of the syllable.
  {
    var newRephPos = end - 1;
    while (newRephPos > start && _pos(buffer, newRephPos) == OtPos.smvd) {
      newRephPos--;
    }

    // If the Reph is to be ending up after a Matra,Halant sequence, position
    // it before that Halant so it can interact with the Matra. However, if
    // it's a plain Consonant,Halant we shouldn't do that. Uniscribe doesn't
    // do this.
    // TEST: U+0930,U+094D,U+0915,U+094B,U+094D
    if (_isHalant(buffer, newRephPos)) {
      for (var i = base + 1; i < newRephPos; i++) {
        if ((flagUnsafe(_cat(buffer, i)) & (flag(ICat.M) | flag(ICat.MPst))) !=
            0) {
          // Ok, got it.
          newRephPos--;
        }
      }
    }

    return newRephPos;
  }
}

bool _finalReorderingIndic(ShapePlan plan, FontInstance font, Buffer buffer) {
  final count = buffer.len;
  if (count == 0) return false;

  foreachSyllable(buffer, (start, end) {
    _finalReorderingSyllableIndic(plan, buffer, start, end);
  });

  return false;
}

void _preprocessTextIndic(ShapePlan plan, Buffer buffer, FontInstance font) {
  preprocessTextVowelConstraints(plan, buffer, font);
}

(int, int)? _decomposeIndic(NormalizeContext c, int ab) {
  switch (ab) {
    // Don't decompose these.
    case 0x0931: // DEVANAGARI LETTER RRA
    // https://github.com/harfbuzz/harfbuzz/issues/779
    case 0x09DC: // BENGALI LETTER RRA
    case 0x09DD: // BENGALI LETTER RHA
    case 0x0B94: // TAMIL LETTER AU
      return null;
  }
  return NormalizeContext.decomposeUnicode(c, ab);
}

int? _composeIndic(NormalizeContext c, int a, int b) {
  // Avoid recomposing split matras.
  if (Gc.isMark(uf.generalCategory(a))) return null;

  // Composition-exclusion exceptions that we want to recompose.
  if (a == 0x09AF && b == 0x09BC) return 0x09DF;

  return NormalizeContext.composeUnicode(c, a, b);
}

/// `_hb_ot_shaper_indic`.
const Shaper indicShaperImpl = Shaper(
  name: 'indic',
  collectFeatures: _collectFeaturesIndic,
  overrideFeatures: _overrideFeaturesIndic,
  dataCreate: _dataCreateIndic,
  preprocessText: _preprocessTextIndic,
  decompose: _decomposeIndic,
  compose: _composeIndic,
  setupMasks: _setupMasksIndic,
  normalizationPreference: NormalizationMode.composedDiacriticsNoShortCircuit,
  zeroWidthMarks: ZeroWidthMarks.none,
  fallbackPosition: false,
);
