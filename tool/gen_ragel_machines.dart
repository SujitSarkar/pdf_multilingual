// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
//
// Mechanically transliterates HarfBuzz's Ragel-generated syllable machines
// (hb-ot-shaper-{indic,khmer,myanmar}-machine.hh) and the Indic category
// table (hb-ot-shaper-indic-table.cc) into Dart:
//
//   lib/src/shaping/shapers/indic_machine.g.dart
//   lib/src/shaping/shapers/khmer_machine.g.dart
//   lib/src/shaping/shapers/myanmar_machine.g.dart
//   lib/src/shaping/shapers/indic_table.dart
//
// The state tables are copied verbatim (as base64-packed typed lists) and the
// action code of the `write exec` block is translated statement by statement,
// so the Dart machines are byte-for-byte equivalent to HarfBuzz's.
//
// Usage:
//   dart run tool/gen_ragel_machines.dart [path/to/harfbuzz/src]
//
// The source directory defaults to $HB_SRC/src, else
// ~/.cache/pdf_multilingual/harfbuzz_src/harfbuzz-15.2.0/src.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _outDir = 'lib/src/shaping/shapers';

void main(List<String> args) {
  final env = Platform.environment['HB_SRC'];
  final src = args.isNotEmpty
      ? args.first
      : env != null && env.isNotEmpty
      ? '$env/src'
      : '${Platform.environment['HOME']}/.cache/pdf_multilingual/'
            'harfbuzz_src/harfbuzz-15.2.0/src';
  if (!File('$src/hb-ot-shaper-indic-machine.hh').existsSync()) {
    stderr.writeln('HarfBuzz sources not found at $src');
    exit(2);
  }
  final version =
      RegExp(
        r'#define HB_VERSION_STRING "([^"]+)"',
      ).firstMatch(File('$src/hb-version.h').readAsStringSync())?.group(1) ??
      'unknown';

  final exports = <String, Map<String, int>>{};
  for (final (name, catClass) in const [
    ('indic', 'ICat'),
    ('khmer', 'KCat'),
    ('myanmar', 'MCat'),
  ]) {
    final m = _Machine.parse(
      name,
      File('$src/hb-ot-shaper-$name-machine.hh').readAsStringSync(),
    );
    exports[name] = m.exports;
    final out = m.emit(version, catClass);
    File('$_outDir/${name}_machine.g.dart').writeAsStringSync(out);
    stdout.writeln('wrote $_outDir/${name}_machine.g.dart');
  }

  final table = _emitIndicTable(
    version,
    File('$src/hb-ot-shaper-indic-table.cc').readAsStringSync(),
    File('$src/hb-ot-shaper-indic.hh').readAsStringSync(),
    exports,
  );
  File('$_outDir/indic_table.dart').writeAsStringSync(table);
  stdout.writeln('wrote $_outDir/indic_table.dart');

  final fmt = Process.runSync(Platform.resolvedExecutable, [
    'format',
    for (final n in ['indic', 'khmer', 'myanmar'])
      '$_outDir/${n}_machine.g.dart',
    '$_outDir/indic_table.dart',
  ]);
  stdout.write(fmt.stdout);
  if (fmt.exitCode != 0) {
    stderr.write(fmt.stderr);
    exit(fmt.exitCode);
  }
}

/// Parses a C array initializer `static const T name[] = { ... };`.
List<int> _array(String text, String name) {
  final m = RegExp(
    'static const [a-z ]+ $name\\[\\] = \\{([^}]*)\\};',
  ).firstMatch(text);
  if (m == null) throw StateError('array $name not found');
  return [
    for (final t in m.group(1)!.split(','))
      if (t.trim().isNotEmpty) int.parse(t.trim().replaceAll('u', '')),
  ];
}

int _int(String text, String name) {
  final m = RegExp('static const int $name = (-?\\d+);').firstMatch(text);
  if (m == null) throw StateError('constant $name not found');
  return int.parse(m.group(1)!);
}

/// Encodes [values] as a base64 string of u8 or little-endian u16 values.
(String, String) _pack(List<int> values) {
  if (values.any((v) => v < 0 || v > 0xFFFF)) {
    throw StateError('value out of range');
  }
  if (values.every((v) => v <= 0xFF)) {
    return ('_u8', base64.encode(Uint8List.fromList(values)));
  }
  final b = ByteData(values.length * 2);
  for (var i = 0; i < values.length; i++) {
    b.setUint16(2 * i, values[i], Endian.little);
  }
  return ('_u16', base64.encode(b.buffer.asUint8List()));
}

/// Returns the text inside the braces that follow [from] in [text].
String _braced(String text, int from) {
  final open = text.indexOf('{', from);
  var depth = 0;
  for (var i = open; i < text.length; i++) {
    if (text[i] == '{') depth++;
    if (text[i] == '}' && --depth == 0) return text.substring(open + 1, i);
  }
  throw StateError('unbalanced braces');
}

String _license(String version, String sources) =>
    '''
// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz $version ($sources), Old MIT License; see THIRD_PARTY_NOTICES.md.
''';

final class _Machine {
  _Machine(
    this.name,
    this.syllableTypes,
    this.exports,
    this.arrays,
    this.start,
    this.fromStateSwitch,
    this.transSwitch,
    this.toStateSwitch,
  );

  final String name;
  final List<String> syllableTypes;
  final Map<String, int> exports;
  final Map<String, List<int>> arrays;
  final int start;
  final String fromStateSwitch;
  final String transSwitch;
  final String toStateSwitch;

  static const _arrayNames = [
    'trans_keys', 'key_spans', 'index_offsets', 'indicies', 'trans_targs', //
    'trans_actions', 'to_state_actions', 'from_state_actions', 'eof_trans',
  ];

  static _Machine parse(String name, String text) {
    final enumBody = RegExp(
      'enum ${name}_syllable_type_t \\{([^}]*)\\};',
    ).firstMatch(text)!.group(1)!;
    final types = [
      for (final t in enumBody.split(','))
        if (t.trim().isNotEmpty) t.trim(),
    ];
    final exports = <String, int>{
      for (final m in RegExp(
        '#define ${name}_syllable_machine_ex_(\\w+) (\\d+)u',
      ).allMatches(text))
        m.group(1)!: int.parse(m.group(2)!),
    };
    final arrays = {
      for (final a in _arrayNames)
        a: _array(text, '_${name}_syllable_machine_$a'),
    };
    final start = _int(text, '${name}_syllable_machine_start');
    final en = _int(text, '${name}_syllable_machine_en_main');
    if (en != start) throw StateError('unexpected entry point');

    final exec = text.substring(text.indexOf('find_syllables_$name'));
    String sw(String array) {
      final at = exec.indexOf('switch ( _${name}_syllable_machine_$array');
      if (at < 0) throw StateError('switch on $array not found');
      return _braced(exec, at);
    }

    _checkSkeleton(name, exec);
    _checkFoundSyllable(name, text);
    return _Machine(
      name,
      types,
      exports,
      arrays,
      start,
      sw('from_state_actions'),
      sw('trans_actions[_trans]'),
      sw('to_state_actions'),
    );
  }

  /// Verifies that the exec block is the flat-table (-F1) Ragel skeleton the
  /// emitted Dart driver implements.
  static void _checkSkeleton(String name, String exec) {
    String squash(String s) => s.replaceAll(RegExp(r'\s+'), '');
    final e = squash(exec.replaceAll(RegExp(r'#line[^\n]*\n'), ''));
    final m = '_${name}_syllable_machine_';
    final cat = 'info[p].${name}_category()';
    final expected = [
      'if(p==pe)goto_test_eof;_resume:switch(${m}from_state_actions[cs]){',
      '_keys=${m}trans_keys+(cs<<1);_inds=${m}indicies+${m}index_offsets[cs];'
          '_slen=${m}key_spans[cs];_trans=_inds[_slen>0&&_keys[0]<=($cat)&&'
          '($cat)<=_keys[1]?($cat)-_keys[0]:_slen];_eof_trans:cs=${m}trans_targs[_trans];'
          'if(${m}trans_actions[_trans]==0)goto_again;switch(${m}trans_actions[_trans]){',
      '_again:switch(${m}to_state_actions[cs]){',
      'if(++p!=pe)goto_resume;_test_eof:{}if(p==eof){if(${m}eof_trans[cs]>0){'
          '_trans=${m}eof_trans[cs]-1;goto_eof_trans;}}}',
      'p=0;pe=eof=buffer->len;unsignedintsyllable_serial=1;',
      'cs=${name}_syllable_machine_start;ts=0;te=0;act=0;',
    ];
    for (final x in expected) {
      if (!e.contains(squash(x))) {
        throw StateError(
          '$name machine: unexpected Ragel skeleton (missing "$x")',
        );
      }
    }
  }

  /// Verifies that `found_syllable` is the macro the emitted `found` closure
  /// implements.
  static void _checkFoundSyllable(String name, String text) {
    String squash(String s) => s.replaceAll(RegExp(r'[\s\\]+'), '');
    final m = RegExp(
      r'#define found_syllable\(syllable_type\)([\s\S]*?)HB_STMT_END',
    ).firstMatch(text);
    const expected =
        'HB_STMT_START {'
        'if (0) fprintf (stderr, "syllable %u..%u %s\\n", ts, te, #syllable_type);'
        'for (unsigned int i = ts; i < te; i++)'
        'info[i].syllable() = (syllable_serial << 4) | syllable_type;'
        'syllable_serial++;'
        'if (syllable_serial == 16) syllable_serial = 1;'
        '}';
    if (m == null || squash(m.group(1)!) != squash(expected)) {
      throw StateError('$name machine: unexpected found_syllable definition');
    }
  }

  /// Translates one action switch body from C to Dart.
  String _translate(String body, String indent) {
    var s = body.replaceAll(RegExp(r'[ \t]*#line[^\n]*\n'), '');
    s = s.replaceAllMapped(RegExp(r'found_syllable \((\w+)\)'), (m) {
      final i = syllableTypes.indexOf(m.group(1)!);
      if (i < 0) throw StateError('unknown syllable type ${m.group(1)}');
      return 'found(${_cap}SyllableType.${_dartName(m.group(1)!)})';
    });
    s = s.replaceAll(
      'buffer->scratch_flags |= HB_BUFFER_SCRATCH_FLAG_HAS_BROKEN_SYLLABLE',
      'buffer.scratchFlags |= ScratchFlags.hasBrokenSyllable',
    );
    s = s.replaceAll('switch( act )', 'switch (act)');
    s = s.replaceAll('((te))', 'te');
    final leftover = RegExp(
      r'->|::|\bunsigned\b|\bgoto\b|\binfo\b',
    ).firstMatch(s);
    if (leftover != null) {
      throw StateError(
        '$name machine: untranslated C in action: ${leftover.group(0)}',
      );
    }
    // Normalize indentation.
    final lines = s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    return lines.map((l) => '$indent$l').join('\n');
  }

  String _dartName(String syllableType) {
    // indic_consonant_syllable -> consonantSyllable
    final rest = syllableType.substring(name.length + 1).split('_');
    return rest.first +
        rest.skip(1).map((w) => w[0].toUpperCase() + w.substring(1)).join();
  }

  String get _cap => name[0].toUpperCase() + name.substring(1);

  String emit(String version, String catClass) {
    final out = StringBuffer()
      ..write(
        _license(
          version,
          'hb-ot-shaper-$name-machine.rl, hb-ot-shaper-$name-machine.hh',
        ),
      )
      ..writeln('//')
      ..writeln(
        '// GENERATED FILE. DO NOT EDIT. Generated by tool/gen_ragel_machines.dart',
      )
      ..writeln('// from the Ragel output in hb-ot-shaper-$name-machine.hh.')
      ..writeln()
      ..writeln(
        '// ignore_for_file: constant_identifier_names, unnecessary_breaks',
      )
      ..writeln()
      ..writeln("import 'dart:convert';")
      ..writeln("import 'dart:typed_data';")
      ..writeln()
      ..writeln("import '../buffer.dart';")
      ..writeln()
      ..writeln('/// `${name}_syllable_type_t`.')
      ..writeln('abstract final class ${_cap}SyllableType {');
    for (var i = 0; i < syllableTypes.length; i++) {
      out.writeln('  static const int ${_dartName(syllableTypes[i])} = $i;');
    }
    out
      ..writeln('}')
      ..writeln()
      ..writeln(
        '/// Categories exported by the machine (`${name}_syllable_machine_ex_*`,',
      )
      ..writeln('/// HarfBuzz\'s `${catClass[0]}_Cat(...)`).')
      ..writeln('abstract final class $catClass {');
    final names = exports.keys.toList()..sort();
    for (final n in names) {
      out.writeln('  static const int $n = ${exports[n]};');
    }
    out
      ..writeln('}')
      ..writeln()
      ..writeln('Uint8List _u8(String s) => base64.decode(s);')
      ..writeln('Uint16List _u16(String s) {')
      ..writeln('  final b = base64.decode(s);')
      ..writeln('  final out = Uint16List(b.length >> 1);')
      ..writeln('  for (var i = 0; i < out.length; i++) {')
      ..writeln('    out[i] = b[2 * i] | (b[2 * i + 1] << 8);')
      ..writeln('  }')
      ..writeln('  return out;')
      ..writeln('}')
      ..writeln();
    for (final a in _arrayNames) {
      final (fn, data) = _pack(arrays[a]!);
      out
        ..writeln('final _$a = $fn(')
        ..writeln("    '$data');");
    }
    out
      ..writeln()
      ..writeln('const int _start = $start;')
      ..writeln()
      ..writeln(
        '/// `find_syllables_$name`: runs the syllable machine over the categories',
      )
      ..writeln(
        '/// in [Buffer.shaperByte2] and stores `(serial << 4) | type` in',
      )
      ..writeln('/// [Buffer.syllable].')
      ..writeln('void findSyllables$_cap(Buffer buffer) {')
      ..writeln('  var cs = _start;')
      ..writeln('  var ts = 0, te = 0, act = 0;')
      ..writeln('  var p = 0;')
      ..writeln('  final pe = buffer.len, eof = buffer.len;')
      ..writeln('  var syllableSerial = 1;')
      ..writeln()
      ..writeln('  void found(int syllableType) {')
      ..writeln('    for (var i = ts; i < te; i++) {')
      ..writeln(
        '      buffer.setSyllable(i, (syllableSerial << 4) | syllableType);',
      )
      ..writeln('    }')
      ..writeln('    syllableSerial++;')
      ..writeln('    if (syllableSerial == 16) syllableSerial = 1;')
      ..writeln('  }')
      ..writeln()
      ..writeln(
        '  // The Ragel goto skeleton, with labels as a state variable.',
      )
      ..writeln('  const resume = 0, eofTrans = 1, testEof = 2;')
      ..writeln('  var label = p == pe ? testEof : resume;')
      ..writeln('  var trans = 0;')
      ..writeln('  while (true) {')
      ..writeln('    if (label == resume) {')
      ..writeln('      switch (_from_state_actions[cs]) {')
      ..writeln(_translate(fromStateSwitch, '        '))
      ..writeln('      }')
      ..writeln('      final keys = cs << 1;')
      ..writeln('      final inds = _index_offsets[cs];')
      ..writeln('      final slen = _key_spans[cs];')
      ..writeln('      final k = buffer.shaperByte2(p);')
      ..writeln('      trans = _indicies[inds +')
      ..writeln(
        '          (slen > 0 && _trans_keys[keys] <= k && k <= _trans_keys[keys + 1]',
      )
      ..writeln('              ? k - _trans_keys[keys]')
      ..writeln('              : slen)];')
      ..writeln('      label = eofTrans;')
      ..writeln('    }')
      ..writeln('    if (label == eofTrans) {')
      ..writeln('      cs = _trans_targs[trans];')
      ..writeln('      if (_trans_actions[trans] != 0) {')
      ..writeln('        switch (_trans_actions[trans]) {')
      ..writeln(_translate(transSwitch, '          '))
      ..writeln('        }')
      ..writeln('      }')
      ..writeln('      switch (_to_state_actions[cs]) {')
      ..writeln(_translate(toStateSwitch, '        '))
      ..writeln('      }')
      ..writeln('      if (++p != pe) {')
      ..writeln('        label = resume;')
      ..writeln('        continue;')
      ..writeln('      }')
      ..writeln('      label = testEof;')
      ..writeln('    }')
      ..writeln('    if (p == eof && _eof_trans[cs] > 0) {')
      ..writeln('      trans = _eof_trans[cs] - 1;')
      ..writeln('      label = eofTrans;')
      ..writeln('      continue;')
      ..writeln('    }')
      ..writeln('    break;')
      ..writeln('  }')
      ..writeln('}');
    return out.toString();
  }
}

/// Generates indic_table.dart from hb-ot-shaper-indic-table.cc.
String _emitIndicTable(
  String version,
  String text,
  String indicHh,
  Map<String, Map<String, int>> exports,
) {
  // Positions: enum ot_position_t in hb-ot-shaper-indic.hh.
  final positions = <String, int>{
    for (final m in RegExp(r'(POS_\w+) = (\d+)').allMatches(indicHh))
      m.group(1)!: int.parse(m.group(2)!),
  };
  // OT_x -> machine category.
  final macroPrefix = {'I_Cat': 'indic', 'K_Cat': 'khmer', 'M_Cat': 'myanmar'};
  final ot = <String, int>{};
  for (final m in RegExp(
    r'#define (OT_\w+) ([IKM]_Cat)\((\w+)\)',
  ).allMatches(text)) {
    final v = exports[macroPrefix[m.group(2)]!]![m.group(3)!];
    if (v == null) throw StateError('unknown category ${m.group(0)}');
    ot[m.group(1)!] = v;
  }
  for (final m in RegExp(
    r'static_assert \((OT_\w+) == ([IKM]_Cat)\((\w+)\)',
  ).allMatches(text)) {
    if (ot[m.group(1)!] != exports[macroPrefix[m.group(2)]!]![m.group(3)!]) {
      throw StateError('static_assert failed: ${m.group(0)}');
    }
  }
  final cat = <String, int>{
    for (final m in RegExp(r'#define (_OT_\w+)\s+(OT_\w+)').allMatches(text))
      m.group(1)!: ot[m.group(2)!]!,
  };
  final pos = <String, int>{
    for (final m in RegExp(r'#define (_POS_\w+)\s+(POS_\w+)').allMatches(text))
      m.group(1)!: positions[m.group(2)!]!,
  };
  final valuesBody = RegExp(
    r'static const uint16_t _hb_indic_values\[(\d+)\]=\s*\{([^}]*)\};',
  ).firstMatch(text)!;
  final values = <int>[];
  final comments = <String>[];
  for (final m in RegExp(
    r'_\((\w+),(\w+)\)',
  ).allMatches(valuesBody.group(2)!)) {
    final c = cat['_OT_${m.group(1)}']!;
    final p = pos['_POS_${m.group(2)}']!;
    values.add(c | (p << 8));
    comments.add('${m.group(1)},${m.group(2)}');
  }
  if (values.length != int.parse(valuesBody.group(1)!)) {
    throw StateError('values count');
  }
  final u8m = RegExp(
    r'static const uint8_t _hb_indic_u8\[(\d+)\]=\s*\{([^}]*)\};',
  ).firstMatch(text)!;
  final u8 = [
    for (final t in u8m.group(2)!.split(','))
      if (t.trim().isNotEmpty) int.parse(t.trim()),
  ];
  if (u8.length != int.parse(u8m.group(1)!)) throw StateError('u8 count');
  var expr = RegExp(
    r'_hb_indic_get_categories_index \(unsigned u\)\s*\{[^}]*?return ([^;]*);',
  ).firstMatch(text)!.group(1)!;
  expr = expr
      .replaceAll('(uint8_t)', '')
      .replaceAll('_hb_indic_u8', '_u8')
      .replaceAllMapped(RegExp(r'(\d+)u\b'), (m) => m.group(1)!);
  if (RegExp(r'[a-tv-zA-Z_]\w*\s*\(').hasMatch(expr.replaceAll('_u8[', ''))) {
    throw StateError('unexpected index expression: $expr');
  }
  final header =
      RegExp(
            r'/\*\n \* The following table is generated by running:([\s\S]*?)\*/',
          )
          .firstMatch(text)!
          .group(1)!
          .split('\n')
          .map((l) => l.replaceFirst(RegExp(r'^ \*'), '//').trimRight())
          .join('\n');

  final out = StringBuffer()
    ..write(_license(version, 'hb-ot-shaper-indic-table.cc'))
    ..writeln('//')
    ..writeln(
      '// GENERATED FILE. DO NOT EDIT. Generated by tool/gen_ragel_machines.dart',
    )
    ..writeln(
      '// from hb-ot-shaper-indic-table.cc, which HarfBuzz generates by running:$header',
    )
    ..writeln()
    ..writeln("import 'dart:convert';")
    ..writeln("import 'dart:typed_data';")
    ..writeln()
    ..writeln(
      '/// Combined `category | (position << 8)` values (`_hb_indic_values`).',
    )
    ..writeln('const List<int> _values = [');
  for (var i = 0; i < values.length; i++) {
    out.writeln(
      '  0x${values[i].toRadixString(16).padLeft(4, '0')}, // ${comments[i]}',
    );
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln('final Uint8List _u8 = base64.decode(')
    ..writeln("    '${base64.encode(Uint8List.fromList(u8))}');")
    ..writeln()
    ..writeln('int _index(int u) =>')
    ..writeln(
      '    // packtab lookup, transliterated from _hb_indic_get_categories_index.',
    )
    ..writeln('    $expr;')
    ..writeln()
    ..writeln(
      '/// `hb_indic_get_categories`: `category | (position << 8)` for [u]; the',
    )
    ..writeln(
      '/// category is shared by the Indic, Khmer and Myanmar machines.',
    )
    ..writeln('int indicGetCategories(int u) => _values[_index(u)];');
  return out.toString();
}
