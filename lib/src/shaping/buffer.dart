// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-buffer.hh, hb-buffer.cc, hb-ot-layout.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'types.dart';

/// Buffer flags (`hb_buffer_flags_t`).
abstract final class BufferFlags {
  static const int bot = 0x1;
  static const int eot = 0x2;
  static const int preserveDefaultIgnorables = 0x4;
  static const int removeDefaultIgnorables = 0x8;
  static const int doNotInsertDottedCircle = 0x10;
  static const int verify = 0x20;
  static const int produceUnsafeToConcat = 0x40;
  static const int produceSafeToInsertTatweel = 0x80;
}

/// Glyph flags (`hb_glyph_flags_t`).
abstract final class GlyphFlags {
  static const int unsafeToBreak = 0x1;
  static const int unsafeToConcat = 0x2;
  static const int safeToInsertTatweel = 0x4;
  static const int defined = 0x7;
}

/// Scratch flags.
abstract final class ScratchFlags {
  static const int hasFractionSlash = 0x1;
  static const int hasDefaultIgnorables = 0x2;
  static const int hasSpaceFallback = 0x4;
  static const int hasGposAttachment = 0x8;
  static const int hasCgj = 0x10;
  static const int hasBrokenSyllable = 0x20;
  static const int hasVariationSelectorFallback = 0x40;
  static const int hasContinuations = 0x80;
  static const int shaper0 = 0x01000000;
  static const int shaper1 = 0x02000000;
  static const int shaper2 = 0x04000000;
  static const int shaper3 = 0x08000000;
}

/// Cluster levels.
abstract final class ClusterLevel {
  static const int monotoneGraphemes = 0;
  static const int monotoneCharacters = 1;
  static const int characters = 2;
  static const int graphemes = 3;

  static bool isMonotone(int l) =>
      l == monotoneGraphemes || l == monotoneCharacters;
  static bool isGraphemes(int l) => l == monotoneGraphemes || l == graphemes;
  static bool isCharacters(int l) => l == monotoneCharacters || l == characters;
}

/// Unicode props bits (`hb_unicode_props_flags_t`).
abstract final class UProps {
  static const int maskGenCat = 0x001F;
  static const int maskIgnorable = 0x0020;
  static const int maskHidden = 0x0040;
  static const int maskContinuation = 0x0080;
  static const int maskCfZwj = 0x0100;
  static const int maskCfZwnj = 0x0200;
  static const int maskCfVs = 0x0400;
  static const int maskCfAatDeleted = 0x0800;
}

/// Glyph props (`hb_ot_layout_glyph_props_flags_t`).
abstract final class GlyphProps {
  static const int baseGlyph = 0x02;
  static const int ligature = 0x04;
  static const int mark = 0x08;
  static const int classMask = baseGlyph | ligature | mark;
  static const int substituted = 0x10;
  static const int ligated = 0x20;
  static const int multiplied = 0x40;
  static const int preserve = substituted | ligated | multiplied;
}

/// HarfBuzz general category values (`hb_unicode_general_category_t`).
abstract final class Gc {
  static const int control = 0;
  static const int format = 1;
  static const int unassigned = 2;
  static const int privateUse = 3;
  static const int surrogate = 4;
  static const int lowercaseLetter = 5;
  static const int modifierLetter = 6;
  static const int otherLetter = 7;
  static const int titlecaseLetter = 8;
  static const int uppercaseLetter = 9;
  static const int spacingMark = 10;
  static const int enclosingMark = 11;
  static const int nonSpacingMark = 12;
  static const int decimalNumber = 13;
  static const int letterNumber = 14;
  static const int otherNumber = 15;
  static const int connectPunctuation = 16;
  static const int dashPunctuation = 17;
  static const int closePunctuation = 18;
  static const int finalPunctuation = 19;
  static const int initialPunctuation = 20;
  static const int otherPunctuation = 21;
  static const int openPunctuation = 22;
  static const int currencySymbol = 23;
  static const int modifierSymbol = 24;
  static const int mathSymbol = 25;
  static const int otherSymbol = 26;
  static const int lineSeparator = 27;
  static const int paragraphSeparator = 28;
  static const int spaceSeparator = 29;

  static bool isMark(int gc) =>
      gc == spacingMark || gc == enclosingMark || gc == nonSpacingMark;
}

/// Port of `hb_buffer_t`, stored as parallel typed arrays.
///
/// Each glyph info has `codepoint`, `mask`, `cluster`, `var1`, `var2` (u32).
/// HarfBuzz's var field aliases are emulated with little-endian packing:
/// glyph_props = var1 bits 0-15, lig_props = var1 bits 16-23,
/// syllable = var1 bits 24-31, unicode_props = var2 bits 0-15,
/// shaper bytes = var2 bits 16-23 / 24-31.
final class Buffer {
  Buffer() {
    _alloc(0);
  }

  static const int contextLength = 5;
  static const int maxNestingLevel = 64;
  static const int maxContextLength = 64;

  // Info arrays.
  Uint32List cp = Uint32List(0);
  Uint32List mask = Uint32List(0);
  Uint32List cluster = Uint32List(0);
  Uint32List var1 = Uint32List(0);
  Uint32List var2 = Uint32List(0);

  // Spare arrays used as the separate out-buffer.
  Uint32List _sCp = Uint32List(0);
  Uint32List _sMask = Uint32List(0);
  Uint32List _sCluster = Uint32List(0);
  Uint32List _sVar1 = Uint32List(0);
  Uint32List _sVar2 = Uint32List(0);

  // Out arrays: alias the info arrays when [_outIsInfo].
  late Uint32List oCp = cp;
  late Uint32List oMask = mask;
  late Uint32List oCluster = cluster;
  late Uint32List oVar1 = var1;
  late Uint32List oVar2 = var2;
  bool _outIsInfo = true;

  // Positions.
  Int32List xAdvance = Int32List(0);
  Int32List yAdvance = Int32List(0);
  Int32List xOffset = Int32List(0);
  Int32List yOffset = Int32List(0);
  Int32List posVar = Int32List(0);

  int allocated = 0;

  // Properties.
  Direction? direction;
  int script = 0; // ISO 15924 tag; 0 = invalid
  String? language;
  int flags = 0;
  int clusterLevel = 0;
  int replacement = 0xFFFD;
  int invisible = 0;
  int notFound = 0;
  int notFoundVariationSelector = 0xFFFFFFFF;

  bool successful = true;
  bool haveOutput = false;
  bool havePositions = false;

  int idx = 0;
  int len = 0;
  int outLen = 0;

  int serial = 0;
  int randomState = 1;
  int scratchFlags = 0;
  int maxLen = 0x3FFFFFFF;
  int maxOps = 0x3FFFFFFF;

  final List<int> context0 = []; // pre-context, nearest first
  final List<int> context1 = []; // post-context

  // ---- Allocation ------------------------------------------------------------

  void _alloc(int n) {
    Uint32List grow(Uint32List a) {
      final b = Uint32List(n);
      b.setRange(0, a.length < n ? a.length : n, a);
      return b;
    }

    Int32List growI(Int32List a) {
      final b = Int32List(n);
      b.setRange(0, a.length < n ? a.length : n, a);
      return b;
    }

    final aliased = _outIsInfo;
    cp = grow(cp);
    mask = grow(mask);
    cluster = grow(cluster);
    var1 = grow(var1);
    var2 = grow(var2);
    _sCp = grow(_outIsInfo ? _sCp : oCp);
    _sMask = grow(_outIsInfo ? _sMask : oMask);
    _sCluster = grow(_outIsInfo ? _sCluster : oCluster);
    _sVar1 = grow(_outIsInfo ? _sVar1 : oVar1);
    _sVar2 = grow(_outIsInfo ? _sVar2 : oVar2);
    xAdvance = growI(xAdvance);
    yAdvance = growI(yAdvance);
    xOffset = growI(xOffset);
    yOffset = growI(yOffset);
    posVar = growI(posVar);
    allocated = n;
    if (aliased) {
      _aliasOut();
    } else {
      oCp = _sCp;
      oMask = _sMask;
      oCluster = _sCluster;
      oVar1 = _sVar1;
      oVar2 = _sVar2;
    }
  }

  void _aliasOut() {
    oCp = cp;
    oMask = mask;
    oCluster = cluster;
    oVar1 = var1;
    oVar2 = var2;
    _outIsInfo = true;
  }

  bool _enlarge(int size) {
    if (!successful) return false;
    if (size > maxLen) {
      successful = false;
      return false;
    }
    var n = allocated;
    while (size >= n) {
      n += (n >> 1) + 32;
    }
    _alloc(n);
    return true;
  }

  bool ensure(int size) =>
      (size == 0 || size < allocated) ? true : _enlarge(size);

  // ---- Lifecycle ------------------------------------------------------------

  void clear() {
    direction = null;
    script = 0;
    language = null;
    successful = true;
    haveOutput = false;
    havePositions = false;
    idx = 0;
    len = 0;
    outLen = 0;
    _aliasOut();
    context0.clear();
    context1.clear();
    serial = 0;
    randomState = 1;
    scratchFlags = 0;
  }

  void enter() {
    serial = 0;
    scratchFlags = 0;
    final ml = len * 512;
    maxLen = ml > 65536 ? ml : 65536;
    final mo = len * 65536;
    maxOps = mo < 524288 ? 524288 : (mo > 0x3FFFFFFF ? 0x3FFFFFFF : mo);
  }

  void leave() {
    maxLen = 0x3FFFFFFF;
    maxOps = 0x3FFFFFFF;
    serial = 0;
  }

  int nextSerial() {
    serial = (serial + 1) & 0xFFFFFFFF;
    return serial;
  }

  /// `hb_buffer_t::add`.
  void add(int codepoint, int clusterValue) {
    if (!ensure(len + 1)) return;
    cp[len] = codepoint;
    mask[len] = 0;
    cluster[len] = clusterValue;
    var1[len] = 0;
    var2[len] = 0;
    len++;
  }

  // ---- Var accessors ---------------------------------------------------------

  int glyphProps(int i) => var1[i] & 0xFFFF;
  void setGlyphProps(int i, int v) =>
      var1[i] = (var1[i] & 0xFFFF0000) | (v & 0xFFFF);
  int ligProps(int i) => (var1[i] >> 16) & 0xFF;
  void setLigProps(int i, int v) =>
      var1[i] = (var1[i] & 0xFF00FFFF) | ((v & 0xFF) << 16);
  int syllable(int i) => var1[i] >> 24;
  void setSyllable(int i, int v) =>
      var1[i] = (var1[i] & 0x00FFFFFF) | ((v & 0xFF) << 24);
  int unicodeProps(int i) => var2[i] & 0xFFFF;
  void setUnicodeProps(int i, int v) =>
      var2[i] = (var2[i] & 0xFFFF0000) | (v & 0xFFFF);
  int shaperByte2(int i) => (var2[i] >> 16) & 0xFF;
  void setShaperByte2(int i, int v) =>
      var2[i] = (var2[i] & 0xFF00FFFF) | ((v & 0xFF) << 16);
  int shaperByte3(int i) => var2[i] >> 24;
  void setShaperByte3(int i, int v) =>
      var2[i] = (var2[i] & 0x00FFFFFF) | ((v & 0xFF) << 24);

  // Out-buffer var accessors.
  int oGlyphProps(int i) => oVar1[i] & 0xFFFF;
  int oLigProps(int i) => (oVar1[i] >> 16) & 0xFF;

  // Position var: attach_chain = int16 low, attach_type = byte 2.
  int attachChain(int i) => (posVar[i] & 0xFFFF).toSigned(16);
  void setAttachChain(int i, int v) =>
      posVar[i] = (posVar[i] & ~0xFFFF) | (v & 0xFFFF);
  int attachType(int i) => (posVar[i] >> 16) & 0xFF;
  void setAttachType(int i, int v) =>
      posVar[i] = (posVar[i] & ~0xFF0000) | ((v & 0xFF) << 16);

  // ---- Glyph info helpers (hb-ot-layout.hh) ----------------------------------

  int generalCategory(int i) => var2[i] & UProps.maskGenCat;
  void setGeneralCategory(int i, int gc) => var2[i] =
      (var2[i] & 0xFFFF0000) | gc | (var2[i] & (0xFF & ~UProps.maskGenCat));
  bool isUnicodeMark(int i) => Gc.isMark(var2[i] & UProps.maskGenCat);
  void setModifiedCombiningClass(int i, int c) {
    if (!isUnicodeMark(i)) return;
    var2[i] = (var2[i] & 0xFFFF0000) | (c << 8) | (var2[i] & 0xFF);
  }

  int modifiedCombiningClass(int i) =>
      isUnicodeMark(i) ? (var2[i] & 0xFFFF) >> 8 : 0;
  bool isUnicodeSpace(int i) => generalCategory(i) == Gc.spaceSeparator;
  int spaceFallbackType(int i) =>
      isUnicodeSpace(i) ? (var2[i] & 0xFFFF) >> 8 : 0;
  bool isVariationSelector(int i) =>
      generalCategory(i) == Gc.format && (var2[i] & UProps.maskCfVs) != 0;
  void setVariationSelector(int i, bool customize) {
    if (customize) {
      setGeneralCategory(i, Gc.format);
      var2[i] |= UProps.maskCfVs;
    } else {
      setGeneralCategory(i, Gc.nonSpacingMark);
    }
  }

  bool substituted(int i) => (var1[i] & GlyphProps.substituted) != 0;
  bool isDefaultIgnorable(int i) =>
      (var2[i] & UProps.maskIgnorable) != 0 && !substituted(i);
  void clearDefaultIgnorable(int i) => var2[i] &= ~UProps.maskIgnorable;
  bool isHidden(int i) => (var2[i] & UProps.maskHidden) != 0;
  void unhide(int i) => var2[i] &= ~UProps.maskHidden;

  /// `_hb_glyph_info_set_continuation` (also flags the buffer).
  void setContinuation(int i) {
    scratchFlags |= ScratchFlags.hasContinuations;
    var2[i] |= UProps.maskContinuation;
  }

  void setOutContinuation(int i) {
    scratchFlags |= ScratchFlags.hasContinuations;
    oVar2[i] |= UProps.maskContinuation;
  }

  /// Moves out-buffer entry `end - 1` to [start], shifting `start..end-1`
  /// up by one.
  void rotateOutRight(int start, int end) {
    if (end - start < 2) return;
    final l = end - 1;
    final tCp = oCp[l],
        tM = oMask[l],
        tC = oCluster[l],
        t1 = oVar1[l],
        t2 = oVar2[l];
    for (var k = l; k > start; k--) {
      oCp[k] = oCp[k - 1];
      oMask[k] = oMask[k - 1];
      oCluster[k] = oCluster[k - 1];
      oVar1[k] = oVar1[k - 1];
      oVar2[k] = oVar2[k - 1];
    }
    oCp[start] = tCp;
    oMask[start] = tM;
    oCluster[start] = tC;
    oVar1[start] = t1;
    oVar2[start] = t2;
  }

  void resetContinuation(int i) => var2[i] &= ~UProps.maskContinuation;
  bool isContinuation(int i) => (var2[i] & UProps.maskContinuation) != 0;
  bool isUnicodeFormat(int i) => generalCategory(i) == Gc.format;
  bool isZwnj(int i) =>
      isUnicodeFormat(i) && (var2[i] & UProps.maskCfZwnj) != 0;
  bool isZwj(int i) => isUnicodeFormat(i) && (var2[i] & UProps.maskCfZwj) != 0;
  bool isJoiner(int i) =>
      isUnicodeFormat(i) &&
      (var2[i] & (UProps.maskCfZwnj | UProps.maskCfZwj)) != 0;
  void flipJoiners(int i) {
    if (!isUnicodeFormat(i)) return;
    var2[i] ^= UProps.maskCfZwnj | UProps.maskCfZwj;
  }

  static const int isLigBase = 0x10;

  void setLigPropsForLigature(int i, int ligId, int numComps) =>
      setLigProps(i, (ligId << 5) | isLigBase | (numComps & 0x0F));
  void setLigPropsForMark(int i, int ligId, int comp) =>
      setLigProps(i, (ligId << 5) | (comp & 0x0F));
  void setLigPropsForComponent(int i, int comp) =>
      setLigPropsForMark(i, 0, comp);
  int ligId(int i) => ligProps(i) >> 5;
  bool _ligatedInternal(int i) => (ligProps(i) & isLigBase) != 0;
  int ligComp(int i) => _ligatedInternal(i) ? 0 : ligProps(i) & 0x0F;
  int ligNumComps(int i) =>
      ((glyphProps(i) & GlyphProps.ligature) != 0 && _ligatedInternal(i))
      ? ligProps(i) & 0x0F
      : 1;

  /// `_hb_glyph_info_get_lig_num_comps_in_ligation`.
  int ligNumCompsInLigation(int i) =>
      (multiplied(i) && ligComp(i) != 0) ? 0 : ligNumComps(i);

  // Same helpers on out-buffer entries.
  int oLigId(int i) => oLigProps(i) >> 5;
  int oLigComp(int i) =>
      (oLigProps(i) & isLigBase) != 0 ? 0 : oLigProps(i) & 0x0F;

  int allocateLigId() {
    var id = nextSerial() & 7;
    while (id == 0) {
      id = nextSerial() & 7;
    }
    return id;
  }

  bool isBaseGlyph(int i) => (var1[i] & GlyphProps.baseGlyph) != 0;
  bool isLigature(int i) => (var1[i] & GlyphProps.ligature) != 0;
  bool isMark(int i) => (var1[i] & GlyphProps.mark) != 0;
  bool ligated(int i) => (var1[i] & GlyphProps.ligated) != 0;
  bool multiplied(int i) => (var1[i] & GlyphProps.multiplied) != 0;
  bool ligatedAndDidntMultiply(int i) => ligated(i) && !multiplied(i);
  void clearLigatedAndMultiplied(int i) =>
      var1[i] &= ~(GlyphProps.ligated | GlyphProps.multiplied);
  void clearSubstituted(int i) => var1[i] &= ~GlyphProps.substituted;
  bool oIsMark(int i) => (oVar1[i] & GlyphProps.mark) != 0;

  // ---- Out-buffer machinery --------------------------------------------------

  void clearOutput() {
    haveOutput = true;
    havePositions = false;
    idx = 0;
    outLen = 0;
    _aliasOut();
  }

  void clearPositions() {
    haveOutput = false;
    havePositions = true;
    outLen = 0;
    _aliasOut();
    xAdvance.fillRange(0, len, 0);
    yAdvance.fillRange(0, len, 0);
    xOffset.fillRange(0, len, 0);
    yOffset.fillRange(0, len, 0);
    posVar.fillRange(0, len, 0);
  }

  bool makeRoomFor(int numIn, int numOut) {
    if (!ensure(outLen + numOut)) return false;
    if (_outIsInfo && outLen + numOut > idx + numIn) {
      oCp = _sCp;
      oMask = _sMask;
      oCluster = _sCluster;
      oVar1 = _sVar1;
      oVar2 = _sVar2;
      _outIsInfo = false;
      oCp.setRange(0, outLen, cp);
      oMask.setRange(0, outLen, mask);
      oCluster.setRange(0, outLen, cluster);
      oVar1.setRange(0, outLen, var1);
      oVar2.setRange(0, outLen, var2);
    }
    return true;
  }

  bool shiftForward(int count) {
    if (!ensure(len + count)) return false;
    maxOps -= len - idx;
    if (maxOps < 0) {
      successful = false;
      return false;
    }
    final n = len - idx;
    cp.setRange(idx + count, idx + count + n, cp, idx);
    mask.setRange(idx + count, idx + count + n, mask, idx);
    cluster.setRange(idx + count, idx + count + n, cluster, idx);
    var1.setRange(idx + count, idx + count + n, var1, idx);
    var2.setRange(idx + count, idx + count + n, var2, idx);
    if (idx + count > len) {
      for (var i = len; i < idx + count; i++) {
        cp[i] = mask[i] = cluster[i] = var1[i] = var2[i] = 0;
      }
    }
    len += count;
    idx += count;
    return true;
  }

  void _copyInfoToOut(int to, int from) {
    oCp[to] = cp[from];
    oMask[to] = mask[from];
    oCluster[to] = cluster[from];
    oVar1[to] = var1[from];
    oVar2[to] = var2[from];
  }

  bool sync() {
    var ret = false;
    if (!successful || !nextGlyphs(len - idx)) {
      // reset
    } else {
      if (!_outIsInfo) {
        final tCp = cp, tMask = mask, tCl = cluster, tV1 = var1, tV2 = var2;
        cp = oCp;
        mask = oMask;
        cluster = oCluster;
        var1 = oVar1;
        var2 = oVar2;
        _sCp = tCp;
        _sMask = tMask;
        _sCluster = tCl;
        _sVar1 = tV1;
        _sVar2 = tV2;
      }
      len = outLen;
      ret = true;
    }
    haveOutput = false;
    outLen = 0;
    _aliasOut();
    idx = 0;
    return ret;
  }

  int syncSoFar() {
    final hadOutput = haveOutput;
    final outI = outLen;
    final i = idx;
    final oldIdx = idx;
    if (sync()) {
      idx = outI;
    } else {
      idx = i;
    }
    if (hadOutput) {
      haveOutput = true;
      outLen = idx;
    }
    return idx - oldIdx;
  }

  bool moveTo(int i) {
    if (!haveOutput) {
      idx = i;
      return true;
    }
    if (!successful) return false;
    if (outLen < i) {
      final count = i - outLen;
      if (!makeRoomFor(count, count)) return false;
      maxOps -= count;
      if (maxOps < 0) {
        successful = false;
        return false;
      }
      oCp.setRange(outLen, outLen + count, cp, idx);
      oMask.setRange(outLen, outLen + count, mask, idx);
      oCluster.setRange(outLen, outLen + count, cluster, idx);
      oVar1.setRange(outLen, outLen + count, var1, idx);
      oVar2.setRange(outLen, outLen + count, var2, idx);
      idx += count;
      outLen += count;
    } else if (outLen > i) {
      final count = outLen - i;
      if (idx < count && !shiftForward(count - idx)) return false;
      maxOps -= count;
      if (maxOps < 0) {
        successful = false;
        return false;
      }
      idx -= count;
      outLen -= count;
      cp.setRange(idx, idx + count, oCp, outLen);
      mask.setRange(idx, idx + count, oMask, outLen);
      cluster.setRange(idx, idx + count, oCluster, outLen);
      var1.setRange(idx, idx + count, oVar1, outLen);
      var2.setRange(idx, idx + count, oVar2, outLen);
    }
    return true;
  }

  bool replaceGlyphs(int numIn, int numOut, List<int> glyphData) {
    if (!makeRoomFor(numIn, numOut)) return false;
    mergeClusters(idx, idx + numIn);
    // orig_info = idx < len ? cur() : prev()
    final bool fromInfo = idx < len;
    final src = fromInfo ? idx : (outLen != 0 ? outLen - 1 : 0);
    final sMask = fromInfo ? mask[src] : oMask[src];
    final sCluster = fromInfo ? cluster[src] : oCluster[src];
    final sV1 = fromInfo ? var1[src] : oVar1[src];
    final sV2 = fromInfo ? var2[src] : oVar2[src];
    var p = outLen;
    for (var i = 0; i < numOut; i++) {
      oCp[p] = glyphData[i];
      oMask[p] = sMask;
      oCluster[p] = sCluster;
      oVar1[p] = sV1;
      oVar2[p] = sV2;
      p++;
    }
    idx += numIn;
    outLen += numOut;
    return true;
  }

  bool replaceGlyph(int glyph) {
    if (!makeRoomFor(1, 1)) return false;
    mergeClusters(idx, idx + 1);
    final fromInfo = idx < len;
    final src = fromInfo ? idx : (outLen != 0 ? outLen - 1 : 0);
    if (fromInfo) {
      _copyInfoToOut(outLen, src);
    } else {
      oMask[outLen] = oMask[src];
      oCluster[outLen] = oCluster[src];
      oVar1[outLen] = oVar1[src];
      oVar2[outLen] = oVar2[src];
    }
    oCp[outLen] = glyph;
    idx++;
    outLen++;
    return true;
  }

  bool outputGlyph(int glyph) {
    if (!makeRoomFor(0, 1)) return false;
    final fromInfo = idx < len;
    final src = fromInfo ? idx : (outLen != 0 ? outLen - 1 : 0);
    if (fromInfo) {
      _copyInfoToOut(outLen, src);
    } else {
      oMask[outLen] = oMask[src];
      oCluster[outLen] = oCluster[src];
      oVar1[outLen] = oVar1[src];
      oVar2[outLen] = oVar2[src];
    }
    oCp[outLen] = glyph;
    outLen++;
    return true;
  }

  /// `output_info` with explicit fields.
  bool outputInfo(int codepoint, int m, int cl, int v1, int v2) {
    if (!makeRoomFor(0, 1)) return false;
    oCp[outLen] = codepoint;
    oMask[outLen] = m;
    oCluster[outLen] = cl;
    oVar1[outLen] = v1;
    oVar2[outLen] = v2;
    outLen++;
    return true;
  }

  bool copyGlyph() =>
      outputInfo(cp[idx], mask[idx], cluster[idx], var1[idx], var2[idx]);

  bool nextGlyph() {
    if (haveOutput) {
      if (!_outIsInfo || outLen != idx) {
        if (!makeRoomFor(1, 1)) return false;
        _copyInfoToOut(outLen, idx);
      }
      outLen++;
    }
    idx++;
    return true;
  }

  bool nextGlyphs(int n) {
    if (haveOutput) {
      if (!_outIsInfo || outLen != idx) {
        if (!makeRoomFor(n, n)) return false;
        oCp.setRange(outLen, outLen + n, cp, idx);
        oMask.setRange(outLen, outLen + n, mask, idx);
        oCluster.setRange(outLen, outLen + n, cluster, idx);
        oVar1.setRange(outLen, outLen + n, var1, idx);
        oVar2.setRange(outLen, outLen + n, var2, idx);
      }
      outLen += n;
    }
    idx += n;
    return true;
  }

  void skipGlyph() => idx++;

  int backtrackLen() => haveOutput ? outLen : idx;
  int lookaheadLen() => len - idx;

  void resetMasks(int m) {
    for (var j = 0; j < len; j++) {
      mask[j] = m;
    }
  }

  void addMasks(int m) {
    for (var j = 0; j < len; j++) {
      mask[j] |= m;
    }
  }

  void setMasks(int value, int m, int clusterStart, int clusterEnd) {
    if (m == 0) return;
    final notMask = ~m & 0xFFFFFFFF;
    value &= m;
    maxOps -= len;
    if (maxOps < 0) successful = false;
    if (clusterStart == 0 && clusterEnd == 0xFFFFFFFF) {
      for (var i = 0; i < len; i++) {
        mask[i] = (mask[i] & notMask) | value;
      }
      return;
    }
    for (var i = 0; i < len; i++) {
      if (clusterStart <= cluster[i] && cluster[i] < clusterEnd) {
        mask[i] = (mask[i] & notMask) | value;
      }
    }
  }

  // ---- Clusters -------------------------------------------------------------

  void _setCluster(Uint32List cl, Uint32List ms, int i, int c, [int m = 0]) {
    if (cl[i] != c) {
      ms[i] = (ms[i] & ~GlyphFlags.defined) | (m & GlyphFlags.defined);
    }
    cl[i] = c;
  }

  void setClusterInfo(int i, int c, [int m = 0]) =>
      _setCluster(cluster, mask, i, c, m);

  void mergeClusters(int start, int end) {
    if (end - start < 2) return;
    if (!ClusterLevel.isMonotone(clusterLevel)) {
      unsafeToBreak(start, end);
      return;
    }
    _mergeClustersImpl(start, end);
  }

  void mergeGraphemeClusters(int start, int end) {
    if (end - start < 2) return;
    if (!ClusterLevel.isGraphemes(clusterLevel)) {
      unsafeToBreak(start, end);
      return;
    }
    _mergeClustersImpl(start, end);
  }

  void _mergeClustersImpl(int start, int end) {
    if (!successful) return;
    var c = cluster[start];
    for (var i = start + 1; i < end; i++) {
      if (cluster[i] < c) c = cluster[i];
    }
    if (c != cluster[end - 1]) {
      while (end < len && cluster[end - 1] == cluster[end]) {
        end++;
      }
    }
    if (c != cluster[start]) {
      while (idx < start && cluster[start - 1] == cluster[start]) {
        start--;
      }
    }
    var j = outLen;
    if (idx == start && cluster[start] != c) {
      for (; j != 0 && oCluster[j - 1] == cluster[start]; j--) {
        _setCluster(oCluster, oMask, j - 1, c);
      }
    }
    maxOps -= (end - start) + (outLen - j);
    if (maxOps < 0) successful = false;
    for (var i = start; i < end; i++) {
      _setCluster(cluster, mask, i, c);
    }
  }

  void mergeOutClusters(int start, int end) {
    if (end - start < 2) return;
    if (!ClusterLevel.isMonotone(clusterLevel)) return;
    _mergeOutClustersImpl(start, end);
  }

  void mergeOutGraphemeClusters(int start, int end) {
    if (end - start < 2) return;
    if (!ClusterLevel.isGraphemes(clusterLevel)) {
      unsafeToBreakInOutbuffer(start, end);
      return;
    }
    _mergeOutClustersImpl(start, end);
  }

  void _mergeOutClustersImpl(int start, int end) {
    if (!successful) return;
    var c = oCluster[start];
    for (var i = start + 1; i < end; i++) {
      if (oCluster[i] < c) c = oCluster[i];
    }
    if (c != oCluster[start]) {
      while (start != 0 && oCluster[start - 1] == oCluster[start]) {
        start--;
      }
    }
    if (c != oCluster[end - 1]) {
      while (end < outLen && oCluster[end - 1] == oCluster[end]) {
        end++;
      }
    }
    var j = idx;
    if (end == outLen) {
      for (; j < len && cluster[j] == oCluster[end - 1]; j++) {
        _setCluster(cluster, mask, j, c);
      }
    }
    maxOps -= (end - start) + (j - idx);
    if (maxOps < 0) successful = false;
    for (var i = start; i < end; i++) {
      _setCluster(oCluster, oMask, i, c);
    }
  }

  void deleteGlyph() {
    final c = cluster[idx];
    if ((idx + 1 < len && c == cluster[idx + 1]) ||
        (outLen != 0 && c == oCluster[outLen - 1])) {
      // Cluster survives.
    } else if (outLen != 0) {
      if (c < oCluster[outLen - 1] && successful) {
        final m = mask[idx];
        final old = oCluster[outLen - 1];
        var i = outLen;
        for (; i != 0 && oCluster[i - 1] == old; i--) {
          _setCluster(oCluster, oMask, i - 1, c, m);
        }
        maxOps -= outLen - i;
        if (maxOps < 0) successful = false;
      }
    } else if (idx + 1 < len) {
      mergeClusters(idx, idx + 2);
    }
    skipGlyph();
  }

  void _copyInfoPos(int to, int from) {
    cp[to] = cp[from];
    mask[to] = mask[from];
    cluster[to] = cluster[from];
    var1[to] = var1[from];
    var2[to] = var2[from];
    xAdvance[to] = xAdvance[from];
    yAdvance[to] = yAdvance[from];
    xOffset[to] = xOffset[from];
    yOffset[to] = yOffset[from];
    posVar[to] = posVar[from];
  }

  void deleteGlyphsInplace(bool Function(int i) filter) {
    var j = 0;
    final count = len;
    for (var i = 0; i < count; i++) {
      if (filter(i)) {
        final c = cluster[i];
        if (i + 1 < count && c == cluster[i + 1]) continue;
        if (j != 0) {
          if (c < cluster[j - 1] && successful) {
            final m = mask[i];
            final old = cluster[j - 1];
            var k = j;
            for (; k != 0 && cluster[k - 1] == old; k--) {
              _setCluster(cluster, mask, k - 1, c, m);
            }
            maxOps -= j - k;
            if (maxOps < 0) successful = false;
          }
          continue;
        }
        if (i + 1 < count) mergeClusters(i, i + 2);
        continue;
      }
      if (j != i) _copyInfoPos(j, i);
      j++;
    }
    len = j;
  }

  // ---- Glyph flags ----------------------------------------------------------

  int _findMinCluster(Uint32List cl, int start, int end, [int c = 0xFFFFFFFF]) {
    if (start == end) return c;
    if (!ClusterLevel.isMonotone(clusterLevel)) {
      for (var i = start; i < end; i++) {
        if (cl[i] < c) c = cl[i];
      }
      return c;
    }
    final m = cl[start] < cl[end - 1] ? cl[start] : cl[end - 1];
    return c < m ? c : m;
  }

  void _setGlyphFlagsInfos(
    Uint32List cl,
    Uint32List ms,
    int start,
    int end,
    int c,
    int m,
  ) {
    if (start == end) return;
    maxOps -= end - start;
    if (maxOps < 0) successful = false;
    final first = cl[start];
    final last = cl[end - 1];
    if (!ClusterLevel.isMonotone(clusterLevel) || (c != first && c != last)) {
      for (var i = start; i < end; i++) {
        if (c != cl[i]) ms[i] |= m;
      }
      return;
    }
    if (c == first) {
      for (var i = end; start < i && cl[i - 1] != first; i--) {
        ms[i - 1] |= m;
      }
    } else {
      for (var i = start; i < end && cl[i] != last; i++) {
        ms[i] |= m;
      }
    }
  }

  void _setGlyphFlags(int m, int start, int end, bool interior, bool fromOut) {
    if (end != 0x7FFFFFFF && (end - start > 255 || end < start)) return;
    if (end > len) end = len;
    if (interior && !fromOut && end - start < 2) return;
    if (!fromOut || !haveOutput) {
      if (!interior) {
        for (var i = start; i < end; i++) {
          mask[i] |= m;
        }
      } else {
        final c = _findMinCluster(cluster, start, end);
        _setGlyphFlagsInfos(cluster, mask, start, end, c, m);
      }
    } else {
      if (!interior) {
        for (var i = start; i < outLen; i++) {
          oMask[i] |= m;
        }
        for (var i = idx; i < end; i++) {
          mask[i] |= m;
        }
      } else {
        var c = _findMinCluster(cluster, idx, end);
        c = _findMinCluster(oCluster, start, outLen, c);
        _setGlyphFlagsInfos(oCluster, oMask, start, outLen, c, m);
        _setGlyphFlagsInfos(cluster, mask, idx, end, c, m);
      }
    }
  }

  /// Both endpoints are out-buffer indices.
  void unsafeToBreakInOutbuffer(int start, int end) {
    if (end - start < 2) return;
    final c = _findMinCluster(oCluster, start, end);
    _setGlyphFlagsInfos(
      oCluster,
      oMask,
      start,
      end,
      c,
      GlyphFlags.unsafeToBreak | GlyphFlags.unsafeToConcat,
    );
  }

  void unsafeToBreak([int start = 0, int end = 0x7FFFFFFF]) => _setGlyphFlags(
    GlyphFlags.unsafeToBreak | GlyphFlags.unsafeToConcat,
    start,
    end,
    true,
    false,
  );

  void safeToInsertTatweel([int start = 0, int end = 0x7FFFFFFF]) {
    if (flags & BufferFlags.produceSafeToInsertTatweel == 0) {
      unsafeToBreak(start, end);
      return;
    }
    _setGlyphFlags(GlyphFlags.safeToInsertTatweel, start, end, true, false);
  }

  void unsafeToConcat([int start = 0, int end = 0x7FFFFFFF]) {
    if (flags & BufferFlags.produceUnsafeToConcat == 0) return;
    _setGlyphFlags(GlyphFlags.unsafeToConcat, start, end, false, false);
  }

  void unsafeToBreakFromOutbuffer([int start = 0, int end = 0x7FFFFFFF]) =>
      _setGlyphFlags(
        GlyphFlags.unsafeToBreak | GlyphFlags.unsafeToConcat,
        start,
        end,
        true,
        true,
      );

  void unsafeToConcatFromOutbuffer([int start = 0, int end = 0x7FFFFFFF]) {
    if (flags & BufferFlags.produceUnsafeToConcat == 0) return;
    _setGlyphFlags(GlyphFlags.unsafeToConcat, start, end, false, true);
  }

  // ---- Reordering -----------------------------------------------------------

  void _swap(Uint32List a, int i, int j) {
    final t = a[i];
    a[i] = a[j];
    a[j] = t;
  }

  void _swapI(Int32List a, int i, int j) {
    final t = a[i];
    a[i] = a[j];
    a[j] = t;
  }

  void reverseRange(int start, int end) {
    if (end - start < 2) return;
    var i = start, j = end - 1;
    while (i < j) {
      _swap(cp, i, j);
      _swap(mask, i, j);
      _swap(cluster, i, j);
      _swap(var1, i, j);
      _swap(var2, i, j);
      if (havePositions) {
        _swapI(xAdvance, i, j);
        _swapI(yAdvance, i, j);
        _swapI(xOffset, i, j);
        _swapI(yOffset, i, j);
        _swapI(posVar, i, j);
      }
      i++;
      j--;
    }
  }

  void reverse() {
    if (len == 0) return;
    reverseRange(0, len);
  }

  void reverseGroups(bool Function(int a, int b) group, bool merge) {
    if (len == 0) return;
    var start = 0;
    var i = 1;
    for (; i < len; i++) {
      if (!group(i - 1, i)) {
        if (merge) mergeClusters(start, i);
        reverseRange(start, i);
        start = i;
      }
    }
    if (merge) mergeClusters(start, i);
    reverseRange(start, i);
    reverse();
  }

  void reverseClusters() =>
      reverseGroups((a, b) => cluster[a] == cluster[b], false);

  int groupEnd(int start, bool Function(int a, int b) group) {
    while (++start < len && group(start - 1, start)) {}
    return start;
  }

  int clusterEnd(int start) {
    while (++start < len && cluster[start - 1] == cluster[start]) {}
    return start;
  }

  int graphemeEnd(int start) {
    while (++start < len && isContinuation(start)) {}
    return start;
  }

  /// Insertion sort with cluster merging (`hb_buffer_t::sort`).
  void sort(int start, int end, int Function(int a, int b) compar) {
    for (var i = start + 1; i < end; i++) {
      var j = i;
      while (j > start && compar(j - 1, i) > 0) {
        j--;
      }
      if (i == j) continue;
      mergeClusters(j, i + 1);
      final tCp = cp[i],
          tM = mask[i],
          tC = cluster[i],
          t1 = var1[i],
          t2 = var2[i];
      for (var k = i; k > j; k--) {
        cp[k] = cp[k - 1];
        mask[k] = mask[k - 1];
        cluster[k] = cluster[k - 1];
        var1[k] = var1[k - 1];
        var2[k] = var2[k - 1];
      }
      cp[j] = tCp;
      mask[j] = tM;
      cluster[j] = tC;
      var1[j] = t1;
      var2[j] = t2;
    }
  }

  /// Swap two info entries (used by shapers).
  void swapInfo(int i, int j) {
    _swap(cp, i, j);
    _swap(mask, i, j);
    _swap(cluster, i, j);
    _swap(var1, i, j);
    _swap(var2, i, j);
  }

  /// Copy info entry [from] to [to] (in the info array).
  void copyInfo(int to, int from) {
    cp[to] = cp[from];
    mask[to] = mask[from];
    cluster[to] = cluster[from];
    var1[to] = var1[from];
    var2[to] = var2[from];
  }

  void clearGlyphFlags([int m = 0]) {
    for (var i = 0; i < len; i++) {
      mask[i] = (mask[i] & ~GlyphFlags.defined) | (m & GlyphFlags.defined);
    }
  }

  /// Digest of all current glyph codepoints.
  void collectDigest(void Function(int g) add) {
    for (var i = 0; i < len; i++) {
      add(cp[i]);
    }
  }
}
