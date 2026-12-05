// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Paragraph layout for `MlText`: bidi, itemization, shaping, line breaking
/// and alignment. Pure logic, independent of the widget tree, so it can be
/// unit-tested and reused.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../bidi/bidi.dart';
import '../itemize/font_itemizer.dart';
import '../itemize/script_itemizer.dart';
import '../segment/grapheme.dart';
import '../segment/line_break.dart';
import '../shaping/ot_tag.dart' show scriptFromIso15924Tag;
import '../shaping/types.dart';
import '../unicode/props.dart';
import 'multilingual_font.dart';

/// Horizontal alignment of lines.
enum MlAlign { left, right, center, justify, start, end }

/// Style of one range of the paragraph text, already resolved.
final class MlRunStyle {
  const MlRunStyle({
    required this.fonts,
    required this.fontSize,
    this.letterSpacing = 0,
    this.wordSpacing = 1,
    this.lineSpacing = 0,
    this.features = const [],
    this.language,
    this.payload,
  });

  /// Primary font followed by fallbacks.
  final List<MultilingualFont> fonts;

  /// Font size in PDF points (text scale already applied).
  final double fontSize;

  /// Extra space after each grapheme cluster, in points. Ignored for joining
  /// scripts (Arabic, Syriac, N'Ko, Mongolian, …) where it would break
  /// cursive connections.
  final double letterSpacing;

  /// Multiplier of the space glyph advance for U+0020 (1 = natural).
  final double wordSpacing;

  /// Extra space between lines, in points.
  final double lineSpacing;

  /// OpenType features for this range.
  final List<Feature> features;

  /// BCP 47 language tag for this range.
  final String? language;

  /// Opaque data carried through to painting (colour, decoration, …).
  final Object? payload;
}

/// A range of text with one style.
final class MlStyleRange {
  const MlStyleRange(this.start, this.end, this.style);

  final int start;
  final int end;
  final MlRunStyle style;
}

/// A shaped piece of a line, in visual order.
final class MlFragment {
  MlFragment(
    this.start,
    this.end,
    this.run,
    this.font,
    this.style,
    this.level,
    this.width,
  );

  /// Logical UTF-16 range in the paragraph text.
  final int start;
  final int end;

  /// Glyphs in visual order (positions in font units, letter spacing applied).
  final ShapedRun run;
  final MultilingualFont font;
  final MlRunStyle style;

  /// Bidi embedding level (odd = right-to-left).
  final int level;

  /// Advance width in points.
  final double width;

  /// Left edge relative to the line start, in points (set by alignment).
  double x = 0;

  /// Extra advance added to each U+0020 for justification, in points.
  double justifySpace = 0;

  double get scale => style.fontSize / font.unitsPerEm;
}

/// A laid-out line.
final class MlLine {
  MlLine(
    this.start,
    this.end,
    this.contentEnd,
    this.fragments,
    this.ascent,
    this.descent,
    this.lineSpacing,
    this.width,
    this.endsParagraph,
  );

  /// Logical UTF-16 range, including trailing whitespace and the newline.
  final int start;
  final int end;

  /// End of visible content (trailing whitespace and newline excluded).
  final int contentEnd;

  final List<MlFragment> fragments;

  /// Distance from the line top to the baseline, in points.
  final double ascent;

  /// Distance from the baseline to the line bottom (positive), in points.
  final double descent;

  /// Extra space below this line (style line spacing), in points.
  final double lineSpacing;

  /// Width of the visible content, in points.
  final double width;

  /// Whether the line ends a paragraph (mandatory break or end of text).
  final bool endsParagraph;

  double get height => ascent + descent;
}

/// Result of laying out a paragraph at a given width.
final class ParagraphLayoutResult {
  ParagraphLayoutResult(this.lines, this.width);

  final List<MlLine> lines;

  /// Width used for alignment: the constraint, or the widest line.
  final double width;
}

/// Lays out [text] with [styles] covering it completely.
final class ParagraphEngine {
  ParagraphEngine({
    required this.text,
    required List<MlStyleRange> styles,
    this.baseRtl = false,
    LineBreaker? lineBreaker,
  }) : styles = List.unmodifiable(styles),
       _breaker = lineBreaker ?? LineBreaker() {
    if (styles.isEmpty) throw ArgumentError('styles must not be empty');
    _prepare();
  }

  final String text;
  final List<MlStyleRange> styles;

  /// Base paragraph direction.
  final bool baseRtl;

  final LineBreaker _breaker;

  late final BidiParagraph _bidi;
  late final Uint8List _breaks;
  late final List<int> _graphemes;
  final List<_Item> _items = [];

  /// Logical prefix sums of cluster advances in points (natural widths).
  late final Float64List _prefix;

  void _prepare() {
    final n = text.length;
    _bidi = BidiParagraph.resolve(text, baseLevel: baseRtl ? 1 : 0);
    _breaks = _breaker.breakFlags(text);
    _graphemes = graphemeBoundaries(text);
    _itemize();
    final adv = Float64List(n + 1);
    for (final item in _items) {
      item.addAdvances(adv, text);
    }
    _prefix = Float64List(n + 1);
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += adv[i];
      _prefix[i + 1] = sum;
    }
  }

  /// Splits the text into items with one style, bidi level, script and font.
  void _itemize() {
    final n = text.length;
    if (n == 0) return;
    final levels = _bidi.levels;
    for (final range in styles) {
      if (range.start >= range.end) continue;
      final covers = [for (final f in range.style.fonts) f.covers];
      for (final sr in itemizeScripts(text, range.start, range.end)) {
        for (final fr in itemizeFonts(
          text,
          covers,
          start: sr.start,
          end: sr.end,
          preferPreviousForCommon: true,
        )) {
          // Split further at bidi level changes and newlines.
          var s = fr.start;
          while (s < fr.end) {
            if (_isNewline(text.codeUnitAt(s))) {
              s++;
              continue;
            }
            var e = s + 1;
            while (e < fr.end &&
                levels[e] == levels[s] &&
                !_isNewline(text.codeUnitAt(e))) {
              e++;
            }
            _items.add(
              _Item(
                s,
                e,
                levels[s],
                sr.script,
                range.style.fonts[fr.fontIndex],
                range.style,
              ),
            );
            s = e;
          }
        }
      }
    }
    _items.sort((a, b) => a.start - b.start);
    for (final item in _items) {
      item.run = item.font.shape(
        text,
        start: item.start,
        end: item.end,
        direction: item.level.isOdd ? Direction.rtl : Direction.ltr,
        script: _otScript(item.script),
        language: item.style.language,
        features: item.style.features.isEmpty
            ? null
            : [...item.font.features, ...item.style.features],
      );
    }
  }

  static bool _isNewline(int c) =>
      c == 0x0A ||
      c == 0x0D ||
      c == 0x0B ||
      c == 0x0C ||
      c == 0x85 ||
      c == 0x2028 ||
      c == 0x2029;

  static bool _isTrailingSpace(int c) =>
      c == 0x20 ||
      c == 0x09 ||
      c == 0x3000 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A && c != 0x2007) ||
      c == 0x205F ||
      _isNewline(c);

  double _width(int a, int b) => _prefix[b] - _prefix[a];

  int _contentEnd(int start, int end) {
    var e = end;
    while (e > start && _isTrailingSpace(text.codeUnitAt(e - 1))) {
      e--;
    }
    return e;
  }

  /// Lays out the paragraph for [maxWidth] (may be infinite).
  ParagraphLayoutResult layout({
    required double maxWidth,
    MlAlign align = MlAlign.start,
    bool softWrap = true,
    int? maxLines,
  }) {
    final n = text.length;
    final breakPoints = <(int, bool)>[];
    if (n == 0) {
      breakPoints.add((0, true));
    } else {
      var lineStart = 0;
      var lastFit = -1;
      var pos = 1;
      while (pos <= n) {
        final flag = _breaks[pos];
        if (flag == 0 && pos < n) {
          pos++;
          continue;
        }
        final mandatory = flag == 2 || pos == n;
        final w = _width(lineStart, _contentEnd(lineStart, pos));
        final fits = !softWrap || w <= maxWidth + 1e-6;
        if (!fits) {
          if (lastFit > lineStart) {
            breakPoints.add((lastFit, false));
            lineStart = lastFit;
            lastFit = -1;
            continue; // re-evaluate pos against the new line
          }
          // A single unbreakable piece wider than the line: break at grapheme
          // boundaries (at least one cluster per line).
          final cut = _emergencyBreak(lineStart, pos, maxWidth);
          if (cut < pos) {
            breakPoints.add((cut, false));
            lineStart = cut;
            lastFit = -1;
            continue;
          }
          // The piece is a single cluster wider than the line: let it overflow.
        }
        if (mandatory) {
          breakPoints.add((pos, true));
          lineStart = pos;
          lastFit = -1;
          if (maxLines != null && breakPoints.length >= maxLines) break;
        } else {
          lastFit = pos;
        }
        pos++;
      }
      if (lineStart < n &&
          (maxLines == null || breakPoints.length < maxLines)) {
        breakPoints.add((n, true));
      }
    }

    // Build lines.
    final lines = <MlLine>[];
    var start = 0;
    for (final (end, endsParagraph) in breakPoints) {
      if (maxLines != null && lines.length >= maxLines) break;
      lines.add(_buildLine(start, end, endsParagraph));
      start = end;
    }

    var width = maxWidth;
    if (!width.isFinite) {
      width = 0;
      for (final l in lines) {
        width = math.max(width, l.width);
      }
    }
    for (final line in lines) {
      _align(line, width, align);
    }
    return ParagraphLayoutResult(lines, width);
  }

  int _emergencyBreak(int start, int end, double maxWidth) {
    var best = -1;
    for (final g in _graphemes) {
      if (g <= start) continue;
      if (g > end) break;
      if (_width(start, g) <= maxWidth + 1e-6 || best < 0) {
        best = g;
      } else {
        break;
      }
    }
    return best < 0 ? end : best;
  }

  MlLine _buildLine(int start, int end, bool endsParagraph) {
    final contentEnd = _contentEnd(start, end);
    final fragments = <MlFragment>[];
    var ascent = 0.0;
    var descent = 0.0;
    var lineSpacing = 0.0;
    if (contentEnd > start) {
      for (final br in _bidi.visualRuns(start, contentEnd)) {
        final rtl = br.level.isOdd;
        final pieces = <MlFragment>[];
        for (var k = _firstItemEndingAfter(br.start); k < _items.length; k++) {
          final item = _items[k];
          if (item.start >= br.end) break;
          final s = math.max(item.start, br.start);
          final e = math.min(item.end, br.end);
          if (s >= e) continue;
          pieces.add(_fragment(item, s, e, br.level));
        }
        // Items are in logical order; reverse inside RTL runs.
        fragments.addAll(rtl ? pieces.reversed : pieces);
      }
    }
    for (final f in fragments) {
      ascent = math.max(ascent, f.font.ascent * f.style.fontSize);
      descent = math.max(descent, -f.font.descent * f.style.fontSize);
      lineSpacing = math.max(lineSpacing, f.style.lineSpacing);
    }
    if (fragments.isEmpty) {
      final style = _styleAt(
        start < text.length ? start : math.max(0, start - 1),
      );
      final font = style.fonts.first;
      ascent = font.ascent * style.fontSize;
      descent = -font.descent * style.fontSize;
      lineSpacing = style.lineSpacing;
    }
    var width = 0.0;
    for (final f in fragments) {
      width += f.width;
    }
    return MlLine(
      start,
      end,
      contentEnd,
      fragments,
      ascent,
      descent,
      lineSpacing,
      width,
      endsParagraph,
    );
  }

  /// Index of the first item whose end is after [pos] (items are sorted and
  /// do not overlap).
  int _firstItemEndingAfter(int pos) {
    var lo = 0;
    var hi = _items.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_items[mid].end <= pos) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  MlRunStyle _styleAt(int i) {
    for (final r in styles) {
      if (i >= r.start && i < r.end) return r.style;
    }
    return styles.last.style;
  }

  MlFragment _fragment(_Item item, int s, int e, int level) {
    ShapedRun run;
    if (s == item.start && e == item.end) {
      run = item.run!;
    } else {
      // Part of an item (split by a line break): shape it on its own, with
      // the surrounding text as context, so contextual forms are correct.
      run = item.font.shape(
        text,
        start: s,
        end: e,
        direction: level.isOdd ? Direction.rtl : Direction.ltr,
        script: _otScript(item.script),
        language: item.style.language,
        features: item.style.features.isEmpty
            ? null
            : [...item.font.features, ...item.style.features],
      );
    }
    run = _applySpacing(run, item, s, e);
    final scale = item.style.fontSize / item.font.unitsPerEm;
    return MlFragment(
      s,
      e,
      run,
      item.font,
      item.style,
      level,
      run.advanceWidth * scale,
    );
  }

  /// Applies letter spacing (per grapheme cluster, not for joining scripts)
  /// and word spacing (U+0020) by adjusting glyph advances.
  ShapedRun _applySpacing(ShapedRun run, _Item item, int s, int e) {
    final style = item.style;
    final ls = _isJoiningScript(item.script) ? 0.0 : style.letterSpacing;
    final ws = style.wordSpacing;
    if (ls == 0 && ws == 1) return run;
    final upem = item.font.unitsPerEm;
    final scale = upem / style.fontSize;
    final xAdv = Int32List.fromList(run.xAdvances);
    // Last glyph (in logical order) of each cluster gets the extra spacing.
    final n = run.length;
    for (var i = 0; i < n; i++) {
      final c = run.clusters[i];
      final nextLogical = run.direction.isBackward ? i - 1 : i + 1;
      final isClusterEnd =
          nextLogical < 0 || nextLogical >= n || run.clusters[nextLogical] != c;
      if (!isClusterEnd) continue;
      var extra = 0.0;
      if (ls != 0 && c < text.length && _graphemeStart(c)) extra += ls;
      if (ws != 1 && c < text.length && text.codeUnitAt(c) == 0x20) {
        extra += (ws - 1) * run.xAdvances[i] / scale;
      }
      xAdv[i] += (extra * scale).round();
    }
    return ShapedRun(
      glyphs: run.glyphs,
      clusters: run.clusters,
      xAdvances: xAdv,
      yAdvances: run.yAdvances,
      xOffsets: run.xOffsets,
      yOffsets: run.yOffsets,
      unitsPerEm: run.unitsPerEm,
      direction: run.direction,
      flags: run.flags,
    );
  }

  bool _graphemeStart(int i) {
    // Binary search in the boundary list.
    var lo = 0;
    var hi = _graphemes.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final v = _graphemes[mid];
      if (v == i) return true;
      if (v < i) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return false;
  }

  void _align(MlLine line, double width, MlAlign align) {
    final rtl = baseRtl;
    final effective = switch (align) {
      MlAlign.start => rtl ? MlAlign.right : MlAlign.left,
      MlAlign.end => rtl ? MlAlign.left : MlAlign.right,
      _ => align,
    };
    final free = math.max(0.0, width - line.width);
    var x = switch (effective) {
      MlAlign.right => free,
      MlAlign.center => free / 2,
      _ => 0.0,
    };
    if (effective == MlAlign.justify && !line.endsParagraph && free > 0) {
      var spaces = 0;
      for (final f in line.fragments) {
        for (var i = f.start; i < f.end; i++) {
          if (text.codeUnitAt(i) == 0x20) spaces++;
        }
      }
      if (spaces > 0) {
        final extra = free / spaces;
        for (final f in line.fragments) {
          f.justifySpace = extra;
        }
      } else if (rtl) {
        x = free;
      }
    } else if (effective == MlAlign.justify && rtl) {
      x = free; // last line of a justified RTL paragraph is right-aligned
    }
    for (final f in line.fragments) {
      f.x = x;
      var spaces = 0;
      if (f.justifySpace != 0) {
        for (var i = f.start; i < f.end; i++) {
          if (text.codeUnitAt(i) == 0x20) spaces++;
        }
      }
      x += f.width + spaces * f.justifySpace;
    }
  }

  /// The shaper's script (an ISO 15924 tag, HarfBuzz `hb_script_t`) for a
  /// Unicode Script property value, or null to let the shaper guess
  /// (Common, Inherited, Unknown).
  static int? _otScript(int script) {
    if (script == ScriptValue.Zyyy ||
        script == ScriptValue.Zinh ||
        script == ScriptValue.Zzzz) {
      return null;
    }
    return scriptFromIso15924Tag(scriptTag(script));
  }

  static bool _isJoiningScript(int script) {
    final code = scriptCode(script);
    return const {
      'Arab',
      'Syrc',
      'Mong',
      'Nkoo',
      'Adlm',
      'Rohg',
      'Mand',
      'Mani',
      'Phlp',
      'Sogd',
      'Ougr',
      'Chrs',
      'Yezi',
    }.contains(code);
  }
}

final class _Item {
  _Item(this.start, this.end, this.level, this.script, this.font, this.style);

  final int start;
  final int end;
  final int level;
  final int script;
  final MultilingualFont font;
  final MlRunStyle style;
  ShapedRun? run;

  /// Adds this item's cluster advances (points) at each cluster's first
  /// logical index.
  void addAdvances(Float64List adv, String text) {
    final r = run!;
    final scale = style.fontSize / font.unitsPerEm;
    final ls = ParagraphEngine._isJoiningScript(script)
        ? 0.0
        : style.letterSpacing;
    for (var i = 0; i < r.length; i++) {
      final c = r.clusters[i];
      if (c >= start && c < end) adv[c] += r.xAdvances[i] * scale;
    }
    if (ls != 0) {
      for (final (s, _) in graphemeClusters(text.substring(start, end))) {
        adv[start + s] += ls;
      }
    }
    if (style.wordSpacing != 1) {
      for (var i = start; i < end; i++) {
        if (text.codeUnitAt(i) == 0x20) {
          adv[i] *= style.wordSpacing;
        }
      }
    }
  }
}
