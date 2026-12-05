// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-post-table.hh, hb-ot-post-macroman.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:convert';

import 'reader.dart';

/// Glyph names from the `post` table (versions 1 and 2, like HarfBuzz).
final class PostNames {
  PostNames._(this._r, this._version, this._offsets);

  static final PostNames empty = PostNames._(null, 0, const []);

  factory PostNames.parse(FontReader? r) {
    if (r == null) return empty;
    try {
      final version = r.u32(0);
      if (version == 0x00010000) return PostNames._(r, version, const []);
      if (version != 0x00020000) return PostNames._(r, version, const []);
      final n = r.u16(32);
      if (!r.inRange(34, 2 * n)) return empty;
      final offsets = <int>[];
      var o = 34 + 2 * n;
      while (o < r.length) {
        final len = r.u8(o);
        if (o + 1 + len > r.length) break;
        offsets.add(o);
        o += 1 + len;
      }
      return PostNames._(r, version, offsets);
    } on FontFormatException {
      return empty;
    }
  }

  final FontReader? _r;
  final int _version;
  final List<int> _offsets;

  /// Name of [glyph], or null.
  String? name(int glyph) {
    final r = _r;
    if (r == null) return null;
    if (_version == 0x00010000) {
      return glyph < standardNames.length ? standardNames[glyph] : null;
    }
    if (_version != 0x00020000) return null;
    final n = r.u16(32);
    if (glyph >= n) return null;
    var index = r.u16(34 + 2 * glyph);
    if (index < standardNames.length) return standardNames[index];
    index -= standardNames.length;
    if (index >= _offsets.length) return null;
    final o = _offsets[index];
    final len = r.u8(o);
    if (len == 0) return null;
    return latin1.decode(r.bytes(o + 1, len));
  }

  /// The 258 standard Macintosh glyph names.
  static const List<String> standardNames = [
  '.notdef', '.null', 'nonmarkingreturn', 'space', 'exclam', 'quotedbl', 
  'numbersign', 'dollar', 'percent', 'ampersand', 'quotesingle', 'parenleft', 
  'parenright', 'asterisk', 'plus', 'comma', 'hyphen', 'period', 'slash', 
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 
  'nine', 'colon', 'semicolon', 'less', 'equal', 'greater', 'question', 'at', 
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 
  'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'bracketleft', 
  'backslash', 'bracketright', 'asciicircum', 'underscore', 'grave', 'a', 
  'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 
  'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z', 'braceleft', 'bar', 
  'braceright', 'asciitilde', 'Adieresis', 'Aring', 'Ccedilla', 'Eacute', 
  'Ntilde', 'Odieresis', 'Udieresis', 'aacute', 'agrave', 'acircumflex', 
  'adieresis', 'atilde', 'aring', 'ccedilla', 'eacute', 'egrave', 
  'ecircumflex', 'edieresis', 'iacute', 'igrave', 'icircumflex', 'idieresis', 
  'ntilde', 'oacute', 'ograve', 'ocircumflex', 'odieresis', 'otilde', 
  'uacute', 'ugrave', 'ucircumflex', 'udieresis', 'dagger', 'degree', 'cent', 
  'sterling', 'section', 'bullet', 'paragraph', 'germandbls', 'registered', 
  'copyright', 'trademark', 'acute', 'dieresis', 'notequal', 'AE', 'Oslash', 
  'infinity', 'plusminus', 'lessequal', 'greaterequal', 'yen', 'mu', 
  'partialdiff', 'summation', 'product', 'pi', 'integral', 'ordfeminine', 
  'ordmasculine', 'Omega', 'ae', 'oslash', 'questiondown', 'exclamdown', 
  'logicalnot', 'radical', 'florin', 'approxequal', 'Delta', 'guillemotleft', 
  'guillemotright', 'ellipsis', 'nonbreakingspace', 'Agrave', 'Atilde', 
  'Otilde', 'OE', 'oe', 'endash', 'emdash', 'quotedblleft', 'quotedblright', 
  'quoteleft', 'quoteright', 'divide', 'lozenge', 'ydieresis', 'Ydieresis', 
  'fraction', 'currency', 'guilsinglleft', 'guilsinglright', 'fi', 'fl', 
  'daggerdbl', 'periodcentered', 'quotesinglbase', 'quotedblbase', 
  'perthousand', 'Acircumflex', 'Ecircumflex', 'Aacute', 'Edieresis', 
  'Egrave', 'Iacute', 'Icircumflex', 'Idieresis', 'Igrave', 'Oacute', 
  'Ocircumflex', 'apple', 'Ograve', 'Uacute', 'Ucircumflex', 'Ugrave', 
  'dotlessi', 'circumflex', 'tilde', 'macron', 'breve', 'dotaccent', 'ring', 
  'cedilla', 'hungarumlaut', 'ogonek', 'caron', 'Lslash', 'lslash', 'Scaron', 
  'scaron', 'Zcaron', 'zcaron', 'brokenbar', 'Eth', 'eth', 'Yacute', 
  'yacute', 'Thorn', 'thorn', 'minus', 'multiply', 'onesuperior', 
  'twosuperior', 'threesuperior', 'onehalf', 'onequarter', 'threequarters', 
  'franc', 'Gbreve', 'gbreve', 'Idotaccent', 'Scedilla', 'scedilla', 
  'Cacute', 'cacute', 'Ccaron', 'ccaron', 'dcroat', 
  ];
}
