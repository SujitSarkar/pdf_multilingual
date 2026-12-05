// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-layout-common.hh, hb-ot-layout-gsubgpos.hh, hb-ot-layout.cc, hb-ot-layout-gdef-table.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'layout_common.dart';
import 'reader.dart';

/// `Index::NOT_FOUND_INDEX`.
const int notFoundIndex = 0xFFFF;

/// Lookup flags.
abstract final class LookupFlag {
  static const int rightToLeft = 0x0001;
  static const int ignoreBaseGlyphs = 0x0002;
  static const int ignoreLigatures = 0x0004;
  static const int ignoreMarks = 0x0008;
  static const int ignoreFlags = 0x000E;
  static const int useMarkFilteringSet = 0x0010;
  static const int markAttachmentType = 0xFF00;
}

/// One lookup of a GSUB/GPOS table. Subtables are parsed lazily by the
/// shaping layer, which stores its accelerator in [accel].
final class Lookup {
  Lookup(this.type, this.props, this.subtableOffsets);

  static final Lookup empty = Lookup(0, 0, Int32List(0));

  /// Lookup type; for Extension lookups this is the extended type.
  final int type;

  /// `lookupFlag | markFilteringSet << 16` (HB `get_props`).
  final int props;

  /// Absolute offsets (within the table) of the (extension-resolved)
  /// subtables.
  final Int32List subtableOffsets;

  /// Cache slot used by the shaping engine.
  Object? accel;
}

/// The common GSUB/GPOS header: script, feature and lookup lists.
final class LayoutTable {
  LayoutTable._(
    this.reader,
    this.isGpos,
    this._scriptList,
    this._featureList,
    this._lookupList,
    this.featureVariations,
    this.lookups,
  );

  /// An empty table.
  factory LayoutTable.empty(bool isGpos) => LayoutTable._(
    null,
    isGpos,
    -1,
    -1,
    -1,
    FeatureVariations.empty,
    const [],
  );

  /// Parses a GSUB (`isGpos == false`) or GPOS table. Malformed tables yield
  /// an empty table, like HarfBuzz's sanitizer.
  factory LayoutTable.parse(FontReader? reader, bool isGpos) {
    if (reader == null) return LayoutTable.empty(isGpos);
    final budget = ReadBudget.forTable(reader.length);
    final r = reader.withBudget(budget);
    return budget.parsing(() => _parse(r, isGpos));
  }

  static LayoutTable _parse(FontReader r, bool isGpos) {
    try {
      final major = r.u16(0);
      final minor = r.u16(2);
      if (major != 1) return LayoutTable.empty(isGpos);
      int checkOff(int o) {
        if (o == 0) return -1;
        if (o + 2 > r.length) return -1;
        return o;
      }

      final scriptList = checkOff(r.u16(4));
      final featureList = checkOff(r.u16(6));
      final lookupList = checkOff(r.u16(8));
      var fv = FeatureVariations.empty;
      if (minor >= 1 && r.inRange(10, 4)) {
        final o = r.u32(10);
        if (o != 0) fv = FeatureVariations.parse(r, o);
      }
      // Validate record arrays (sanitize-like).
      int validRecordList(int off, int recSize) {
        if (off < 0) return -1;
        final n = r.u16(off);
        if (!r.inRange(off + 2, n * recSize)) return -1;
        return off;
      }

      final sl = validRecordList(scriptList, 6);
      final fl = validRecordList(featureList, 6);
      final ll = validRecordList(lookupList, 2);
      final lookups = <Lookup>[];
      if (ll >= 0) {
        final n = r.u16(ll);
        for (var i = 0; i < n; i++) {
          lookups.add(_parseLookup(r, ll + r.u16(ll + 2 + 2 * i), isGpos));
        }
      }
      return LayoutTable._(r, isGpos, sl, fl, ll, fv, lookups);
    } on FontFormatException {
      return LayoutTable.empty(isGpos);
    }
  }

  static Lookup _parseLookup(FontReader r, int o, bool isGpos) {
    try {
      final type = r.u16(o);
      final flag = r.u16(o + 2);
      final count = r.u16(o + 4);
      if (!r.inRange(o + 6, count * 2)) return Lookup.empty;
      var props = flag;
      if (flag & LookupFlag.useMarkFilteringSet != 0) {
        props += r.u16(o + 6 + count * 2) << 16;
      }
      final extType = isGpos ? 9 : 7;
      final offs = Int32List(count);
      var effType = type;
      if (type == extType) {
        // Extension: all subtables must have the same type.
        var t0 = -1;
        for (var i = 0; i < count; i++) {
          final so = o + r.u16(o + 6 + 2 * i);
          if (r.u16(so) != 1) {
            offs[i] = -1;
            continue;
          }
          final t = r.u16(so + 2);
          final eo = so + r.u32(so + 4);
          if (t == extType) return Lookup.empty; // nested extension
          if (t0 == -1) {
            t0 = t;
          } else if (t != t0) {
            return Lookup.empty;
          }
          offs[i] = eo < r.length ? eo : -1;
        }
        effType = t0 == -1 ? 0 : t0;
      } else {
        for (var i = 0; i < count; i++) {
          final so = o + r.u16(o + 6 + 2 * i);
          offs[i] = so < r.length ? so : -1;
        }
      }
      return Lookup(effType, props, offs);
    } on FontFormatException {
      return Lookup.empty;
    }
  }

  final FontReader? reader;
  final bool isGpos;
  final int _scriptList;
  final int _featureList;
  // ignore: unused_field
  final int _lookupList;
  final FeatureVariations featureVariations;
  final List<Lookup> lookups;

  int get lookupCount => lookups.length;

  bool get isEmpty => reader == null;

  // ---- Scripts --------------------------------------------------------------

  int get scriptCount => _scriptList < 0 ? 0 : reader!.u16(_scriptList);

  int scriptTag(int i) => reader!.u32(_scriptList + 2 + 6 * i);

  /// Binary search over a sorted tag record array; returns index or
  /// [notFoundIndex].
  static int _bfind(FontReader r, int listOff, int tag) {
    var lo = 0;
    var hi = r.u16(listOff) - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final t = r.u32(listOff + 2 + 6 * mid);
      if (tag < t) {
        hi = mid - 1;
      } else if (tag > t) {
        lo = mid + 1;
      } else {
        return mid;
      }
    }
    return notFoundIndex;
  }

  /// `find_script_index`; returns index or [notFoundIndex].
  int findScriptIndex(int tag) {
    if (_scriptList < 0) return notFoundIndex;
    try {
      return _bfind(reader!, _scriptList, tag);
    } on FontFormatException {
      return notFoundIndex;
    }
  }

  /// Absolute offset of Script [i], or -1 for Null.
  int _scriptOffset(int i) {
    if (_scriptList < 0 || i == notFoundIndex) return -1;
    final r = reader!;
    if (i >= r.u16(_scriptList)) return -1;
    final o = r.u16(_scriptList + 2 + 6 * i + 4);
    if (o == 0) return -1;
    final abs = _scriptList + o;
    if (!r.inRange(abs, 4)) return -1;
    final n = r.u16(abs + 2);
    if (!r.inRange(abs + 4, n * 6)) return -1;
    return abs;
  }

  /// `Script::find_lang_sys_index`.
  int findLangSysIndex(int scriptIndex, int tag) {
    final s = _scriptOffset(scriptIndex);
    if (s < 0) return notFoundIndex;
    try {
      return _bfind(reader!, s + 2, tag);
    } on FontFormatException {
      return notFoundIndex;
    }
  }

  /// Absolute offset of the LangSys, or -1 for Null.
  int _langSysOffset(int scriptIndex, int langIndex) {
    final s = _scriptOffset(scriptIndex);
    if (s < 0) return -1;
    final r = reader!;
    int o;
    if (langIndex == notFoundIndex) {
      o = r.u16(s);
      if (o == 0) return -1;
    } else {
      if (langIndex >= r.u16(s + 2)) return -1;
      o = r.u16(s + 4 + 6 * langIndex + 4);
      if (o == 0) return -1;
    }
    final abs = s + o;
    if (!r.inRange(abs, 6)) return -1;
    final n = r.u16(abs + 4);
    if (!r.inRange(abs + 6, n * 2)) return -1;
    return abs;
  }

  /// Required feature index of a LangSys, or [notFoundIndex].
  int requiredFeatureIndex(int scriptIndex, int langIndex) {
    final l = _langSysOffset(scriptIndex, langIndex);
    if (l < 0) return notFoundIndex;
    return reader!.u16(l + 2);
  }

  /// Feature indices of a LangSys.
  List<int> langSysFeatureIndices(int scriptIndex, int langIndex) {
    final l = _langSysOffset(scriptIndex, langIndex);
    if (l < 0) return const [];
    final r = reader!;
    final n = r.u16(l + 4);
    return [for (var i = 0; i < n; i++) r.u16(l + 6 + 2 * i)];
  }

  // ---- Features -------------------------------------------------------------

  int get featureCount => _featureList < 0 ? 0 : reader!.u16(_featureList);

  /// `get_feature_tag`; 0 for invalid indices.
  int featureTag(int i) {
    if (_featureList < 0 || i == notFoundIndex) return 0;
    if (i >= featureCount) return 0;
    return reader!.u32(_featureList + 2 + 6 * i);
  }

  /// Absolute offset of the Feature table, or -1.
  int _featureOffset(int i) {
    if (_featureList < 0 || i == notFoundIndex || i >= featureCount) return -1;
    final o = reader!.u16(_featureList + 2 + 6 * i + 4);
    if (o == 0) return -1;
    return _featureList + o;
  }

  List<int> _featureLookups(int abs) {
    if (abs < 0) return const [];
    final r = reader!;
    try {
      final n = r.u16(abs + 2);
      if (!r.inRange(abs + 4, n * 2)) return const [];
      return [for (var i = 0; i < n; i++) r.u16(abs + 4 + 2 * i)];
    } on FontFormatException {
      return const [];
    }
  }

  /// Lookup indices of feature [featureIndex], honoring FeatureVariations
  /// record [variationsIndex] (`feature_with_variations_get_lookups`).
  List<int> featureLookups(int featureIndex, int variationsIndex) {
    if (variationsIndex != FeatureVariations.notFound) {
      final sub = featureVariations.findSubstitute(
        variationsIndex,
        featureIndex,
      );
      if (sub == -2) return const [];
      if (sub >= 0) return _featureLookups(sub);
    }
    return _featureLookups(_featureOffset(featureIndex));
  }

  /// FeatureVariations 1.1 lookup variations for [featureIndex], or null
  /// (`get_lookup_variations`).
  List<int>? lookupVariations(
    int featureIndex,
    int variationsIndex,
    List<int> coords,
    ItemVariationStore store,
  ) => featureVariations.hasLookupVariations
      ? featureVariations.lookupVariations(
          featureIndex,
          featureLookups(featureIndex, variationsIndex),
          coords,
          store,
        )
      : null;

  /// `find_variations_index`.
  int findVariationsIndex(List<int> coords, ItemVariationStore store) =>
      featureVariations.findIndex(coords, store);
}

/// GDEF table.
final class Gdef {
  Gdef._(
    this.reader,
    this.glyphClassDef,
    this.markAttachClassDef,
    this.markGlyphSets,
    this.varStore,
    this.hasGlyphClasses,
  );

  static final Gdef empty = Gdef._(
    null,
    ClassDef.empty,
    ClassDef.empty,
    const [],
    ItemVariationStore.empty,
    false,
  );

  factory Gdef.parse(FontReader? r) {
    if (r == null) return empty;
    try {
      final major = r.u16(0);
      final minor = r.u16(2);
      if (major != 1) return empty;
      final gcdOff = r.u16(4);
      final gcd = ClassDef.parse(r, gcdOff);
      final macd = ClassDef.parse(r, r.u16(10));
      final sets = <Coverage>[];
      if (minor >= 2 && r.inRange(12, 2)) {
        final o = r.u16(12);
        if (o != 0 && r.inRange(o, 4) && r.u16(o) == 1) {
          final n = r.u16(o + 2);
          if (r.inRange(o + 4, n * 4)) {
            for (var i = 0; i < n; i++) {
              final co = r.u32(o + 4 + 4 * i);
              sets.add(co == 0 ? Coverage.empty : Coverage.parse(r, o + co));
            }
          }
        }
      }
      var vs = ItemVariationStore.empty;
      if (minor >= 3 && r.inRange(14, 4)) {
        final o = r.u32(14);
        if (o != 0) vs = ItemVariationStore.parse(r, o);
      }
      return Gdef._(r, gcd, macd, sets, vs, gcdOff != 0);
    } on FontFormatException {
      return empty;
    }
  }

  final FontReader? reader;
  final ClassDef glyphClassDef;
  final ClassDef markAttachClassDef;
  final List<Coverage> markGlyphSets;
  final ItemVariationStore varStore;

  /// `has_glyph_classes`.
  final bool hasGlyphClasses;

  /// HB glyph props for [glyph] (`get_glyph_props`).
  int glyphProps(int glyph) {
    switch (glyphClassDef.get(glyph)) {
      case 1:
        return 2; // BASE_GLYPH
      case 2:
        return 4; // LIGATURE
      case 3:
        return 8 | (markAttachClassDef.get(glyph) << 8); // MARK
      default:
        return 0;
    }
  }

  /// `mark_set_covers`.
  int get markGlyphSetCount => markGlyphSets.length;

  bool markSetCovers(int setIndex, int glyph) =>
      setIndex < markGlyphSets.length &&
      markGlyphSets[setIndex].get(glyph) != notCovered;
}
