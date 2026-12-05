// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Script itemization: splits text into runs of a single script.
///
/// Resolution rules (in the spirit of ICU's `usc_` script runs and the
/// HarfBuzz/Chromium itemizers, extended with Script_Extensions):
///
/// 1. Characters with a real script (not Common, Inherited or Unknown) start
///    a new run when their script differs from the current run's script and
///    the current script is not among their Script_Extensions.
/// 2. Common and Unknown characters (spaces, punctuation, digits, symbols,
///    unassigned code points, unpaired surrogates) join the current run
///    (forward resolution). Common characters at the start of the text wait
///    for the first real script and take it (backward resolution). If the
///    whole text is Common, the single run is [ScriptValue.Zyyy].
/// 3. Combining marks (gc Mn/Mc/Me) and Inherited characters (ZWJ, ZWNJ,
///    variation selectors) always stay with their base, even when the mark
///    has an explicit script of its own. At the start of the text a mark
///    with a real script resolves the run to that script.
/// 4. Paired brackets (Bidi_Paired_Bracket) get the script of their opening
///    bracket: openers are pushed on a stack with the current script (or a
///    placeholder, fixed when the leading Common run resolves), and a
///    matching closer reopens that script if it differs from the current
///    one. So `abc (বাংলা) def` gives `abc (` Latin, `বাংলা` Bengali and
///    `) def` Latin.
/// 5. Common/Inherited characters with Script_Extensions (e.g. DEVANAGARI
///    DANDA U+0964 = {Beng, Deva, ...}) stay in the current run when its
///    script is in the set (a danda after Bengali stays Bengali). Otherwise
///    they start a run with the following real script if it is in the set,
///    else with the first script of the set. In a leading Common run the
///    sets are intersected to narrow the candidates.
/// 6. Digits: European digits are Common, so they belong to whatever run
///    they appear in (digits inside Arabic text stay in the Arabic run; at
///    the start of text they take the script that follows). Script-specific
///    digits (Arabic-Indic, Bengali, ...) carry their own script and
///    Script_Extensions (U+0660..0669 = {Arab, Thaa, Yezi}), so they follow
///    rule 1. Bidi levels split runs further where the directions differ.
library;

import '../unicode/props.dart';

typedef _S = ScriptValue;

/// A run of text in one script. Indices are UTF-16 code units.
final class ScriptRun {
  const ScriptRun(this.start, this.end, this.script);

  final int start;
  final int end;

  /// A [ScriptValue] constant.
  final int script;

  String get scriptTagName => scriptCode(script);

  @override
  bool operator ==(Object other) =>
      other is ScriptRun &&
      other.start == start &&
      other.end == end &&
      other.script == script;

  @override
  int get hashCode => Object.hash(start, end, script);

  @override
  String toString() => 'ScriptRun($start, $end, ${scriptCode(script)})';
}

/// Horizontal writing direction of a script.
enum ScriptDirection { ltr, rtl, invalid }

/// Port of HarfBuzz `hb_script_get_horizontal_direction`.
///
/// Right-to-left scripts are those of the HarfBuzz list, which matches the
/// scripts whose characters are predominantly Bidi_Class R/AL in Unicode 18
/// (checked against the UCD; Unicode 18 adds no new RTL script). Old
/// Hungarian, Old Italic, Runic and Tifinagh can be written either way and
/// return [ScriptDirection.invalid]. Everything else, including Common,
/// Inherited and Unknown, is LTR, as in HarfBuzz.
ScriptDirection horizontalDirectionForScript(int script) {
  switch (script) {
    case _S.Arab:
    case _S.Hebr:
    case _S.Syrc:
    case _S.Thaa:
    case _S.Cprt:
    case _S.Khar:
    case _S.Phnx:
    case _S.Nkoo:
    case _S.Lydi:
    case _S.Avst:
    case _S.Armi:
    case _S.Phli:
    case _S.Prti:
    case _S.Sarb:
    case _S.Orkh:
    case _S.Samr:
    case _S.Mand:
    case _S.Merc:
    case _S.Mero:
    case _S.Mani:
    case _S.Mend:
    case _S.Nbat:
    case _S.Narb:
    case _S.Palm:
    case _S.Phlp:
    case _S.Hatr:
    case _S.Adlm:
    case _S.Rohg:
    case _S.Sogo:
    case _S.Sogd:
    case _S.Elym:
    case _S.Chrs:
    case _S.Yezi:
    case _S.Ougr:
    case _S.Gara:
    case _S.Sidt:
      return ScriptDirection.rtl;
    case _S.Hung:
    case _S.Ital:
    case _S.Runr:
    case _S.Tfng:
      return ScriptDirection.invalid;
  }
  return ScriptDirection.ltr;
}

bool _isRealScript(int s) => s != _S.Zyyy && s != _S.Zinh && s != _S.Zzzz;

/// Unresolved marker for the script of the leading Common run.
const int _unresolved = -1;

const int _maxBracketDepth = 64;

int _canonicalBracket(int cp) {
  if (cp == 0x2329) return 0x3008;
  if (cp == 0x232A) return 0x3009;
  return cp;
}

/// Splits `text[start..end)` into script runs (see the library doc for the
/// rules). Returns an empty list for an empty range. Linear time.
List<ScriptRun> itemizeScripts(String text, [int start = 0, int? end]) {
  final e = end ?? text.length;
  RangeError.checkValidRange(start, e, text.length);
  if (start == e) return const [];

  // Decode code points.
  final pos = <int>[];
  final cps = <int>[];
  for (var i = start; i < e; i++) {
    var c = text.codeUnitAt(i);
    pos.add(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < e) {
      final d = text.codeUnitAt(i + 1);
      if (d >= 0xDC00 && d <= 0xDFFF) {
        c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
        i++;
      } else {
        c = 0xFFFD;
      }
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      c = 0xFFFD; // Unpaired surrogate.
    }
    cps.add(c);
  }
  final m = cps.length;
  final scripts = List<int>.generate(m, (i) => script(cps[i]));
  // Next real script at or after each index (for rule 5).
  final nextReal = List<int>.filled(m + 1, _S.Zyyy);
  for (var i = m - 1; i >= 0; i--) {
    final s = scripts[i];
    nextReal[i] = _isRealScript(s) && !isMark(cps[i]) ? s : nextReal[i + 1];
  }

  final runs = <ScriptRun>[];
  var runStart = start;
  var cur = _unresolved;
  List<int>? pending; // Candidate scripts of the leading Common run.
  final stackClose = <int>[];
  final stackScript = <int>[];

  void resolveLeading(int s) {
    cur = s;
    for (var k = 0; k < stackScript.length; k++) {
      if (stackScript[k] == _unresolved) stackScript[k] = s;
    }
  }

  void startRun(int at, int s) {
    if (at > runStart) {
      runs.add(ScriptRun(runStart, at, cur == _unresolved ? s : cur));
    }
    runStart = at;
    cur = s;
  }

  for (var i = 0; i < m; i++) {
    final cp = cps[i];
    final sc = scripts[i];
    final at = pos[i];

    // Rule 3: marks and Inherited stay with their base.
    if (sc == _S.Zinh || isMark(cp)) {
      if (cur == _unresolved) {
        if (_isRealScript(sc) && (pending == null || pending.contains(sc))) {
          resolveLeading(sc);
        } else if (sc == _S.Zinh) {
          final scx = scriptExtensions(cp);
          if (scx.isNotEmpty && _isRealScript(scx.first)) {
            // Keep the previous constraint if this one contradicts it.
            final narrowed = _narrow(pending, scx);
            if (narrowed.isNotEmpty) pending = narrowed;
          }
        }
      }
      continue;
    }

    if (!_isRealScript(sc)) {
      // Rule 4: brackets.
      final bt = pairedBracketType(cp);
      if (bt == 1) {
        if (stackClose.length == _maxBracketDepth) {
          stackClose.removeAt(0);
          stackScript.removeAt(0);
        }
        stackClose.add(_canonicalBracket(pairedBracket(cp)));
        stackScript.add(cur);
        continue;
      }
      if (bt == 2) {
        final c = _canonicalBracket(cp);
        for (var k = stackClose.length - 1; k >= 0; k--) {
          if (stackClose[k] == c) {
            final bs = stackScript[k];
            stackClose.length = k;
            stackScript.length = k;
            if (bs != _unresolved && cur != _unresolved && bs != cur) {
              startRun(at, bs);
            }
            break;
          }
        }
        continue;
      }
      // Rule 5: Script_Extensions of Common characters.
      final scx = scriptExtensions(cp);
      if (scx.isEmpty || !_isRealScript(scx.first)) continue; // Rule 2.
      if (cur != _unresolved) {
        if (scx.contains(cur)) continue;
        final nr = nextReal[i + 1];
        startRun(at, scx.contains(nr) ? nr : scx.first);
        continue;
      }
      final narrowed = _narrow(pending, scx);
      if (narrowed.isEmpty) {
        // Incompatible constraints: close the leading run.
        if (pending != null && pending.isNotEmpty) {
          resolveLeading(pending.first);
        }
        startRun(at, _unresolved);
        pending = List<int>.of(scx);
      } else {
        pending = narrowed;
      }
      continue;
    }

    // Rule 1: real scripts.
    if (cur == _unresolved) {
      if (pending == null || pending.isEmpty || pending.contains(sc)) {
        resolveLeading(sc);
      } else {
        final scx = scriptExtensions(cp);
        final common = pending.where(scx.contains);
        if (common.isNotEmpty) {
          resolveLeading(common.first);
        } else {
          resolveLeading(pending.first);
          startRun(at, sc);
        }
      }
      pending = null;
      continue;
    }
    if (sc == cur) continue;
    final scx = scriptExtensions(cp);
    if (scx.contains(cur)) continue;
    startRun(at, sc);
  }
  final last = cur == _unresolved
      ? (pending == null || pending.isEmpty ? _S.Zyyy : pending.first)
      : cur;
  runs.add(ScriptRun(runStart, e, last));
  return runs;
}

List<int> _narrow(List<int>? pending, List<int> scx) {
  if (pending == null) return List<int>.of(scx);
  return [
    for (final s in pending)
      if (scx.contains(s)) s,
  ];
}
