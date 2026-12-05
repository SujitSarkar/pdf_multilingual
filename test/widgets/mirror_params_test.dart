// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Each Ml* mirror must accept every parameter of the pdf widget it mirrors,
// so users only swap the class name. This catches drift when pdf adds
// parameters.
@TestOn('vm')
library;

// Mirrors are only used to compare constructor signatures in this VM test.
// ignore: deprecated_member_use
import 'dart:mirrors';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:test/test.dart';

Map<String, String> _params(MethodMirror m) => {
  for (final p in m.parameters)
    MirrorSystem.getName(p.simpleName): p.type.reflectedType.toString(),
};

MethodMirror _ctor(Type t, [String name = '']) {
  final c = reflectClass(t);
  final key = MirrorSystem.getSymbol(
    name.isEmpty
        ? MirrorSystem.getName(c.simpleName)
        : '${MirrorSystem.getName(c.simpleName)}.$name',
  );
  return c.declarations[key]! as MethodMirror;
}

MethodMirror _static(Type t, String name) =>
    reflectClass(t).staticMembers[Symbol(name)]!;

void _expectSuperset(MethodMirror original, MethodMirror mirror) {
  final o = _params(original);
  final m = _params(mirror);
  for (final e in o.entries) {
    expect(
      m,
      contains(e.key),
      reason: '${mirror.qualifiedName} lacks parameter ${e.key}',
    );
    expect(
      m[e.key],
      e.value,
      reason: '${mirror.qualifiedName}.${e.key} has a different type',
    );
  }
}

void main() {
  test('MlTableHelper.fromTextArray', () {
    _expectSuperset(
      _static(pw.TableHelper, 'fromTextArray'),
      _static(MlTableHelper, 'fromTextArray'),
    );
  });

  final pairs = <String, (MethodMirror, MethodMirror)>{
    'MlHeader': (_ctor(pw.Header), _ctor(MlHeader)),
    'MlParagraph': (_ctor(pw.Paragraph), _ctor(MlParagraph)),
    'MlBullet': (_ctor(pw.Bullet), _ctor(MlBullet)),
    'MlWatermark.text': (
      _ctor(pw.Watermark, 'text'),
      _ctor(MlWatermark, 'text'),
    ),
    'MlWatermark': (_ctor(pw.Watermark), _ctor(MlWatermark)),
    'MlTableOfContent': (_ctor(pw.TableOfContent), _ctor(MlTableOfContent)),
    'MlChartLegend': (_ctor(pw.ChartLegend), _ctor(MlChartLegend)),
    'MlTextField': (_ctor(pw.TextField), _ctor(MlTextField)),
  };
  for (final e in pairs.entries) {
    test(e.key, () => _expectSuperset(e.value.$1, e.value.$2));
  }

  test('MlText accepts every pw.Text parameter', () {
    final o = _params(_ctor(pw.Text));
    final m = _params(_ctor(MlText));
    // MlText breaks lines with UAX #14 (lineBreaker replaces lineSplitter);
    // hyphenation and tight glyph bounds are not supported.
    const unsupported = {'lineSplitter', 'hyphenation', 'tightBounds'};
    for (final k in o.keys) {
      if (unsupported.contains(k)) continue;
      expect(m, contains(k), reason: 'MlText lacks $k');
    }
  });
}
