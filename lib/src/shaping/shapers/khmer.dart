// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-khmer.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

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

// Buffer var allocations.
int _cat(Buffer b, int i) => b.shaperByte2(i); // khmer_category()

/// `khmer_features`: (tag, flags).
final List<(int, int)> _khmerFeatures = [
  // Basic features. These features are applied all at once, before
  // reordering, constrained to the syllable.
  (tag4('pref'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('blwf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('abvf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('pstf'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  (tag4('cfar'), FeatureFlags.manualJoiners | FeatureFlags.perSyllable),
  // Other features. These features are applied all at once after clearing
  // syllables.
  (tag4('pres'), FeatureFlags.globalManualJoiners),
  (tag4('abvs'), FeatureFlags.globalManualJoiners),
  (tag4('blws'), FeatureFlags.globalManualJoiners),
  (tag4('psts'), FeatureFlags.globalManualJoiners),
];

// Must be in the same order as the khmer_features array.
const int _khmerPref = 0;
const int _khmerBlwf = 1;
const int _khmerAbvf = 2;
const int _khmerPstf = 3;
const int _khmerCfar = 4;
const int _khmerNumFeatures = 9;
const int _khmerBasicFeatures = 5;

final int _locl = tag4('locl');
final int _ccmp = tag4('ccmp');
final int _clig = tag4('clig');
final int _liga = tag4('liga');

void _setKhmerProperties(Buffer b, int i) {
  final type = indicGetCategories(b.cp[i]);
  b.setShaperByte2(i, type & 0xFF);
}

void _collectFeaturesKhmer(ShapePlanner planner) {
  final map = planner.map;

  // Do this before any lookups have been applied.
  map.addGsubPause(_setupSyllablesKhmer);
  map.addGsubPause(_reorderKhmer);

  // Testing suggests that Uniscribe does NOT pause between basic features.
  // Test with KhmerUI.ttf and the following three sequences:
  //
  //   U+1789,U+17BC
  //   U+1789,U+17D2,U+1789
  //   U+1789,U+17D2,U+1789,U+17BC
  //
  // https://github.com/harfbuzz/harfbuzz/issues/974
  map.enableFeature(_locl, FeatureFlags.perSyllable);
  map.enableFeature(_ccmp, FeatureFlags.perSyllable);

  var i = 0;
  for (; i < _khmerBasicFeatures; i++) {
    map.addFeature(_khmerFeatures[i].$1, _khmerFeatures[i].$2);
  }

  // https://github.com/harfbuzz/harfbuzz/issues/3531
  // Don't need syllables anymore, use stop to free buffer var.
  map.addGsubPause(clearSyllableVar);

  for (; i < _khmerNumFeatures; i++) {
    map.addFeature(_khmerFeatures[i].$1, _khmerFeatures[i].$2);
  }
}

void _overrideFeaturesKhmer(ShapePlanner planner) {
  final map = planner.map;

  // Khmer spec has 'clig' as part of required shaping features:
  // "Apply feature 'clig' to form ligatures that are desired for
  // typographical correctness.", hence in overrides...
  map.enableFeature(_clig);

  map.disableFeature(_liga);
}

/// `khmer_shape_plan_t`.
final class _KhmerShapePlan {
  _KhmerShapePlan(this.maskArray);
  final List<int> maskArray;
}

Object? _dataCreateKhmer(ShapePlan plan) => _KhmerShapePlan([
  for (final (tag, flags) in _khmerFeatures)
    (flags & FeatureFlags.global) != 0 ? 0 : plan.map.get1Mask(tag),
]);

void _setupMasksKhmer(ShapePlan plan, Buffer buffer, FontInstance font) {
  // We cannot setup masks here. We save information about characters and
  // setup masks later on in a pause-callback.
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    _setKhmerProperties(buffer, i);
  }
}

bool _setupSyllablesKhmer(ShapePlan plan, FontInstance font, Buffer buffer) {
  findSyllablesKhmer(buffer);
  foreachSyllable(buffer, (start, end) {
    recordSyllableCut(buffer, start, end);
    buffer.unsafeToBreak(start, end);
  });
  return false;
}

// Rules from:
// https://docs.microsoft.com/en-us/typography/script-development/devanagari

void _reorderConsonantSyllable(
  ShapePlan plan,
  Buffer buffer,
  int start,
  int end,
) {
  final maskArray = (plan.data! as _KhmerShapePlan).maskArray;

  // Setup masks.
  {
    // Post-base
    final mask =
        maskArray[_khmerBlwf] | maskArray[_khmerAbvf] | maskArray[_khmerPstf];
    for (var i = start + 1; i < end; i++) {
      buffer.mask[i] |= mask;
    }
  }

  var numCoengs = 0;
  for (var i = start + 1; i < end; i++) {
    // """
    // When a COENG + (Cons | IndV) combination are found (and subscript
    // count is less than two) the character combination is handled
    // according to the subscript type of the character following the COENG.
    //
    // ...
    //
    // Subscript Type 2 - The COENG + RO characters are reordered to
    // immediately before the base glyph. Then the COENG + RO characters are
    // assigned to have the 'pref' OpenType feature applied to them.
    // """
    if (_cat(buffer, i) == KCat.H && numCoengs < 2 && i + 1 < end) {
      numCoengs++;

      if (_cat(buffer, i + 1) == KCat.Ra) {
        for (var j = 0; j < 2; j++) {
          buffer.mask[i + j] |= maskArray[_khmerPref];
        }

        // Move the Coeng,Ro sequence to the start.
        buffer.mergeClusters(start, i + 2);
        moveInfo(buffer, i, start);
        moveInfo(buffer, i + 1, start + 1);

        // Mark the subsequent stuff with 'cfar'. Used in Khmer.
        // Read the feature spec.
        // This allows distinguishing the following cases with MS Khmer
        // fonts:
        // U+1784,U+17D2,U+179A,U+17D2,U+1782
        // U+1784,U+17D2,U+1782,U+17D2,U+179A
        if (maskArray[_khmerCfar] != 0) {
          for (var j = i + 2; j < end; j++) {
            buffer.mask[j] |= maskArray[_khmerCfar];
          }
        }

        numCoengs = 2; // Done.
      }
    }
    // Reorder left matra piece.
    else if (_cat(buffer, i) == KCat.VPre) {
      // Move to the start.
      buffer.mergeClusters(start, i + 1);
      moveInfo(buffer, i, start);
    }
  }
}

void _reorderSyllableKhmer(ShapePlan plan, Buffer buffer, int start, int end) {
  final syllableType = buffer.syllable(start) & 0x0F;
  switch (syllableType) {
    // We already inserted dotted-circles, so just call the
    // consonant_syllable.
    case KhmerSyllableType.brokenCluster:
    case KhmerSyllableType.consonantSyllable:
      _reorderConsonantSyllable(plan, buffer, start, end);
    case KhmerSyllableType.nonKhmerCluster:
      break;
  }
}

bool _reorderKhmer(ShapePlan plan, FontInstance font, Buffer buffer) {
  var ret = false;
  if (insertDottedCircles(
    font,
    buffer,
    KhmerSyllableType.brokenCluster,
    KCat.DOTTEDCIRCLE,
  )) {
    ret = true;
  }

  foreachSyllable(buffer, (start, end) {
    _reorderSyllableKhmer(plan, buffer, start, end);
  });

  return ret;
}

(int, int)? _decomposeKhmer(NormalizeContext c, int ab) {
  switch (ab) {
    // Decompose split matras that don't have Unicode decompositions.

    // Khmer
    case 0x17BE:
    case 0x17BF:
    case 0x17C0:
    case 0x17C4:
    case 0x17C5:
      return (0x17C1, ab);
  }
  return NormalizeContext.decomposeUnicode(c, ab);
}

int? _composeKhmer(NormalizeContext c, int a, int b) {
  // Avoid recomposing split matras.
  if (Gc.isMark(uf.generalCategory(a))) return null;

  return NormalizeContext.composeUnicode(c, a, b);
}

/// `_hb_ot_shaper_khmer`.
const Shaper khmerShaperImpl = Shaper(
  name: 'khmer',
  collectFeatures: _collectFeaturesKhmer,
  overrideFeatures: _overrideFeaturesKhmer,
  dataCreate: _dataCreateKhmer,
  decompose: _decomposeKhmer,
  compose: _composeKhmer,
  setupMasks: _setupMasksKhmer,
  normalizationPreference: NormalizationMode.composedDiacriticsNoShortCircuit,
  zeroWidthMarks: ZeroWidthMarks.none,
  fallbackPosition: false,
);
