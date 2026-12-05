// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-arabic.cc, hb-ot-shaper-arabic.hh, hb-ot-shaper-arabic-joining-list.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// The Arabic shaper (`_hb_ot_shaper_arabic`): cursive joining for Arabic,
/// Syriac and the other joining scripts, presentation-form fallback
/// shaping, `stch` stretching and modifier-combining-mark reordering.
///
/// The joining state machine and mask setup are public ([ArabicShapePlan],
/// [arabicDataCreate], [setupMasksArabicPlan], [hasArabicJoining]) because
/// the Universal Shaping Engine reuses them for joining scripts, exactly as
/// HarfBuzz's USE shaper calls `data_create_arabic` and
/// `setup_masks_arabic_plan`.
library;

import 'dart:typed_data';

import '../buffer.dart';
import '../font_instance.dart';
import '../map.dart';
import '../ot_tag.dart';
import '../plan.dart';
import '../types.dart';
import '../unicode_funcs.dart' as uni;
import 'arabic_fallback.dart';
import 'arabic_table.dart';
import 'shaper.dart';

// Joining types (`hb_arabic_joining_type_t`).
const int _jtU = 0;
const int _jtR = 2;
const int _jtT = 6;
const int _jtX = 7;

/// `HB_ARABIC_GENERAL_CATEGORY_IS_WORD`.
const int _wordCategories =
    (1 << Gc.unassigned) |
    (1 << Gc.privateUse) |
    (1 << Gc.modifierLetter) |
    (1 << Gc.otherLetter) |
    (1 << Gc.spacingMark) |
    (1 << Gc.enclosingMark) |
    (1 << Gc.nonSpacingMark) |
    (1 << Gc.decimalNumber) |
    (1 << Gc.letterNumber) |
    (1 << Gc.otherNumber) |
    (1 << Gc.currencySymbol) |
    (1 << Gc.modifierSymbol) |
    (1 << Gc.mathSymbol) |
    (1 << Gc.otherSymbol);

/// `get_joining_type`.
int _joiningType(int u, int genCat) {
  final jType = arabicJoiningTypeRaw(u);
  if (jType != _jtX) return jType;
  const tCategories =
      (1 << Gc.nonSpacingMark) | (1 << Gc.enclosingMark) | (1 << Gc.format);
  return ((1 << genCat) & tCategories) != 0 ? _jtT : _jtU;
}

/// `FEATURE_IS_SYRIAC`: `fin2`, `fin3`, `med2`.
bool _featureIsSyriac(int tag) {
  final c = tag & 0xFF;
  return c >= 0x32 /* '2' */ && c <= 0x33 /* '3' */;
}

final List<int> _arabicFeatures = [
  for (final t in ['isol', 'fina', 'fin2', 'fin3', 'medi', 'med2', 'init'])
    tag4(t),
];

// Arabic shaping actions (`arabic_action_t`), same order as the feature
// array.
const int _isol = 0;
const int _fina = 1;
const int _fin2 = 2;
const int _fin3 = 3;
const int _medi = 4;
const int _med2 = 5;
const int _init = 6;
const int _none = 7;
const int _numFeatures = _none;
// The same byte is abused for stretching.
const int _stchFixed = 8;
const int _stchRepeating = 9;

/// `arabic_state_table`: `[state][joiningType]` = (prevAction, currAction,
/// nextState), flattened. Columns are U, L, R, D, ALAPH, DALATH RISH.
const List<int> _stateTable = [
  // State 0: prev was U, not willing to join.
  _none, _none, 0, _none, _isol, 2, _none, _isol, 1, //
  _none, _isol, 2, _none, _isol, 1, _none, _isol, 6,
  // State 1: prev was R or ISOL/ALAPH, not willing to join.
  _none, _none, 0, _none, _isol, 2, _none, _isol, 1, //
  _none, _isol, 2, _none, _fin2, 5, _none, _isol, 6,
  // State 2: prev was D/L in ISOL form, willing to join.
  _none, _none, 0, _none, _isol, 2, _init, _fina, 1, //
  _init, _fina, 3, _init, _fina, 4, _init, _fina, 6,
  // State 3: prev was D in FINA form, willing to join.
  _none, _none, 0, _none, _isol, 2, _medi, _fina, 1, //
  _medi, _fina, 3, _medi, _fina, 4, _medi, _fina, 6,
  // State 4: prev was FINA ALAPH, not willing to join.
  _none, _none, 0, _none, _isol, 2, _med2, _isol, 1, //
  _med2, _isol, 2, _med2, _fin2, 5, _med2, _isol, 6,
  // State 5: prev was FIN2/FIN3 ALAPH, not willing to join.
  _none, _none, 0, _none, _isol, 2, _isol, _isol, 1, //
  _isol, _isol, 2, _isol, _fin2, 5, _isol, _isol, 6,
  // State 6: prev was DALATH/RISH, not willing to join.
  _none, _none, 0, _none, _isol, 2, _none, _isol, 1, //
  _none, _isol, 2, _none, _fin3, 5, _none, _isol, 6,
];

const int _numStateMachineCols = 6;

/// Index of the `(prevAction, currAction, nextState)` entry.
int _entry(int state, int type) => (state * _numStateMachineCols + type) * 3;

/// `HB_BUFFER_SCRATCH_FLAG_ARABIC_HAS_STCH`.
const int _scratchFlagHasStch = ScratchFlags.shaper0;

final int _arab = tag4('Arab');
final int _mong = tag4('Mong');

final Set<int> _joiningScripts = {
  for (final s
      in 'Adlm Arab Chrs Rohg Mand Mani Mong Nkoo Ougr Phag Phlp '
              'Sogd Syrc'
          .split(' '))
    tag4(s),
};

/// `has_arabic_joining`: whether ISO 15924 [script] (as a tag) has joining
/// data in HarfBuzz's Arabic table. The USE shaper sets up Arabic joining
/// for these scripts.
bool hasArabicJoining(int script) => _joiningScripts.contains(script);

// The arabic shaping action lives in HB's `ot_shaper_var_u8_auxiliary`.
int _action(Buffer b, int i) => b.shaperByte3(i);
void _setAction(Buffer b, int i, int v) => b.setShaperByte3(i, v);

bool _recordStch(ShapePlan plan, FontInstance font, Buffer buffer) {
  final arabicPlan = plan.data! as ArabicShapePlan;
  if (!arabicPlan.hasStch) return false;

  // 'stch' feature was just applied. Look for anything that multiplied,
  // and record it for stch treatment later. Note that rtlm, frac, etc are
  // applied before stch, but we assume that they didn't result in anything
  // multiplying into 5 pieces, so it's safe-ish...
  for (var i = 0; i < buffer.len; i++) {
    if (buffer.multiplied(i)) {
      final comp = buffer.ligComp(i);
      _setAction(buffer, i, comp % 2 != 0 ? _stchRepeating : _stchFixed);
      buffer.scratchFlags |= _scratchFlagHasStch;
    }
  }
  return false;
}

bool _deallocateBufferVar(ShapePlan plan, FontInstance font, Buffer buffer) =>
    false;

bool _arabicFallbackShape(ShapePlan plan, FontInstance font, Buffer buffer) {
  final arabicPlan = plan.data! as ArabicShapePlan;
  if (!arabicPlan.doFallback) return false;
  final fallbackPlan = arabicPlan.fallbackPlan ??= ArabicFallbackPlan.create(
    plan,
    font,
  );
  fallbackPlan.shape(font, buffer);
  return true;
}

/// `collect_features_arabic`.
void _collectFeaturesArabic(ShapePlanner planner) {
  final map = planner.map;

  // We apply features according to the Arabic spec, with pauses in between
  // most.
  //
  // The pause between init/medi/... and rlig is required. See eg:
  // https://bugzilla.mozilla.org/show_bug.cgi?id=644184
  //
  // The pauses between init/medi/... themselves are not necessarily needed
  // as only one of those features is applied to any character. The only
  // difference it makes is when fonts have contextual substitutions. We now
  // follow the order of the spec, which makes for better experience if
  // that's what Uniscribe is doing.
  //
  // At least for Arabic, looks like Uniscribe has a pause between rlig and
  // calt. Otherwise the IranNastaliq's ALLAH ligature won't work. However,
  // testing shows that rlig and calt are applied together for Mongolian in
  // Uniscribe. As such, we only add a pause for Arabic, not other scripts.

  map.enableFeature(tag4('stch'));
  map.addGsubPause(_recordStch);

  map.enableFeature(tag4('ccmp'), FeatureFlags.manualZwj);
  map.enableFeature(tag4('locl'), FeatureFlags.manualZwj);

  map.addGsubPause(null);

  for (var i = 0; i < _numFeatures; i++) {
    final hasFallback =
        planner.script == _arab && !_featureIsSyriac(_arabicFeatures[i]);
    map.addFeature(
      _arabicFeatures[i],
      FeatureFlags.manualZwj |
          (hasFallback ? FeatureFlags.hasFallback : FeatureFlags.none),
    );
    map.addGsubPause(null);
  }
  map.addGsubPause(_deallocateBufferVar);

  // Normally, Unicode says a ZWNJ means "don't ligate". In Arabic script
  // however, it says a ZWJ should also mean "don't ligate". So we run the
  // main ligating features as MANUAL_ZWJ.

  map.enableFeature(
    tag4('rlig'),
    FeatureFlags.manualZwj | FeatureFlags.hasFallback,
  );

  if (planner.script == _arab) map.addGsubPause(_arabicFallbackShape);

  map.enableFeature(tag4('calt'), FeatureFlags.manualZwj);
  // https://github.com/harfbuzz/harfbuzz/issues/1573
  if (!map.hasFeature(tag4('rclt'))) map.addGsubPause(null);

  map.enableFeature(tag4('liga'), FeatureFlags.manualZwj);
  map.enableFeature(tag4('clig'), FeatureFlags.manualZwj);

  // The spec includes 'cswh'. Earlier versions of Windows used to enable
  // this by default, but testing suggests that Windows 8 and later do not
  // enable it by default, and spec now says 'Off by default'. We disabled
  // this in ae23c24c32. Note that IranNastaliq uses this feature
  // extensively to fixup broken glyph sequences. Oh well...
  // Test case: U+0643,U+0640,U+0631.
  map.enableFeature(tag4('mset'), FeatureFlags.manualZwj);
}

/// Per-plan Arabic data (`arabic_shape_plan_t`), created by
/// [arabicDataCreate].
final class ArabicShapePlan {
  ArabicShapePlan._(this.maskArray, this.doFallback, this.hasStch);

  /// The `isol`, `fina`, `fin2`, `fin3`, `medi`, `med2`, `init` masks, plus
  /// a trailing 0 for "no action".
  final Uint32List maskArray;

  /// Whether to synthesize presentation-form lookups (Arabic script, and
  /// the font has none of the non-Syriac joining features).
  final bool doFallback;

  /// Whether the plan has an `stch` feature.
  final bool hasStch;

  /// The lazily built fallback plan.
  ArabicFallbackPlan? fallbackPlan;
}

/// `data_create_arabic`: the Arabic per-plan data for [plan]. The USE
/// shaper calls this for scripts with [hasArabicJoining].
ArabicShapePlan arabicDataCreate(ShapePlan plan) {
  var doFallback = plan.script == _arab;
  final hasStch = plan.map.get1Mask(tag4('stch')) != 0;
  final masks = Uint32List(_numFeatures + 1);
  for (var i = 0; i < _numFeatures; i++) {
    masks[i] = plan.map.get1Mask(_arabicFeatures[i]);
    doFallback =
        doFallback &&
        (_featureIsSyriac(_arabicFeatures[i]) ||
            plan.map.needsFallback(_arabicFeatures[i]));
  }
  return ArabicShapePlan._(masks, doFallback, hasStch);
}

/// `arabic_joining`: runs the joining state machine, storing each glyph's
/// shaping action in [Buffer.shaperByte3].
void _arabicJoining(Buffer buffer) {
  final count = buffer.len;
  var prev = -1, state = 0;

  // Check pre-context.
  for (final u in buffer.context0) {
    final thisType = _joiningType(u, uni.generalCategory(u));
    if (thisType == _jtT) continue;
    state = _stateTable[_entry(state, thisType) + 2];
    break;
  }

  for (var i = 0; i < count; i++) {
    final thisType = _joiningType(buffer.cp[i], buffer.generalCategory(i));

    if (thisType == _jtT) {
      _setAction(buffer, i, _none);
      continue;
    }

    final e = _entry(state, thisType);
    final prevAction = _stateTable[e];

    if (prevAction != _none && prev != -1) {
      _setAction(buffer, prev, prevAction);
      buffer.safeToInsertTatweel(prev, i + 1);
    } else {
      if (prev == -1) {
        if (thisType >= _jtR) buffer.unsafeToConcatFromOutbuffer(0, i + 1);
      } else {
        if (thisType >= _jtR ||
            (2 <= state &&
                state <= 5) /* States that have a possible prev_action. */ ) {
          buffer.unsafeToConcat(prev, i + 1);
        }
      }
    }

    _setAction(buffer, i, _stateTable[e + 1]);

    prev = i;
    state = _stateTable[e + 2];
  }

  for (final u in buffer.context1) {
    final thisType = _joiningType(u, uni.generalCategory(u));
    if (thisType == _jtT) continue;

    final prevAction = _stateTable[_entry(state, thisType)];
    if (prevAction != _none && prev != -1) {
      _setAction(buffer, prev, prevAction);
      buffer.safeToInsertTatweel(prev, buffer.len);
    } else if (2 <= state &&
        state <= 5 /* States that have a possible prev_action. */ ) {
      // HarfBuzz would pass prev == UINT_MAX here when only the pre-context
      // joins; that reads out of bounds, so skip it.
      if (prev != -1) buffer.unsafeToConcat(prev, buffer.len);
    }
    break;
  }
}

/// Copies the shaping action from the base to Mongolian free variation
/// selectors.
void _mongolianVariationSelectors(Buffer buffer) {
  for (var i = 1; i < buffer.len; i++) {
    final u = buffer.cp[i];
    if ((u >= 0x180B && u <= 0x180D) || u == 0x180F) {
      _setAction(buffer, i, _action(buffer, i - 1));
    }
  }
}

/// `setup_masks_arabic_plan`: runs Arabic joining over [buffer] (whose
/// glyphs must still be Unicode code points) and ORs each glyph's
/// `isol`/`fina`/`fin2`/`fin3`/`medi`/`med2`/`init` mask from
/// [arabicPlan] into its mask. [script] is the ISO 15924 tag of the run;
/// for Mongolian, free variation selectors inherit their base's form.
///
/// Uses [Buffer.shaperByte3] (HB `ot_shaper_var_u8_auxiliary`) for the
/// per-glyph shaping action.
void setupMasksArabicPlan(
  ArabicShapePlan arabicPlan,
  Buffer buffer,
  int script,
) {
  _arabicJoining(buffer);
  if (script == _mong) _mongolianVariationSelectors(buffer);

  final masks = arabicPlan.maskArray;
  for (var i = 0; i < buffer.len; i++) {
    buffer.mask[i] |= masks[_action(buffer, i)];
  }
}

void _setupMasksArabic(ShapePlan plan, Buffer buffer, FontInstance font) {
  setupMasksArabicPlan(plan.data! as ArabicShapePlan, buffer, plan.script);
}

bool _isStch(Buffer buffer, int i) {
  final a = _action(buffer, i);
  return a >= _stchFixed && a <= _stchRepeating;
}

int _clampPos(int v) =>
    v > 0x7FFFFFFF ? 0x7FFFFFFF : (v < -0x80000000 ? -0x80000000 : v);

void _copyInfoPos(Buffer b, int to, int from) {
  b.cp[to] = b.cp[from];
  b.mask[to] = b.mask[from];
  b.cluster[to] = b.cluster[from];
  b.var1[to] = b.var1[from];
  b.var2[to] = b.var2[from];
  b.xAdvance[to] = b.xAdvance[from];
  b.yAdvance[to] = b.yAdvance[from];
  b.xOffset[to] = b.xOffset[from];
  b.yOffset[to] = b.yOffset[from];
  b.posVar[to] = b.posVar[from];
}

/// Stretch feature: "stch". See example here:
/// https://docs.microsoft.com/en-us/typography/script-development/syriac
/// We implement this in a generic way, such that the Arabic subtending
/// marks can use it as well.
void _applyStch(ShapePlan plan, Buffer buffer, FontInstance font) {
  if ((buffer.scratchFlags & _scratchFlagHasStch) == 0) return;

  final rtl = buffer.direction == Direction.rtl;

  if (!rtl) buffer.reverse();

  // We do a two pass implementation: First pass calculates the exact number
  // of extra glyphs we need, We then enlarge buffer to have that much room,
  // Second pass applies the stretch, copying things to the end of buffer.
  //
  // Cache glyph advances in the position scratch field during the first
  // pass, for re-use these during the second pass.

  final sign = font.xScale < 0 ? -1 : 1;
  var extraGlyphsNeeded = 0; // Set during measure, used during cut.
  const measure = 0, cut = 1;
  const stchMaxGlyphs = 256;

  for (var step = measure; step <= cut; step++) {
    final count = buffer.len;
    final newLen = count + extraGlyphsNeeded; // write head during cut
    var j = newLen;
    for (var i = count; i > 0; i--) {
      if (!_isStch(buffer, i - 1)) {
        if (step == cut) {
          --j;
          _copyInfoPos(buffer, j, i - 1);
        }
        continue;
      }

      // Yay, justification!

      var wTotal = 0; // Total to be filled
      var wFixed = 0; // Sum of fixed tiles
      var wRepeating = 0; // Sum of repeating tiles
      var nFixed = 0;
      var nRepeating = 0;

      final end = i;
      while (i > 0 && _isStch(buffer, i - 1)) {
        i--;
        if (step == measure) buffer.posVar[i] = font.hAdvance(buffer.cp[i]);
        final width = buffer.posVar[i];
        if (_action(buffer, i) == _stchFixed) {
          wFixed = satAdd(wFixed, width);
          nFixed++;
        } else {
          wRepeating = satAdd(wRepeating, width);
          nRepeating++;
        }
      }
      final start = i;
      var context = i;
      while (context > 0 &&
          !_isStch(buffer, context - 1) &&
          (buffer.isDefaultIgnorable(context - 1) ||
              ((1 << buffer.generalCategory(context - 1)) & _wordCategories) !=
                  0)) {
        context--;
        wTotal = satAdd(wTotal, buffer.xAdvance[context]);
      }
      i++; // Don't touch i again.

      // Number of additional times to repeat each repeating tile.
      var nCopies = 0;

      var wRemainingSigned = wTotal - wFixed;
      var wRepeatingSigned = wRepeating;
      if (sign < 0) {
        wRemainingSigned = -wRemainingSigned;
        wRepeatingSigned = -wRepeatingSigned;
      }
      var wRemaining = satSub(wTotal, wFixed);
      if (wRemainingSigned > wRepeatingSigned && wRepeatingSigned > 0) {
        nCopies = wRemainingSigned ~/ wRepeatingSigned - 1;
      }

      // See if we can improve the fit by adding an extra repeat and
      // squeezing them together a bit.
      var extraRepeatOverlap = 0;
      final shortfall = wRemainingSigned - wRepeatingSigned * (nCopies + 1);
      if (shortfall <= 0) wRemaining = _clampPos(-shortfall * sign);
      if (shortfall > 0 && nRepeating > 0) {
        ++nCopies;
        final excess = (nCopies + 1) * wRepeatingSigned - wRemainingSigned;
        if (excess > 0) {
          extraRepeatOverlap = _clampPos(excess ~/ (nCopies * nRepeating));
          wRemaining = 0;
        }
      }

      var maxCopies = 0;
      if (nRepeating > 0) {
        final baseGlyphs = nFixed + nRepeating;
        if (baseGlyphs < stchMaxGlyphs) {
          maxCopies = (stchMaxGlyphs - baseGlyphs) ~/ nRepeating;
        }
      }
      if (nCopies > maxCopies) nCopies = maxCopies;

      if (step == measure) {
        extraGlyphsNeeded += nCopies * nRepeating;
      } else {
        buffer.unsafeToBreak(context, end);
        var xOffset = wRemaining ~/ 2;
        if (!rtl) xOffset = -xOffset;
        for (var k = end; k > start; k--) {
          final width = buffer.posVar[k - 1];

          var repeat = 1;
          if (_action(buffer, k - 1) == _stchRepeating) repeat += nCopies;

          buffer.xAdvance[k - 1] = 0;
          for (var n = 0; n < repeat; n++) {
            if (rtl) {
              xOffset = satSub(xOffset, width);
              if (n > 0) xOffset = satAdd(xOffset, extraRepeatOverlap);
            }
            buffer.xOffset[k - 1] = xOffset;
            // Append copy.
            --j;
            _copyInfoPos(buffer, j, k - 1);

            if (!rtl) {
              xOffset = satAdd(xOffset, width);
              if (n > 0) xOffset = satSub(xOffset, extraRepeatOverlap);
            }
          }
        }
      }
    }

    if (step == measure) {
      if (!buffer.ensure(count + extraGlyphsNeeded)) break;
    } else {
      assert(j == 0);
      buffer.len = newLen;
    }
  }

  if (!rtl) buffer.reverse();
}

void _postprocessGlyphsArabic(
  ShapePlan plan,
  Buffer buffer,
  FontInstance font,
) {
  _applyStch(plan, buffer, font);
}

/// Modifier combining marks (https://www.unicode.org/reports/tr53/).
const Set<int> _modifierCombiningMarks = {
  0x0654, // ARABIC HAMZA ABOVE
  0x0655, // ARABIC HAMZA BELOW
  0x0658, // ARABIC MARK NOON GHUNNA
  0x06DC, // ARABIC SMALL HIGH SEEN
  0x06E3, // ARABIC SMALL LOW SEEN
  0x06E7, // ARABIC SMALL HIGH YEH
  0x06E8, // ARABIC SMALL HIGH NOON
  0x08CA, // ARABIC SMALL HIGH FARSI YEH
  0x08CB, // ARABIC SMALL HIGH YEH BARREE WITH TWO DOTS BELOW
  0x08CD, // ARABIC SMALL HIGH ZAH
  0x08CE, // ARABIC LARGE ROUND DOT ABOVE
  0x08CF, // ARABIC LARGE ROUND DOT BELOW
  0x08D3, // ARABIC SMALL LOW WAW
  0x08F3, // ARABIC SMALL HIGH WAW
};

// HB_MODIFIED_COMBINING_CLASS_CCC22 / CCC26.
const int _ccc22 = 25;
const int _ccc26 = 26;

/// `reorder_marks_arabic`: moves modifier combining marks of class 220 and
/// 230 to the start of the mark run.
void _reorderMarksArabic(ShapePlan plan, Buffer buffer, int start, int end) {
  var i = start;
  for (var cc = 220; cc <= 230; cc += 10) {
    while (i < end && buffer.modifiedCombiningClass(i) < cc) {
      i++;
    }

    if (i == end) break;

    if (buffer.modifiedCombiningClass(i) > cc) continue;

    var j = i;
    while (j < end &&
        buffer.modifiedCombiningClass(j) == cc &&
        _modifierCombiningMarks.contains(buffer.cp[j])) {
      j++;
    }

    if (i == j) continue;

    // Shift it!
    buffer.mergeClusters(start, j);
    final n = j - i;
    final tCp = Uint32List.sublistView(buffer.cp, i, j).sublist(0);
    final tMask = Uint32List.sublistView(buffer.mask, i, j).sublist(0);
    final tCluster = Uint32List.sublistView(buffer.cluster, i, j).sublist(0);
    final tVar1 = Uint32List.sublistView(buffer.var1, i, j).sublist(0);
    final tVar2 = Uint32List.sublistView(buffer.var2, i, j).sublist(0);
    buffer.cp.setRange(start + n, j, buffer.cp, start);
    buffer.mask.setRange(start + n, j, buffer.mask, start);
    buffer.cluster.setRange(start + n, j, buffer.cluster, start);
    buffer.var1.setRange(start + n, j, buffer.var1, start);
    buffer.var2.setRange(start + n, j, buffer.var2, start);
    buffer.cp.setRange(start, start + n, tCp);
    buffer.mask.setRange(start, start + n, tMask);
    buffer.cluster.setRange(start, start + n, tCluster);
    buffer.var1.setRange(start, start + n, tVar1);
    buffer.var2.setRange(start, start + n, tVar2);

    // Renumber CC such that the reordered sequence is still sorted. 22 and
    // 26 are chosen because they are smaller than all Arabic categories,
    // and are folded back to 220/230 respectively during fallback mark
    // positioning.
    //
    // We do this because the CGJ-handling logic in the normalizer relies on
    // mark sequences having an increasing order even after this reordering.
    // https://github.com/harfbuzz/harfbuzz/issues/554
    // This, however, does break some obscure sequences, where the
    // normalizer might compose a sequence that it should not. For example,
    // in the sequence ALEF, HAMZAH, MADDAH, we should NOT try to compose
    // ALEF+MADDAH, but with this renumbering, we will.
    final newStart = start + n;
    final newCc = cc == 220 ? _ccc22 : _ccc26;
    while (start < newStart) {
      buffer.setModifiedCombiningClass(start, newCc);
      start++;
    }

    i = j;
  }
}

/// `_hb_ot_shaper_arabic`.
const Shaper hbOtShaperArabic = Shaper(
  name: 'arabic',
  collectFeatures: _collectFeaturesArabic,
  dataCreate: arabicDataCreate,
  postprocessGlyphs: _postprocessGlyphsArabic,
  setupMasks: _setupMasksArabic,
  reorderMarks: _reorderMarksArabic,
  normalizationPreference: NormalizationMode.defaultMode,
  zeroWidthMarks: ZeroWidthMarks.byGdefLate,
  fallbackPosition: true,
);
