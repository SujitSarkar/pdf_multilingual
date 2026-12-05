// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-hebrew.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../normalize.dart';
import '../ot_tag.dart';
import '../plan.dart';
import 'shaper.dart';

const List<int> _dageshForms = [
  0xFB30, 0xFB31, 0xFB32, 0xFB33, 0xFB34, 0xFB35, 0xFB36, 0x0000, //
  0xFB38, 0xFB39, 0xFB3A, 0xFB3B, 0xFB3C, 0x0000, 0xFB3E, 0x0000,
  0xFB40, 0xFB41, 0x0000, 0xFB43, 0xFB44, 0x0000, 0xFB46, 0xFB47,
  0xFB48, 0xFB49, 0xFB4A,
];

int? _composeHebrew(NormalizeContext c, int a, int b) {
  final found = NormalizeContext.composeUnicode(c, a, b);
  if (found != null) return found;
  final plan = c.plan;
  if (plan == null || plan.hasGposMark) return null;
  switch (b) {
    case 0x05B4:
      if (a == 0x05D9) return 0xFB1D;
    case 0x05B7:
      if (a == 0x05F2) return 0xFB1F;
      if (a == 0x05D0) return 0xFB2E;
    case 0x05B8:
      if (a == 0x05D0) return 0xFB2F;
    case 0x05B9:
      if (a == 0x05D5) return 0xFB4B;
    case 0x05BC:
      if (a >= 0x05D0 && a <= 0x05EA) {
        final ab = _dageshForms[a - 0x05D0];
        return ab != 0 ? ab : null;
      }
      if (a == 0xFB2A) return 0xFB2C;
      if (a == 0xFB2B) return 0xFB2D;
    case 0x05BF:
      switch (a) {
        case 0x05D1:
          return 0xFB4C;
        case 0x05DB:
          return 0xFB4D;
        case 0x05E4:
          return 0xFB4E;
      }
    case 0x05C1:
      if (a == 0x05E9) return 0xFB2A;
      if (a == 0xFB49) return 0xFB2C;
    case 0x05C2:
      if (a == 0x05E9) return 0xFB2B;
      if (a == 0xFB49) return 0xFB2D;
  }
  return null;
}

// Modified combining classes (hb-unicode.hh).
const int _ccc10 = 22, _ccc14 = 23, _ccc17 = 20, _ccc18 = 21, _ccc22 = 25;
const int _below = 220;

void _reorderMarksHebrew(ShapePlan plan, Buffer buffer, int start, int end) {
  for (var i = start + 2; i < end; i++) {
    final c0 = buffer.modifiedCombiningClass(i - 2);
    final c1 = buffer.modifiedCombiningClass(i - 1);
    final c2 = buffer.modifiedCombiningClass(i);
    if ((c0 == _ccc17 || c0 == _ccc18) &&
        (c1 == _ccc10 || c1 == _ccc14) &&
        (c2 == _ccc22 || c2 == _below)) {
      buffer.mergeClusters(i - 1, i + 1);
      buffer.swapInfo(i - 1, i);
      break;
    }
  }
}

/// `_hb_ot_shaper_hebrew`.
final Shaper hebrewShaper = Shaper(
  name: 'hebrew',
  compose: _composeHebrew,
  reorderMarks: _reorderMarksHebrew,
  gposTag: tag4('hebr'),
);
