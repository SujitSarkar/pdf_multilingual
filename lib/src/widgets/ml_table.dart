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
/// A right-to-left table (`tableDirection: rtl`, or a right-to-left
/// `pw.Directionality` when `tableDirection` is null) is mirrored: the first
/// column is on the right, and left and right alignments swap, so "left"
/// means the start side. Write the data, `columnWidths` and alignments in
/// reading order as for a left-to-right table. (`pw.TableHelper` always lays
/// columns out left to right.)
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
    final ambient = context == null
        ? pw.TextDirection.ltr
        : pw.Directionality.of(context);
    final rtl = (tableDirection ?? ambient) == pw.TextDirection.rtl;

    // Alignments in reading order; mirrored for a right-to-left table.
    pw.Alignment align(pw.AlignmentGeometry a) {
      if (!rtl) return a.resolve(pw.TextDirection.ltr);
      if (a is pw.Alignment) return pw.Alignment(-a.x, a.y);
      return a.resolve(pw.TextDirection.rtl);
    }

    final cellAligns = cellAlignments ?? const <int, pw.AlignmentGeometry>{};
    final headerAligns = headerAlignments ?? cellAligns;

    pw.Widget headerCell(int col, dynamic cell) {
      if (cell is pw.Widget) return cell;
      return MlText(
        headerFormat == null ? cell.toString() : headerFormat(col, cell),
        style: headerStyle,
        textAlign: _textAlign(align(headerAligns[col] ?? headerAlignment)),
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
        out.add(
          MlText(
            cellFormat == null ? cell.toString() : cellFormat(col, cell),
            style:
                textStyleBuilder?.call(col, cell, rowNum) ??
                (isOdd ? oddCellStyle : cellStyle),
            textAlign: _textAlign(align(cellAligns[col] ?? cellAlignment)),
            textDirection: tableDirection,
          ),
        );
      }
      mlData.add(out);
    }

    // Column count, and the visual column of reading-order column i.
    var columns = mlHeaders?.length ?? 0;
    for (final row in mlData) {
      if (row.length > columns) columns = row.length;
    }
    int visual(int i) => rtl ? columns - 1 - i : i;
    List<T> mirrorRow<T>(List<T> row, T pad) => [
      for (var i = columns - 1; i >= 0; i--) i < row.length ? row[i] : pad,
    ];
    Map<int, V>? mirrorKeys<V>(Map<int, V>? m) => m == null || !rtl
        ? m
        : {for (final e in m.entries) visual(e.key): e.value};
    Map<int, pw.AlignmentGeometry>? alignments(
      Map<int, pw.AlignmentGeometry>? m,
    ) => m == null
        ? null
        : {for (final e in m.entries) visual(e.key): align(e.value)};

    // The original data is passed to cellDecoration, not our widgets, with
    // reading-order column indices.
    pw.OnCellDecoration? decoration;
    if (cellDecoration != null) {
      decoration = (index, cellData, rowNum) {
        final col = visual(index);
        final r = rowNum - firstDataRowNum;
        final original = r >= 0 && r < data.length && col < data[r].length
            ? data[r][col]
            : cellData;
        return cellDecoration(col, original, rowNum);
      };
    }

    return pw.TableHelper.fromTextArray(
      context: context,
      data: rtl
          ? [for (final row in mlData) mirrorRow<dynamic>(row, pw.SizedBox())]
          : mlData,
      cellPadding: cellPadding,
      cellHeight: cellHeight,
      cellAlignment: align(cellAlignment),
      cellAlignments: alignments(cellAlignments),
      cellDecoration: decoration,
      headerCount: headerCount,
      headers: rtl && mlHeaders != null
          ? mirrorRow<pw.Widget>(mlHeaders, pw.SizedBox())
          : mlHeaders,
      headerPadding: headerPadding,
      headerHeight: headerHeight,
      headerAlignment: align(headerAlignment),
      headerAlignments: alignments(headerAlignments),
      border: border,
      columnWidths: mirrorKeys(columnWidths),
      defaultColumnWidth: defaultColumnWidth,
      tableWidth: tableWidth,
      headerDecoration: headerDecoration,
      headerCellDecoration: headerCellDecoration,
      rowDecoration: rowDecoration,
      oddRowDecoration: oddRowDecoration,
    );
  }
}
