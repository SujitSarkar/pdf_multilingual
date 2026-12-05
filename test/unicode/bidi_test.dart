// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

@Tags(['conformance'])
library;

import 'dart:typed_data';

import 'package:pdf_multilingual/src/bidi/bidi.dart';
import 'package:pdf_multilingual/src/unicode/props.dart';
import 'package:test/test.dart';

import 'ucd_data.dart';

bool _removed(int c) =>
    c == BidiClassValue.BN ||
    c == BidiClassValue.LRE ||
    c == BidiClassValue.RLE ||
    c == BidiClassValue.LRO ||
    c == BidiClassValue.RLO ||
    c == BidiClassValue.PDF;

void main() {
  final bidiTest = ucdFile('BidiTest.txt');
  test('BidiTest.txt', () {
    final classByName = {
      for (var i = 0; i < bidiClassNames.length; i++) bidiClassNames[i]: i,
    };
    var levels = <String>[];
    var reorder = <String>[];
    var pass = 0;
    var total = 0;
    final failures = <String>[];
    for (final raw in bidiTest!.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('@Levels:')) {
        levels = line.substring(8).trim().split(RegExp(r'\s+'));
        if (levels.length == 1 && levels[0].isEmpty) levels = [];
        continue;
      }
      if (line.startsWith('@Reorder:')) {
        final s = line.substring(9).trim();
        reorder = s.isEmpty ? [] : s.split(RegExp(r'\s+'));
        continue;
      }
      if (line.startsWith('@')) continue;
      final parts = line.split(';');
      final classes = Uint8List.fromList([
        for (final n in parts[0].trim().split(RegExp(r'\s+'))) classByName[n]!,
      ]);
      final bits = int.parse(parts[1].trim(), radix: 16);
      for (final (bit, pl) in [(1, -1), (2, 0), (4, 1)]) {
        if (bits & bit == 0) continue;
        total++;
        final (paraLevel, lv) = BidiResolver.resolveClasses(
          classes,
          paragraphLevel: pl,
        );
        BidiResolver.applyL1(classes, lv, paraLevel);
        final got = [
          for (var i = 0; i < lv.length; i++)
            _removed(classes[i]) ? 'x' : '${lv[i]}',
        ];
        final order = BidiResolver.reorder(lv).map((e) => '$e').toList();
        if (got.join(' ') == levels.join(' ') &&
            order.join(' ') == reorder.join(' ')) {
          pass++;
        } else if (failures.length < 20) {
          failures.add(
            '$line (para $pl): levels ${got.join(' ')} '
            'want ${levels.join(' ')}; order ${order.join(' ')} '
            'want ${reorder.join(' ')}',
          );
        }
      }
    }
    print('BidiTest.txt: $pass/$total');
    expect(failures, isEmpty, reason: failures.join('\n'));
    expect(pass, total);
  }, skip: bidiTest == null ? missingUcd('BidiTest.txt') : false);

  final charTest = ucdFile('BidiCharacterTest.txt');
  test('BidiCharacterTest.txt', () {
    var pass = 0;
    var total = 0;
    final failures = <String>[];
    for (final raw in charTest!.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final f = line.split(';');
      final cps = [
        for (final h in f[0].trim().split(RegExp(r'\s+')))
          int.parse(h, radix: 16),
      ];
      final dir = int.parse(f[1]);
      final wantPara = int.parse(f[2]);
      final wantLevels = f[3].trim();
      final wantOrder = f[4].trim();
      total++;
      final text = String.fromCharCodes(cps);
      final para = BidiParagraph.resolve(
        text,
        baseLevel: dir == 2 ? null : dir,
      );
      final unitLevels = para.lineLevels(0, text.length);
      // Code point index of each UTF-16 unit.
      final cpOfUnit = <int>[];
      final unitOfCp = <int>[];
      for (var i = 0; i < cps.length; i++) {
        unitOfCp.add(cpOfUnit.length);
        cpOfUnit.add(i);
        if (cps[i] > 0xFFFF) cpOfUnit.add(i);
      }
      final got = [
        for (var i = 0; i < cps.length; i++)
          _removed(bidiClass(cps[i])) ? 'x' : '${unitLevels[unitOfCp[i]]}',
      ].join(' ');
      final v2l = para.visualToLogical(0, text.length);
      final order = <int>[];
      for (final u in v2l) {
        final ci = cpOfUnit[u];
        if (unitOfCp[ci] != u) continue; // Second unit of a pair.
        if (_removed(bidiClass(cps[ci]))) continue;
        order.add(ci);
      }
      final gotOrder = order.join(' ');
      if (para.baseLevel == wantPara &&
          got == wantLevels &&
          gotOrder == wantOrder) {
        pass++;
      } else if (failures.length < 20) {
        failures.add('$line\n  got para ${para.baseLevel}; $got; $gotOrder');
      }
    }
    print('BidiCharacterTest.txt: $pass/$total');
    expect(failures, isEmpty, reason: failures.join('\n'));
    expect(pass, total);
  }, skip: charTest == null ? missingUcd('BidiCharacterTest.txt') : false);
}
