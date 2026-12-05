// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-thai.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../font_instance.dart';
import '../ot_tag.dart';
import '../plan.dart';
import 'shaper.dart';

// Consonant types.
const int _nc = 0, _ac = 1, _rc = 2, _dc = 3, _notConsonant = 4;

int _consonantType(int u) {
  if (u == 0x0E1B || u == 0x0E1D || u == 0x0E1F) return _ac;
  if (u == 0x0E0D || u == 0x0E10) return _rc;
  if (u == 0x0E0E || u == 0x0E0F) return _dc;
  if (u >= 0x0E01 && u <= 0x0E2E) return _nc;
  return _notConsonant;
}

// Mark types.
const int _av = 0, _bv = 1, _t = 2, _notMark = 3;

int _markType(int u) {
  if (u == 0x0E31 ||
      (u >= 0x0E34 && u <= 0x0E37) ||
      u == 0x0E47 ||
      (u >= 0x0E4D && u <= 0x0E4E)) {
    return _av;
  }
  if (u >= 0x0E38 && u <= 0x0E3A) return _bv;
  if (u >= 0x0E48 && u <= 0x0E4C) return _t;
  return _notMark;
}

// Actions.
const int _nop = 0, _sd = 1, _sl = 2, _sdl = 3, _rd = 4;

const List<int> _sdMappings = [
  0x0E48, 0xF70A, 0xF88B, 0x0E49, 0xF70B, 0xF88E, 0x0E4A, 0xF70C, 0xF891, //
  0x0E4B, 0xF70D, 0xF894, 0x0E4C, 0xF70E, 0xF897, 0x0E38, 0xF718, 0xF89B,
  0x0E39, 0xF719, 0xF89C, 0x0E3A, 0xF71A, 0xF89D,
];
const List<int> _sdlMappings = [
  0x0E48, 0xF705, 0xF88C, 0x0E49, 0xF706, 0xF88F, 0x0E4A, 0xF707, 0xF892, //
  0x0E4B, 0xF708, 0xF895, 0x0E4C, 0xF709, 0xF898,
];
const List<int> _slMappings = [
  0x0E48, 0xF713, 0xF88A, 0x0E49, 0xF714, 0xF88D, 0x0E4A, 0xF715, 0xF890, //
  0x0E4B, 0xF716, 0xF893, 0x0E4C, 0xF717, 0xF896, 0x0E31, 0xF710, 0xF884,
  0x0E34, 0xF701, 0xF885, 0x0E35, 0xF702, 0xF886, 0x0E36, 0xF703, 0xF887,
  0x0E37, 0xF704, 0xF888, 0x0E47, 0xF712, 0xF889, 0x0E4D, 0xF711, 0xF899,
];
const List<int> _rdMappings = [
  0x0E0D, 0xF70F, 0xF89A, 0x0E10, 0xF700, 0xF89E, //
];

int _puaShape(int u, int action, FontInstance font) {
  final List<int> m;
  switch (action) {
    case _sd:
      m = _sdMappings;
    case _sdl:
      m = _sdlMappings;
    case _sl:
      m = _slMappings;
    case _rd:
      m = _rdMappings;
    default:
      return u;
  }
  for (var i = 0; i < m.length; i += 3) {
    if (m[i] == u) {
      if (font.hasGlyph(m[i + 1])) return m[i + 1];
      if (font.hasGlyph(m[i + 2])) return m[i + 2];
      break;
    }
  }
  return u;
}

// Above states T0..T3, below states B0..B2.
const List<int> _aboveStartState = [0, 1, 0, 0, 3];
// [state][markType] -> (action, next)
const List<List<(int, int)>> _aboveMachine = [
  [(_nop, 3), (_nop, 0), (_sd, 3)],
  [(_sl, 2), (_nop, 1), (_sdl, 2)],
  [(_nop, 3), (_nop, 2), (_sl, 3)],
  [(_nop, 3), (_nop, 3), (_nop, 3)],
];
const List<int> _belowStartState = [0, 0, 1, 2, 2];
const List<List<(int, int)>> _belowMachine = [
  [(_nop, 0), (_nop, 2), (_nop, 0)],
  [(_nop, 1), (_rd, 2), (_nop, 1)],
  [(_nop, 2), (_sd, 2), (_nop, 2)],
];

void _doThaiPuaShaping(ShapePlan plan, Buffer buffer, FontInstance font) {
  var aboveState = _aboveStartState[_notConsonant];
  var belowState = _belowStartState[_notConsonant];
  var base = 0;
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    final mt = _markType(buffer.cp[i]);
    if (mt == _notMark) {
      final ct = _consonantType(buffer.cp[i]);
      aboveState = _aboveStartState[ct];
      belowState = _belowStartState[ct];
      base = i;
      continue;
    }
    final aboveEdge = _aboveMachine[aboveState][mt];
    final belowEdge = _belowMachine[belowState][mt];
    aboveState = aboveEdge.$2;
    belowState = belowEdge.$2;
    final action = aboveEdge.$1 != _nop ? aboveEdge.$1 : belowEdge.$1;
    buffer.unsafeToBreak(base, i);
    if (action == _rd) {
      buffer.cp[base] = _puaShape(buffer.cp[base], action, font);
    } else {
      buffer.cp[i] = _puaShape(buffer.cp[i], action, font);
    }
  }
}

bool _isSaraAm(int x) => (x & ~0x0080) == 0x0E33;
int _nikhahitFromSaraAm(int x) => x - 0x0E33 + 0x0E4D;
int _saraAaFromSaraAm(int x) => x - 1;
bool _isAboveBaseMark(int x) {
  final u = x & ~0x0080;
  return (u >= 0x0E34 && u <= 0x0E37) ||
      (u >= 0x0E47 && u <= 0x0E4E) ||
      u == 0x0E31 ||
      u == 0x0E3B;
}

final int _thaiScript = tag4('Thai');

void _preprocessTextThai(ShapePlan plan, Buffer buffer, FontInstance font) {
  buffer.clearOutput();
  final count = buffer.len;
  buffer.idx = 0;
  while (buffer.idx < count) {
    final u = buffer.cp[buffer.idx];
    if (!_isSaraAm(u)) {
      if (!buffer.nextGlyph()) break;
      continue;
    }
    buffer.outputGlyph(_nikhahitFromSaraAm(u));
    buffer.setOutContinuation(buffer.outLen - 1);
    if (!buffer.replaceGlyph(_saraAaFromSaraAm(u))) break;

    final end = buffer.outLen;
    final i2 = end - 2;
    buffer.oVar2[i2] =
        (buffer.oVar2[i2] & 0xFFFF0000) |
        Gc.nonSpacingMark |
        (buffer.oVar2[i2] & (0xFF & ~UProps.maskGenCat));

    var start = end - 2;
    while (start > 0 && _isAboveBaseMark(buffer.oCp[start - 1])) {
      start--;
    }
    if (start + 2 < end) {
      buffer.mergeOutClusters(start, end);
      buffer.rotateOutRight(start, end - 1);
    }
    if (start != 0) buffer.mergeOutGraphemeClusters(start - 1, end);
  }
  buffer.sync();

  if (plan.script == _thaiScript && !plan.map.foundScript[0]) {
    _doThaiPuaShaping(plan, buffer, font);
  }
}

/// `_hb_ot_shaper_thai` (Thai and Lao).
const Shaper thaiShaper = Shaper(
  name: 'thai',
  preprocessText: _preprocessTextThai,
  fallbackPosition: false,
);
