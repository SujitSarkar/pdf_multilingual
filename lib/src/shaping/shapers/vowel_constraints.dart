// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-vowel-constraints.cc, hb-ot-shaper-vowel-constraints.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// Inserts U+25CC inside vowel sequences that would look like another
/// vowel (HarfBuzz issue #1019). Generated in HarfBuzz from the USE
/// script development spec; default ignorables are transparent between
/// the listed code points. Used by the Indic, Khmer, Myanmar and USE
/// shapers' `preprocessText`.
library;

import '../buffer.dart';
import '../font_instance.dart';
import '../plan.dart';
import '../unicode_funcs.dart' as uf;

int _glyph(Buffer buffer, int i) {
  var pos = buffer.idx;
  for (var j = 0; j < i && pos < buffer.len; j++) {
    pos++;
    while (pos < buffer.len && buffer.isDefaultIgnorable(pos)) {
      pos++;
    }
  }
  return pos < buffer.len ? buffer.cp[pos] : 0;
}

void _nextGlyph(Buffer buffer) {
  if (!buffer.successful) return;
  do {
    buffer.nextGlyph();
  } while (buffer.successful &&
      buffer.idx < buffer.len &&
      buffer.isDefaultIgnorable(buffer.idx));
}

void _outputDottedCircle(Buffer buffer) {
  if (!buffer.outputGlyph(0x25CC)) return;
  final i = buffer.outLen - 1;
  uf.setUnicodePropsOut(buffer, i);
  buffer.oVar2[i] &= ~UProps.maskContinuation;
}

void _outputWithDottedCircle(Buffer buffer) {
  _outputDottedCircle(buffer);
  _nextGlyph(buffer);
}

/// `_hb_preprocess_text_vowel_constraints`. [plan] and [font] are unused
/// (nullable so the function can be called outside a shape plan); the
/// buffer must have its unicode props set.
void preprocessTextVowelConstraints(
  ShapePlan? plan,
  Buffer buffer,
  FontInstance? font,
) {
  if ((buffer.flags & BufferFlags.doNotInsertDottedCircle) != 0) return;
  buffer.clearOutput();
  final count = buffer.len;
  switch (buffer.script) {
    case 0x44657661: // Deva
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0905:
            switch (_glyph(buffer, 1)) {
              case 0x093A:
              case 0x093B:
              case 0x093E:
              case 0x0945:
              case 0x0946:
              case 0x0949:
              case 0x094A:
              case 0x094B:
              case 0x094C:
              case 0x094F:
              case 0x0956:
              case 0x0957:
                matched = true;
                break;
            }
            break;
          case 0x0906:
            switch (_glyph(buffer, 1)) {
              case 0x093A:
              case 0x0945:
              case 0x0946:
              case 0x0947:
              case 0x0948:
                matched = true;
                break;
            }
            break;
          case 0x0909:
            matched = 0x0941 == _glyph(buffer, 1);
            break;
          case 0x090F:
            switch (_glyph(buffer, 1)) {
              case 0x0945:
              case 0x0946:
              case 0x0947:
                matched = true;
                break;
            }
            break;
          case 0x0930:
            if (0x094D == _glyph(buffer, 1) &&
                buffer.idx + 2 < count &&
                0x0907 == _glyph(buffer, 2)) {
              _nextGlyph(buffer);
              matched = true;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x42656E67: // Beng
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0985:
            matched = 0x09BE == _glyph(buffer, 1);
            break;
          case 0x098B:
            matched = 0x09C3 == _glyph(buffer, 1);
            break;
          case 0x098C:
            matched = 0x09E2 == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x47757275: // Guru
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0A05:
            switch (_glyph(buffer, 1)) {
              case 0x0A3E:
              case 0x0A48:
              case 0x0A4C:
                matched = true;
                break;
            }
            break;
          case 0x0A72:
            switch (_glyph(buffer, 1)) {
              case 0x0A3F:
              case 0x0A40:
              case 0x0A47:
                matched = true;
                break;
            }
            break;
          case 0x0A73:
            switch (_glyph(buffer, 1)) {
              case 0x0A41:
              case 0x0A42:
              case 0x0A4B:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x47756A72: // Gujr
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0A85:
            switch (_glyph(buffer, 1)) {
              case 0x0ABE:
              case 0x0AC5:
              case 0x0AC7:
              case 0x0AC8:
              case 0x0AC9:
              case 0x0ACB:
              case 0x0ACC:
                matched = true;
                break;
            }
            break;
          case 0x0AC5:
            matched = 0x0ABE == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x4F727961: // Orya
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0B05:
            matched = 0x0B3E == _glyph(buffer, 1);
            break;
          case 0x0B0F:
          case 0x0B13:
            matched = 0x0B57 == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x54616D6C: // Taml
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        if (0x0B85 == _glyph(buffer, 0) && 0x0BC2 == _glyph(buffer, 1)) {
          matched = true;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x54656C75: // Telu
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0C12:
            switch (_glyph(buffer, 1)) {
              case 0x0C4C:
              case 0x0C55:
                matched = true;
                break;
            }
            break;
          case 0x0C3F:
          case 0x0C46:
          case 0x0C4A:
            matched = 0x0C55 == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x4B6E6461: // Knda
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0C89:
          case 0x0C8B:
            matched = 0x0CBE == _glyph(buffer, 1);
            break;
          case 0x0C92:
            matched = 0x0CCC == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x4D6C796D: // Mlym
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0D07:
          case 0x0D09:
            matched = 0x0D57 == _glyph(buffer, 1);
            break;
          case 0x0D0E:
            matched = 0x0D46 == _glyph(buffer, 1);
            break;
          case 0x0D12:
            switch (_glyph(buffer, 1)) {
              case 0x0D3E:
              case 0x0D57:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x53696E68: // Sinh
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x0D85:
            switch (_glyph(buffer, 1)) {
              case 0x0DCF:
              case 0x0DD0:
              case 0x0DD1:
                matched = true;
                break;
            }
            break;
          case 0x0D8B:
          case 0x0D8F:
          case 0x0D94:
            matched = 0x0DDF == _glyph(buffer, 1);
            break;
          case 0x0D8D:
            matched = 0x0DD8 == _glyph(buffer, 1);
            break;
          case 0x0D91:
            switch (_glyph(buffer, 1)) {
              case 0x0DCA:
              case 0x0DD9:
              case 0x0DDA:
              case 0x0DDC:
              case 0x0DDD:
              case 0x0DDE:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x42726168: // Brah
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x11005:
            matched = 0x11038 == _glyph(buffer, 1);
            break;
          case 0x1100B:
            matched = 0x1103E == _glyph(buffer, 1);
            break;
          case 0x1100F:
            matched = 0x11042 == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x4B686F6A: // Khoj
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x11200:
            switch (_glyph(buffer, 1)) {
              case 0x1122C:
              case 0x11231:
              case 0x11233:
                matched = true;
                break;
            }
            break;
          case 0x11206:
            matched = 0x1122C == _glyph(buffer, 1);
            break;
          case 0x1122C:
            switch (_glyph(buffer, 1)) {
              case 0x11230:
              case 0x11231:
                matched = true;
                break;
            }
            break;
          case 0x11240:
            matched = 0x1122E == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x53696E64: // Sind
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x112B0:
            switch (_glyph(buffer, 1)) {
              case 0x112E0:
              case 0x112E5:
              case 0x112E6:
              case 0x112E7:
              case 0x112E8:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x54697268: // Tirh
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x11481:
            matched = 0x114B0 == _glyph(buffer, 1);
            break;
          case 0x1148B:
          case 0x1148D:
            matched = 0x114BA == _glyph(buffer, 1);
            break;
          case 0x114AA:
            switch (_glyph(buffer, 1)) {
              case 0x114B5:
              case 0x114B6:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x4D6F6469: // Modi
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x11600:
          case 0x11601:
            switch (_glyph(buffer, 1)) {
              case 0x11639:
              case 0x1163A:
                matched = true;
                break;
            }
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    case 0x54616B72: // Takr
      for (buffer.idx = 0; buffer.idx + 1 < count && buffer.successful;) {
        final start = buffer.outLen;
        var matched = false;
        switch (_glyph(buffer, 0)) {
          case 0x11680:
            switch (_glyph(buffer, 1)) {
              case 0x116AD:
              case 0x116B4:
              case 0x116B5:
                matched = true;
                break;
            }
            break;
          case 0x11686:
            matched = 0x116B2 == _glyph(buffer, 1);
            break;
        }
        _nextGlyph(buffer);
        if (matched) {
          _outputWithDottedCircle(buffer);
          buffer.unsafeToBreakInOutbuffer(start, buffer.outLen);
        }
      }
      break;

    default:
      break;
  }
  buffer.sync();
}
