// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

// Glyph extents computed by the CFF / CFF2 charstring interpreter (hints,
// subroutines, flex, seac, blend and vsindex), on the cases of HarfBuzz's
// test/api/test-ot-extents-cff.c. Expected values are what
// `hb-shape --show-extents --font-funcs=ot` 15.2.0 prints; for the variable
// cases they differ by one unit from that C file, which rounds differently. Uses the fonts in the HarfBuzz 15.2.0 source tree; the
// tests skip when it is not present (set HB_SRC to point at it).

@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_multilingual/src/opentype/cff.dart';
import 'package:pdf_multilingual/src/opentype/font.dart';
import 'package:pdf_multilingual/src/opentype/reader.dart';
import 'package:pdf_multilingual/src/pdf/cff_subset.dart';
import 'package:pdf_multilingual/src/shaping/ot_tag.dart';
import 'package:test/test.dart';

String get _hbSrc {
  final env = Platform.environment['HB_SRC'];
  if (env != null && env.isNotEmpty) return env;
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  return '$home/.cache/pdf_multilingual/harfbuzz_src/harfbuzz-15.2.0';
}

File _file(String name) => File('$_hbSrc/test/api/fonts/$name');

Object? _skip(String name) =>
    _file(name).existsSync() ? null : 'HarfBuzz source not found ($name)';

OtFont _font(String name) => OtFont(_file(name).readAsBytesSync());

List<int> _extents(OtFont f, int glyph, [List<int> coords = const []]) {
  final e = f.glyphExtents(glyph, coords, 1, 1)!;
  return [e.xBearing, e.yBearing, e.width, e.height];
}

void _cff(String font, void Function(OtFont f) body) =>
    test(font, () => body(_font(font)), skip: _skip(font));

void main() {
  group('CFF extents (hb test-ot-extents-cff)', () {
    _cff('SourceSansPro-Regular.abc.otf', (f) {
      expect(_extents(f, 1), [52, 498, 381, -510]);
    });

    _cff('SourceHanSans-Regular.41,3041,4C2E.otf', (f) {
      expect(_extents(f, 3), [34, 840, 920, -907]);
    });

    _cff('cff1_flex.otf', (f) {
      expect(_extents(f, 1), [-20, 520, 540, -540]);
    });

    _cff('cff1_seac.otf', (f) {
      expect(_extents(f, 3), [3, 861, 538, -861]); // Agrave
      expect(_extents(f, 4), [87, 827, 471, -839]); // Udieresis
    });

    _cff('AdobeVFPrototype.abc.otf', (f) {
      expect(_extents(f, 1), [46, 487, 455, -500]);
      final coords = f.normalizeVariations([
        (tag4('wght'), 600),
        (tag4('CNTR'), 50),
      ]);
      expect(_extents(f, 1, coords), [38, 493, 481, -508]);
    });

    _cff('AdobeVFPrototype_vsindex.otf', (f) {
      final coords = f.normalizeVariations([
        (tag4('wght'), 800),
        (tag4('CNTR'), 50),
      ]);
      expect(_extents(f, 1, coords), [11, 656, 653, -656]);
      expect(_extents(f, 2, coords), [7, 669, 650, -669]);
      // Named instance 6 (BlackMediumContrast): wght 900, CNTR 50.
      final black = f.normalizeVariations([
        (tag4('wght'), 900),
        (tag4('CNTR'), 50),
      ]);
      expect(_extents(f, 1, black), [12, 652, 653, -652]);
      expect(_extents(f, 2, black), [6, 675, 647, -675]);
    });
  });

  group('CFF fonts parse and every glyph has extents', () {
    for (final name in const [
      'SourceSansPro-Regular.otf',
      'SourceSansPro-Regular.ac.nohints.otf',
      'SourceSansPro-Regular.ac.nosubrs.otf',
      'SourceSansPro-Regular.abc.long_off.otf',
      'SourceHanSans-Regular.41,4C2E.nosubrs.nohints.otf',
      'cff1_expert.otf',
      'cff1_dotsect.otf',
      'cff1_seac.C0.otf',
      'cmunrm.otf',
      'AdobeVFPrototype.ac.nosubrs.otf',
      'AdobeVFPrototype.abc.long_off.otf',
      'TestCFF2VF.otf',
      'Cantarell.A.otf',
      'RanaKufi-Regular.subset.otf',
    ]) {
      _cff(name, (f) {
        expect(f.cff, isNotNull);
        final n = f.numGlyphs;
        expect(n, greaterThan(0));
        for (var g = 0; g < n; g++) {
          final e = f.glyphExtents(g, const [], 1, 1);
          expect(e, isNotNull, reason: 'glyph $g');
          expect(e!.width, greaterThanOrEqualTo(0));
          expect(e.height, lessThanOrEqualTo(0));
          f.glyphName(g);
        }
        // An out-of-range glyph has no extents.
        expect(f.glyphExtents(n + 5, const [], 1, 1), isNull);
      });
    }
  });

  group('CffSubsetter on real fonts', () {
    Cff reparse(Uint8List bytes) =>
        Cff.parse(FontReader(ByteData.sublistView(bytes)), false);

    void roundTrip(String name, List<int> glyphs, {List<int> also = const []}) {
      _cff(name, (f) {
        final table = f.sfnt.tableBytes('CFF ')!;
        final sub = CffSubsetter(Uint8List.fromList(table));
        final out = reparse(sub.subset(glyphs));
        expect(out.isValid, isTrue);
        for (final g in [0, ...glyphs, ...also]) {
          expect(
            out.bounds(g, const []),
            f.cff!.bounds(g, const []),
            reason: 'glyph $g',
          );
        }
      });
    }

    roundTrip('SourceSansPro-Regular.otf', [5, 40, 100, 300]);
    roundTrip('SourceSansPro-Regular.ac.nosubrs.otf', [1, 2]);
    roundTrip('SourceHanSans-Regular.41,4C2E.otf', [1, 2]);
    roundTrip('cff1_expert.otf', [1, 2, 3]);
    roundTrip('cmunrm.otf', [10, 50, 90]);
    // Agrave and Udieresis are seac glyphs: their components come along.
    roundTrip('cff1_seac.otf', [3, 4]);

    test('seac components', () {
      final f = _font('cff1_seac.otf');
      final c = f.cff!;
      expect(c.seacComponents(3), isNotNull);
      expect(c.seacComponents(1), isNull);
      expect(c.seacComponents(-1), isNull);
      expect(c.seacComponents(1 << 20), isNull);
    }, skip: _skip('cff1_seac.otf'));
  });
}
