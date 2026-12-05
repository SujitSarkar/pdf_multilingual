// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import 'reader.dart';

/// A table record in the sfnt table directory.
final class SfntTableRecord {
  const SfntTableRecord(this.tag, this.checksum, this.offset, this.length);

  final String tag;
  final int checksum;
  final int offset;
  final int length;
}

/// The table directory of one font (a TrueType/OpenType file, or one member
/// of a TrueType Collection).
final class Sfnt {
  Sfnt._(this.bytes, this.data, this.sfntVersion, this.tables);

  /// Parses [bytes]. For a TrueType Collection (`ttcf`), [index] selects the
  /// member font.
  factory Sfnt.parse(Uint8List bytes, {int index = 0}) {
    final data = ByteData.sublistView(bytes);
    final r = FontReader(data);
    if (r.length < 12) throw FontFormatException('file too short');
    var dir = 0;
    if (r.tag(0) == 'ttcf') {
      final numFonts = r.u32(8);
      if (index < 0 || index >= numFonts) {
        throw FontFormatException('collection index $index of $numFonts');
      }
      dir = r.u32(12 + 4 * index);
    } else if (index != 0) {
      throw FontFormatException('index $index given for a single font');
    }
    final version = r.u32(dir);
    const trueType = 0x00010000;
    const otto = 0x4F54544F; // 'OTTO'
    const ttrue = 0x74727565; // 'true'
    if (version != trueType && version != otto && version != ttrue) {
      throw FontFormatException(
        'unsupported font format 0x${version.toRadixString(16)} '
        '(WOFF/WOFF2 must be decompressed first)',
      );
    }
    final numTables = r.u16(dir + 4);
    final tables = <String, SfntTableRecord>{};
    for (var i = 0; i < numTables; i++) {
      final o = dir + 12 + 16 * i;
      final rec = SfntTableRecord(
        r.tag(o),
        r.u32(o + 4),
        r.u32(o + 8),
        r.u32(o + 12),
      );
      if (rec.offset + rec.length > bytes.length) {
        // Tolerate a truncated last table by clamping, as most engines do.
        if (rec.offset >= bytes.length) continue;
        tables[rec.tag] = SfntTableRecord(
          rec.tag,
          rec.checksum,
          rec.offset,
          bytes.length - rec.offset,
        );
        continue;
      }
      tables[rec.tag] = rec;
    }
    return Sfnt._(bytes, data, version, tables);
  }

  /// Number of fonts in [bytes] (1 for a non-collection).
  static int fontCount(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x74 &&
        bytes[1] == 0x74 &&
        bytes[2] == 0x63 &&
        bytes[3] == 0x66) {
      return ByteData.sublistView(bytes).getUint32(8);
    }
    return 1;
  }

  final Uint8List bytes;
  final ByteData data;
  final int sfntVersion;
  final Map<String, SfntTableRecord> tables;

  /// Whether outlines are CFF (`OTTO`) rather than TrueType `glyf`.
  bool get isCff => sfntVersion == 0x4F54544F;

  bool has(String tag) => tables.containsKey(tag);

  /// Reader for table [tag], or null if absent.
  FontReader? table(String tag) {
    final rec = tables[tag];
    if (rec == null) return null;
    return FontReader(data, rec.offset, rec.length);
  }

  /// Raw bytes of table [tag], or null if absent.
  Uint8List? tableBytes(String tag) {
    final rec = tables[tag];
    if (rec == null) return null;
    return Uint8List.sublistView(bytes, rec.offset, rec.offset + rec.length);
  }
}
