// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-default.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'shaper.dart';

/// `_hb_ot_shaper_default`.
const Shaper defaultShaper = Shaper(name: 'default');

/// `_hb_ot_shaper_dumber`: no mark zeroing, no fallback positioning.
const Shaper dumberShaper = Shaper(
  name: 'dumber',
  zeroWidthMarks: ZeroWidthMarks.none,
  fallbackPosition: false,
);

// Placeholders for shapers that are not ported yet. They behave exactly like
// the default shaper.

const Shaper arabicPlaceholder = Shaper(name: 'arabic', isPlaceholder: true);
const Shaper indicPlaceholder = Shaper(name: 'indic', isPlaceholder: true);
const Shaper khmerPlaceholder = Shaper(name: 'khmer', isPlaceholder: true);
const Shaper myanmarPlaceholder = Shaper(name: 'myanmar', isPlaceholder: true);
const Shaper myanmarZawgyiPlaceholder = Shaper(
  name: 'myanmar_zawgyi',
  isPlaceholder: true,
);
const Shaper usePlaceholder = Shaper(name: 'use', isPlaceholder: true);
