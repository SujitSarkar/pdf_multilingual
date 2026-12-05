// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-tag.cc, hb-common.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'ot_tag_table.dart';

int tag4(String s) {
  final p = s.padRight(4);
  return (p.codeUnitAt(0) << 24) |
      (p.codeUnitAt(1) << 16) |
      (p.codeUnitAt(2) << 8) |
      p.codeUnitAt(3);
}

const int tagDflt = 0x44464C54; // 'DFLT'
const int tagDfltLang = 0x64666C74; // 'dflt'
const int tagLatn = 0x6C61746E; // 'latn'

/// HB script tags (ISO 15924 as big-endian tags).
abstract final class Sc {
  static const int invalid = 0;
  static const int common = 0x5A797979; // Zyyy
  static const int inherited = 0x5A696E68; // Zinh
  static const int unknown = 0x5A7A7A7A; // Zzzz
  static const int math = 0x5A6D7468; // Zmth
  static const int arabic = 0x41726162;
  static const int hebrew = 0x48656272;
  static const int hiragana = 0x48697261;
  static const int katakana = 0x4B616E61;
  static const int lao = 0x4C616F6F;
  static const int yi = 0x59696969;
  static const int nko = 0x4E6B6F6F;
  static const int vai = 0x56616969;
  static const int bengali = 0x42656E67;
  static const int devanagari = 0x44657661;
  static const int gujarati = 0x47756A72;
  static const int gurmukhi = 0x47757275;
  static const int kannada = 0x4B6E6461;
  static const int malayalam = 0x4D6C796D;
  static const int oriya = 0x4F727961;
  static const int tamil = 0x54616D6C;
  static const int telugu = 0x54656C75;
  static const int myanmar = 0x4D796D72;
  static const int thai = 0x54686169;
  static const int hangul = 0x48616E67;
  static const int khmer = 0x4B686D72;
  static const int mongolian = 0x4D6F6E67;
  static const int syriac = 0x53797263;
  static const int sinhala = 0x53696E68;
  static const int tibetan = 0x54696274;
  static const int han = 0x48616E69;
}

/// `hb_script_from_iso15924_tag`.
int scriptFromIso15924Tag(int tag) {
  if (tag == 0) return Sc.invalid;
  tag = (tag & 0xDFDFDFDF) | 0x00202020;
  switch (tag) {
    case 0x4172616E: // Aran
      return 0x41726162; // Arab
    case 0x43797273: // Cyrs
      return 0x4379726C;
    case 0x47656F6B: // Geok
      return 0x47656F72; // Geor
    case 0x48616E73: // Hans
    case 0x48616E74: // Hant
      return 0x48616E69; // Hani
    case 0x4A616D6F: // Jamo
      return 0x48616E67; // Hang
    case 0x4C617466: // Latf
    case 0x4C617467: // Latg
      return 0x4C61746E;
    case 0x53797265: // Syre
    case 0x5379726A: // Syrj
    case 0x5379726E: // Syrn
      return Sc.syriac;
  }
  if ((tag & 0xE0E0E0E0) == 0x40606060) return tag;
  return Sc.unknown;
}

/// `hb_script_from_string`.
int scriptFromString(String s) {
  if (s.isEmpty) return Sc.invalid;
  final c = s.length >= 4 ? s.substring(0, 4) : s.padRight(4);
  return scriptFromIso15924Tag(tag4(c));
}

/// `hb_script_get_horizontal_direction`: true = RTL, false = LTR, null =
/// invalid.
bool? scriptIsRtl(int script) {
  switch (script) {
    case 0x41726162: // Arab
    case 0x48656272: // Hebr
    case 0x53797263: // Syrc
    case 0x54686161: // Thaa
    case 0x43707274: // Cprt
    case 0x4B686172: // Khar
    case 0x50686E78: // Phnx
    case 0x4E6B6F6F: // Nkoo
    case 0x4C796469: // Lydi
    case 0x41767374: // Avst
    case 0x41726D69: // Armi
    case 0x50686C69: // Phli
    case 0x50727469: // Prti
    case 0x53617262: // Sarb
    case 0x4F726B68: // Orkh
    case 0x53616D72: // Samr
    case 0x4D616E64: // Mand
    case 0x4D657263: // Merc
    case 0x4D65726F: // Mero
    case 0x4D616E69: // Mani
    case 0x4D656E64: // Mend
    case 0x4E626174: // Nbat
    case 0x4E617262: // Narb
    case 0x50616C6D: // Palm
    case 0x50686C70: // Phlp
    case 0x48617472: // Hatr
    case 0x41646C6D: // Adlm
    case 0x526F6867: // Rohg
    case 0x536F676F: // Sogo
    case 0x536F6764: // Sogd
    case 0x456C796D: // Elym
    case 0x43687273: // Chrs
    case 0x59657A69: // Yezi
    case 0x4F756772: // Ougr
    case 0x47617261: // Gara
    case 0x53696474: // Sidt
      return true;
    case 0x48756E67: // Hung
    case 0x4974616C: // Ital
    case 0x52756E72: // Runr
    case 0x54666E67: // Tfng
      return null;
  }
  return false;
}

/// Canonicalizes a BCP 47 string like `hb_language_from_string`.
String? canonicalLanguage(String? s) {
  if (s == null || s.isEmpty) return null;
  final b = StringBuffer();
  for (final c in s.codeUnits) {
    if (c == 0x2D || c == 0x5F) {
      b.writeCharCode(0x2D);
    } else if ((c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x7A)) {
      b.writeCharCode(c);
    } else if (c >= 0x41 && c <= 0x5A) {
      b.writeCharCode(c + 0x20);
    } else {
      break;
    }
  }
  final r = b.toString();
  return r.isEmpty ? null : r;
}

int _oldTagFromScript(int script) {
  switch (script) {
    case Sc.invalid:
      return tagDflt;
    case Sc.math:
      return 0x6D617468; // 'math'
    case Sc.hiragana:
    case 0x48726B74: // 'Hrkt'
      return 0x6B616E61; // 'kana'
    case Sc.lao:
      return 0x6C616F20;
    case Sc.yi:
      return 0x79692020;
    case Sc.nko:
      return 0x6E6B6F20;
    case Sc.vai:
      return 0x76616920;
  }
  return script | 0x20000000;
}

int _newTagFromScript(int script) {
  switch (script) {
    case Sc.bengali:
      return tag4('bng2');
    case Sc.devanagari:
      return tag4('dev2');
    case Sc.gujarati:
      return tag4('gjr2');
    case Sc.gurmukhi:
      return tag4('gur2');
    case Sc.kannada:
      return tag4('knd2');
    case Sc.malayalam:
      return tag4('mlm2');
    case Sc.oriya:
      return tag4('ory2');
    case Sc.tamil:
      return tag4('tml2');
    case Sc.telugu:
      return tag4('tel2');
    case Sc.myanmar:
      return tag4('mym2');
  }
  return tagDflt;
}

List<int> _allTagsFromScript(int script, int max) {
  final tags = <int>[];
  final newTag = _newTagFromScript(script);
  if (newTag != tagDflt) {
    if (newTag != tag4('mym2')) tags.add((newTag & ~0xFF) | 0x33);
    if (max > tags.length) tags.add(newTag);
  }
  if (max > tags.length) {
    final old = _oldTagFromScript(script);
    if (old != tagDflt) tags.add(old);
  }
  return tags;
}

Map<String, List<int>> _parseLangTable(String s) {
  final m = <String, List<int>>{};
  for (final e in s.split(' ')) {
    final i = e.indexOf(':');
    final lang = e.substring(0, i);
    final t = e.substring(i + 1).replaceAll('_', ' ');
    final list = m.putIfAbsent(lang, () => <int>[]);
    if (t.isEmpty) {
      list.add(0);
    } else {
      list.add(tag4(t));
    }
  }
  return m;
}

final Map<String, List<int>> _lang2 = _parseLangTable(otLanguages2);
final Map<String, List<int>> _lang3 = _parseLangTable(otLanguages3);
final Map<String, List<int>> _lang3Multi = {
  for (final e in otLanguages3Multi.split(' '))
    e.substring(0, e.indexOf(':')): [
      for (final t in e.substring(e.indexOf(':') + 1).split(','))
        tag4(t.replaceAll('_', ' ')),
    ],
};
final Set<String> _lang3Blocked = otLanguages3Blocked.split(' ').toSet();

bool _isAlnum(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A);

/// `subtag_matches(lang_str + from, limit, subtag)`.
bool _subtagMatches(String s, int from, int limit, String subtag) {
  if (limit - from < subtag.length) return false;
  var start = from;
  while (true) {
    final i = s.indexOf(subtag, start);
    if (i < 0 || i >= limit) return false;
    final after = i + subtag.length;
    if (after >= s.length || !_isAlnum(s.codeUnitAt(after))) return true;
    start = after;
  }
}

/// `lang_matches(lang_str + from, limit, spec)`.
bool _langMatches(String s, int from, int limit, String spec) {
  if (limit - from < spec.length) return false;
  if (!s.startsWith(spec, from)) return false;
  final after = from + spec.length;
  return after >= s.length || s.codeUnitAt(after) == 0x2D;
}

List<int>? _complexLanguage(String s, int limit, int max) {
  List<int> take(List<String> tags) => [
    for (var i = 0; i < tags.length && i < max; i++) tag4(tags[i]),
  ];
  var p = -1;
  var prefixOk = false;
  if (limit >= 7) {
    p = s.indexOf('-');
    prefixOk = !(p < 0 || p >= limit || limit - p < 5);
  }
  final first = s.isEmpty ? '' : s[0];
  for (final (kind, c, pat, sub, tags) in complexLanguageRules) {
    switch (kind) {
      case 'P':
        if (prefixOk && _subtagMatches(s, p, limit, pat)) return take(tags);
      case 'L':
        if (c == first && _langMatches(s, 1, limit, pat)) return take(tags);
      case 'N':
        if (c == first &&
            s.startsWith(pat, 1) &&
            _subtagMatches(s, 0, limit, sub)) {
          return take(tags);
        }
      case 'C':
        if (c == first && s.length > 1 && s.substring(1) == pat) {
          return take(tags);
        }
    }
  }
  return null;
}

List<int> _tagsFromLanguage(String lang, int limit, int max) {
  final complex = _complexLanguage(lang, limit, max);
  if (complex != null) return complex;
  var langStr = lang;
  var lim = limit;
  final s = langStr.indexOf('-');
  if (s >= 0 && limit >= 6) {
    final extEnd = langStr.indexOf('-', s + 1);
    final extLen = extEnd >= 0 ? extEnd - s - 1 : langStr.length - s - 1;
    if (extLen == 3) {
      final c = langStr.codeUnitAt(s + 1);
      if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        langStr = langStr.substring(s + 1);
        lim -= s + 1;
      }
    }
  }
  final dash = langStr.indexOf('-');
  final firstLen = dash >= 0 ? dash : lim;
  final key = langStr.substring(
    0,
    firstLen > langStr.length ? langStr.length : firstLen,
  );
  if (firstLen == 2) {
    final found = _lang2[key];
    if (found != null) {
      final out = <int>[];
      for (final t in found) {
        if (out.length >= max || t == 0) break;
        out.add(t);
      }
      return out;
    }
  } else if (firstLen == 3) {
    final single = _lang3[key];
    if (single != null) return max > 0 ? [single.first] : const [];
    final multi = _lang3Multi[key];
    if (multi != null) {
      return multi.length > max ? multi.sublist(0, max) : multi;
    }
    if (_lang3Blocked.contains(key)) return const [];
    return [tag4(key) & ~0x20202000];
  }
  final s2 = lang.indexOf('-');
  final firstOrig = s2 >= 0 ? s2 : lang.length;
  if (firstOrig == 3) {
    return [tag4(lang.substring(0, 3)) & ~0x20202000];
  }
  return const [];
}

int? _parsePrivateUse(String? sub, String prefix, bool upper) {
  if (sub == null) return null;
  final i = sub.indexOf(prefix);
  if (i < 0) return null;
  var s = i + prefix.length;
  final codes = <int>[];
  if (s < sub.length && sub.codeUnitAt(s) == 0x2D) {
    s++;
    var n = 0;
    final bytes = <int>[0, 0, 0, 0];
    for (; n < 8 && s + n < sub.length; n++) {
      final c = sub.codeUnitAt(s + n);
      int v;
      if (c >= 0x30 && c <= 0x39) {
        v = c - 0x30;
      } else if (c >= 0x61 && c <= 0x66) {
        v = c - 0x61 + 10;
      } else if (c >= 0x41 && c <= 0x46) {
        v = c - 0x41 + 10;
      } else {
        break;
      }
      if (n % 2 == 0) {
        bytes[n ~/ 2] = v << 4;
      } else {
        bytes[n ~/ 2] += v;
      }
    }
    if (n != 8) return null;
    codes.addAll(bytes);
  } else {
    var n = 0;
    for (
      ;
      n < 4 && s + n < sub.length && _isAlnum(sub.codeUnitAt(s + n));
      n++
    ) {
      var c = sub.codeUnitAt(s + n);
      if (upper && c >= 0x61 && c <= 0x7A) c -= 0x20;
      if (!upper && c >= 0x41 && c <= 0x5A) c += 0x20;
      codes.add(c);
    }
    if (n == 0) return null;
    while (codes.length < 4) {
      codes.add(0x20);
    }
  }
  var t = (codes[0] << 24) | (codes[1] << 16) | (codes[2] << 8) | codes[3];
  if ((t & 0xDFDFDFDF) == tagDflt) t ^= ~0xDFDFDFDF & 0xFFFFFFFF;
  return t;
}

/// `hb_ot_tags_from_script_and_language`. [language] must be canonical (see
/// [canonicalLanguage]); null means `HB_LANGUAGE_INVALID`.
(List<int>, List<int>) otTagsFromScriptAndLanguage(
  int script,
  String? language, {
  int maxScripts = 3,
  int maxLanguages = 3,
}) {
  var needsScript = true;
  List<int> scriptTags = const [];
  var languageTags = const <int>[];
  if (language != null) {
    final lang = language;
    int? limit;
    String? privateUse;
    if (lang.length >= 2 && lang[0] == 'x' && lang[1] == '-') {
      privateUse = lang;
    } else {
      var s = 1;
      for (; s < lang.length; s++) {
        if (lang.codeUnitAt(s - 1) == 0x2D &&
            s + 1 < lang.length &&
            lang.codeUnitAt(s + 1) == 0x2D) {
          if (lang[s] == 'x') {
            privateUse = lang.substring(s);
            limit ??= s - 1;
            break;
          } else {
            limit ??= s - 1;
          }
        }
      }
      limit ??= s > lang.length ? lang.length : s;
    }
    final st = _parsePrivateUse(privateUse, '-hbsc', false);
    if (st != null) {
      needsScript = false;
      scriptTags = [st];
    }
    final lt = _parsePrivateUse(privateUse, '-hbot', true);
    if (lt != null) {
      languageTags = [lt];
    } else {
      languageTags = _tagsFromLanguage(
        lang,
        limit ?? lang.length,
        maxLanguages,
      );
    }
  }
  if (needsScript) scriptTags = _allTagsFromScript(script, maxScripts);
  return (scriptTags, languageTags);
}
