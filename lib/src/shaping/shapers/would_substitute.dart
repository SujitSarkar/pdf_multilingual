// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-layout.cc, hb-ot-layout-gsubgpos.hh, OT/Layout/GSUB/*.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// `hb_ot_layout_lookup_would_substitute_with_buffer` and the
/// `would_apply` methods of the GSUB subtables (`hb_would_apply_context_t`).
library;

import '../../opentype/layout_common.dart';
import '../buffer.dart';
import '../font_instance.dart';
import '../gsub.dart';
import '../gsubgpos.dart';

/// `hb_would_apply_context_t`.
final class _WouldApplyContext {
  _WouldApplyContext(this.glyphs, this.zeroContext, this.buffer);

  final List<int> glyphs;
  final bool zeroContext;
  final Buffer? buffer;

  int get len => glyphs.length;

  bool chargeOps(int count) {
    final b = buffer;
    if (b == null) return true;
    if (b.maxOps < count) {
      b.maxOps = -1;
      b.successful = false;
      return false;
    }
    b.maxOps -= count;
    return true;
  }

  /// `would_match_input`: [input] holds the values of the 2nd..n-th glyphs.
  bool wouldMatchInput(int count, List<int> input, int inputPos, Matcher m) {
    if (count != len) return false;
    for (var i = 1; i < count; i++) {
      if (!m.match(glyphs[i], input[inputPos + i - 1])) return false;
    }
    return true;
  }
}

/// Whether GSUB lookup [lookupIndex] of [font] would substitute the glyph
/// sequence [glyphs]. Work is charged to [buffer]'s operation budget.
bool lookupWouldSubstitute(
  FontInstance font,
  int lookupIndex,
  List<int> glyphs,
  bool zeroContext,
  Buffer? buffer,
) {
  final gsub = font.face.gsub;
  if (lookupIndex >= gsub.lookups.length) return false;
  final c = _WouldApplyContext(glyphs, zeroContext, buffer);
  final lookup = gsub.lookups[lookupIndex];
  final accel = LookupAccel.of(gsub, lookup);

  // SubstLookup::would_apply
  if (c.len == 0) return false;
  if (!accel.digest.mayHave(glyphs[0])) return false;
  if (!c.chargeOps(1 + lookup.subtableOffsets.length)) return false;
  for (final s in accel.subtables) {
    try {
      if (_subtableWouldApply(c, s)) return true;
    } on RangeError {
      // Malformed data: treat as not applying.
    }
  }
  return false;
}

bool _covered(Coverage cov, int g) => cov.get(g) != notCovered;

bool _ruleSetWouldApply(_WouldApplyContext c, List<Rule>? rules, Matcher m) {
  if (rules == null) return false;
  if (!c.chargeOps(rules.length)) return false;
  for (final r in rules) {
    if (c.wouldMatchInput(r.inputCount, r.input, 0, m)) return true;
  }
  return false;
}

bool _chainRuleWouldApply(
  _WouldApplyContext c,
  int backtrackCount,
  int inputCount,
  List<int> input,
  int inputPos,
  int lookaheadCount,
  Matcher m,
) =>
    (c.zeroContext ? backtrackCount == 0 && lookaheadCount == 0 : true) &&
    c.wouldMatchInput(inputCount, input, inputPos, m);

bool _chainRuleSetWouldApply(
  _WouldApplyContext c,
  List<ChainRule>? rules,
  Matcher m,
) {
  if (rules == null) return false;
  if (!c.chargeOps(rules.length)) return false;
  for (final r in rules) {
    if (_chainRuleWouldApply(
      c,
      r.backtrack.length,
      r.inputLenP1,
      r.input,
      0,
      r.lookahead.length,
      m,
    )) {
      return true;
    }
  }
  return false;
}

T? _at<T>(List<T?> l, int i) => i >= 0 && i < l.length ? l[i] : null;

bool _subtableWouldApply(_WouldApplyContext c, Subtable s) {
  final g0 = c.glyphs[0];
  switch (s) {
    case SingleSubst1():
      return c.len == 1 && _covered(s.coverage, g0);
    case SingleSubst2():
      return c.len == 1 && _covered(s.coverage, g0);
    case MultipleSubst():
      return c.len == 1 && _covered(s.coverage, g0);
    case AlternateSubst():
      return c.len == 1 && _covered(s.coverage, g0);
    case ReverseChainSingleSubst():
      return c.len == 1 && _covered(s.coverage, g0);
    case LigatureSubst():
      final index = s.coverage.get(g0);
      if (index == notCovered) return false;
      final ligs = _at(s.sets, index) ?? const <LigatureRecord>[];
      if (!c.chargeOps(ligs.length)) return false;
      for (final lig in ligs) {
        // Ligature::would_apply
        if (c.len != lig.lenP1) continue;
        var ok = true;
        for (var i = 1; i < c.len; i++) {
          if (c.glyphs[i] != lig.components[i - 1]) {
            ok = false;
            break;
          }
        }
        if (ok) return true;
      }
      return false;
    case ContextFormat1():
      return _ruleSetWouldApply(
        c,
        _at(s.ruleSets, s.coverage.get(g0)),
        const Matcher.glyph(),
      );
    case ContextFormat2():
      return _ruleSetWouldApply(
        c,
        _at(s.ruleSets, s.classDef.get(g0)),
        Matcher.cls(s.classDef),
      );
    case ContextFormat3():
      // context_would_apply_lookup with match_coverage on coverageZ + 1.
      return c.wouldMatchInput(
        s.coverages.length,
        _indices(s.coverages.length),
        1,
        Matcher.cov(s.coverages),
      );
    case ChainContextFormat1():
      return _chainRuleSetWouldApply(
        c,
        _at(s.ruleSets, s.coverage.get(g0)),
        const Matcher.glyph(),
      );
    case ChainContextFormat2():
      return _chainRuleSetWouldApply(
        c,
        _at(s.ruleSets, s.inputClassDef.get(g0)),
        Matcher.cls(s.inputClassDef),
      );
    case ChainContextFormat3():
      return _chainRuleWouldApply(
        c,
        s.backtrack.length,
        s.input.length,
        _indices(s.input.length),
        1,
        s.lookahead.length,
        Matcher.cov(s.input),
      );
    default:
      return false;
  }
}

/// `[0, 1, ..., n - 1]`: coverage-index values for format-3 matching.
List<int> _indices(int n) => List<int>.generate(n, (i) => i);
