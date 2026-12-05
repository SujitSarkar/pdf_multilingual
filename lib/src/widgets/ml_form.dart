// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../pdf/pdf_internals.dart' show PdfIndirect;
import 'ml_text.dart';

/// Multilingual version of `pw.TextField`: same parameters; the initial
/// appearance of [value] is drawn with [MlText], so it is shaped and
/// ordered correctly in any script.
///
/// When someone edits the field in a PDF viewer, the viewer redraws the
/// text itself, and many viewers do not shape complex scripts in form
/// fields. That is outside what the PDF file controls.
class MlTextField extends pw.StatelessWidget with pw.AnnotationAppearance {
  MlTextField({
    this.child,
    this.width = 120,
    this.height = 13,
    required this.name,
    this.border,
    this.flags,
    this.date,
    this.color,
    this.backgroundColor,
    this.highlighting,
    this.maxLength,
    this.alternateName,
    this.mappingName,
    this.fieldFlags,
    this.value,
    this.defaultValue,
    this.textStyle,
    this.replaces,
    this.textAlign,
    this.textDirection,
  });

  final pw.Widget? child;
  final double width;
  final double height;
  final String name;
  final PdfBorder? border;
  final Set<PdfAnnotFlags>? flags;
  final DateTime? date;
  final PdfColor? color;
  final PdfColor? backgroundColor;
  final PdfAnnotHighlighting? highlighting;
  final int? maxLength;
  final String? alternateName;
  final String? mappingName;
  final Set<PdfFieldFlags>? fieldFlags;
  final String? value;
  final String? defaultValue;
  final pw.TextStyle? textStyle;
  final PdfIndirect? replaces;

  /// Alignment of [value] in the appearance.
  final pw.TextAlign? textAlign;

  /// Base direction of [value] (defaults to the ambient one).
  final pw.TextDirection? textDirection;

  @override
  pw.Widget build(pw.Context context) =>
      child ?? pw.SizedBox(width: width, height: height);

  /// Paints the child and adds the text field, with a shaped appearance
  /// stream, to the page.
  @override
  void paint(pw.Context context) {
    super.paint(context);
    final style = pw.Theme.of(context).defaultTextStyle.merge(textStyle);
    final field = PdfTextField(
      rect: context.localToGlobal(box!),
      fieldName: name,
      border: border,
      flags: flags ?? const {PdfAnnotFlags.print},
      date: date,
      color: color,
      backgroundColor: backgroundColor,
      highlighting: highlighting,
      maxLength: maxLength,
      alternateName: alternateName,
      mappingName: mappingName,
      fieldFlags: fieldFlags,
      value: value,
      defaultValue: defaultValue,
      font: style.font!.getFont(context),
      fontSize: style.fontSize!,
      textColor: style.color!,
    );
    if (value != null) {
      drawAppearance(
        context,
        field,
        getAppearanceMatrix(context),
        MlText(
          value!,
          style: style,
          textAlign: textAlign,
          textDirection: textDirection,
          maxLines: 1,
        ),
        tag: const PdfName('/Tx'),
      );
    }
    PdfAnnot(
      context.page,
      field,
      objser: replaces?.ser,
      objgen: replaces?.gen ?? 0,
    );
  }
}
