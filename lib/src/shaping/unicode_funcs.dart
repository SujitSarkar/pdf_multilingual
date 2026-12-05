// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-unicode.hh, hb-unicode.cc, hb-ot-layout.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../unicode/props.dart' as props;
import 'buffer.dart';

/// `_hb_modified_combining_class`.
const List<int> _modifiedCombiningClass = [
  0,
  1,
  2,
  3,
  4,
  5,
  6,
  7,
  8,
  9,
  22,
  15,
  16,
  17,
  23,
  18,
  19,
  20,
  21,
  14,
  24,
  12,
  25,
  13,
  10,
  11,
  26,
  28,
  29,
  30,
  31,
  32,
  33,
  27,
  34,
  35,
  36,
  37,
  38,
  39,
  40,
  41,
  42,
  43,
  44,
  45,
  46,
  47,
  48,
  49,
  50,
  51,
  52,
  53,
  54,
  55,
  56,
  57,
  58,
  59,
  60,
  61,
  62,
  63,
  64,
  65,
  66,
  67,
  68,
  69,
  70,
  71,
  72,
  73,
  74,
  75,
  76,
  77,
  78,
  79,
  80,
  81,
  82,
  83,
  4,
  85,
  86,
  87,
  88,
  89,
  90,
  5,
  92,
  93,
  94,
  95,
  96,
  97,
  98,
  99,
  100,
  101,
  102,
  3,
  104,
  105,
  106,
  107,
  108,
  109,
  110,
  111,
  112,
  113,
  114,
  115,
  116,
  117,
  118,
  119,
  120,
  121,
  122,
  123,
  124,
  125,
  126,
  127,
  128,
  129,
  132,
  131,
  131,
  133,
  134,
  135,
  136,
  137,
  138,
  139,
  140,
  141,
  142,
  143,
  144,
  145,
  146,
  147,
  148,
  149,
  150,
  151,
  152,
  153,
  154,
  155,
  156,
  157,
  158,
  159,
  160,
  161,
  162,
  163,
  164,
  165,
  166,
  167,
  168,
  169,
  170,
  171,
  172,
  173,
  174,
  175,
  176,
  177,
  178,
  179,
  180,
  181,
  182,
  183,
  184,
  185,
  186,
  187,
  188,
  189,
  190,
  191,
  192,
  193,
  194,
  195,
  196,
  197,
  198,
  199,
  200,
  201,
  202,
  203,
  204,
  205,
  206,
  207,
  208,
  209,
  210,
  211,
  212,
  213,
  214,
  215,
  216,
  217,
  218,
  219,
  220,
  221,
  222,
  223,
  224,
  225,
  226,
  227,
  228,
  229,
  230,
  231,
  232,
  233,
  234,
  235,
  236,
  237,
  238,
  239,
  240,
  241,
  242,
  243,
  244,
  245,
  246,
  247,
  248,
  249,
  250,
  251,
  252,
  253,
  254,
  255,
];

/// `hb_unicode_funcs_t::modified_combining_class`.
int modifiedCombiningClass(int u) {
  if (u == 0x1A60) return 254; // SAKOT
  if (u == 0x0FC6) return 254; // PADMA
  if (u == 0x0F39) return 127; // TSA -PHRU
  return _modifiedCombiningClass[props.combiningClass(u)];
}

/// `hb_unicode_funcs_t::is_default_ignorable`.
bool isDefaultIgnorable(int ch) {
  final plane = ch >> 16;
  if (plane == 0) {
    switch (ch >> 8) {
      case 0x00:
        return ch == 0x00AD;
      case 0x03:
        return ch == 0x034F;
      case 0x06:
        return ch == 0x061C;
      case 0x17:
        return ch >= 0x17B4 && ch <= 0x17B5;
      case 0x18:
        return ch >= 0x180B && ch <= 0x180F;
      case 0x20:
        return (ch >= 0x200B && ch <= 0x200F) ||
            (ch >= 0x202A && ch <= 0x202E) ||
            (ch >= 0x2060 && ch <= 0x206F);
      case 0xFE:
        return (ch >= 0xFE00 && ch <= 0xFE0F) || ch == 0xFEFF;
      case 0xFF:
        return ch >= 0xFFF0 && ch <= 0xFFF8;
      default:
        return false;
    }
  }
  switch (plane) {
    case 0x01:
      return ch >= 0x1D173 && ch <= 0x1D17A;
    case 0x0E:
      return ch >= 0xE0000 && ch <= 0xE0FFF;
    default:
      return false;
  }
}

/// `space_t` values.
abstract final class SpaceType {
  static const int notSpace = 0;
  static const int em = 1;
  static const int em2 = 2;
  static const int em3 = 3;
  static const int em4 = 4;
  static const int em5 = 5;
  static const int em6 = 6;
  static const int em16 = 16;
  static const int fourEm18 = 17;
  static const int space = 18;
  static const int figure = 19;
  static const int punctuation = 20;
  static const int narrow = 21;
}

/// `space_fallback_type`.
int spaceFallbackType(int u) {
  switch (u) {
    case 0x0020:
    case 0x00A0:
      return SpaceType.space;
    case 0x2000:
      return SpaceType.em2;
    case 0x2001:
      return SpaceType.em;
    case 0x2002:
      return SpaceType.em2;
    case 0x2003:
      return SpaceType.em;
    case 0x2004:
      return SpaceType.em3;
    case 0x2005:
      return SpaceType.em4;
    case 0x2006:
      return SpaceType.em6;
    case 0x2007:
      return SpaceType.figure;
    case 0x2008:
      return SpaceType.punctuation;
    case 0x2009:
      return SpaceType.em5;
    case 0x200A:
      return SpaceType.em16;
    case 0x202F:
      return SpaceType.narrow;
    case 0x205F:
      return SpaceType.fourEm18;
    case 0x3000:
      return SpaceType.em;
    default:
      return SpaceType.notSpace;
  }
}

/// `is_variation_selector`.
bool isVariationSelector(int u) =>
    (u >= 0xFE00 && u <= 0xFE0F) || (u >= 0xE0100 && u <= 0xE01EF);

/// `vertical_char_for`.
int verticalCharFor(int u) {
  switch (u) {
    case 0x2013:
      return 0xFE32;
    case 0x2014:
      return 0xFE31;
    case 0x2025:
      return 0xFE30;
    case 0x2026:
      return 0xFE19;
    case 0x3001:
      return 0xFE11;
    case 0x3002:
      return 0xFE12;
    case 0x3008:
      return 0xFE3F;
    case 0x3009:
      return 0xFE40;
    case 0x300A:
      return 0xFE3D;
    case 0x300B:
      return 0xFE3E;
    case 0x300C:
      return 0xFE41;
    case 0x300D:
      return 0xFE42;
    case 0x300E:
      return 0xFE43;
    case 0x300F:
      return 0xFE44;
    case 0x3010:
      return 0xFE3B;
    case 0x3011:
      return 0xFE3C;
    case 0x3014:
      return 0xFE39;
    case 0x3015:
      return 0xFE3A;
    case 0x3016:
      return 0xFE17;
    case 0x3017:
      return 0xFE18;
    case 0xFE4F:
      return 0xFE34;
    case 0xFF01:
      return 0xFE15;
    case 0xFF08:
      return 0xFE35;
    case 0xFF09:
      return 0xFE36;
    case 0xFF0C:
      return 0xFE10;
    case 0xFF1A:
      return 0xFE13;
    case 0xFF1B:
      return 0xFE14;
    case 0xFF1F:
      return 0xFE16;
    case 0xFF3B:
      return 0xFE47;
    case 0xFF3D:
      return 0xFE48;
    case 0xFF3F:
      return 0xFE33;
    case 0xFF5B:
      return 0xFE37;
    case 0xFF5D:
      return 0xFE38;
    default:
      return u;
  }
}

/// HB general category of [u] (HB enum order).
int generalCategory(int u) => props.generalCategory(u);

/// `mirroring`.
int mirroring(int u) => props.mirror(u);

/// ISO 15924 tag of the script of [u].
int scriptOf(int u) => props.scriptTag(props.script(u));

bool isExtendedPictographic(int u) => props.isExtendedPictographic(u);

/// `_hb_glyph_info_set_unicode_props` for buffer entry [i] (info array).
void setUnicodeProps(Buffer buffer, int i) {
  buffer.var2[i] =
      (buffer.var2[i] & 0xFFFF0000) | computeUnicodeProps(buffer, buffer.cp[i]);
}

/// Same, for out-buffer entry [i].
void setUnicodePropsOut(Buffer buffer, int i) {
  buffer.oVar2[i] =
      (buffer.oVar2[i] & 0xFFFF0000) |
      computeUnicodeProps(buffer, buffer.oCp[i]);
}

/// Computes the 16-bit unicode props of [u], updating scratch flags.
int computeUnicodeProps(Buffer buffer, int u) {
  final genCat = props.generalCategory(u);
  var p = genCat;
  if (u >= 0x80) {
    if (isDefaultIgnorable(u)) {
      buffer.scratchFlags |= ScratchFlags.hasDefaultIgnorables;
      p |= UProps.maskIgnorable;
      if (u == 0x200C) {
        p |= UProps.maskCfZwnj;
      } else if (u == 0x200D) {
        p |= UProps.maskCfZwj;
      } else if ((u >= 0x180B && u <= 0x180D) || u == 0x180F) {
        p |= UProps.maskHidden;
      } else if (u >= 0xE0020 && u <= 0xE007F) {
        p |= UProps.maskHidden;
      } else if (u == 0x034F) {
        buffer.scratchFlags |= ScratchFlags.hasCgj;
        p |= UProps.maskHidden;
      }
    }
    if (Gc.isMark(genCat)) {
      buffer.scratchFlags |= ScratchFlags.hasContinuations;
      p |= UProps.maskContinuation;
      p |= modifiedCombiningClass(u) << 8;
    }
  }
  return p;
}
