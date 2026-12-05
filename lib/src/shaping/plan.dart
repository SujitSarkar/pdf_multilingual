// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shape.cc, hb-ot-shape.hh, hb-shape-plan.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/font.dart';
import 'map.dart';
import 'ot_tag.dart';
import 'shapers/registry.dart';
import 'shapers/shaper.dart';
import 'types.dart';

int _t(String s) => tag4(s);

/// `hb_ot_shape_planner_t`.
final class ShapePlanner {
  ShapePlanner(this.face, this.direction, this.script, this.language)
    : map = OtMapBuilder(face, direction, script, language) {
    shaper = categorizeShaper(script, direction, map.chosenScript[0]);
    scriptZeroMarks = shaper.zeroWidthMarks != ZeroWidthMarks.none;
    scriptFallbackMarkPositioning = shaper.fallbackPosition;
  }

  final OtFont face;
  final Direction direction;
  final int script;
  final String? language;
  final OtMapBuilder map;
  late final Shaper shaper;
  late final bool scriptZeroMarks;
  late final bool scriptFallbackMarkPositioning;
}

/// `hb_ot_shape_plan_t`.
final class ShapePlan {
  ShapePlan._(
    this.face,
    this.direction,
    this.script,
    this.language,
    this.userFeatures,
  );

  final OtFont face;
  final Direction direction;
  final int script;
  final String? language;
  final List<Feature> userFeatures;

  late final Shaper shaper;
  final OtMap map = OtMap();
  Object? data;

  int fracMask = 0;
  int numrMask = 0;
  int dnomMask = 0;
  int rtlmMask = 0;
  int kernMask = 0;
  int trakMask = 0;
  bool requestedKerning = false;
  bool requestedTracking = false;
  bool hasFrac = false;
  bool hasVert = false;
  bool hasGposMark = false;
  bool zeroMarks = false;
  bool fallbackGlyphClasses = false;
  bool fallbackMarkPositioning = false;
  bool adjustMarkPositioningWhenZeroing = false;
  bool applyGpos = false;
  bool applyKern = false;
  bool applyFallbackKern = false;

  static const List<String> _commonFeatures = [
    'abvm', 'blwm', 'ccmp', 'locl', 'mark', 'mkmk', 'rlig', //
  ];
  static const List<int> _commonFlags = [
    FeatureFlags.global, FeatureFlags.global, FeatureFlags.global, //
    FeatureFlags.global, FeatureFlags.globalManualJoiners,
    FeatureFlags.globalManualJoiners, FeatureFlags.global,
  ];
  static const List<String> _horizontalFeatures = [
    'calt', 'clig', 'curs', 'dist', 'kern', 'liga', 'rclt', //
  ];
  static const List<int> _horizontalFlags = [
    FeatureFlags.global, FeatureFlags.global, FeatureFlags.global, //
    FeatureFlags.global, FeatureFlags.globalHasFallback, FeatureFlags.global,
    FeatureFlags.global,
  ];

  /// Builds (or fetches from the face cache) a plan.
  static ShapePlan create(
    OtFont face,
    Direction direction,
    int script,
    String? language,
    List<Feature> features,
    List<int> coords,
  ) {
    final vi = [
      face.gsub.findVariationsIndex(coords, face.gdef.varStore),
      face.gpos.findVariationsIndex(coords, face.gdef.varStore),
    ];
    final key = StringBuffer()
      ..write('plan:')
      ..write(direction.index)
      ..write(':')
      ..write(script)
      ..write(':')
      ..write(language ?? '')
      ..write(':')
      ..write(vi[0])
      ..write(':')
      ..write(vi[1]);
    if (face.gsub.featureVariations.hasLookupVariations ||
        face.gpos.featureVariations.hasLookupVariations) {
      // Lookup conditions depend on the coordinates themselves.
      key.write(':${coords.join(',')}');
    }
    for (final f in features) {
      key.write(':${f.tag},${f.value},${f.start},${f.end}');
    }
    final k = key.toString();
    final cached = face.shapingCache[k];
    if (cached is ShapePlan) return cached;
    final plan = ShapePlan._(
      face,
      direction,
      script,
      language,
      List.unmodifiable(features),
    );
    plan._init(vi, coords);
    if (face.shapingCache.length > 256) face.shapingCache.clear();
    face.shapingCache[k] = plan;
    return plan;
  }

  void _init(List<int> variationsIndex, List<int> coords) {
    final planner = ShapePlanner(face, direction, script, language);
    _collectFeatures(planner);
    _compile(planner, variationsIndex, coords);
    final dc = shaper.dataCreate;
    if (dc != null) data = dc(this);
  }

  void _collectFeatures(ShapePlanner planner) {
    final map = planner.map;
    map.isSimple = true;
    map.enableFeature(_t('rvrn'));
    map.addGsubPause(null);
    switch (planner.direction) {
      case Direction.ltr:
        map.enableFeature(_t('ltra'));
        map.enableFeature(_t('ltrm'));
      case Direction.rtl:
        map.enableFeature(_t('rtla'));
        map.addFeature(_t('rtlm'));
      default:
        break;
    }
    map.addFeature(_t('frac'));
    map.addFeature(_t('numr'));
    map.addFeature(_t('dnom'));
    map.enableFeature(_t('rand'), FeatureFlags.random, mapMaxValue);
    map.enableFeature(_t('Harf'));
    map.enableFeature(_t('HARF'));
    final cf = planner.shaper.collectFeatures;
    if (cf != null) {
      map.isSimple = false;
      cf(planner);
    }
    map.enableFeature(_t('Buzz'));
    map.enableFeature(_t('BUZZ'));
    for (var i = 0; i < _commonFeatures.length; i++) {
      map.addFeature(_t(_commonFeatures[i]), _commonFlags[i]);
    }
    if (planner.direction.isHorizontal) {
      for (var i = 0; i < _horizontalFeatures.length; i++) {
        map.addFeature(_t(_horizontalFeatures[i]), _horizontalFlags[i]);
      }
    } else {
      map.addFeature(_t('vkrn'), FeatureFlags.globalHasFallback, 0);
      map.enableFeature(_t('vert'), FeatureFlags.globalSearch);
    }
    if (userFeatures.isNotEmpty) map.isSimple = false;
    for (final f in userFeatures) {
      map.addFeature(
        f.tag,
        f.isGlobal ? FeatureFlags.global : FeatureFlags.none,
        f.value,
      );
    }
    final of = planner.shaper.overrideFeatures;
    if (of != null) of(planner);
  }

  void _compile(
    ShapePlanner planner,
    List<int> variationsIndex,
    List<int> coords,
  ) {
    shaper = planner.shaper;
    planner.map.compile(map, variationsIndex, coords);
    fracMask = map.get1Mask(_t('frac'));
    numrMask = map.get1Mask(_t('numr'));
    dnomMask = map.get1Mask(_t('dnom'));
    hasFrac = fracMask != 0 || (numrMask != 0 && dnomMask != 0);
    rtlmMask = map.get1Mask(_t('rtlm'));
    hasVert = map.get1Mask(_t('vert')) != 0;
    final kernTag = direction.isHorizontal ? _t('kern') : _t('vkrn');
    kernMask = map.getMask(kernTag);
    requestedKerning = kernMask != 0;
    final hasGposKern = map.getFeatureIndex(1, kernTag) != 0xFFFF;
    final disableGpos =
        shaper.gposTag != 0 && shaper.gposTag != map.chosenScript[1];

    if (!face.gdef.hasGlyphClasses) fallbackGlyphClasses = true;

    // AAT (morx/kerx/trak) is not supported; treated as absent.
    final hasGpos = !disableGpos && !face.gpos.isEmpty;
    applyGpos = hasGpos;
    final needsKerning = !hasGposKern || !applyGpos;
    if (needsKerning && face.kern.hasData) {
      applyKern = planner.scriptFallbackMarkPositioning;
    }
    applyFallbackKern =
        planner.scriptFallbackMarkPositioning && !(applyGpos || applyKern);
    zeroMarks =
        planner.scriptZeroMarks && (!applyKern || !face.kern.hasStateMachine);
    hasGposMark = applyGpos && map.get1Mask(_t('mark')) != 0;
    adjustMarkPositioningWhenZeroing =
        !applyGpos && (!applyKern || !face.kern.hasCrossStream);
    fallbackMarkPositioning =
        adjustMarkPositioningWhenZeroing &&
        planner.scriptFallbackMarkPositioning;
  }
}
