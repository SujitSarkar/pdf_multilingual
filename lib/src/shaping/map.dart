// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-map.hh, hb-ot-map.cc, hb-ot-layout.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/font.dart';
import '../opentype/layout.dart';
import 'buffer.dart';
import 'font_instance.dart';
import 'ot_tag.dart';
import 'plan.dart';
import 'types.dart';

/// Feature flags (`hb_ot_map_feature_flags_t`).
abstract final class FeatureFlags {
  static const int none = 0x0;
  static const int global = 0x1;
  static const int hasFallback = 0x2;
  static const int manualZwnj = 0x4;
  static const int manualZwj = 0x8;
  static const int manualJoiners = manualZwnj | manualZwj;
  static const int globalManualJoiners = global | manualJoiners;
  static const int globalHasFallback = global | hasFallback;
  static const int globalSearch = 0x10;
  static const int random = 0x20;
  static const int perSyllable = 0x40;
}

const int mapMaxBits = 8;
const int mapMaxValue = (1 << mapMaxBits) - 1;

/// A GSUB/GPOS pause callback. Returns true if the buffer changed.
typedef PauseFunc =
    bool Function(ShapePlan plan, FontInstance font, Buffer buffer);

final class FeatureMap {
  int tag = 0;
  final List<int> index = [notFoundIndex, notFoundIndex];
  final List<int> stage = [0, 0];
  int shift = 0;
  int mask = 0;
  int oneMask = 0;
  bool needsFallback = false;
  bool autoZwnj = true;
  bool autoZwj = true;
  bool random = false;
  bool perSyllable = false;
  bool isGlobal = false;
}

final class LookupMap {
  LookupMap(
    this.index,
    this.mask,
    this.autoZwnj,
    this.autoZwj,
    this.random,
    this.perSyllable,
    this.featureTag,
  );
  final int index;
  int mask;
  bool autoZwnj;
  bool autoZwj;
  final bool random;
  final bool perSyllable;
  final int featureTag;
}

final class StageMap {
  StageMap(this.lastLookup, this.pauseFunc);
  final int lastLookup;
  final PauseFunc? pauseFunc;
}

/// `hb_ot_map_t`.
final class OtMap {
  final List<int> chosenScript = [0, 0];
  final List<bool> foundScript = [false, false];
  int globalMask = 0;
  final List<FeatureMap> features = [];
  final List<List<LookupMap>> lookups = [[], []];
  final List<List<StageMap>> stages = [[], []];

  FeatureMap? _find(int tag) {
    var lo = 0, hi = features.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final t = features[mid].tag;
      if (tag < t) {
        hi = mid - 1;
      } else if (tag > t) {
        lo = mid + 1;
      } else {
        return features[mid];
      }
    }
    return null;
  }

  int getMask(int tag) => _find(tag)?.mask ?? 0;
  int getShift(int tag) => _find(tag)?.shift ?? 0;
  bool isGlobal(int tag) => _find(tag)?.isGlobal ?? false;
  bool needsFallback(int tag) => _find(tag)?.needsFallback ?? false;
  int get1Mask(int tag) => _find(tag)?.oneMask ?? 0;
  int getFeatureIndex(int table, int tag) =>
      _find(tag)?.index[table] ?? notFoundIndex;
}

final class _FeatureInfo {
  _FeatureInfo(
    this.tag,
    this.seq,
    this.maxValue,
    this.flags,
    this.defaultValue,
    this.stage0,
    this.stage1,
  );
  final int tag;
  final int seq;
  int maxValue;
  int flags;
  int defaultValue;
  int stage0;
  int stage1;
}

final class _StageInfo {
  _StageInfo(this.index, this.pauseFunc);
  final int index;
  final PauseFunc? pauseFunc;
}

/// `hb_ot_map_builder_t`.
final class OtMapBuilder {
  OtMapBuilder(this.face, this.direction, this.script, this.language) {
    final (scriptTags, languageTags) = otTagsFromScriptAndLanguage(
      script,
      language,
    );
    final tables = [face.gsub, face.gpos];
    for (var t = 0; t < 2; t++) {
      final table = tables[t];
      var found = false;
      var idx = notFoundIndex;
      var chosen = 0;
      for (final st in scriptTags) {
        final i = table.findScriptIndex(st);
        if (i != notFoundIndex) {
          idx = i;
          chosen = st;
          found = true;
          break;
        }
      }
      if (!found) {
        for (final st in const [tagDflt, tagDfltLang, tagLatn]) {
          final i = table.findScriptIndex(st);
          if (i != notFoundIndex) {
            idx = i;
            chosen = st;
            break;
          }
        }
      }
      foundScript[t] = found;
      scriptIndex[t] = idx;
      chosenScript[t] = chosen;
      var li = notFoundIndex;
      for (final lt in languageTags) {
        final i = table.findLangSysIndex(idx, lt);
        if (i != notFoundIndex) {
          li = i;
          break;
        }
      }
      if (li == notFoundIndex) {
        li = table.findLangSysIndex(idx, tagDfltLang);
      }
      languageIndex[t] = li;
    }
  }

  final OtFont face;
  final Direction direction;
  final int script;
  final String? language;

  final List<int> chosenScript = [0, 0];
  final List<bool> foundScript = [false, false];
  final List<int> scriptIndex = [notFoundIndex, notFoundIndex];
  final List<int> languageIndex = [notFoundIndex, notFoundIndex];
  final List<int> currentStage = [0, 0];
  final List<_FeatureInfo> _featureInfos = [];
  final List<List<_StageInfo>> _stages = [[], []];
  bool isSimple = false;

  LayoutTable _table(int i) => i == 0 ? face.gsub : face.gpos;

  void addFeature(int tag, [int flags = FeatureFlags.none, int value = 1]) {
    if (tag == 0) return;
    _featureInfos.add(
      _FeatureInfo(
        tag,
        _featureInfos.length + 1,
        value,
        flags,
        (flags & FeatureFlags.global) != 0 ? value : 0,
        currentStage[0],
        currentStage[1],
      ),
    );
  }

  void enableFeature(int tag, [int flags = FeatureFlags.none, int value = 1]) =>
      addFeature(tag, FeatureFlags.global | flags, value);

  void disableFeature(int tag) => addFeature(tag, FeatureFlags.global, 0);

  void addGsubPause(PauseFunc? f) => _addPause(0, f);
  void addGposPause(PauseFunc? f) => _addPause(1, f);

  void _addPause(int t, PauseFunc? f) {
    _stages[t].add(_StageInfo(currentStage[t], f));
    currentStage[t]++;
  }

  bool hasFeature(int tag) {
    for (var t = 0; t < 2; t++) {
      if (_findLangFeature(t, tag) != notFoundIndex) return true;
    }
    return false;
  }

  int _findLangFeature(int t, int tag) {
    final table = _table(t);
    for (final fi in table.langSysFeatureIndices(
      scriptIndex[t],
      languageIndex[t],
    )) {
      if (table.featureTag(fi) == tag) return fi;
    }
    return notFoundIndex;
  }

  void _addLookups(
    OtMap m,
    int t,
    int featureIndex,
    int variationsIndex,
    int mask, [
    bool autoZwnj = true,
    bool autoZwj = true,
    bool random = false,
    bool perSyllable = false,
    int featureTag = 0,
  ]) {
    final table = _table(t);
    final count = table.lookupCount;
    final varied = table.lookupVariations(
      featureIndex,
      variationsIndex,
      _coords,
      face.gdef.varStore,
    );
    for (final li
        in varied ?? table.featureLookups(featureIndex, variationsIndex)) {
      if (li >= count) continue;
      m.lookups[t].add(
        LookupMap(li, mask, autoZwnj, autoZwj, random, perSyllable, featureTag),
      );
    }
  }

  List<int> _coords = const [];

  /// Compiles the map. [coords] (normalized) evaluate FeatureVariations 1.1
  /// lookup conditions.
  void compile(
    OtMap m,
    List<int> variationsIndex, [
    List<int> coords = const [],
  ]) {
    _coords = coords;
    const globalBitShift = 31;
    const globalBitMask = 1 << globalBitShift;
    m.globalMask = globalBitMask;
    final requiredFeatureIndex = [0, 0];
    final requiredFeatureTag = [0, 0];
    final requiredFeatureStage = [0, 0];
    for (var t = 0; t < 2; t++) {
      m.chosenScript[t] = chosenScript[t];
      m.foundScript[t] = foundScript[t];
      final table = _table(t);
      final idx = table.requiredFeatureIndex(scriptIndex[t], languageIndex[t]);
      requiredFeatureIndex[t] = idx;
      requiredFeatureTag[t] = table.featureTag(idx);
    }

    // Sort features and merge duplicates.
    final f = _featureInfos;
    if (f.isNotEmpty) {
      if (!isSimple) {
        f.sort(
          (a, b) => a.tag != b.tag
              ? (a.tag < b.tag ? -1 : 1)
              : (a.seq < b.seq ? -1 : (a.seq > b.seq ? 1 : 0)),
        );
      }
      var j = 0;
      for (var i = 1; i < f.length; i++) {
        if (f[i].tag != f[j].tag) {
          f[++j] = f[i];
        } else {
          if (f[i].flags & FeatureFlags.global != 0) {
            f[j].flags |= FeatureFlags.global;
            f[j].maxValue = f[i].maxValue;
            f[j].defaultValue = f[i].defaultValue;
          } else {
            if (f[j].flags & FeatureFlags.global != 0) {
              f[j].flags ^= FeatureFlags.global;
            }
            if (f[i].maxValue > f[j].maxValue) f[j].maxValue = f[i].maxValue;
          }
          f[j].flags |= f[i].flags & FeatureFlags.hasFallback;
          if (f[i].stage0 < f[j].stage0) f[j].stage0 = f[i].stage0;
          if (f[i].stage1 < f[j].stage1) f[j].stage1 = f[i].stage1;
        }
      }
      f.length = j + 1;
    }

    // collect_features_map
    final featureIndices = <Map<int, int>>[{}, {}];
    for (var t = 0; t < 2; t++) {
      final table = _table(t);
      final list = table.langSysFeatureIndices(
        scriptIndex[t],
        languageIndex[t],
      );
      for (var i = list.length; i > 0; i--) {
        final fi = list[i - 1];
        featureIndices[t][table.featureTag(fi)] = fi;
      }
    }

    var nextBit = 4; // popcount(HB_GLYPH_FLAG_DEFINED) + 1
    for (final info in f) {
      int bitsNeeded;
      if ((info.flags & FeatureFlags.global) != 0 && info.maxValue == 1) {
        bitsNeeded = 0;
      } else {
        bitsNeeded = info.maxValue.bitLength;
        if (bitsNeeded > mapMaxBits) bitsNeeded = mapMaxBits;
      }
      if (info.maxValue == 0 || nextBit + bitsNeeded > globalBitShift) continue;
      var found = false;
      final featureIndex = [notFoundIndex, notFoundIndex];
      for (var t = 0; t < 2; t++) {
        if (requiredFeatureTag[t] == info.tag) {
          requiredFeatureStage[t] = t == 0 ? info.stage0 : info.stage1;
        }
        final idx = featureIndices[t][info.tag];
        if (idx != null) {
          featureIndex[t] = idx;
          found = true;
        }
      }
      if (!found && (info.flags & FeatureFlags.globalSearch) != 0) {
        for (var t = 0; t < 2; t++) {
          final table = _table(t);
          var idx = notFoundIndex;
          for (var i = 0; i < table.featureCount; i++) {
            if (table.featureTag(i) == info.tag) {
              idx = i;
              break;
            }
          }
          featureIndex[t] = idx;
          if (idx != notFoundIndex) found = true;
        }
      }
      if (!found && (info.flags & FeatureFlags.hasFallback) == 0) continue;

      final map = FeatureMap()
        ..tag = info.tag
        ..autoZwnj = (info.flags & FeatureFlags.manualZwnj) == 0
        ..autoZwj = (info.flags & FeatureFlags.manualZwj) == 0
        ..random = (info.flags & FeatureFlags.random) != 0
        ..perSyllable = (info.flags & FeatureFlags.perSyllable) != 0
        ..isGlobal = (info.flags & FeatureFlags.global) != 0;
      map.index[0] = featureIndex[0];
      map.index[1] = featureIndex[1];
      map.stage[0] = info.stage0;
      map.stage[1] = info.stage1;
      if ((info.flags & FeatureFlags.global) != 0 && info.maxValue == 1) {
        map.shift = globalBitShift;
        map.mask = globalBitMask;
      } else {
        map.shift = nextBit;
        map.mask = (1 << (nextBit + bitsNeeded)) - (1 << nextBit);
        nextBit += bitsNeeded;
        m.globalMask |= (info.defaultValue << map.shift) & map.mask;
      }
      map.oneMask = (1 << map.shift) & map.mask;
      map.needsFallback = !found;
      m.features.add(map);
    }
    if (isSimple) m.features.sort((a, b) => a.tag.compareTo(b.tag));

    addGsubPause(null);
    addGposPause(null);

    for (var t = 0; t < 2; t++) {
      final lookups = m.lookups[t];
      var stageIndex = 0;
      var lastNumLookups = 0;
      for (var stage = 0; stage < currentStage[t]; stage++) {
        if (requiredFeatureIndex[t] != notFoundIndex &&
            requiredFeatureStage[t] == stage) {
          _addLookups(
            m,
            t,
            requiredFeatureIndex[t],
            variationsIndex[t],
            globalBitMask,
          );
        }
        for (final feature in m.features) {
          if (feature.stage[t] == stage) {
            _addLookups(
              m,
              t,
              feature.index[t],
              variationsIndex[t],
              feature.mask,
              feature.autoZwnj,
              feature.autoZwj,
              feature.random,
              feature.perSyllable,
              feature.tag,
            );
          }
        }
        if (lastNumLookups + 1 < lookups.length) {
          final sub = lookups.sublist(lastNumLookups)
            ..sort((a, b) => a.index.compareTo(b.index));
          lookups.length = lastNumLookups;
          lookups.addAll(sub);
          var j = lastNumLookups;
          for (var i = j + 1; i < lookups.length; i++) {
            if (lookups[i].index != lookups[j].index) {
              lookups[++j] = lookups[i];
            } else {
              lookups[j].mask |= lookups[i].mask;
              lookups[j].autoZwnj &= lookups[i].autoZwnj;
              lookups[j].autoZwj &= lookups[i].autoZwj;
            }
          }
          lookups.length = j + 1;
        }
        lastNumLookups = lookups.length;
        if (stageIndex < _stages[t].length &&
            _stages[t][stageIndex].index == stage) {
          m.stages[t].add(
            StageMap(lastNumLookups, _stages[t][stageIndex].pauseFunc),
          );
          stageIndex++;
        }
      }
    }
  }
}
