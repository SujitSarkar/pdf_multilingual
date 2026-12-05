// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// A tiny interpreter for the text operators ShapedPdfFont writes, used to
/// check glyph placement without a PDF viewer.
library;

/// A glyph drawn by a text-showing operator.
class Placed {
  Placed(this.gid, this.x, this.y, this.actualText);

  final int gid;

  /// Origin in text space units, relative to the line start (`Td`).
  final double x;

  /// Text rise in effect.
  final double y;

  /// The innermost ActualText in effect (null outside spans).
  final String? actualText;

  @override
  String toString() =>
      'g$gid@(${x.toStringAsFixed(2)},${y.toStringAsFixed(2)})';
}

class Interpreted {
  Interpreted(this.glyphs, this.finalX, this.finalRise, this.ops);

  final List<Placed> glyphs;
  final double finalX;
  final double finalRise;

  /// Operators in order (TJ, Ts, BDC, EMC, …).
  final List<String> ops;
}

/// Interprets [content]. [width] gives a glyph's `/W` width (1/1000 em).
/// Throws [FormatException] on unbalanced arrays or marked content.
Interpreted interpret(
  String content,
  double Function(int gid) width, {
  double fontSize = 0,
  double charSpace = 0,
  double rise = 0,
}) {
  var size = fontSize;
  var tc = charSpace;
  var ts = rise;
  var x = 0.0;
  final glyphs = <Placed>[];
  final ops = <String>[];
  final stack = <Object>[]; // operands
  List<Object>? array;
  final spans = <String?>[];
  var i = 0;
  String? currentAt() {
    for (final s in spans.reversed) {
      if (s != null) return s;
    }
    return null;
  }

  while (i < content.length) {
    final c = content[i];
    if (c == ' ' || c == '\n' || c == '\r' || c == '\t') {
      i++;
      continue;
    }
    if (c == '[') {
      if (array != null) throw const FormatException('nested [');
      array = [];
      i++;
      continue;
    }
    if (c == ']') {
      if (array == null) throw const FormatException('unbalanced ]');
      stack.add(array);
      array = null;
      i++;
      continue;
    }
    if (c == '<' && i + 1 < content.length && content[i + 1] == '<') {
      // dictionary: capture /ActualText <hex> (possibly empty)
      final m = RegExp(
        r'<<\s*/ActualText\s*<([0-9A-Fa-f]*)>\s*>>',
      ).matchAsPrefix(content, i);
      String? at;
      int end;
      if (m != null) {
        var h = m.group(1)!;
        if (h.toUpperCase().startsWith('FEFF')) h = h.substring(4);
        final units = <int>[
          for (var k = 0; k + 4 <= h.length; k += 4)
            int.parse(h.substring(k, k + 4), radix: 16),
        ];
        at = String.fromCharCodes(units);
        end = m.end - 2;
      } else {
        end = content.indexOf('>>', i);
      }
      stack.add(_Dict(at));
      i = end + 2;
      continue;
    }
    if (c == '<') {
      final end = content.indexOf('>', i);
      final hex = content.substring(i + 1, end);
      final gids = <int>[
        for (var k = 0; k + 4 <= hex.length; k += 4)
          int.parse(hex.substring(k, k + 4), radix: 16),
      ];
      (array ?? stack).add(gids);
      i = end + 1;
      continue;
    }
    var j = i;
    while (j < content.length && !' \n\r\t[]<'.contains(content[j])) {
      j++;
    }
    final tok = content.substring(i, j);
    i = j;
    final n = double.tryParse(tok);
    if (n != null) {
      (array ?? stack).add(n);
      continue;
    }
    if (tok.startsWith('/')) {
      stack.add(tok);
      continue;
    }
    if (array != null) throw FormatException('operator $tok inside array');
    ops.add(tok);
    switch (tok) {
      case 'Tf':
        size = stack.last as double;
      case 'Tc':
        tc = stack.last as double;
      case 'Ts':
        ts = stack.last as double;
      case 'Td':
        x = stack[stack.length - 2] as double;
      case 'TJ':
        for (final e in stack.last as List<Object>) {
          if (e is double) {
            x -= e / 1000 * size;
          } else {
            for (final g in e as List<int>) {
              glyphs.add(Placed(g, x, ts, currentAt()));
              x += width(g) / 1000 * size + tc;
            }
          }
        }
      case 'BDC':
        final d = stack.last;
        spans.add(d is _Dict ? d.actualText : null);
      case 'EMC':
        if (spans.isEmpty) throw const FormatException('EMC without BDC');
        spans.removeLast();
      case 'BT' || 'ET':
        break;
      default:
        break;
    }
    stack.clear();
  }
  if (array != null) throw const FormatException('unclosed [');
  if (spans.isNotEmpty) throw const FormatException('unclosed BDC');
  return Interpreted(glyphs, x, ts, ops);
}

class _Dict {
  _Dict(this.actualText);
  final String? actualText;
}
