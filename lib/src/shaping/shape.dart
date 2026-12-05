// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-shape.cc, hb-buffer.cc, util/shape-options.hh, util/font-options.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import '../opentype/font.dart';
import 'buffer.dart';
import 'font_instance.dart';
import 'ot_shape.dart';
import 'ot_tag.dart';
import 'plan.dart';
import 'shapers/shaper.dart';
import 'types.dart';
import 'unicode_funcs.dart' as uf;

/// Options for [shapeCodepoints], mirroring `hb-shape`'s command-line
/// options. Defaults match `hb-shape` defaults.
final class ShapeOptions {
  const ShapeOptions({
    this.direction,
    this.script,
    this.language,
    this.features = const [],
    this.variations = const [],
    this.clusterLevel = 0,
    this.bot = false,
    this.eot = false,
    this.preserveDefaultIgnorables = false,
    this.removeDefaultIgnorables = false,
    this.doNotInsertDottedCircle = false,
    this.unsafeToConcat = false,
    this.safeToInsertTatweel = false,
    this.invisibleGlyph = 0,
    this.notFoundGlyph = 0,
    this.notFoundVariationSelectorGlyph = invalidCodepoint,
    this.fontSizeX,
    this.fontSizeY,
    this.xPpem = 0,
    this.yPpem = 0,
    this.ptem = 0,
  });

  /// `HB_CODEPOINT_INVALID`.
  static const int invalidCodepoint = 0xFFFFFFFF;

  /// `--direction`; guessed from the script when null.
  final Direction? direction;

  /// `--script` as an ISO 15924 tag (see [scriptFromString]); guessed from
  /// the text when null.
  final int? script;

  /// `--language` (BCP 47); null means no language.
  final String? language;

  /// `--features`.
  final List<Feature> features;

  /// `--variations`.
  final List<Variation> variations;

  /// `--cluster-level` (0..3).
  final int clusterLevel;

  /// `--bot` / `--eot`.
  final bool bot;
  final bool eot;

  /// `--preserve-default-ignorables` / `--remove-default-ignorables`.
  final bool preserveDefaultIgnorables;
  final bool removeDefaultIgnorables;

  /// `HB_BUFFER_FLAG_DO_NOT_INSERT_DOTTED_CIRCLE`.
  final bool doNotInsertDottedCircle;

  /// `--unsafe-to-concat` / `--safe-to-insert-tatweel`.
  final bool unsafeToConcat;
  final bool safeToInsertTatweel;

  /// `--invisible-glyph`, `--not-found-glyph`,
  /// `--not-found-variation-selector-glyph`.
  final int invisibleGlyph;
  final int notFoundGlyph;
  final int notFoundVariationSelectorGlyph;

  /// `--font-size` (x, y); null means units per em.
  final int? fontSizeX;
  final int? fontSizeY;

  /// `--font-ppem` and `--font-ptem`.
  final int xPpem;
  final int yPpem;
  final double ptem;

  int get bufferFlags =>
      (bot ? BufferFlags.bot : 0) |
      (eot ? BufferFlags.eot : 0) |
      (preserveDefaultIgnorables ? BufferFlags.preserveDefaultIgnorables : 0) |
      (removeDefaultIgnorables ? BufferFlags.removeDefaultIgnorables : 0) |
      (doNotInsertDottedCircle ? BufferFlags.doNotInsertDottedCircle : 0) |
      (unsafeToConcat ? BufferFlags.produceUnsafeToConcat : 0) |
      (safeToInsertTatweel ? BufferFlags.produceSafeToInsertTatweel : 0);
}

const int _zyyy = 0x5A797979; // Common
const int _zinh = 0x5A696E68; // Inherited
const int _zzzz = 0x5A7A7A7A; // Unknown

/// `hb_buffer_t::guess_segment_properties` for the script.
int guessScript(Buffer buffer) {
  for (var i = 0; i < buffer.len; i++) {
    final s = uf.scriptOf(buffer.cp[i]);
    if (s != _zyyy && s != _zinh && s != _zzzz) return s;
  }
  return 0;
}

/// The (cached) sized font instance [shapeBuffer] uses for [o].
FontInstance fontInstanceFor(OtFont font, ShapeOptions o) {
  final coords = o.variations.isEmpty
      ? const <int>[]
      : font.normalizeVariations([
          for (final v in o.variations) (v.tag, v.value),
        ]);
  final key =
      'font:${o.fontSizeX}:${o.fontSizeY}:${o.xPpem}:${o.yPpem}:'
      '${o.ptem}:${coords.join(',')}';
  final cached = font.shapingCache[key];
  if (cached is FontInstance) return cached;
  final fi = FontInstance(
    font,
    xScale: o.fontSizeX,
    yScale: o.fontSizeY ?? o.fontSizeX,
    xPpem: o.xPpem,
    yPpem: o.yPpem,
    ptem: o.ptem,
    coords: coords,
  );
  if (font.shapingCache.length > 256) font.shapingCache.clear();
  font.shapingCache[key] = fi;
  return fi;
}

/// Shapes a prepared [buffer] (code points, clusters and context already
/// added) like `hb_shape_full` after `hb_buffer_guess_segment_properties`.
/// Returns the font instance used.
FontInstance shapeBuffer(OtFont font, Buffer buffer, ShapeOptions o) {
  buffer.flags = o.bufferFlags;
  buffer.invisible = o.invisibleGlyph;
  buffer.notFound = o.notFoundGlyph;
  buffer.notFoundVariationSelector = o.notFoundVariationSelectorGlyph;
  buffer.clusterLevel = o.clusterLevel;
  buffer.language = canonicalLanguage(o.language);
  var script = o.script ?? 0;
  if (script == 0) script = guessScript(buffer);
  buffer.script = script;
  var direction = o.direction;
  if (direction == null) {
    final rtl = scriptIsRtl(script);
    direction = rtl == true ? Direction.rtl : Direction.ltr;
  }
  buffer.direction = direction;
  final fi = fontInstanceFor(font, o);
  if (buffer.len == 0) return fi;
  final plan = ShapePlan.create(
    font,
    direction,
    script,
    buffer.language,
    o.features,
    fi.hasNonzeroCoords ? fi.coords : const [],
  );
  buffer.enter();
  otShapeInternal(plan, fi, buffer, o.features);
  buffer.leave();
  return fi;
}

/// The shaper [shapeCodepoints] would use for [codepoints] with [options]
/// (for diagnostics, e.g. to detect placeholder shapers).
Shaper shaperFor(
  OtFont font,
  List<int> codepoints, [
  ShapeOptions options = const ShapeOptions(),
]) {
  final buffer = Buffer();
  for (var i = 0; i < codepoints.length; i++) {
    buffer.add(codepoints[i], i);
  }
  var script = options.script ?? 0;
  if (script == 0) script = guessScript(buffer);
  var direction = options.direction;
  if (direction == null) {
    final rtl = scriptIsRtl(script);
    direction = rtl == true ? Direction.rtl : Direction.ltr;
  }
  final fi = fontInstanceFor(font, options);
  return ShapePlan.create(
    font,
    direction,
    script,
    canonicalLanguage(options.language),
    options.features,
    fi.hasNonzeroCoords ? fi.coords : const [],
  ).shaper;
}

/// Shapes Unicode [codepoints] with HarfBuzz `hb-shape` semantics.
///
/// [clusters] defaults to the code point index (as `hb-shape` without
/// `--utf8-clusters`). [preContext] / [postContext] are the code points
/// before and after the text (`--unicodes-before` / `--unicodes-after`),
/// nearest last / first respectively as in the source text.
ShapedRun shapeCodepoints(
  OtFont font,
  List<int> codepoints, {
  ShapeOptions options = const ShapeOptions(),
  List<int>? clusters,
  List<int> preContext = const [],
  List<int> postContext = const [],
}) {
  final buffer = Buffer();
  buffer.ensure(codepoints.length + 1);
  for (var i = 0; i < codepoints.length; i++) {
    buffer.add(codepoints[i], clusters?[i] ?? i);
  }
  for (
    var i = preContext.length - 1;
    i >= 0 && buffer.context0.length < Buffer.contextLength;
    i--
  ) {
    buffer.context0.add(preContext[i]);
  }
  for (
    var i = 0;
    i < postContext.length && buffer.context1.length < Buffer.contextLength;
    i++
  ) {
    buffer.context1.add(postContext[i]);
  }
  shapeBuffer(font, buffer, options);
  return runFromBuffer(font, buffer);
}

/// Shapes `text[start..end)` (UTF-16 indices; the rest of [text] is used as
/// context). Clusters in the result are UTF-16 indices into [text].
/// Direction, script and language are guessed when omitted.
ShapedRun shapeString(
  OtFont font,
  String text, {
  int start = 0,
  int? end,
  Direction? direction,
  int? script,
  String? language,
  List<Feature> features = const [],
  List<Variation> variations = const [],
  int clusterLevel = 0,
}) {
  final e = end ?? text.length;
  RangeError.checkValidRange(start, e, text.length);
  final buffer = Buffer();
  buffer.ensure(e - start + 1);
  // Pre-context.
  var p = start;
  while (p > 0 && buffer.context0.length < Buffer.contextLength) {
    var u = text.codeUnitAt(--p);
    if (u >= 0xDC00 && u <= 0xDFFF && p > 0) {
      final h = text.codeUnitAt(p - 1);
      if (h >= 0xD800 && h <= 0xDBFF) {
        p--;
        u = 0x10000 + ((h - 0xD800) << 10) + (u - 0xDC00);
      } else {
        u = 0xFFFD;
      }
    } else if (u >= 0xD800 && u <= 0xDFFF) {
      u = 0xFFFD;
    }
    buffer.context0.add(u);
  }
  // Text.
  var i = start;
  while (i < e) {
    final c = i;
    var u = text.codeUnitAt(i++);
    if (u >= 0xD800 && u <= 0xDBFF && i < e) {
      final l = text.codeUnitAt(i);
      if (l >= 0xDC00 && l <= 0xDFFF) {
        i++;
        u = 0x10000 + ((u - 0xD800) << 10) + (l - 0xDC00);
      } else {
        u = 0xFFFD;
      }
    } else if (u >= 0xD800 && u <= 0xDFFF) {
      u = 0xFFFD;
    }
    buffer.add(u, c);
  }
  // Post-context.
  var q = e;
  while (q < text.length && buffer.context1.length < Buffer.contextLength) {
    var u = text.codeUnitAt(q++);
    if (u >= 0xD800 && u <= 0xDBFF && q < text.length) {
      final l = text.codeUnitAt(q);
      if (l >= 0xDC00 && l <= 0xDFFF) {
        q++;
        u = 0x10000 + ((u - 0xD800) << 10) + (l - 0xDC00);
      } else {
        u = 0xFFFD;
      }
    } else if (u >= 0xD800 && u <= 0xDFFF) {
      u = 0xFFFD;
    }
    buffer.context1.add(u);
  }
  shapeBuffer(
    font,
    buffer,
    ShapeOptions(
      direction: direction,
      script: script,
      language: language,
      features: features,
      variations: variations,
      clusterLevel: clusterLevel,
      bot: start == 0,
      eot: e == text.length,
    ),
  );
  return runFromBuffer(font, buffer);
}

/// Converts a shaped [buffer] into a [ShapedRun].
ShapedRun runFromBuffer(OtFont font, Buffer buffer) {
  final n = buffer.len;
  final direction = buffer.direction ?? Direction.ltr;
  if (n == 0) return ShapedRun.empty(font.unitsPerEm, direction);
  return ShapedRun(
    glyphs: Uint32List.fromList(buffer.cp.sublist(0, n)),
    clusters: Uint32List.fromList(buffer.cluster.sublist(0, n)),
    xAdvances: Int32List.fromList(buffer.xAdvance.sublist(0, n)),
    yAdvances: Int32List.fromList(buffer.yAdvance.sublist(0, n)),
    xOffsets: Int32List.fromList(buffer.xOffset.sublist(0, n)),
    yOffsets: Int32List.fromList(buffer.yOffset.sublist(0, n)),
    unitsPerEm: font.unitsPerEm,
    direction: direction,
    flags: Uint32List.fromList([
      for (var i = 0; i < n; i++) buffer.mask[i] & GlyphFlags.defined,
    ]),
  );
}
