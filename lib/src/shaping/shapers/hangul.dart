// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-hangul.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../buffer.dart';
import '../font_instance.dart';
import '../ot_tag.dart';
import '../plan.dart';
import '../unicode_funcs.dart' as uf;
import 'shaper.dart';

const int _ljmo = 1, _vjmo = 2, _tjmo = 3;

final List<int> _hangulFeatures = [0, tag4('ljmo'), tag4('vjmo'), tag4('tjmo')];
final int _calt = tag4('calt');

void _collectFeaturesHangul(ShapePlanner planner) {
  for (var i = _ljmo; i <= _tjmo; i++) {
    planner.map.addFeature(_hangulFeatures[i]);
  }
}

void _overrideFeaturesHangul(ShapePlanner planner) {
  planner.map.addFeature(_calt);
}

final class _HangulPlan {
  _HangulPlan(this.maskArray, this.caltMask);
  final List<int> maskArray;
  final int caltMask;
}

Object? _dataCreateHangul(ShapePlan plan) => _HangulPlan([
  for (final t in _hangulFeatures) plan.map.get1Mask(t),
], plan.map.get1Mask(_calt));

const int _lBase = 0x1100, _vBase = 0x1161, _tBase = 0x11A7;
const int _lCount = 19, _vCount = 21, _tCount = 28;
const int _sBase = 0xAC00;
const int _nCount = _vCount * _tCount;
const int _sCount = _lCount * _nCount;

bool _isCombiningL(int u) => u >= _lBase && u <= _lBase + _lCount - 1;
bool _isCombiningV(int u) => u >= _vBase && u <= _vBase + _vCount - 1;
bool _isCombiningT(int u) => u >= _tBase + 1 && u <= _tBase + _tCount - 1;
bool _isCombinedS(int u) => u >= _sBase && u <= _sBase + _sCount - 1;
bool _isL(int u) =>
    (u >= 0x1100 && u <= 0x115F) || (u >= 0xA960 && u <= 0xA97C);
bool _isV(int u) =>
    (u >= 0x1160 && u <= 0x11A7) || (u >= 0xD7B0 && u <= 0xD7C6);
bool _isT(int u) =>
    (u >= 0x11A8 && u <= 0x11FF) || (u >= 0xD7CB && u <= 0xD7FB);
bool _isHangulTone(int u) => u >= 0x302E && u <= 0x302F;

bool _isZeroWidthChar(FontInstance font, int u) {
  final g = font.nominalGlyph(u);
  return g != null && font.hAdvance(g) == 0;
}

int _feat(Buffer b, int i) => b.shaperByte3(i);
void _setFeat(Buffer b, int i, int v) => b.setShaperByte3(i, v);
void _setOutFeat(Buffer b, int i, int v) =>
    b.oVar2[i] = (b.oVar2[i] & 0x00FFFFFF) | ((v & 0xFF) << 24);

void _preprocessTextHangul(ShapePlan plan, Buffer buffer, FontInstance font) {
  for (var i = 0; i < buffer.len; i++) {
    _setFeat(buffer, i, 0);
  }
  buffer.clearOutput();
  var start = 0, end = 0;
  final count = buffer.len;
  buffer.idx = 0;
  while (buffer.idx < count && buffer.successful) {
    final u = buffer.cp[buffer.idx];

    if (_isHangulTone(u)) {
      if (start < end && end == buffer.outLen) {
        buffer.unsafeToBreakFromOutbuffer(start, buffer.idx);
        if (!buffer.nextGlyph()) break;
        if (!_isZeroWidthChar(font, u)) {
          buffer.mergeOutClusters(start, end + 1);
          buffer.rotateOutRight(start, end + 1);
        }
      } else {
        if ((buffer.flags & BufferFlags.doNotInsertDottedCircle) == 0 &&
            font.hasGlyph(0x25CC)) {
          final List<int> chars = !_isZeroWidthChar(font, u)
              ? [u, 0x25CC]
              : [0x25CC, u];
          if (!buffer.replaceGlyphs(1, 2, chars)) break;
          final dottedCircle = buffer.outLen - (chars[0] == 0x25CC ? 2 : 1);
          uf.setUnicodePropsOut(buffer, dottedCircle);
        } else {
          buffer.nextGlyph();
        }
      }
      start = end = buffer.outLen;
      continue;
    }

    start = buffer.outLen;

    if (_isL(u) && buffer.idx + 1 < count) {
      final l = u;
      final v = buffer.cp[buffer.idx + 1];
      if (_isV(v)) {
        var t = 0;
        var tindex = 0;
        if (buffer.idx + 2 < count) {
          t = buffer.cp[buffer.idx + 2];
          if (_isT(t)) {
            tindex = t - _tBase;
          } else {
            t = 0;
          }
        }
        buffer.unsafeToBreak(buffer.idx, buffer.idx + (t != 0 ? 3 : 2));
        if (_isCombiningL(l) &&
            _isCombiningV(v) &&
            (t == 0 || _isCombiningT(t))) {
          final s =
              _sBase + (l - _lBase) * _nCount + (v - _vBase) * _tCount + tindex;
          if (font.hasGlyph(s)) {
            buffer.replaceGlyphs(t != 0 ? 3 : 2, 1, [s]);
            end = start + 1;
            continue;
          }
        }
        _setFeat(buffer, buffer.idx, _ljmo);
        buffer.nextGlyph();
        _setFeat(buffer, buffer.idx, _vjmo);
        buffer.nextGlyph();
        if (t != 0) {
          _setFeat(buffer, buffer.idx, _tjmo);
          buffer.nextGlyph();
          end = start + 3;
        } else {
          end = start + 2;
        }
        if (!buffer.successful) break;
        buffer.mergeOutGraphemeClusters(start, end);
        continue;
      }
    } else if (_isCombinedS(u)) {
      final s = u;
      final hasGlyph = font.hasGlyph(s);
      final lindex = (s - _sBase) ~/ _nCount;
      final nindex = (s - _sBase) % _nCount;
      final vindex = nindex ~/ _tCount;
      final tindex = nindex % _tCount;

      if (tindex == 0 &&
          buffer.idx + 1 < count &&
          _isCombiningT(buffer.cp[buffer.idx + 1])) {
        final newTindex = buffer.cp[buffer.idx + 1] - _tBase;
        final newS = s + newTindex;
        if (font.hasGlyph(newS)) {
          buffer.replaceGlyphs(2, 1, [newS]);
          end = start + 1;
          continue;
        } else {
          buffer.unsafeToBreak(buffer.idx, buffer.idx + 2);
        }
      }

      if (!hasGlyph ||
          (tindex == 0 &&
              buffer.idx + 1 < count &&
              _isT(buffer.cp[buffer.idx + 1]))) {
        final decomposed = [_lBase + lindex, _vBase + vindex, _tBase + tindex];
        if (font.hasGlyph(decomposed[0]) &&
            font.hasGlyph(decomposed[1]) &&
            (tindex == 0 || font.hasGlyph(decomposed[2]))) {
          var sLen = tindex != 0 ? 3 : 2;
          buffer.replaceGlyphs(1, sLen, decomposed);
          if (hasGlyph && tindex == 0) {
            buffer.nextGlyph();
            sLen++;
          }
          if (!buffer.successful) break;
          end = start + sLen;
          var i = start;
          _setOutFeat(buffer, i++, _ljmo);
          _setOutFeat(buffer, i++, _vjmo);
          if (i < end) _setOutFeat(buffer, i++, _tjmo);
          buffer.mergeOutGraphemeClusters(start, end);
          continue;
        } else if (tindex == 0 &&
            buffer.idx + 1 < count &&
            _isT(buffer.cp[buffer.idx + 1])) {
          buffer.unsafeToBreak(buffer.idx, buffer.idx + 2);
        }
      }

      if (hasGlyph) end = start + 1;
    } else if (u == 0x25CC) {
      end = start + 1;
    }

    buffer.nextGlyph();
  }
  buffer.sync();
}

void _setupMasksHangul(ShapePlan plan, Buffer buffer, FontInstance font) {
  final hp = plan.data;
  if (hp is _HangulPlan) {
    for (var i = 0; i < buffer.len; i++) {
      buffer.mask[i] |= hp.maskArray[_feat(buffer, i)];
      final u = buffer.cp[i];
      if (_isL(u) || _isV(u) || _isT(u)) buffer.mask[i] &= ~hp.caltMask;
    }
  }
}

/// `_hb_ot_shaper_hangul`.
const Shaper hangulShaper = Shaper(
  name: 'hangul',
  collectFeatures: _collectFeaturesHangul,
  overrideFeatures: _overrideFeaturesHangul,
  dataCreate: _dataCreateHangul,
  preprocessText: _preprocessTextHangul,
  setupMasks: _setupMasksHangul,
  normalizationPreference: NormalizationMode.none,
  zeroWidthMarks: ZeroWidthMarks.none,
);
