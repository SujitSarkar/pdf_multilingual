// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'ml_text.dart';

/// Multilingual version of `pw.Header`: same parameters, with the text laid
/// out by [MlText] (bidi, line breaking, shaping). The document outline
/// still gets [title] (or [text]).
class MlHeader extends pw.StatelessWidget {
  MlHeader({
    this.level = 1,
    this.text,
    this.child,
    this.decoration,
    this.margin,
    this.padding,
    this.textStyle,
    String? title,
    this.outlineColor,
    this.outlineStyle = PdfOutlineStyle.normal,
    this.textDirection,
  }) : assert(level >= 0 && level <= 5),
       assert(child != null || text != null),
       title = title ?? text;

  final String? title;
  final String? text;
  final pw.Widget? child;
  final int level;
  final pw.BoxDecoration? decoration;
  final pw.EdgeInsetsGeometry? margin;
  final pw.EdgeInsetsGeometry? padding;
  final pw.TextStyle? textStyle;
  final PdfColor? outlineColor;
  final PdfOutlineStyle outlineStyle;

  /// Base direction of the header text (defaults to the ambient one).
  final pw.TextDirection? textDirection;

  @override
  pw.Widget build(pw.Context context) {
    final theme = pw.Theme.of(context);
    final style =
        textStyle ??
        switch (level) {
          0 => theme.header0,
          1 => theme.header1,
          2 => theme.header2,
          3 => theme.header3,
          4 => theme.header4,
          _ => theme.header5,
        };
    return pw.Header(
      level: level,
      title: title,
      decoration: decoration,
      margin: margin,
      padding: padding,
      textStyle: style,
      outlineColor: outlineColor,
      outlineStyle: outlineStyle,
      child: child ?? MlText(text!, style: style, textDirection: textDirection),
    );
  }
}

/// Multilingual version of `pw.Paragraph`: same parameters; the text flows
/// across pages in a `pw.MultiPage`.
class MlParagraph extends pw.StatelessWidget {
  MlParagraph({
    this.text,
    this.textAlign = pw.TextAlign.justify,
    this.style,
    this.margin = const pw.EdgeInsets.only(bottom: 5.0 * PdfPageFormat.mm),
    this.padding,
    this.textDirection,
  });

  final String? text;
  final pw.TextAlign textAlign;
  final pw.TextStyle? style;
  final pw.EdgeInsetsGeometry margin;
  final pw.EdgeInsetsGeometry? padding;
  final pw.TextDirection? textDirection;

  @override
  pw.Widget build(pw.Context context) => pw.Container(
    margin: margin,
    padding: padding,
    child: MlText(
      text!,
      textAlign: textAlign,
      style: style ?? pw.Theme.of(context).paragraphStyle,
      overflow: pw.TextOverflow.span,
      textDirection: textDirection,
    ),
  );
}

/// Multilingual version of `pw.Bullet`: same parameters. For right-to-left
/// text ([textDirection], or the ambient `pw.Directionality`) the bullet is
/// on the right and `textAlign` is mirrored (left means the start side).
class MlBullet extends pw.StatelessWidget {
  MlBullet({
    this.text,
    this.textAlign = pw.TextAlign.left,
    this.style,
    this.margin = const pw.EdgeInsets.only(bottom: 2.0 * PdfPageFormat.mm),
    this.padding,
    this.bulletSize = 2.0 * PdfPageFormat.mm,
    this.bulletMargin = const pw.EdgeInsets.only(
      top: 1.5 * PdfPageFormat.mm,
      left: 5.0 * PdfPageFormat.mm,
      right: 2.0 * PdfPageFormat.mm,
    ),
    this.bulletShape = pw.BoxShape.circle,
    this.bulletColor = PdfColors.black,
    this.textDirection,
  });

  final String? text;
  final pw.TextAlign textAlign;
  final pw.TextStyle? style;
  final pw.EdgeInsetsGeometry margin;
  final pw.EdgeInsetsGeometry? padding;
  final pw.EdgeInsetsGeometry bulletMargin;
  final double bulletSize;
  final pw.BoxShape bulletShape;
  final PdfColor bulletColor;
  final pw.TextDirection? textDirection;

  @override
  pw.Widget build(pw.Context context) {
    final dir = textDirection ?? pw.Directionality.of(context);
    final rtl = dir == pw.TextDirection.rtl;
    final m = bulletMargin.resolve(pw.TextDirection.ltr);
    final bullet = pw.Container(
      width: bulletSize,
      height: bulletSize,
      // Mirror the start/end margins for right-to-left bullets.
      margin: rtl
          ? pw.EdgeInsets.fromLTRB(m.right, m.top, m.left, m.bottom)
          : bulletMargin,
      decoration: pw.BoxDecoration(color: bulletColor, shape: bulletShape),
    );
    final body = pw.Expanded(
      child: text == null
          ? pw.SizedBox()
          : MlText(
              text!,
              // Mirrored for right-to-left text: left means the start side.
              textAlign: rtl ? _mirror(textAlign) : textAlign,
              style: pw.Theme.of(context).bulletStyle.merge(style),
              textDirection: dir,
            ),
    );
    // The Row lays its children out from the start side of [dir].
    return pw.Container(
      margin: margin,
      padding: padding,
      child: pw.Directionality(
        textDirection: dir,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [bullet, body],
        ),
      ),
    );
  }
}

/// Multilingual version of `pw.Watermark.text`.
pw.TextAlign _mirror(pw.TextAlign a) => switch (a) {
  pw.TextAlign.left => pw.TextAlign.right,
  pw.TextAlign.right => pw.TextAlign.left,
  _ => a,
};

class MlWatermark extends pw.StatelessWidget {
  MlWatermark.text(
    String text, {
    pw.TextStyle? style,
    this.fit = pw.BoxFit.contain,
    this.angle = math.pi / 4,
    pw.TextDirection? textDirection,
  }) : child = MlText(
         text,
         style:
             style ??
             pw.TextStyle(
               color: PdfColors.grey200,
               fontWeight: pw.FontWeight.bold,
             ),
         textDirection: textDirection,
       );

  MlWatermark({
    required this.child,
    this.fit = pw.BoxFit.contain,
    this.angle = 0,
  });

  final pw.Widget child;
  final double angle;
  final pw.BoxFit fit;

  @override
  pw.Widget build(pw.Context context) =>
      pw.Watermark(child: child, fit: fit, angle: angle);
}

/// Multilingual version of `pw.TableOfContent`: outline titles are laid out
/// with [MlText].
///
/// Like the original, it lists the outline entries that exist when its page
/// is built, so add it after the pages with headers, and it does not work
/// inside `MultiPage`.
class MlTableOfContent extends pw.StatelessWidget {
  MlTableOfContent({this.textDirection});

  final pw.TextDirection? textDirection;

  Iterable<pw.Widget> _toc(PdfOutline o, int l) sync* {
    for (final c in o.outlines) {
      if (c.title != null) {
        yield pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 2),
          child: pw.Link(
            destination: c.anchor!,
            child: pw.Row(
              children: [
                pw.SizedBox(width: 10.0 * l),
                MlText(c.title!, textDirection: textDirection),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Divider(
                    borderStyle: pw.BorderStyle.dotted,
                    thickness: 0.2,
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.DelayedWidget(build: (_) => MlText('${c.page}')),
              ],
            ),
          ),
        );
        yield* _toc(c, l + 1);
      }
    }
  }

  @override
  pw.Widget build(pw.Context context) {
    assert(
      context.page is! pw.MultiPage,
      '$runtimeType will not work with MultiPage',
    );
    final widget = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [..._toc(context.document.outline, 0)],
    );
    return textDirection == null
        ? widget
        : pw.Directionality(textDirection: textDirection!, child: widget);
  }
}
