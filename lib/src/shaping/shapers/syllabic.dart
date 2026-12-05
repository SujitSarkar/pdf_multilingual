// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-syllabic.cc, hb-ot-shaper-syllabic.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// Helpers shared by the syllabic shapers (Indic, Khmer, Myanmar, USE).
///
/// A syllabic shaper's syllable state machine stores `(serial << 4) | type`
/// in [Buffer.syllable]; its glyph category lives in
/// [Buffer.shaperByte2] and an auxiliary value (e.g. Indic position) in
/// [Buffer.shaperByte3].
library;

import '../buffer.dart';
import '../font_instance.dart';
import '../plan.dart';

/// `HB_MAX_SYLLABLE_LENGTH`.
const int maxSyllableLength = 64;

/// `hb_syllabic_insert_dotted_circles`: inserts U+25CC before each broken
/// syllable (of type [brokenSyllableType]), after any leading glyphs of
/// [rephaCategory]. Returns whether the buffer was processed.
bool insertDottedCircles(
  FontInstance font,
  Buffer buffer,
  int brokenSyllableType,
  int dottedCircleCategory, {
  int rephaCategory = -1,
  int dottedCirclePosition = -1,
}) {
  if ((buffer.flags & BufferFlags.doNotInsertDottedCircle) != 0) return false;
  if ((buffer.scratchFlags & ScratchFlags.hasBrokenSyllable) == 0) return false;
  final glyph = font.nominalGlyph(0x25CC);
  if (glyph == null) return false;

  // var2 byte 2 = category, byte 3 = auxiliary.
  var dcVar2 = (dottedCircleCategory & 0xFF) << 16;
  if (dottedCirclePosition != -1) dcVar2 |= (dottedCirclePosition & 0xFF) << 24;

  buffer.clearOutput();
  buffer.idx = 0;
  var lastSyllable = 0;
  while (buffer.idx < buffer.len && buffer.successful) {
    final syllable = buffer.syllable(buffer.idx);
    if (lastSyllable != syllable && (syllable & 0x0F) == brokenSyllableType) {
      lastSyllable = syllable;
      final cluster = buffer.cluster[buffer.idx];
      final mask = buffer.mask[buffer.idx];
      if (rephaCategory != -1) {
        while (buffer.idx < buffer.len &&
            buffer.successful &&
            lastSyllable == buffer.syllable(buffer.idx) &&
            buffer.shaperByte2(buffer.idx) == rephaCategory) {
          buffer.nextGlyph();
        }
      }
      buffer.outputInfo(glyph, mask, cluster, (syllable & 0xFF) << 24, dcVar2);
    } else {
      buffer.nextGlyph();
    }
  }
  buffer.sync();
  return true;
}

/// `hb_syllabic_record_cut`: records the cuts `foreach_syllable` makes in
/// syllables longer than [maxSyllableLength].
void recordSyllableCut(Buffer buffer, int start, int end) {
  if (end - start >= maxSyllableLength) _recordCutSlow(buffer, start, end);
}

void _recordCutSlow(Buffer buffer, int start, int end) {
  final count = buffer.len;
  final syllable = buffer.syllable(start);
  if (end == count || buffer.syllable(end) != syllable) return; // Not cut.
  var syllableEnd = end;
  while (syllableEnd < count && buffer.syllable(syllableEnd) == syllable) {
    syllableEnd++;
  }
  buffer.mergeClusters(start, syllableEnd);
  final prevSerial = start != 0 ? buffer.syllable(start - 1) >> 4 : 0;
  final lastSerial = syllable >> 4;
  final serials = [0, 0];
  var serial = 1;
  for (var j = 0; j < 2; j++) {
    while (serial == prevSerial || serial == lastSerial) {
      serial++;
    }
    serials[j] = serial++;
  }
  var j = 0;
  for (; syllableEnd - start > maxSyllableLength; start = end, j ^= 1) {
    end = start + maxSyllableLength;
    final v = ((serials[j] << 4) | (syllable & 0x0F)) & 0xFF;
    for (var i = start; i < end; i++) {
      buffer.setSyllable(i, v);
    }
  }
}

/// `hb_syllabic_clear_var`, usable as a GSUB pause: the syllable byte is
/// released (nothing to do in this port). Returns false (no change).
bool clearSyllableVar(ShapePlan plan, FontInstance font, Buffer buffer) =>
    false;
