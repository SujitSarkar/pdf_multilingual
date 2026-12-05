# pdf_multilingual

Create PDFs in **any language** with the [`pdf`](https://pub.dev/packages/pdf)
package: Bengali, Hindi, Arabic, Urdu, Persian, Hebrew, Tamil, Telugu, Thai,
Khmer, Myanmar, Sinhala, Tibetan, and more, in the fonts you choose.

The `pdf` package draws one glyph per character. That works for English, but
in most of the world's scripts letters join, reorder and stack: Bengali
conjuncts, Devanagari vowel signs, Arabic joining forms, Thai tone marks.
`pdf_multilingual` adds what is missing:

- **OpenType text shaping**: a pure-Dart port of HarfBuzz 15.2.0 (GSUB, GPOS,
  GDEF; Indic, USE, Arabic, Khmer, Myanmar, Thai, Hangul and Hebrew shapers).
  The output is tested glyph for glyph against `hb-shape`.
- **Unicode text layout**: bidirectional text (UAX #9), line breaking (UAX
  #14) including Thai/Khmer/Lao/Myanmar, grapheme clusters (UAX #29), and
  per-character font fallback. Uses Unicode 18.0 data.
- **Searchable, copyable PDFs**: fonts are subset and embedded with a
  `ToUnicode` map and `/ActualText`, so text can be selected and copied from
  the PDF, not just looked at.
- **Every widget**: `Table`, `TableHelper`, `Header`, `Paragraph`, `Bullet`,
  `Footer`, charts, form fields, `TableOfContent`, page headers and footers.
- **Large documents**: shaping caches, and `MultilingualPdf.generate` /
  `PdfWorker` to build PDFs in a background isolate.
- **Small and pure Dart**: no native code, no bundled fonts. Works on
  Android, iOS, macOS, Windows, Linux and the web.

## Examples

Pages from PDFs built by the [example app](https://github.com/SujitSarkar/pdf_multilingual/tree/main/example)
(rendered with poppler):

**Many scripts on one page**: Bengali, Hindi, Tamil, Thai, Khmer, Arabic and Urdu, each shaped with its own font.

![Many scripts on one page](https://raw.githubusercontent.com/SujitSarkar/pdf_multilingual/main/screenshots/many_languages.webp)

**Bengali invoice**: conjuncts, reph and vowel signs in the plain `pdf` widgets (`Header`, `Paragraph`, `TableHelper`, `Bullet`).

![Bengali invoice](https://raw.githubusercontent.com/SujitSarkar/pdf_multilingual/main/screenshots/bengali_invoice.webp)

**Arabic and Urdu, right to left**: joined letters, mixed-direction text, and a mirrored table and bullets with the `Ml*` widgets.

![Arabic and Urdu report](https://raw.githubusercontent.com/SujitSarkar/pdf_multilingual/main/screenshots/arabic_urdu_rtl.webp)

## Install

```yaml
dependencies:
  pdf: ^3.13.1
  pdf_multilingual: ^0.1.0
```

Requires Dart 3.12+ (Flutter 3.50+).

## Quick start

Load a font that covers your language (TrueType `.ttf`, OpenType `.otf`
including CFF, or a collection `.ttc`) and put it in the document theme. All
the `pdf` widgets then use it.

```dart
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';

final bengali = MultilingualFont(await rootBundle.load('fonts/NotoSansBengali-Regular.ttf'));
final latin = MultilingualFont(await rootBundle.load('fonts/NotoSans-Regular.ttf'));

final doc = pw.Document(
  theme: MultilingualTheme.withFonts(base: bengali, fallback: [latin]),
);

doc.addPage(
  pw.MultiPage(
    build: (context) => [
      pw.Header(level: 0, text: 'বার্ষিক প্রতিবেদন ২০২৬'),
      pw.Paragraph(text: 'স্বাধীনতা, ক্ষমতা ও কৃতজ্ঞতা — Unicode text, shaped correctly.'),
      pw.TableHelper.fromTextArray(
        context: context,
        headers: ['নাম', 'পরিমাণ'],
        data: [['চাল', '৳ ১,২০০'], ['ডাল', '৳ ৩৫০']],
      ),
    ],
  ),
);

final bytes = await doc.save();
```

`fallback` fonts are tried in order for characters the base font lacks. That
is how one paragraph mixes Bengali, English and emoji.

## Right-to-left text and scripts without spaces

The `pdf` widgets break lines at spaces and lay text out left to right. That
is enough for most scripts that separate words with spaces. For Arabic, Urdu,
Persian, Hebrew and other right-to-left scripts, mixed-direction text, and
scripts that don't put spaces between words (Thai, Lao, Khmer, Myanmar,
Chinese, Japanese), use **`MlText`** and the `Ml*` widgets. They take the same
parameters as the originals:

| `pdf` widget | Multilingual widget |
| --- | --- |
| `Text`, `RichText` | `MlText`, `MlRichText` (with `MlTextSpan`) |
| `TableHelper.fromTextArray` | `MlTableHelper.fromTextArray` |
| `Header` | `MlHeader` |
| `Paragraph` | `MlParagraph` |
| `Bullet` | `MlBullet` |
| `Watermark.text` | `MlWatermark.text` |
| `TableOfContent` | `MlTableOfContent` |
| `ChartLegend`, axis and pie labels | `MlChartLegend`, `MlChartLabels.axis`, `MlChartLabels.pie` |
| `TextField` | `MlTextField` |

Widgets that take a child (`Table`, `Container`, `Footer`, `Header(child:)`,
`Chart(title:)`, page headers and footers) take `MlText` directly.

```dart
final arabic = MultilingualFont(await rootBundle.load('fonts/NotoNaskhArabic-Regular.ttf'));

pw.Directionality(
  textDirection: pw.TextDirection.rtl,
  child: pw.Column(children: [
    MlText('مرحبا بالعالم — Hello 2026', style: pw.TextStyle(font: arabic, fontSize: 18)),
    MlTableHelper.fromTextArray(
      headers: ['الاسم', 'المبلغ'],
      data: [['أحمد', '١٢٠'], ['سارة', '٩٥']],
      tableDirection: pw.TextDirection.rtl,
      headerDirection: pw.TextDirection.rtl,
    ),
  ]),
);
```

A right-to-left table is mirrored: the first column is on the right, and
left and right alignments swap, so `Alignment.centerLeft` means the start
side. Give the data, `columnWidths` and alignments in reading order, as for a
left-to-right table. `MlBullet` puts the bullet on the right.

`MlText` flows across pages in a `MultiPage` (`overflow: pw.TextOverflow.span`
is the default for `MlParagraph`). It supports `textAlign` (including
justify), `maxLines`, letter and word spacing, decorations, and
per-span OpenType features:

```dart
MlRichText(
  text: MlTextSpan(children: [
    MlTextSpan(text: 'ffi 1/2 ', features: ['liga=0', 'frac']),
    MlTextSpan(text: 'Ünïcödé', language: 'tr'),
  ]),
);
```

Thai, Lao, Khmer and Myanmar don't put spaces between words, and finding
word boundaries needs a dictionary. This version breaks lines at spaces, at
zero-width spaces (U+200B) and between grapheme clusters when a word doesn't
fit. Insert U+200B between words for natural line breaks, or plug in your
own dictionary with `MlText(…, lineBreaker: LineBreaker(wordSegmenter: myThaiSegmenter))`.

Avoid `pw.Text` for right-to-left text with a `MultilingualFont`. `pw.Text`
rewrites Arabic into presentation forms before the font sees it, and that
loses information. In debug mode you get an assertion pointing to `MlText`.

## Fonts

- Choose a font that covers your script. The [Noto](https://fonts.google.com/noto)
  family covers almost every script. Fonts are not bundled, which keeps your
  app small.
- Pass bold and italic variants to `MultilingualTheme.withFonts(bold:, italic:,
  boldItalic:)`, or set `pw.TextStyle(font:)` directly.
- Global OpenType features and a language system for a font:
  `MultilingualFont(bytes, features: ['ss01', 'tnum'], language: 'mr')`.
- Only the glyphs you use are embedded. A 93-page Bengali document set in
  Noto Sans Bengali (a 101 KB font) embeds 24 KB of font data.
- Use `font.covers(codePoint)` to check whether a font has a character.
- Variable fonts render at their default instance. Variable CFF2 fonts are
  embedded whole, not subset.
- Form fields (`MlTextField`) get a correctly shaped initial appearance. When
  someone edits a field, the PDF viewer redraws it, and many viewers don't
  shape complex scripts in form fields.

## Large documents

Shaping results are cached per font, so repeated words and table cells are
shaped once. To keep a Flutter UI smooth while a big document builds, build it
in a background isolate. The builder must be a top-level or static function:

```dart
Future<Uint8List> buildReport(ReportData data) async {
  final font = MultilingualFont(data.fontBytes);
  final doc = pw.Document(theme: MultilingualTheme.withFonts(base: font));
  doc.addPage(pw.MultiPage(build: (_) => [for (final p in data.paragraphs) MlParagraph(text: p)]));
  return doc.save();
}

final bytes = await MultilingualPdf.generate(buildReport, data);
```

To build many documents, `PdfWorker` keeps one isolate alive, so fonts held
in top-level variables are parsed only once:

```dart
final worker = await PdfWorker.spawn();
final pdf1 = await worker.run(buildReport, data1);
final pdf2 = await worker.run(buildReport, data2);
await worker.close();
```

On the web there are no isolates. The builder runs on the main thread.

Split very long tables into several tables (for example 50 rows each). The
`pdf` package measures every row of a table again for each page it spans, so
one 4,000-row table takes about ten times longer than eighty 50-row tables,
whatever font you use.

## Supported scripts

Every script in Unicode works with a font that covers it. These use
dedicated shaping logic and are tested against HarfBuzz:

| Shaper | Scripts |
| --- | --- |
| Indic | Bengali, Assamese, Devanagari (Hindi, Marathi, Nepali, Sanskrit), Gujarati, Gurmukhi (Punjabi), Kannada, Malayalam, Oriya, Tamil, Telugu |
| Arabic | Arabic, Persian, Urdu (Naskh and Nastaliq), Pashto, Syriac, N'Ko, Mongolian, Adlam, Manichaean, Psalter Pahlavi |
| Universal (USE) | Sinhala, Tibetan, Balinese, Javanese, Sundanese, Tai Tham, Chakma, Limbu, Lepcha, Batak, Buginese, Cham, Grantha, Siddham, and about 70 more |
| Khmer | Khmer |
| Myanmar | Myanmar (Burmese, Shan, Mon) |
| Thai/Lao | Thai, Lao |
| Hangul | Korean |
| Hebrew | Hebrew, Yiddish |
| Default | Latin, Greek, Cyrillic, Armenian, Georgian, Ethiopic, Cherokee, CJK, and every other script |

## How it works

`MultilingualFont` is a `pw.Font`, so the `pdf` package lays text out with it
as usual. When text is drawn, it is shaped into glyphs and written as a CID
font (`Identity-H`) with exact glyph positions. `MlText` does the full job:
itemize by script, font and direction; shape each run; break lines on
Unicode rules; reorder each line for display. See
[`PLAN.md`](https://github.com/SujitSarkar/pdf_multilingual/blob/main/PLAN.md)
for the design.

## License

Apache License 2.0. Includes code ported from HarfBuzz (MIT) and data from
the Unicode Character Database (Unicode License v3); see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
