// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-arabic.cc, hb-ot-shaper-arabic-joining-list.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// TEMPORARY private copy of the Arabic shaper's joining logic
/// (`data_create_arabic`, `setup_masks_arabic_plan`, `has_arabic_joining`)
/// that the Universal Shaping Engine uses for joining scripts (Mongolian,
/// N'Ko, Adlam, ...). The Arabic shaper is being ported separately; once it
/// lands, replace this file with its public API.
///
/// Only the parts USE needs are ported: no `stch`, no fallback shaping.
library;

import '../buffer.dart';
import '../ot_tag.dart';
import '../plan.dart';
import '../unicode_funcs.dart' as uf;
import 'use_table.g.dart';

// hb_arabic_joining_type_t.
const int _jtU = 0;
const int _jtR = 2;
const int _jtT = 6;
const int _jtX = 7;

int _getJoiningType(int u, int genCat) {
  final jType = hbArabicJoiningType(u);
  if (jType != _jtX) return jType;
  return (genCat == Gc.nonSpacingMark ||
          genCat == Gc.enclosingMark ||
          genCat == Gc.format)
      ? _jtT
      : _jtU;
}

final List<int> _arabicFeatures = [
  for (final t in ['isol', 'fina', 'fin2', 'fin3', 'medi', 'med2', 'init'])
    tag4(t),
];

// arabic_action_t.
const int _isol = 0, _fina = 1, _fin2 = 2, _fin3 = 3, _medi = 4, _med2 = 5;
const int _init = 6, _none = 7;
const int _numFeatures = _none;

// arabic_state_table: [state][joining type] = (prev_action, curr_action,
// next_state).
const List<List<(int, int, int)>> _stateTable = [
  // State 0: prev was U, not willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_none, _isol, 1), //
    (_none, _isol, 2), (_none, _isol, 1), (_none, _isol, 6),
  ],
  // State 1: prev was R or ISOL/ALAPH, not willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_none, _isol, 1), //
    (_none, _isol, 2), (_none, _fin2, 5), (_none, _isol, 6),
  ],
  // State 2: prev was D/L in ISOL form, willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_init, _fina, 1), //
    (_init, _fina, 3), (_init, _fina, 4), (_init, _fina, 6),
  ],
  // State 3: prev was D in FINA form, willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_medi, _fina, 1), //
    (_medi, _fina, 3), (_medi, _fina, 4), (_medi, _fina, 6),
  ],
  // State 4: prev was FINA ALAPH, not willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_med2, _isol, 1), //
    (_med2, _isol, 2), (_med2, _fin2, 5), (_med2, _isol, 6),
  ],
  // State 5: prev was FIN2/FIN3 ALAPH, not willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_isol, _isol, 1), //
    (_isol, _isol, 2), (_isol, _fin2, 5), (_isol, _isol, 6),
  ],
  // State 6: prev was DALATH/RISH, not willing to join.
  [
    (_none, _none, 0), (_none, _isol, 2), (_none, _isol, 1), //
    (_none, _isol, 2), (_none, _fin3, 5), (_none, _isol, 6),
  ],
];

/// The part of `arabic_shape_plan_t` USE needs: `mask_array`, with
/// `mask_array[NONE] == 0`.
final class UseArabicPlan {
  UseArabicPlan._(this.maskArray);
  final List<int> maskArray;
}

final Set<int> _joiningScripts = {
  for (final s
      in 'Adlm Arab Chrs Rohg Mand Mani Mong Nkoo Ougr Phag Phlp '
              'Sogd Syrc'
          .split(' '))
    tag4(s),
};

/// `has_arabic_joining`: scripts with data in the Arabic joining table.
bool hasArabicJoining(int script) => _joiningScripts.contains(script);

/// `data_create_arabic` (mask array only).
UseArabicPlan dataCreateArabicForUse(ShapePlan plan) => UseArabicPlan._([
  for (var i = 0; i < _numFeatures; i++) plan.map.get1Mask(_arabicFeatures[i]),
  0,
]);

final int _mong = tag4('Mong');

/// `setup_masks_arabic_plan`. The joining action is kept in
/// [Buffer.shaperByte3] (HB `arabic_shaping_action`, which shares
/// `ot_shaper_var_u8_auxiliary`) until the masks are set.
void setupMasksArabicPlanForUse(
  UseArabicPlan arabicPlan,
  Buffer buffer,
  int script,
) {
  _arabicJoining(buffer);
  if (script == _mong) _mongolianVariationSelectors(buffer);
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    buffer.mask[i] |= arabicPlan.maskArray[buffer.shaperByte3(i)];
  }
}

void _arabicJoining(Buffer buffer) {
  final count = buffer.len;
  var prev = -1, state = 0;

  // Check pre-context.
  for (final u in buffer.context0) {
    final thisType = _getJoiningType(u, uf.generalCategory(u));
    if (thisType == _jtT) continue;
    state = _stateTable[state][thisType].$3;
    break;
  }

  for (var i = 0; i < count; i++) {
    final thisType = _getJoiningType(buffer.cp[i], buffer.generalCategory(i));
    if (thisType == _jtT) {
      buffer.setShaperByte3(i, _none);
      continue;
    }
    final entry = _stateTable[state][thisType];
    if (entry.$1 != _none && prev != -1) {
      buffer.setShaperByte3(prev, entry.$1);
      buffer.safeToInsertTatweel(prev, i + 1);
    } else {
      if (prev == -1) {
        if (thisType >= _jtR) buffer.unsafeToConcatFromOutbuffer(0, i + 1);
      } else {
        if (thisType >= _jtR || (2 <= state && state <= 5)) {
          buffer.unsafeToConcat(prev, i + 1);
        }
      }
    }
    buffer.setShaperByte3(i, entry.$2);
    prev = i;
    state = entry.$3;
  }

  for (final u in buffer.context1) {
    final thisType = _getJoiningType(u, uf.generalCategory(u));
    if (thisType == _jtT) continue;
    final entry = _stateTable[state][thisType];
    if (entry.$1 != _none && prev != -1) {
      buffer.setShaperByte3(prev, entry.$1);
      buffer.safeToInsertTatweel(prev, buffer.len);
    } else if (2 <= state && state <= 5 && prev != -1) {
      // (HarfBuzz passes prev == UINT_MAX here, which flags nothing.)
      buffer.unsafeToConcat(prev, buffer.len);
    }
    break;
  }
}

void _mongolianVariationSelectors(Buffer buffer) {
  final count = buffer.len;
  for (var i = 1; i < count; i++) {
    final u = buffer.cp[i];
    if ((u >= 0x180B && u <= 0x180D) || u == 0x180F) {
      buffer.setShaperByte3(i, buffer.shaperByte3(i - 1));
    }
  }
}
