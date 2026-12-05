// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper.hh, hb-ot-shape-normalize.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../font_instance.dart';
import '../normalize.dart';
import '../plan.dart';

/// `hb_ot_shape_normalization_mode_t`.
enum NormalizationMode {
  none,
  decomposed,
  composedDiacritics,
  composedDiacriticsNoShortCircuit,
  auto;

  static const NormalizationMode defaultMode = auto;
}

/// `hb_ot_shape_zero_width_marks_type_t`.
enum ZeroWidthMarks { none, byGdefEarly, byGdefLate }

/// A complex-script shaper (`hb_ot_shaper_t`). Null callbacks mean "not
/// provided", exactly like the NULL function pointers in HarfBuzz.
final class Shaper {
  const Shaper({
    required this.name,
    this.collectFeatures,
    this.overrideFeatures,
    this.dataCreate,
    this.preprocessText,
    this.postprocessGlyphs,
    this.decompose,
    this.compose,
    this.setupMasks,
    this.reorderMarks,
    this.gposTag = 0,
    this.normalizationPreference = NormalizationMode.defaultMode,
    this.zeroWidthMarks = ZeroWidthMarks.byGdefLate,
    this.fallbackPosition = true,
    this.isPlaceholder = false,
  });

  final String name;
  final void Function(ShapePlanner planner)? collectFeatures;
  final void Function(ShapePlanner planner)? overrideFeatures;
  final Object? Function(ShapePlan plan)? dataCreate;
  final void Function(ShapePlan plan, Buffer buffer, FontInstance font)?
  preprocessText;
  final void Function(ShapePlan plan, Buffer buffer, FontInstance font)?
  postprocessGlyphs;

  /// Returns `(a, b)` or null if [ab] does not decompose.
  final (int, int)? Function(NormalizeContext c, int ab)? decompose;

  /// Returns the composition or null.
  final int? Function(NormalizeContext c, int a, int b)? compose;
  final void Function(ShapePlan plan, Buffer buffer, FontInstance font)?
  setupMasks;
  final void Function(ShapePlan plan, Buffer buffer, int start, int end)?
  reorderMarks;
  final int gposTag;
  final NormalizationMode normalizationPreference;
  final ZeroWidthMarks zeroWidthMarks;
  final bool fallbackPosition;

  /// True for shapers that are not ported yet and behave like the default
  /// shaper.
  final bool isPlaceholder;
}
