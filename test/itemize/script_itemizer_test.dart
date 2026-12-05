// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf_multilingual/src/itemize/script_itemizer.dart';
import 'package:pdf_multilingual/src/unicode/props.dart';
import 'package:test/test.dart';

typedef S = ScriptValue;

/// Runs as (substring, script code) pairs, for readable expectations.
List<(String, String)> runs(String text) => [
  for (final r in itemizeScripts(text))
    (text.substring(r.start, r.end), scriptCode(r.script)),
];

void main() {
  test('contradicting Script_Extensions before the first real script', () {
    // U+060C (Common, scx Arab…) then U+0952 (Inherited, scx Beng/Deva…)
    // leave no common candidate; this used to throw "No element".
    for (final t in [
      '\u060C\u0952\u0915',
      '\u060C\u0952',
      '\u0952\u060C\u0915',
      '\u0335\n\u064B*\u036A\u200E\u0934',
    ]) {
      final runs = itemizeScripts(t, 0, t.length).toList();
      expect(runs.first.start, 0);
      expect(runs.last.end, t.length);
      for (var i = 1; i < runs.length; i++) {
        expect(runs[i].start, runs[i - 1].end);
      }
    }
  });

  group('itemizeScripts', () {
    test('empty string', () {
      expect(itemizeScripts(''), isEmpty);
      expect(itemizeScripts('abc', 1, 1), isEmpty);
    });

    test('Bengali + English + digits + punctuation', () {
      expect(runs('আমি Bangla 123 বলি।'), [
        ('আমি ', 'Beng'),
        ('Bangla 123 ', 'Latn'),
        ('বলি।', 'Beng'), // Danda stays with Bengali (Script_Extensions).
      ]);
    });

    test('leading Common takes the following script', () {
      expect(runs('123, abc'), [('123, abc', 'Latn')]);
      expect(runs('"বাংলা"'), [('"বাংলা"', 'Beng')]);
    });

    test('all Common text is Zyyy', () {
      expect(runs('123 !?'), [('123 !?', 'Zyyy')]);
    });

    test('Arabic with numbers and brackets', () {
      expect(runs('العدد 123 (مثال) end'), [
        ('العدد 123 (مثال) ', 'Arab'),
        ('end', 'Latn'),
      ]);
      // Arabic-Indic digits have Script_Extensions {Arab, Thaa, Yezi}.
      expect(runs('رقم ١٢٣'), [('رقم ١٢٣', 'Arab')]);
    });

    test('closing bracket takes the script of its opening bracket', () {
      expect(runs('abc (বাংলা) def'), [
        ('abc (', 'Latn'),
        ('বাংলা', 'Beng'),
        (') def', 'Latn'),
      ]);
      expect(runs('বাংলা [abc] বাংলা'), [
        ('বাংলা [', 'Beng'),
        ('abc', 'Latn'),
        ('] বাংলা', 'Beng'),
      ]);
      // Brackets opened in the leading Common run are fixed up.
      expect(runs('(abc) বাংলা'), [('(abc) ', 'Latn'), ('বাংলা', 'Beng')]);
      // Canonical equivalents U+2329/U+3009 pair up.
      expect(runs('abc 〈বাংলা〉'), [
        ('abc 〈', 'Latn'),
        ('বাংলা', 'Beng'),
        ('〉', 'Latn'),
      ]);
    });

    test('danda after Latin uses Script_Extensions', () {
      expect(runs('abc।'), [('abc', 'Latn'), ('।', 'Beng')]);
      expect(runs('abc। हिन्दी'), [('abc', 'Latn'), ('। हिन्दी', 'Deva')]);
    });

    test('marks at text start and marks stay with their base', () {
      expect(runs('ঁabc'), [('ঁ', 'Beng'), ('abc', 'Latn')]);
      expect(runs('\u0301abc'), [('\u0301abc', 'Latn')]);
      // A Bengali sign after a Latin letter stays with its base.
      expect(runs('aাb'), [('aাb', 'Latn')]);
    });

    test('ZWJ / ZWNJ stay in the run', () {
      expect(runs('ক্\u200Dষ ক্\u200Cষ'), [('ক্\u200Dষ ক্\u200Cষ', 'Beng')]);
      expect(runs('\u200Dabc'), [('\u200Dabc', 'Latn')]);
    });

    test('emoji sequences are Common', () {
      expect(runs('hi 👍🏽 👨\u200D👩\u200D👧 there'), [
        ('hi 👍🏽 👨\u200D👩\u200D👧 there', 'Latn'),
      ]);
      expect(runs('👍 বাংলা'), [('👍 বাংলা', 'Beng')]);
    });

    test('CJK punctuation', () {
      expect(runs('日本語、テスト。'), [('日本語、', 'Hani'), ('テスト。', 'Kana')]);
      expect(runs('「中文」'), [('「中文」', 'Hani')]);
    });

    test('unpaired surrogates never throw', () {
      expect(runs('a\uD800b'), [('a\uD800b', 'Latn')]);
      expect(runs('\uDC00'), [('\uDC00', 'Zyyy')]);
      expect(runs('\uD83D'), [('\uD83D', 'Zyyy')]);
      expect(runs('বা\uDC00ং'), [('বা\uDC00ং', 'Beng')]);
    });

    test('supplementary-plane scripts', () {
      // Adlam letters (U+1E900...) are RTL and supplementary.
      expect(runs('abc 𞤀𞤁'), [('abc ', 'Latn'), ('𞤀𞤁', 'Adlm')]);
    });

    test('sub-range', () {
      final r = itemizeScripts('xxআমিyy', 2, 5);
      expect(r, [const ScriptRun(2, 5, S.Beng)]);
    });

    test('runs cover the range contiguously (1M chars, performance)', () {
      final unit = 'আমি Bangla ১২৩ (عربي 45) 日本語、テスト। 👍🏽 ';
      final sb = StringBuffer();
      while (sb.length < 1000000) {
        sb.write(unit);
      }
      final text = sb.toString();
      final sw = Stopwatch()..start();
      final r = itemizeScripts(text);
      sw.stop();
      expect(r.first.start, 0);
      expect(r.last.end, text.length);
      for (var i = 1; i < r.length; i++) {
        expect(r[i].start, r[i - 1].end);
        expect(r[i].script, isNot(r[i - 1].script));
      }
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('horizontalDirectionForScript', () {
    test('RTL, LTR and invalid', () {
      for (final s in [
        S.Arab,
        S.Hebr,
        S.Syrc,
        S.Thaa,
        S.Nkoo,
        S.Adlm,
        S.Rohg,
        S.Yezi,
        S.Gara,
        S.Sidt,
      ]) {
        expect(
          horizontalDirectionForScript(s),
          ScriptDirection.rtl,
          reason: scriptCode(s),
        );
      }
      for (final s in [S.Latn, S.Beng, S.Deva, S.Hani, S.Thai, S.Zyyy]) {
        expect(
          horizontalDirectionForScript(s),
          ScriptDirection.ltr,
          reason: scriptCode(s),
        );
      }
      for (final s in [S.Hung, S.Ital, S.Runr, S.Tfng]) {
        expect(
          horizontalDirectionForScript(s),
          ScriptDirection.invalid,
          reason: scriptCode(s),
        );
      }
    });
  });
}
