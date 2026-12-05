// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'ml_text.dart';

/// Multilingual version of `pw.ChartLegend`: same parameters, with legend
/// labels laid out by [MlText]. With a right-to-left [textDirection] the
/// colour swatch goes to the right of each label.
class MlChartLegend extends pw.StatelessWidget {
  MlChartLegend({
    this.textStyle,
    this.position = pw.Alignment.topRight,
    this.direction = pw.Axis.vertical,
    this.decoration,
    this.padding = const pw.EdgeInsets.all(5),
    this.textDirection,
  });

  final pw.TextStyle? textStyle;
  final pw.AlignmentGeometry position;
  final pw.Axis direction;
  final pw.BoxDecoration? decoration;
  final pw.EdgeInsetsGeometry padding;
  final pw.TextDirection? textDirection;

  pw.Widget _legend(pw.Context context, pw.Dataset dataset, bool rtl) {
    final style = pw.Theme.of(context).defaultTextStyle.merge(textStyle);
    final swatch = pw.Container(
      width: style.fontSize,
      height: style.fontSize,
      margin: rtl
          ? const pw.EdgeInsets.only(left: 5)
          : const pw.EdgeInsets.only(right: 5),
      child: dataset.legendShape(context),
    );
    final label = MlText(
      dataset.legend!,
      style: textStyle,
      textDirection: textDirection,
    );
    // The Row lays its children out from the start side.
    return pw.Directionality(
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [swatch, label],
      ),
    );
  }

  @override
  pw.Widget build(pw.Context context) {
    final rtl =
        (textDirection ?? pw.Directionality.of(context)) ==
        pw.TextDirection.rtl;
    final datasets = pw.Chart.of(context).datasets;
    return pw.Align(
      alignment: position,
      child: pw.Container(
        decoration:
            decoration ?? const pw.BoxDecoration(color: PdfColors.white),
        padding: padding,
        child: pw.Wrap(
          direction: direction,
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: direction == pw.Axis.horizontal
              ? pw.WrapCrossAlignment.center
              : pw.WrapCrossAlignment.start,
          children: [
            for (final dataset in datasets)
              if (dataset.legend != null) _legend(context, dataset, rtl),
          ],
        ),
      ),
    );
  }
}

/// Label builders for charts, laid out by [MlText].
///
/// ```dart
/// pw.FixedAxis(
///   [0, 25, 50, 75, 100],
///   buildLabel: MlChartLabels.axis(format: (v) => '$v ٪'),
/// );
/// pw.PieDataSet(
///   value: 40,
///   legendWidget: MlChartLabels.pie('الشمال'),
/// );
/// ```
abstract final class MlChartLabels {
  /// A `buildLabel` callback for `pw.FixedAxis` and other grid axes.
  /// [format] defaults to `value.toString()`, as in `pdf`.
  static pw.GridAxisBuildLabel axis({
    pw.GridAxisFormat? format,
    pw.TextStyle? style,
    pw.TextDirection? textDirection,
  }) =>
      (value) => MlText(
        format == null ? value.toString() : format(value),
        style: style,
        textDirection: textDirection,
      );

  /// A `legendWidget` for `pw.PieDataSet`.
  static pw.Widget pie(
    String text, {
    pw.TextStyle? style,
    pw.TextAlign? textAlign,
    pw.TextDirection? textDirection,
  }) => MlText(
    text,
    style: style,
    textAlign: textAlign,
    textDirection: textDirection,
  );
}
