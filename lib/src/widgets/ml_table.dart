// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'package:pdf/widgets.dart' as pw;

import 'ml_text.dart';

/// Multilingual version of `pw.TableHelper.fromTextArray`.
///
/// Same parameters and behaviour, but every string cell and header is laid
/// out with [MlText], so right-to-left text (Arabic, Urdu, Persian, Hebrew),
/// mixed-direction text and scripts without spaces (Thai, Khmer, Myanmar,
/// CJK) render correctly. Cells that are already widgets are used as is.
///
/// ```dart
/// MlTableHelper.fromTextArray(
///   context: context,
///   headers: ['الاسم', 'المبلغ'],
///   data: [['أحمد', '١٢٠'], ['سارة', '٩٥']],
///   tableDirection: pw.TextDirection.rtl,
///   headerDirection: pw.TextDirection.rtl,
/// );
/// ```
abstract final class MlTableHelper {
  static pw.TextAlign _textAlign(pw.Alignment align) {
    if (align.x == 0) return pw.TextAlign.center;
    return align.x < 0 ? pw.TextAlign.left : pw.TextAlign.right;
  }

  /// See `pw.TableHelper.fromTextArray`; all parameters have the same
  /// meaning.
  static pw.Table fromTextArray({
    pw.Context? context,
    required List<List<dynamic>> data,
    pw.EdgeInsetsGeometry cellPadding = const pw.EdgeInsets.all(5),
    double cellHeight = 0,
    pw.AlignmentGeometry cellAlignment = pw.Alignment.topLeft,
    Map<int, pw.AlignmentGeometry>? cellAlignments,
    pw.TextStyle? cellStyle,
    pw.TextStyle? oddCellStyle,
    pw.OnCellFormat? cellFormat,
    pw.OnCellDecoration? cellDecoration,
    int headerCount = 1,
    List<dynamic>? headers,
    pw.EdgeInsetsGeometry? headerPadding,
    double? headerHeight,
    pw.AlignmentGeometry headerAlignment = pw.Alignment.center,
    Map<int, pw.AlignmentGeometry>? headerAlignments,
    pw.TextStyle? headerStyle,
    pw.OnCellFormat? headerFormat,
    pw.TableBorder? border = const pw.TableBorder(
      left: pw.BorderSide(),
      right: pw.BorderSide(),
      top: pw.BorderSide(),
      bottom: pw.BorderSide(),
      horizontalInside: pw.BorderSide(),
      verticalInside: pw.BorderSide(),
    ),
    Map<int, pw.TableColumnWidth>? columnWidths,
    pw.TableColumnWidth defaultColumnWidth = const pw.IntrinsicColumnWidth(),
    pw.TableWidth tableWidth = pw.TableWidth.max,
    pw.BoxDecoration? headerDecoration,
    pw.BoxDecoration? headerCellDecoration,
    pw.BoxDecoration? rowDecoration,
    pw.BoxDecoration? oddRowDecoration,
    pw.TextDirection? headerDirection,
    pw.TextDirection? tableDirection,
    pw.OnCell? cellBuilder,
    pw.OnCellTextStyle? textStyleBuilder,
  }) {
    assert(headerCount >= 0);
    if (context != null) {
      final theme = pw.Theme.of(context);
      headerStyle ??= theme.tableHeader;
      cellStyle ??= theme.tableCell;
    }
    oddCellStyle ??= cellStyle;
    final cellAligns = cellAlignments ?? const <int, pw.Alignment>{};
    final headerAligns = headerAlignments ?? cellAligns;
    final direction = context == null
        ? pw.TextDirection.ltr
        : pw.Directionality.of(context);

    pw.Widget headerCell(int col, dynamic cell) {
      if (cell is pw.Widget) return cell;
      final align = headerAligns[col] ?? headerAlignment;
      return MlText(
        headerFormat == null ? cell.toString() : headerFormat(col, cell),
        style: headerStyle,
        textAlign: _textAlign(align.resolve(direction)),
        textDirection: headerDirection,
      );
    }

    final mlHeaders = headers == null
        ? null
        : [for (var i = 0; i < headers.length; i++) headerCell(i, headers[i])];

    final firstDataRowNum = headers != null ? 1 : 0;
    final mlData = <List<dynamic>>[];
    for (var r = 0; r < data.length; r++) {
      final rowNum = firstDataRowNum + r;
      final row = data[r];
      final isOdd = (rowNum - headerCount) % 2 != 0;
      final out = <dynamic>[];
      for (var col = 0; col < row.length; col++) {
        final dynamic cell = row[col];
        if (cell is pw.Widget) {
          out.add(cell);
          continue;
        }
        if (rowNum < headerCount) {
          out.add(headerCell(col, cell));
          continue;
        }
        final custom = cellBuilder?.call(col, cell, rowNum);
        if (custom != null) {
          out.add(custom);
          continue;
        }
        final align = cellAligns[col] ?? cellAlignment;
        out.add(
          MlText(
            cellFormat == null ? cell.toString() : cellFormat(col, cell),
            style:
                textStyleBuilder?.call(col, cell, rowNum) ??
                (isOdd ? oddCellStyle : cellStyle),
            textAlign: _textAlign(align.resolve(direction)),
            textDirection: tableDirection,
          ),
        );
      }
      mlData.add(out);
    }

    // The original data is passed to cellDecoration, not our widgets.
    pw.OnCellDecoration? decoration;
    if (cellDecoration != null) {
      decoration = (index, cellData, rowNum) {
        final r = rowNum - firstDataRowNum;
        final original = r >= 0 && r < data.length && index < data[r].length
            ? data[r][index]
            : cellData;
        return cellDecoration(index, original, rowNum);
      };
    }

    return pw.TableHelper.fromTextArray(
      context: context,
      data: mlData,
      cellPadding: cellPadding,
      cellHeight: cellHeight,
      cellAlignment: cellAlignment,
      cellAlignments: cellAlignments,
      cellDecoration: decoration,
      headerCount: headerCount,
      headers: mlHeaders,
      headerPadding: headerPadding,
      headerHeight: headerHeight,
      headerAlignment: headerAlignment,
      headerAlignments: headerAlignments,
      border: border,
      columnWidths: columnWidths,
      defaultColumnWidth: defaultColumnWidth,
      tableWidth: tableWidth,
      headerDecoration: headerDecoration,
      headerCellDecoration: headerCellDecoration,
      rowDecoration: rowDecoration,
      oddRowDecoration: oddRowDecoration,
    );
  }
}
