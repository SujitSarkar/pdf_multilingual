// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:collection';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';

import '../opentype/sfnt.dart';
import '../shaping/types.dart';
import 'cff_subset.dart';
import 'cmap.dart';
import 'content_tail.dart';
import 'pdf_internals.dart';
import 'sfnt_info.dart';
import 'to_unicode.dart';
import 'truetype_subset.dart';

/// Shapes [text] with one font. Glyphs in visual order, positions in font
/// units (see [ShapedRun]).
typedef ShapeTextCallback = ShapedRun Function(String text);

/// Which units [ShapedRun.clusters] counts in.
enum ClusterUnits {
  /// UTF-16 code units (Dart `String` indices).
  utf16,

  /// Unicode code points (`String.runes` indices).
  codePoints,
}

/// A PDF font that draws shaped text by glyph ID.
///
/// Written as a Type 0 font with `Identity-H` encoding: every 2-byte
/// character code is a CID, and the CID equals the glyph ID
/// (`CIDToGIDMap /Identity` for TrueType outlines; for CFF outlines the
/// subsetter makes CID == GID, see [CffSubsetter]). Glyphs that have no code
/// point of their own (conjuncts, contextual forms, ligatures) can be drawn.
///
/// At [prepare] (document save) it writes:
/// * the Type 0 font (`/BaseFont /ABCDEF+Name`, `/Encoding /Identity-H`,
///   `/ToUnicode`),
/// * a `CIDFontType2` (TrueType) or `CIDFontType0` (CFF) descendant with a
///   compact `/W` array,
/// * a FontDescriptor (Flags, FontBBox, ItalicAngle, Ascent, Descent,
///   CapHeight, XHeight, StemV),
/// * the embedded subset: `FontFile2` (TrueType subset), `FontFile3
///   /CIDFontType0C` (bare CFF subset) or `FontFile3 /OpenType` (CFF2
///   fonts, embedded whole),
/// * a ToUnicode CMap from glyph ID to source text.
///
/// The subset holds the union of the glyphs drawn on every page (plus
/// composite components and .notdef), so one font object is embedded once
/// per document however often it's used.
///
/// Text extraction: every glyph gets a ToUnicode entry (its cmap character,
/// presentation forms excluded, or the text of the cluster it was first
/// drawn in). A cluster is wrapped in `/Span <</ActualText …>> BDC … EMC`
/// when ToUnicode alone can't reproduce its logical text: reordered
/// clusters (Bengali ি/ে), reph, many-to-many clusters, a glyph reused for
/// different text, clusters with x-offset marks, and every multi-glyph or
/// multi-character RTL cluster. The span layout is tuned so poppler and
/// MuPDF (which handle ActualText differently, see `_emit`) both extract
/// logical-order text:
/// * LTR: the span holds the cluster's spacing glyphs in visual order plus
///   an empty spacer glyph ending at the cluster's end; zero-advance glyphs
///   follow in a second span with an empty ActualText (hidden from
///   extraction). The text is in logical order.
/// * RTL: the span holds the cluster's glyphs base-first (reverse visual
///   order), plus the spacer if the last glyph ends short of the cluster's
///   end. The text is written reversed (visual order), because both
///   extractors lay ActualText out left to right and then apply their RTL
///   reordering to the line.
///
/// ## Operator sequence written by [putText]
///
/// `PdfGraphics.drawString` writes `BT /Fn size Tf [c Tc] … x y Td [`, calls
/// `putText(stream, text)`, and then appends `]TJ ET`. putText therefore
/// starts inside an open `TJ` array and always leaves one open (possibly
/// empty, giving a harmless `[]TJ`):
///
/// ```text
/// [                                      ← drawString
///   <0012002B> -45.5 <0031>              ← glyphs (2-byte hex CIDs) and
///                                          TJ adjustments (1/1000 em) for
///                                          GPOS offsets, advances, kerning
/// ]TJ 5.4 Ts [ <0044> ]TJ 3 Ts [         ← y offset (stacked mark): rise =
///                                          base + yOffset·size/upem, then
///                                          back to the base rise
/// ]TJ /Span<</ActualText<FEFF09B809C7>>>BDC
///   [ <018E00370003> ]TJ EMC             ← reordered cluster + spacer
///   /Span<</ActualText<>>>BDC [ … ]TJ EMC ← its zero-advance marks
/// [ <0050>
/// ]TJ ET                                 ← drawString
/// ```
///
/// Positions are absolute within the run: the font tracks where the
/// viewer's pen is (from `/W` widths and `Tc`) and where each glyph must go
/// (pen + xOffset), and writes the difference as a TJ number, so rounding
/// never accumulates and glyphs may be drawn in any order. The base rise,
/// font size and `Tc` are read back from drawString's prologue in the
/// stream ([readDrawStringState]); if that fails (putText called outside
/// drawString) vertical offsets are dropped and `Tc` is assumed 0. Letter
/// spacing (`Tc`) is applied once per cluster: the adjustments cancel it
/// inside clusters, so marks stay on their base.
class ShapedPdfFont extends PdfFont {
  /// Creates the font in [pdfDocument] for [sfnt].
  ///
  /// [shaper] shapes a string with this font; [coverage] answers
  /// [isRuneSupported]. [fontName] overrides the PostScript name from the
  /// `name` table (it's sanitised for PDF). [clusterUnits] tells how the
  /// shaper counts [ShapedRun.clusters]. Up to [shapeCacheSize] recent
  /// strings are cached, because `pw.Text` measures and then draws every
  /// word.
  ShapedPdfFont(
    PdfDocument pdfDocument,
    this.sfnt, {
    required this.shaper,
    required this.coverage,
    String? fontName,
    this.clusterUnits = ClusterUnits.utf16,
    int shapeCacheSize = 256,
  }) : _cacheSize = shapeCacheSize,
       info = SfntInfo.parse(sfnt),
       super.create(pdfDocument, subtype: '/Type0') {
    _fontName = fontName == null ? info.pdfName : _sanitize(fontName);
    _outline = sfnt.has('CFF2')
        ? _Outline.cff2
        : sfnt.has('CFF ')
        ? _Outline.cff
        : _Outline.trueType;
    _used = Uint8List(info.numGlyphs > 0 ? info.numGlyphs : 1);
    _cidFont = PdfObject<PdfDict>(pdfDocument, params: PdfDict());
    _descriptor = PdfObject<PdfDict>(pdfDocument, params: PdfDict());
    _fontFile = _DataStream(pdfDocument);
    _toUnicode = _DataStream(pdfDocument);
  }

  /// The font file.
  final Sfnt sfnt;

  /// Metrics and names read from [sfnt].
  final SfntInfo info;

  /// How [ShapedRun.clusters] are counted.
  final ClusterUnits clusterUnits;

  /// Shapes a string with this font.
  final ShapeTextCallback shaper;

  /// Answers [isRuneSupported].
  final bool Function(int rune) coverage;

  final int _cacheSize;
  late final String _fontName;
  late final _Outline _outline;
  late final Uint8List _used;
  late final PdfObject<PdfDict> _cidFont;
  late final PdfObject<PdfDict> _descriptor;
  late final _DataStream _fontFile;
  late final _DataStream _toUnicode;

  final LinkedHashMap<String, ShapedRun> _cache = LinkedHashMap();
  CmapTable? _cmap;
  final Map<int, String> _cmapText = {};

  /// Glyph → text decided from use (glyphs without a cmap character).
  final Map<int, String> _assigned = {};

  /// Glyph → best-guess text for glyphs only ever drawn inside an
  /// ActualText span (used only if nothing better is known).
  final Map<int, String> _fallback = {};

  _PendingRun? _pending;

  CmapTable get _cmapTable => _cmap ??= CmapTable.parse(sfnt);

  /// An empty glyph (preferably zero-width: ZWSP/ZWNJ/ZWJ/WJ, else the
  /// space), or null.
  late final int? _spacerGlyph = () {
    TrueTypeSubsetter? tt;
    if (_outline == _Outline.trueType) {
      try {
        tt = TrueTypeSubsetter(sfnt);
      } on Object {
        tt = null;
      }
    }
    for (final cp in const [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x20]) {
      final g = _cmapTable.glyphOf(cp);
      if (g == 0 || g >= _used.length) continue;
      if (cp != 0x20 && info.advance(g) != 0) continue;
      if (tt != null && tt.glyphData(g).isNotEmpty) continue;
      return g;
    }
    return null;
  }();

  @override
  String get fontName => _fontName;

  @override
  double get ascent => info.ascent / info.unitsPerEm;

  @override
  double get descent => info.descent / info.unitsPerEm;

  @override
  int get unitsPerEm => info.unitsPerEm;

  /// Glyph IDs drawn so far, ascending.
  List<int> get usedGlyphs => [
    for (var g = 0; g < _used.length; g++)
      if (_used[g] != 0) g,
  ];

  /// The text each used glyph maps to in the ToUnicode CMap.
  Map<int, String> get toUnicodeMap {
    final m = <int, String>{};
    for (var g = 0; g < _used.length; g++) {
      if (_used[g] == 0) continue;
      final t = _textOf(g) ?? _fallback[g];
      if (t != null && t.isNotEmpty) m[g] = t;
    }
    return m;
  }

  @override
  bool isRuneSupported(int charCode) => coverage(charCode);

  /// Shapes [text] (cached).
  ShapedRun shape(String text) {
    final hit = _cache.remove(text);
    if (hit != null) {
      _cache[text] = hit;
      return hit;
    }
    final run = shaper(text);
    _cache[text] = run;
    if (_cache.length > _cacheSize) _cache.remove(_cache.keys.first);
    return run;
  }

  @override
  PdfFontMetrics glyphMetrics(int charCode) {
    final gid = _cmapTable.glyphOf(charCode);
    final adv = info.advance(gid) / info.unitsPerEm;
    return PdfFontMetrics(
      left: 0,
      top: descent,
      right: adv,
      bottom: ascent,
      ascent: ascent,
      descent: descent,
      advanceWidth: adv,
      leftBearing: 0,
    );
  }

  /// Metrics of the shaped string in em units (multiply by the font size).
  ///
  /// The box spans the font's ascent and descent vertically and the shaped
  /// advance horizontally. [letterSpacing] (em units) is added between
  /// clusters, matching what [putText] draws with `Tc`.
  @override
  PdfFontMetrics stringMetrics(String s, {double letterSpacing = 0}) {
    if (s.isEmpty) return PdfFontMetrics.zero;
    return runMetrics(shape(s), letterSpacing: letterSpacing);
  }

  /// Metrics of [run] in em units; see [stringMetrics].
  PdfFontMetrics runMetrics(ShapedRun run, {double letterSpacing = 0}) {
    final upem = run.unitsPerEm > 0 ? run.unitsPerEm : info.unitsPerEm;
    var adv = run.advanceWidth / upem;
    if (letterSpacing != 0 && run.length > 1) {
      adv += letterSpacing * (_clusterCount(run) - 1);
    }
    return PdfFontMetrics(
      left: 0,
      top: descent,
      right: adv,
      bottom: ascent,
      ascent: ascent,
      descent: descent,
      advanceWidth: adv,
      leftBearing: 0,
    );
  }

  @override
  void putText(PdfStream stream, String text) {
    final pending = _pending;
    if (pending != null && identical(text, pending.source)) {
      _pending = null;
      _emit(
        stream,
        pending.run,
        pending.source,
        start: pending.start,
        end: pending.end,
        inArray: true,
        fontSize: pending.fontSize,
        rise: pending.rise,
        charSpace: pending.charSpace,
      );
      return;
    }
    if (text.isEmpty) return;
    final state = readDrawStringState(stream);
    _emit(
      stream,
      shape(text),
      text,
      inArray: true,
      fontSize: state?.fontSize,
      rise: state?.rise ?? 0,
      charSpace: state?.charSpace ?? 0,
    );
  }

  /// Writes the text-showing operators for an already shaped [run] of
  /// [source] at the current text position.
  ///
  /// For paragraph engines that position runs themselves. The caller must
  /// be inside a text object (`BT … ET`) with this font selected at
  /// [fontSize] (`/Fn size Tf`, e.g. via `PdfGraphics.setFont`, which also
  /// adds the font to the page resources) and must have set the text
  /// position (`Td`/`Tm`). Units: [fontSize], [rise] and [charSpace] are in
  /// unscaled text space units (the values given to `Tf`, `Ts` and `Tc`);
  /// run positions are font units of [ShapedRun.unitsPerEm].
  ///
  /// Writes complete `[…]TJ` operators (plus `Ts` and marked content as
  /// needed) and leaves no array open. Afterwards the text position has
  /// advanced by `run.advanceWidth · fontSize / unitsPerEm` (plus
  /// [charSpace] per cluster) and the rise is back at [rise].
  void putShapedRun(
    PdfStream stream,
    ShapedRun run,
    String source, {
    required double fontSize,
    double rise = 0,
    double charSpace = 0,
    int start = 0,
    int? end,
  }) {
    _emit(
      stream,
      run,
      source,
      start: start,
      end: end ?? source.length,
      inArray: false,
      fontSize: fontSize,
      rise: rise,
      charSpace: charSpace,
    );
  }

  /// Draws an already shaped [run] of [source] with
  /// `PdfGraphics.drawString` at ([x], [y]) in user space.
  ///
  /// This is the simplest way for a custom layout to emit runs: drawString
  /// opens the text object, selects the font, registers it with the page
  /// and positions the text; this font then writes [run] instead of
  /// reshaping [source]. [rise] and [charSpace] are passed to drawString.
  void drawShapedRun(
    PdfGraphics canvas,
    ShapedRun run,
    String source, {
    required double fontSize,
    required double x,
    required double y,
    double? rise,
    double? charSpace,
    PdfTextRenderingMode mode = PdfTextRenderingMode.fill,
    int start = 0,
    int? end,
  }) {
    // A distinct String instance, so putText can recognise it by identity
    // even if the same text is drawn normally elsewhere.
    final key = String.fromCharCodes(source.codeUnits);
    _pending = _PendingRun(
      run,
      key,
      start,
      end ?? source.length,
      fontSize,
      rise ?? 0,
      charSpace ?? 0,
    );
    try {
      canvas.drawString(
        this,
        fontSize,
        key,
        x,
        y,
        rise: rise,
        charSpace: charSpace,
        mode: mode,
      );
    } finally {
      _pending = null;
    }
  }

  // ---------------------------------------------------------------------
  // Content emission

  void _emit(
    PdfStream s,
    ShapedRun run,
    String source, {
    int start = 0,
    int? end,
    required bool inArray,
    required double? fontSize,
    required double rise,
    required double charSpace,
  }) {
    final w = _TjWriter(s, inArray);
    final n = run.length;
    if (n > 0) {
      final upem = run.unitsPerEm > 0 ? run.unitsPerEm : info.unitsPerEm;
      final toK = 1000.0 / upem; // font units -> 1/1000 em
      final glyphK = 1000.0 / info.unitsPerEm; // hmtx units -> 1/1000 em
      final hasSize = fontSize != null && fontSize != 0;
      final tcK = hasSize ? charSpace * 1000.0 / fontSize : 0.0;
      final clusters = _clusters(run, source, start, end ?? source.length);

      // Pen position (1/1000 em) before each glyph, in visual order, with
      // letter spacing after each cluster.
      final starts = Float64List(n + 1);
      var pen = 0.0;
      for (final c in clusters) {
        for (var i = c.start; i < c.end; i++) {
          starts[i] = pen;
          pen += run.xAdvances[i] * toK;
        }
        pen += tcK;
      }
      starts[n] = pen;

      var actual = 0.0; // where the viewer's pen is
      var dyCur = 0;
      void draw(int i) {
        var gid = run.glyphs[i];
        if (gid >= _used.length) gid = 0;
        _used[gid] = 1;
        final dy = run.yOffsets[i];
        if (dy != dyCur && hasSize) {
          w.op('${_fmt(rise + dy * fontSize / upem)} Ts');
          dyCur = dy;
        }
        final target = starts[i] + run.xOffsets[i] * toK;
        final adj = _round3(actual - target);
        if (adj != 0) {
          w.number(adj);
          actual -= adj;
        }
        w.glyph(gid);
        actual += _round3(info.advance(gid) * glyphK) + tcK;
      }

      void drawAt(int gid, double x) {
        _used[gid] = 1;
        if (dyCur != 0 && hasSize) {
          w.op('${_fmt(rise)} Ts');
          dyCur = 0;
        }
        final adj = _round3(actual - x);
        if (adj != 0) {
          w.number(adj);
          actual -= adj;
        }
        w.glyph(gid);
        actual += _round3(info.advance(gid) * glyphK) + tcK;
      }

      final rtl = run.direction.isBackward;
      for (final c in clusters) {
        final text = c.actualText;
        if (text == null) {
          for (var i = c.start; i < c.end; i++) {
            draw(i);
          }
          continue;
        }
        if (!rtl) {
          // LTR: the spacing glyphs (visual order) carry the replacement
          // text; zero-advance glyphs (marks, reph) follow in a span with an
          // empty ActualText, which hides them from extraction. Poppler
          // spreads the text from the first glyph's origin to the end of
          // the last one, MuPDF gives one character per glyph and stacks
          // the rest at the pen; with only spacing glyphs in the span both
          // see a gap-free cluster.
          final spacing = <int>[];
          final marks = <int>[];
          for (var i = c.start; i < c.end; i++) {
            (run.xAdvances[i] > 0 ? spacing : marks).add(i);
          }
          if (spacing.isEmpty) {
            spacing.addAll(marks);
            marks.clear();
          }
          w.op('/Span<</ActualText<FEFF${_utf16Hex(text)}>>>BDC');
          spacing.forEach(draw);
          // An empty glyph at the cluster's end closes the span. MuPDF
          // matches the span's last glyph against the end of the text and
          // loses the unmatched characters when they agree (র্ক drawn as
          // [ka] would extract as "ক"); the spacer never agrees.
          final sp = _spacerGlyph;
          if (sp != null) {
            drawAt(sp, starts[c.end] - _round3(info.advance(sp) * glyphK));
          }
          w.op('EMC');
          if (marks.isNotEmpty) {
            w.op('/Span<</ActualText<>>>BDC');
            marks.forEach(draw);
            w.op('EMC');
          }
          continue;
        }
        // RTL: draw base before marks (logical order inside the cluster)
        // and, if the last glyph ends short of the cluster's end (a mark),
        // finish with an empty zero-width glyph there. Poppler sizes the
        // replacement text from the first glyph's origin to the end of the
        // last one, so the span then covers the whole cluster and no gap is
        // read as a space.
        w.op('/Span<</ActualText<FEFF${_utf16Hex(text)}>>>BDC');
        for (var i = c.end - 1; i >= c.start; i--) {
          draw(i);
        }
        final sp = _spacerGlyph;
        if (sp != null && (actual - starts[c.end]).abs() > 0.5) {
          // Placed so that it ends exactly at the cluster's end.
          drawAt(sp, starts[c.end] - _round3(info.advance(sp) * glyphK));
        }
        w.op('EMC');
      }
      final adj = _round3(actual - pen);
      if (adj != 0) w.number(adj);
      if (dyCur != 0) w.op('${_fmt(rise)} Ts');
    }
    w.finish();
  }

  /// Splits [run] into clusters (visual order) and decides, per cluster,
  /// whether ToUnicode alone reproduces its text.
  List<_Cluster> _clusters(
    ShapedRun run,
    String source,
    int rangeStart,
    int rangeEnd,
  ) {
    final n = run.length;
    final cl = run.clusters;
    final rtl = run.direction.isBackward;

    // Cluster value -> source text range.
    List<int>? cpToUnit;
    if (clusterUnits == ClusterUnits.codePoints) {
      cpToUnit = <int>[];
      for (var i = 0; i < source.length; i++) {
        final u = source.codeUnitAt(i);
        if (u >= 0xDC00 && u <= 0xDFFF && i > 0) {
          final p = source.codeUnitAt(i - 1);
          if (p >= 0xD800 && p <= 0xDBFF) continue;
        }
        cpToUnit.add(i);
      }
      cpToUnit.add(source.length);
    }
    int unit(int v) {
      if (cpToUnit == null) return v.clamp(0, source.length);
      return cpToUnit[v.clamp(0, cpToUnit.length - 1)];
    }

    // Groups of consecutive glyphs with equal cluster values. The run is
    // monotone when the group values strictly increase (LTR) or decrease
    // (RTL): glyph order follows the text, and the text of a group runs to
    // the value of the group after it in logical order.
    final groups = <(int, int)>[];
    var monotone = true;
    for (var i = 0; i < n;) {
      var j = i + 1;
      while (j < n && cl[j] == cl[i]) {
        j++;
      }
      if (groups.isNotEmpty) {
        final prev = cl[groups.last.$1];
        if (rtl ? cl[i] >= prev : cl[i] <= prev) monotone = false;
      }
      groups.add((i, j));
      i = j;
    }
    if (!monotone) {
      // Glyph order doesn't follow the text: one span with all of it.
      final fixed = <String?>[
        for (var i = 0; i < n; i++) _textOf(_gid(run, i)),
      ];
      final all = source.substring(rangeStart, rangeEnd);
      _assignFallback(run, 0, n, all, fixed);
      return [_Cluster(0, n, rtl ? _reverseRunes(all) : all)];
    }

    final out = <_Cluster>[];
    final g = groups.length;
    for (var k = 0; k < g; k++) {
      final (a, b) = groups[k];
      final v = cl[a];
      // Next value in logical order, null for the logically last group.
      final nk = rtl ? k - 1 : k + 1;
      final next = nk >= 0 && nk < g ? cl[groups[nk].$1] : null;
      final first = rtl ? k == g - 1 : k == 0;
      final from = first ? rangeStart : unit(v);
      final to = next == null ? rangeEnd : unit(next);
      final text = from < to ? source.substring(from, to) : '';
      var needs = _needsActualText(run, a, b, rtl, text);
      // In RTL runs, multi-glyph or multi-character clusters always get
      // ActualText: poppler and MuPDF order a mark before its base when
      // they only have ToUnicode and glyph positions to go on.
      if (rtl && (b - a > 1 || text.runes.length > 1)) needs = true;
      // LTR clusters with positioned marks: poppler orders a mark by where
      // it sits relative to its base (Sinhala ි drawn left of the base
      // extracts before it), so let ActualText fix the order.
      if (!needs && b - a > 1) {
        for (var i = a; i < b; i++) {
          if (run.xOffsets[i] != 0) {
            needs = true;
            break;
          }
        }
      }
      // For RTL the replacement text is written in visual order (reversed):
      // poppler and MuPDF lay ActualText characters out left to right over
      // the span and then apply their RTL reordering to the whole line,
      // which restores logical order.
      out.add(
        _Cluster(a, b, needs ? (rtl ? _reverseRunes(text) : text) : null),
      );
    }
    return out;
  }

  int _gid(ShapedRun run, int i) {
    final g = run.glyphs[i];
    return g < _used.length ? g : 0;
  }

  /// Text a glyph is known to stand for: its cmap character, or what it was
  /// assigned when first drawn.
  String? _textOf(int gid) {
    final t = _cmapText[gid];
    if (t != null) return t;
    final cp = _cmapTable.reverse[gid];
    if (cp != null) return _cmapText[gid] = String.fromCharCode(cp);
    return _assigned[gid];
  }

  /// Whether the glyphs `[a, b)` of [run] need an ActualText span to
  /// extract as [text]. Assigns ToUnicode text to unmapped glyphs when
  /// that makes the cluster extract correctly.
  bool _needsActualText(ShapedRun run, int a, int b, bool rtl, String text) {
    if (text.isEmpty) return false;
    final count = b - a;
    // Logical order inside the cluster: reverse of visual for RTL.
    int at(int k) => _gid(run, rtl ? b - 1 - k : a + k);
    final fixed = <String?>[for (var k = 0; k < count; k++) _textOf(at(k))];
    var free = -1;
    var freeCount = 0;
    for (var k = 0; k < count; k++) {
      if (fixed[k] == null) {
        freeCount++;
        free = k;
      }
    }
    if (freeCount == 0) {
      if (fixed.join() == text) return false;
    } else if (freeCount == 1) {
      final prefix = fixed.sublist(0, free).join();
      final suffix = fixed.sublist(free + 1).join();
      if (text.length > prefix.length + suffix.length &&
          text.startsWith(prefix) &&
          text.endsWith(suffix)) {
        _assigned[at(free)] = text.substring(
          prefix.length,
          text.length - suffix.length,
        );
        return false;
      }
    }
    _assignFallback(run, a, b, text, fixed, rtl: rtl);
    return true;
  }

  /// Best-effort ToUnicode text for unmapped glyphs of an ActualText
  /// cluster: the cluster text minus the characters of the mapped glyphs
  /// goes to the first unmapped glyph (e.g. reph → "র্").
  void _assignFallback(
    ShapedRun run,
    int a,
    int b,
    String text,
    List<String?> fixed, {
    bool rtl = false,
  }) {
    var rest = text;
    for (final f in fixed) {
      if (f == null) continue;
      final i = rest.indexOf(f);
      if (i >= 0) rest = rest.substring(0, i) + rest.substring(i + f.length);
    }
    if (rest.isEmpty) return;
    for (var k = 0; k < b - a; k++) {
      final g = _gid(run, rtl ? b - 1 - k : a + k);
      if (_textOf(g) == null) {
        _fallback.putIfAbsent(g, () => rest);
        return;
      }
    }
  }

  int _clusterCount(ShapedRun run) {
    var c = 0;
    for (var i = 0; i < run.length; i++) {
      if (i == 0 || run.clusters[i] != run.clusters[i - 1]) c++;
    }
    return c;
  }

  // ---------------------------------------------------------------------
  // Document objects

  @override
  void prepare() {
    super.prepare();
    final glyphs = usedGlyphs;
    final baseFont = '${_subsetTag(glyphs)}+$_fontName';

    params['/BaseFont'] = PdfName('/$baseFont');
    params['/Encoding'] = const PdfName('/Identity-H');
    params['/DescendantFonts'] = PdfArray([_cidFont.ref()]);
    params['/ToUnicode'] = _toUnicode.ref();

    final upem = info.unitsPerEm;
    int k(num v) => (v * 1000 / upem).round();

    // Font program.
    String fileKey;
    String cidSubtype;
    _fontFile.params.values.clear();
    switch (_outline) {
      case _Outline.trueType:
        final data = TrueTypeSubsetter(sfnt).subset(glyphs, cmap: _cmapTable);
        _fontFile.data = data;
        _fontFile.params['/Length1'] = PdfNum(data.length);
        fileKey = '/FontFile2';
        cidSubtype = '/CIDFontType2';
      case _Outline.cff:
        _fontFile.data = CffSubsetter(sfnt.tableBytes('CFF ')!).subset(glyphs);
        _fontFile.params['/Subtype'] = const PdfName('/CIDFontType0C');
        fileKey = '/FontFile3';
        cidSubtype = '/CIDFontType0';
      case _Outline.cff2:
        // No CFF2 subsetter yet: embed the whole font (standalone, also for
        // a collection member). CFF2 has no charset, so CID == GID.
        final tables = <String, Uint8List>{
          for (final tag in sfnt.tables.keys)
            if (tag != 'DSIG') tag: Uint8List.fromList(sfnt.tableBytes(tag)!),
        };
        _fontFile.data = assembleSfnt(sfnt.sfntVersion, tables);
        _fontFile.params['/Subtype'] = const PdfName('/OpenType');
        fileKey = '/FontFile3';
        cidSubtype = '/CIDFontType0';
    }

    // Font descriptor.
    var flags = 4; // Symbolic: glyphs are selected by CID, not a charset.
    if (info.isFixedPitch) flags |= 1;
    if (info.isItalic) flags |= 64;
    _descriptor.params.values
      ..clear()
      ..addAll({
        '/Type': const PdfName('/FontDescriptor'),
        '/FontName': PdfName('/$baseFont'),
        '/Flags': PdfNum(flags),
        '/FontBBox': PdfArray.fromNum([
          k(info.xMin),
          k(info.yMin),
          k(info.xMax),
          k(info.yMax),
        ]),
        '/ItalicAngle': PdfNum(info.italicAngle),
        '/Ascent': PdfNum(k(info.ascent)),
        '/Descent': PdfNum(k(info.descent)),
        '/CapHeight': PdfNum(k(info.capHeight)),
        '/XHeight': PdfNum(k(info.xHeight)),
        '/StemV': PdfNum(info.stemV),
        fileKey: _fontFile.ref(),
      });

    // Descendant CIDFont.
    _cidFont.params.values
      ..clear()
      ..addAll({
        '/Type': const PdfName('/Font'),
        '/Subtype': PdfName(cidSubtype),
        '/BaseFont': PdfName('/$baseFont'),
        '/CIDSystemInfo': PdfDict({
          '/Registry': PdfString.fromString('Adobe'),
          '/Ordering': PdfString.fromString('Identity'),
          '/Supplement': const PdfNum(0),
        }),
        '/FontDescriptor': _descriptor.ref(),
        '/DW': PdfNum(_round3(info.advance(0) * 1000.0 / upem)),
        '/W': _widths(glyphs),
        if (_outline == _Outline.trueType)
          '/CIDToGIDMap': const PdfName('/Identity'),
      });

    _toUnicode.data = buildToUnicodeCMap(toUnicodeMap);
  }

  /// Compact `/W`: `c [w1 w2 …]` for runs of consecutive glyph IDs,
  /// `cFirst cLast w` when a run shares one width.
  PdfArray _widths(List<int> glyphs) {
    final upem = info.unitsPerEm;
    final out = PdfArray();
    var i = 0;
    while (i < glyphs.length) {
      var j = i + 1;
      while (j < glyphs.length && glyphs[j] == glyphs[j - 1] + 1) {
        j++;
      }
      final ws = [
        for (var t = i; t < j; t++)
          _round3(info.advance(glyphs[t]) * 1000.0 / upem),
      ];
      if (ws.length > 1 && ws.every((x) => x == ws.first)) {
        out.values
          ..add(PdfNum(glyphs[i]))
          ..add(PdfNum(glyphs[j - 1]))
          ..add(PdfNum(ws.first));
      } else {
        out.values
          ..add(PdfNum(glyphs[i]))
          ..add(PdfArray([for (final x in ws) PdfNum(x)]));
      }
      i = j;
    }
    return out;
  }

  /// A six-letter tag derived from the font name and glyph set, so equal
  /// subsets get equal tags and different ones (almost surely) don't.
  String _subsetTag(List<int> glyphs) {
    var h = 0x811C9DC5;
    void mix(int v) {
      h ^= v & 0xFF;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }

    for (final c in _fontName.codeUnits) {
      mix(c);
    }
    mix(objser);
    for (final g in glyphs) {
      mix(g);
      mix(g >> 8);
    }
    final sb = StringBuffer();
    for (var i = 0; i < 6; i++) {
      sb.writeCharCode(0x41 + h % 26);
      h ~/= 26;
      if (h == 0) h = 0x9E3779B9 ^ i;
    }
    return sb.toString();
  }

  static String _sanitize(String name) {
    final sb = StringBuffer();
    for (final c in name.codeUnits) {
      if ((c >= 0x30 && c <= 0x39) ||
          (c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          c == 0x2D ||
          c == 0x5F ||
          c == 0x2E) {
        sb.writeCharCode(c);
      }
    }
    return sb.isEmpty ? 'Font' : sb.toString();
  }
}

enum _Outline { trueType, cff, cff2 }

final class _PendingRun {
  _PendingRun(
    this.run,
    this.source,
    this.start,
    this.end,
    this.fontSize,
    this.rise,
    this.charSpace,
  );

  final ShapedRun run;
  final String source;
  final int start;
  final int end;
  final double fontSize;
  final double rise;
  final double charSpace;
}

/// Glyphs `[start, end)` of a run; [actualText] is non-null when the
/// cluster must be wrapped in an ActualText span.
final class _Cluster {
  _Cluster(this.start, this.end, this.actualText);

  final int start;
  final int end;
  final String? actualText;
}

/// A stream object whose data is set at prepare time (so preparing twice
/// doesn't duplicate it).
final class _DataStream extends PdfObject<PdfDict> {
  _DataStream(super.pdfDocument) : super(params: PdfDict());

  Uint8List data = Uint8List(0);

  @override
  void writeContent(PdfStream s) {
    PdfDictStream(
      isBinary: true,
      values: Map.of(params.values),
      data: data,
    ).output(this, s, settings.verbose ? 0 : null);
    s.putByte(0x0a);
  }
}

/// Writes TJ array content: hex glyph strings, adjustment numbers, and
/// other operators (which close the array first).
final class _TjWriter {
  _TjWriter(this.s, this._inArrayMode) : _open = _inArrayMode;

  final PdfStream s;
  final bool _inArrayMode;
  bool _open;
  bool _inHex = false;

  void _ensureOpen() {
    if (!_open) {
      s.putByte(0x5B); // [
      _open = true;
    }
  }

  void _endHex() {
    if (_inHex) {
      s.putByte(0x3E); // >
      _inHex = false;
    }
  }

  void glyph(int gid) {
    _ensureOpen();
    if (!_inHex) {
      s.putByte(0x3C); // <
      _inHex = true;
    }
    for (var shift = 12; shift >= 0; shift -= 4) {
      final d = (gid >> shift) & 0xF;
      s.putByte(d < 10 ? 0x30 + d : 0x37 + d);
    }
  }

  void number(double v) {
    _ensureOpen();
    if (_inHex) {
      _endHex();
    } else {
      s.putByte(0x20);
    }
    s.putString(_fmt(v));
  }

  void _close() {
    _endHex();
    if (_open) {
      s.putString(']TJ ');
      _open = false;
    }
  }

  /// Writes operator text [o] outside any array.
  void op(String o) {
    _close();
    s.putString(o);
    s.putByte(0x20);
  }

  /// Leaves the writer in its final state: inside an open array for
  /// drawString's closing `]TJ` (in-array mode), else with all closed.
  void finish() {
    _endHex();
    if (_inArrayMode) {
      _ensureOpen();
    } else {
      _close();
    }
  }
}

double _round3(num v) {
  final r = (v * 1000).round() / 1000;
  return r == 0 ? 0 : r;
}

String _fmt(num v) {
  final r = _round3(v);
  if (r == r.roundToDouble()) return r.toInt().toString();
  var s = r.toStringAsFixed(3);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

String _reverseRunes(String s) =>
    String.fromCharCodes(s.runes.toList().reversed);

String _utf16Hex(String text) {
  final sb = StringBuffer();
  for (final u in text.codeUnits) {
    sb.write(u.toRadixString(16).toUpperCase().padLeft(4, '0'));
  }
  return sb.toString();
}
