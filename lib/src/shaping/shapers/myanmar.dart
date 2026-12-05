// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-myanmar.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../font_instance.dart';
import '../map.dart';
import '../ot_tag.dart';
import '../plan.dart';
import 'indic_common.dart';
import 'shaper.dart';
import 'syllabic.dart';

// Buffer var allocations.
int _cat(Buffer b, int i) => b.shaperByte2(i); // myanmar_category()
int _pos(Buffer b, int i) => b.shaperByte3(i); // myanmar_position()
void _setPos(Buffer b, int i, int v) => b.setShaperByte3(i, v);

/// `myanmar_basic_features`: applied in order, one at a time, after
/// reordering, constrained to the syllable.
final List<int> _myanmarBasicFeatures = [
  tag4('rphf'), tag4('pref'), tag4('blwf'), tag4('pstf'), //
];

/// `myanmar_other_features`: applied all at once, after clearing syllables.
final List<int> _myanmarOtherFeatures = [
  tag4('pres'), tag4('abvs'), tag4('blws'), tag4('psts'), //
];

final int _locl = tag4('locl');
final int _ccmp = tag4('ccmp');

void _setMyanmarProperties(Buffer b, int i) {
  final type = indicGetCategories(b.cp[i]);
  b.setShaperByte2(i, type & 0xFF);
}

bool _isOneOfMyanmar(Buffer b, int i, int flags) {
  // If it ligated, all bets are off.
  if (b.ligated(i)) return false;
  return (flagUnsafe(_cat(b, i)) & flags) != 0;
}

// We treat Vowels and placeholders as if they were consonants. This is safe
// because Vowels cannot happen in a consonant syllable. The plus side however
// is, we can call the consonant syllable logic from the vowel syllable
// function and get it all right!
final int _consonantFlagsMyanmar =
    flag(MCat.C) |
    flag(MCat.CS) |
    flag(MCat.Ra) |
    // flag(MCat.CM) |
    flag(MCat.IV) |
    flag(MCat.GB) |
    flag(MCat.DOTTEDCIRCLE);

bool _isConsonantMyanmar(Buffer b, int i) =>
    _isOneOfMyanmar(b, i, _consonantFlagsMyanmar);

void _collectFeaturesMyanmar(ShapePlanner planner) {
  final map = planner.map;

  // Do this before any lookups have been applied.
  map.addGsubPause(_setupSyllablesMyanmar);

  map.enableFeature(_locl, FeatureFlags.perSyllable);
  // The Indic specs do not require ccmp, but we apply it here since if
  // there is a use of it, it's typically at the beginning.
  map.enableFeature(_ccmp, FeatureFlags.perSyllable);

  map.addGsubPause(_reorderMyanmar);

  for (final f in _myanmarBasicFeatures) {
    map.enableFeature(f, FeatureFlags.manualZwj | FeatureFlags.perSyllable);
    map.addGsubPause(null);
  }
  // Don't need syllables anymore, use stop to free buffer var.
  map.addGsubPause(clearSyllableVar);

  for (final f in _myanmarOtherFeatures) {
    map.enableFeature(f, FeatureFlags.manualZwj);
  }
}

void _setupMasksMyanmar(ShapePlan plan, Buffer buffer, FontInstance font) {
  // No masks, we just save information about characters.
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    _setMyanmarProperties(buffer, i);
  }
}

bool _setupSyllablesMyanmar(ShapePlan plan, FontInstance font, Buffer buffer) {
  findSyllablesMyanmar(buffer);
  foreachSyllable(buffer, (start, end) {
    recordSyllableCut(buffer, start, end);
    buffer.unsafeToBreak(start, end);
  });
  return false;
}

int _compareMyanmarOrder(Buffer b, int pa, int pb) => _pos(b, pa) - _pos(b, pb);

// Rules from:
// https://docs.microsoft.com/en-us/typography/script-development/myanmar

void _initialReorderingConsonantSyllable(Buffer buffer, int start, int end) {
  var base = end;
  var hasReph = false;

  {
    var limit = start;
    if (start + 3 <= end &&
        _cat(buffer, start) == MCat.Ra &&
        _cat(buffer, start + 1) == MCat.As &&
        _cat(buffer, start + 2) == MCat.H) {
      limit += 3;
      base = start;
      hasReph = true;
    }

    {
      if (!hasReph) base = limit;

      for (var i = limit; i < end; i++) {
        if (_isConsonantMyanmar(buffer, i)) {
          base = i;
          break;
        }
      }
    }
  }

  // Reorder!
  {
    var i = start;
    for (; i < start + (hasReph ? 3 : 0); i++) {
      _setPos(buffer, i, OtPos.afterMain);
    }
    for (; i < base; i++) {
      _setPos(buffer, i, OtPos.preC);
    }
    if (i < end) {
      _setPos(buffer, i, OtPos.baseC);
      i++;
    }
    var pos = OtPos.afterMain;
    // The following loop may be ugly, but it implements all of Myanmar
    // reordering!
    for (; i < end; i++) {
      final cat = _cat(buffer, i);
      if (cat == MCat.MR) {
        // Pre-base reordering
        _setPos(buffer, i, OtPos.preC);
        continue;
      }
      if (cat == MCat.VPre) {
        // Left matra
        _setPos(buffer, i, OtPos.preM);
        continue;
      }
      if (cat == MCat.VS) {
        _setPos(buffer, i, _pos(buffer, i - 1));
        continue;
      }

      if (pos == OtPos.afterMain && cat == MCat.VBlw) {
        pos = OtPos.belowC;
        _setPos(buffer, i, pos);
        continue;
      }

      if (pos == OtPos.belowC && cat == MCat.A) {
        _setPos(buffer, i, OtPos.beforeSub);
        continue;
      }
      if (pos == OtPos.belowC && cat == MCat.VBlw) {
        _setPos(buffer, i, pos);
        continue;
      }
      if (pos == OtPos.belowC && cat != MCat.A) {
        pos = OtPos.afterSub;
        _setPos(buffer, i, pos);
        continue;
      }
      _setPos(buffer, i, pos);
    }
  }

  // Sit tight, rock 'n roll!
  buffer.sort(start, end, (a, b) => _compareMyanmarOrder(buffer, a, b));

  // Flip left-matra sequence.
  var firstLeftMatra = end;
  var lastLeftMatra = end;
  for (var i = start; i < end; i++) {
    if (_pos(buffer, i) == OtPos.preM) {
      if (firstLeftMatra == end) firstLeftMatra = i;
      lastLeftMatra = i;
    }
  }
  // https://github.com/harfbuzz/harfbuzz/issues/3863
  if (firstLeftMatra < lastLeftMatra) {
    // No need to merge clusters, done already?
    buffer.reverseRange(firstLeftMatra, lastLeftMatra + 1);
    // Reverse back VS, etc.
    var i = firstLeftMatra;
    for (var j = i; j <= lastLeftMatra; j++) {
      if (_cat(buffer, j) == MCat.VPre) {
        buffer.reverseRange(i, j + 1);
        i = j + 1;
      }
    }
  }
}

void _reorderSyllableMyanmar(
  ShapePlan plan,
  Buffer buffer,
  int start,
  int end,
) {
  final syllableType = buffer.syllable(start) & 0x0F;
  switch (syllableType) {
    // We already inserted dotted-circles, so just call the
    // consonant_syllable.
    case MyanmarSyllableType.brokenCluster:
    case MyanmarSyllableType.consonantSyllable:
      _initialReorderingConsonantSyllable(buffer, start, end);
    case MyanmarSyllableType.nonMyanmarCluster:
      break;
  }
}

bool _reorderMyanmar(ShapePlan plan, FontInstance font, Buffer buffer) {
  var ret = false;
  if (insertDottedCircles(
    font,
    buffer,
    MyanmarSyllableType.brokenCluster,
    MCat.DOTTEDCIRCLE,
  )) {
    ret = true;
  }

  foreachSyllable(buffer, (start, end) {
    _reorderSyllableMyanmar(plan, buffer, start, end);
  });

  return ret;
}

/// `_hb_ot_shaper_myanmar`.
const Shaper myanmarShaperImpl = Shaper(
  name: 'myanmar',
  collectFeatures: _collectFeaturesMyanmar,
  setupMasks: _setupMasksMyanmar,
  normalizationPreference: NormalizationMode.composedDiacriticsNoShortCircuit,
  zeroWidthMarks: ZeroWidthMarks.byGdefEarly,
  fallbackPosition: false,
);

/// `_hb_ot_shaper_myanmar_zawgyi`: ugly Zawgyi encoding; disables all auto
/// processing. https://github.com/harfbuzz/harfbuzz/issues/1162
const Shaper myanmarZawgyiShaperImpl = Shaper(
  name: 'myanmar_zawgyi',
  normalizationPreference: NormalizationMode.none,
  zeroWidthMarks: ZeroWidthMarks.none,
  fallbackPosition: false,
);
