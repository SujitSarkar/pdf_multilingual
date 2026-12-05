// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../pdf/shaped_pdf_font.dart';
import '../segment/line_break.dart';
import '../shaping/types.dart';
import 'multilingual_font.dart';
import 'paragraph_layout.dart';

/// A [pw.TextSpan] that can also carry a language and OpenType features.
///
/// ```dart
/// MlRichText(text: pw.TextSpan(children: [
///   MlTextSpan(text: 'संस्कृतम्', language: 'sa'),
///   MlTextSpan(text: 'Fine', features: ['smcp']),
/// ]));
/// ```
class MlTextSpan extends pw.TextSpan {
  MlTextSpan({
    super.style,
    super.text,
    super.children,
    super.annotation,
    this.language,
    List<String> features = const [],
  }) : features = List.unmodifiable(features.map(Feature.parse));

  /// BCP 47 language tag (for example `'sa'`, `'mr'`, `'ur'`, `'fa'`).
  final String? language;

  /// OpenType features for this span.
  final List<Feature> features;
}

/// Saved spanning state of an [MlRichText] (which lines are on this page).
class MlTextContext extends pw.WidgetContext {
  int startLine = 0;
  int endLine = 0;

  @override
  void apply(MlTextContext other) {
    startLine = other.startLine;
    endLine = other.endLine;
  }

  @override
  pw.WidgetContext clone() => MlTextContext()..apply(this);

  @override
  String toString() => 'MlTextContext(lines $startLine..$endLine)';
}

/// Rich text with full multilingual paragraph layout.
///
/// Unlike `pw.RichText`, it runs the Unicode Bidirectional Algorithm,
/// Unicode line breaking and per-cluster font fallback, and shapes every run
/// with OpenType rules. Use it for right-to-left text (Arabic, Urdu,
/// Persian, Hebrew), mixed-direction text, and scripts written without
/// spaces (Thai, Lao, Khmer, Myanmar, CJK). It also works for every other
/// script.
///
/// The fonts come from each span's [pw.TextStyle] (`font` plus
/// `fontFallback`), merged with the theme; at least one of them must be a
/// [MultilingualFont].
///
/// With `overflow: pw.TextOverflow.span`, long paragraphs flow across pages
/// in a `pw.MultiPage`.
class MlRichText extends pw.Widget with pw.SpanningWidget {
  MlRichText({
    required this.text,
    this.textAlign,
    this.textDirection,
    this.softWrap,
    this.textScaleFactor = 1.0,
    this.maxLines,
    this.overflow,
    this.lineBreaker,
  });

  /// The text to show.
  final pw.InlineSpan text;

  final pw.TextAlign? textAlign;

  /// Base paragraph direction. Defaults to the ambient `pw.Directionality`.
  final pw.TextDirection? textDirection;

  final bool? softWrap;
  final double textScaleFactor;
  final int? maxLines;
  final pw.TextOverflow? overflow;

  /// Custom line breaker (for example one with a Thai dictionary).
  final LineBreaker? lineBreaker;

  final MlTextContext _context = MlTextContext();
  ParagraphEngine? _paragraph;
  bool? _paragraphRtl;
  final Map<double, ParagraphLayoutResult> _layouts = {};
  ParagraphLayoutResult? _layout;
  bool _mustClip = false;
  pw.TextOverflow _overflow = pw.TextOverflow.visible;

  ParagraphEngine _build(pw.Context context, bool rtl) {
    final cached = _paragraph;
    if (cached != null && _paragraphRtl == rtl) return cached;
    final theme = pw.Theme.of(context);
    final buffer = StringBuffer();
    final ranges = <MlStyleRange>[];
    text.visitChildren(
      (span, style, annotation) {
        if (span is pw.WidgetSpan) {
          throw UnsupportedError(
            'MlRichText does not support WidgetSpan; '
            'place widgets next to the text instead.',
          );
        }
        if (span is! pw.TextSpan || span.text == null || span.text!.isEmpty) {
          return true;
        }
        final s = style ?? theme.defaultTextStyle;
        final start = buffer.length;
        buffer.write(span.text);
        ranges.add(MlStyleRange(start, buffer.length, _runStyle(s, span)));
        return true;
      },
      theme.defaultTextStyle,
      null,
    );
    final str = buffer.toString();
    if (ranges.isEmpty) {
      ranges.add(
        MlStyleRange(
          0,
          0,
          _runStyle(theme.defaultTextStyle.merge(text.style), null),
        ),
      );
    }
    _paragraphRtl = rtl;
    _layouts.clear();
    return _paragraph = ParagraphEngine(
      text: str,
      styles: ranges,
      baseRtl: rtl,
      lineBreaker: lineBreaker,
    );
  }

  MlRunStyle _runStyle(pw.TextStyle style, pw.TextSpan? span) {
    final fonts = <MultilingualFont>[];
    final primary = style.font;
    if (primary is MultilingualFont) fonts.add(primary);
    for (final f in style.fontFallback) {
      if (f is MultilingualFont && !fonts.contains(f)) fonts.add(f);
    }
    if (fonts.isEmpty) {
      throw ArgumentError(
        'MlRichText needs at least one MultilingualFont in the text style '
        '(font or fontFallback). Found: $primary. Set one with '
        'pw.TextStyle(font: MultilingualFont(...)) or MultilingualTheme.',
      );
    }
    return MlRunStyle(
      fonts: fonts,
      fontSize: style.fontSize! * textScaleFactor,
      letterSpacing: (style.letterSpacing ?? 0) * textScaleFactor,
      wordSpacing: style.wordSpacing ?? 1,
      lineSpacing: (style.lineSpacing ?? 0) * textScaleFactor,
      features: span is MlTextSpan ? span.features : const [],
      language: span is MlTextSpan ? span.language : null,
      payload: style,
    );
  }

  static MlAlign _align(pw.TextAlign a) => switch (a) {
    pw.TextAlign.left => MlAlign.left,
    pw.TextAlign.right => MlAlign.right,
    pw.TextAlign.center => MlAlign.center,
    pw.TextAlign.justify => MlAlign.justify,
    pw.TextAlign.start => MlAlign.start,
    pw.TextAlign.end => MlAlign.end,
  };

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) {
    final theme = pw.Theme.of(context);
    final rtl =
        (textDirection ?? pw.Directionality.of(context)) ==
        pw.TextDirection.rtl;
    final paragraph = _build(context, rtl);
    _overflow = overflow ?? theme.overflow;
    final maxWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : double.infinity;
    final result = _layouts[maxWidth] ??= paragraph.layout(
      maxWidth: maxWidth,
      align: _align(textAlign ?? theme.textAlign ?? pw.TextAlign.start),
      softWrap: softWrap ?? theme.softWrap,
      maxLines: maxLines ?? theme.maxLines,
    );
    _layout = result;

    final lines = result.lines;
    final start = math.min(_context.startLine, lines.length);
    var height = 0.0;
    var end = start;
    final maxHeight = constraints.maxHeight;
    for (var i = start; i < lines.length; i++) {
      final h = lines[i].height + (i > start ? lines[i - 1].lineSpacing : 0);
      if (canSpan && height + h > maxHeight + 0.0001) break;
      height += h;
      end = i + 1;
    }
    _context.endLine = end;

    var width = 0.0;
    if (maxWidth.isFinite && _hasOverflowingOrAligned(result)) {
      width = maxWidth;
    } else {
      for (var i = start; i < end; i++) {
        width = math.max(width, lines[i].width);
      }
    }
    _mustClip = !canSpan && _overflow != pw.TextOverflow.visible;
    box = PdfRect(
      0,
      0,
      constraints.constrainWidth(width),
      constraints.constrainHeight(height),
    );
  }

  /// Lines wrapped or aligned against the constraint width use all of it.
  bool _hasOverflowingOrAligned(ParagraphLayoutResult l) {
    if (l.lines.length > 1) return true;
    for (final line in l.lines) {
      for (final f in line.fragments) {
        if (f.x != 0) return true;
      }
    }
    return false;
  }

  /// Draws the laid-out lines of this page's part of the text.
  @override
  void paint(pw.Context context) {
    super.paint(context);
    final result = _layout;
    final paragraph = _paragraph;
    if (result == null || paragraph == null) return;
    final canvas = context.canvas;
    if (_mustClip) {
      canvas
        ..saveContext()
        ..drawBox(box!)
        ..clipPath();
    }
    // Lines were aligned to result.width; shift so they align inside box.
    final dx = box!.left + (box!.width - result.width) * _alignFactor(context);
    var top = box!.top;
    final lines = result.lines;
    for (var i = _context.startLine; i < _context.endLine; i++) {
      final line = lines[i];
      if (i > _context.startLine) top -= lines[i - 1].lineSpacing;
      final baseline = top - line.ascent;
      for (final f in line.fragments) {
        _paintFragment(context, paragraph, f, dx + f.x, baseline, line);
      }
      top -= line.height;
    }
    if (_mustClip) canvas.restoreContext();
  }

  double _alignFactor(pw.Context context) {
    // ParagraphEngine already aligned within result.width; when the box is wider
    // (tight constraints), keep the same alignment inside the box.
    final theme = pw.Theme.of(context);
    final rtl = _paragraphRtl ?? false;
    return switch (textAlign ?? theme.textAlign ?? pw.TextAlign.start) {
      pw.TextAlign.right => 1,
      pw.TextAlign.center => 0.5,
      pw.TextAlign.start => rtl ? 1 : 0,
      pw.TextAlign.end => rtl ? 0 : 1,
      _ => 0,
    };
  }

  void _paintFragment(
    pw.Context context,
    ParagraphEngine paragraph,
    MlFragment f,
    double x,
    double baseline,
    MlLine line,
  ) {
    final canvas = context.canvas;
    final style = f.style.payload! as pw.TextStyle;
    final height = line.height;
    var width = f.width;
    var run = f.run;
    if (f.justifySpace != 0) {
      final extraUnits = (f.justifySpace / f.scale).round();
      final xAdv = Int32List.fromList(run.xAdvances);
      var count = 0;
      for (var i = 0; i < run.length; i++) {
        final c = run.clusters[i];
        if (c < paragraph.text.length && paragraph.text.codeUnitAt(c) == 0x20) {
          xAdv[i] += extraUnits;
          count++;
        }
      }
      width += count * f.justifySpace;
      run = ShapedRun(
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

    final background = style.background;
    if (background != null) {
      background.paint(
        context,
        PdfRect(x, baseline - line.descent, width, height),
      );
    }

    final pdfFont = f.font.getFont(context);
    canvas.setFillColor(style.color ?? PdfColors.black);
    if (pdfFont is ShapedPdfFont) {
      pdfFont.drawShapedRun(
        canvas,
        run,
        paragraph.text,
        start: f.start,
        end: f.end,
        fontSize: f.style.fontSize,
        x: x,
        y: baseline,
      );
    }

    final decoration = style.decoration;
    if (decoration != null && decoration != pw.TextDecoration.none) {
      final size = f.style.fontSize;
      final thickness =
          f.font.underlineThickness * size * (style.decorationThickness ?? 1);
      canvas
        ..setStrokeColor(
          style.decorationColor ?? style.color ?? PdfColors.black,
        )
        ..setLineWidth(thickness);
      void hline(double y) {
        canvas
          ..drawLine(x, y, x + width, y)
          ..strokePath();
        if (style.decorationStyle == pw.TextDecorationStyle.double) {
          canvas
            ..drawLine(x, y - thickness * 2, x + width, y - thickness * 2)
            ..strokePath();
        }
      }

      if (decoration.contains(pw.TextDecoration.underline)) {
        hline(baseline + f.font.underlinePosition * size);
      }
      if (decoration.contains(pw.TextDecoration.lineThrough)) {
        hline(baseline + f.font.ascent * size * 0.3);
      }
      if (decoration.contains(pw.TextDecoration.overline)) {
        hline(baseline + f.font.ascent * size);
      }
    }
  }

  @override
  bool get canSpan =>
      _overflow == pw.TextOverflow.span || (overflow == pw.TextOverflow.span);

  @override
  bool get hasMoreWidgets =>
      canSpan && (_layout == null || _context.endLine < _layout!.lines.length);

  @override
  void restoreContext(MlTextContext context) {
    _context.startLine = context.endLine;
  }

  @override
  pw.WidgetContext saveContext() => _context;
}

/// A run of text with a single style and full multilingual layout.
///
/// The [MlRichText] counterpart of `pw.Text`:
///
/// ```dart
/// MlText('مرحبا بالعالم — Hello — নমস্কার',
///     style: pw.TextStyle(font: arabic, fontFallback: [latin, bengali]),
///     textDirection: pw.TextDirection.rtl);
/// ```
class MlText extends MlRichText {
  MlText(
    String text, {
    pw.TextStyle? style,
    String? language,
    List<String> features = const [],
    super.textAlign,
    super.textDirection,
    super.softWrap,
    super.textScaleFactor,
    super.maxLines,
    super.overflow,
    super.lineBreaker,
  }) : super(
         text: MlTextSpan(
           text: text,
           style: style,
           language: language,
           features: features,
         ),
       );
}
