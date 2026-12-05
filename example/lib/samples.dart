import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/pdf_multilingual.dart';

/// Font files the samples use, keyed by file name (without `.ttf`).
typedef FontBytes = Map<String, Uint8List>;

/// A sample document: a title and a top-level builder, so it can run in a
/// background isolate with [MultilingualPdf.generate].
class Sample {
  const Sample(this.title, this.build);
  final String title;
  final Future<Uint8List> Function(FontBytes fonts) build;
}

const samples = [
  Sample('Bengali invoice (theme, tables)', bengaliInvoice),
  Sample('Arabic & Urdu (right-to-left)', arabicReport),
  Sample('Many languages, one page', manyLanguages),
  Sample('Large document (200 pages)', largeDocument),
];

MultilingualFont _f(FontBytes fonts, String name) =>
    MultilingualFont(fonts[name]!);

/// Shows that the plain `pdf` widgets work once the theme has multilingual
/// fonts: Header, Paragraph, Bullet, TableHelper, Footer.
Future<Uint8List> bengaliInvoice(FontBytes fonts) {
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(
      base: _f(fonts, 'NotoSansBengali-Regular'),
      fallback: [_f(fonts, 'NotoSans-Regular')],
    ),
  );
  doc.addPage(
    pw.MultiPage(
      footer: (context) => pw.Footer(
        trailing: pw.Text('পৃষ্ঠা ${context.pageNumber} / ${context.pagesCount}'),
      ),
      build: (context) => [
        pw.Header(level: 0, text: 'চালান — রহমান ট্রেডার্স'),
        pw.Paragraph(
          text: 'গ্রাহক: শ্রীমতী অন্বেষা চক্রবর্তী, ক্ষুদিরাম সরণি, ঢাকা। '
              'সংযুক্ত অক্ষর, রেফ ও মাত্রা: ক্ষ, জ্ঞ, র্ক, ক্র, স্ত্র, ন্ত্র, কৌ, কো।',
        ),
        pw.TableHelper.fromTextArray(
          context: context,
          headers: ['পণ্য', 'পরিমাণ', 'দর', 'মোট'],
          data: const [
            ['মিনিকেট চাল', '২৫ কেজি', '৳ ৭২', '৳ ১,৮০০'],
            ['মসুর ডাল', '৫ কেজি', '৳ ১১০', '৳ ৫৫০'],
            ['সয়াবিন তেল', '৩ লিটার', '৳ ১৬৮', '৳ ৫০৪'],
            ['Sugar (চিনি)', '2 kg', '৳ 130', '৳ 260'],
          ],
          cellAlignments: {
            1: pw.Alignment.centerRight,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
          },
        ),
        pw.SizedBox(height: 12),
        pw.Bullet(text: 'মূল্য পরিশোধের শেষ তারিখ: ১৫ ডিসেম্বর ২০২৬'),
        pw.Bullet(text: 'বিকাশ / নগদ / ব্যাংক ট্রান্সফার গ্রহণযোগ্য'),
      ],
    ),
  );
  return doc.save();
}

/// Right-to-left text needs MlText and the Ml* widgets.
Future<Uint8List> arabicReport(FontBytes fonts) {
  final arabic = _f(fonts, 'NotoNaskhArabic-Regular');
  final latin = _f(fonts, 'NotoSans-Regular');
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(base: arabic, fallback: [latin]),
  );
  doc.addPage(
    pw.MultiPage(
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        MlHeader(level: 0, text: 'التقرير السنوي ٢٠٢٦'),
        MlParagraph(
          text: 'بسم الله الرحمن الرحيم. هذا نص عربي مع أرقام 2026 وكلمات '
              'English في نفس السطر، يتم تشكيله وترتيبه بشكل صحيح من اليمين '
              'إلى اليسار. اردو: یہ ایک مثال ہے۔',
        ),
        MlTableHelper.fromTextArray(
          context: context,
          headers: ['الاسم', 'المدينة', 'المبلغ'],
          data: const [
            ['أحمد', 'القاهرة', '١٢٠٫٥٠'],
            ['سارة', 'دبي', '٩٥'],
            ['Omar', 'London', '300'],
          ],
          headerDirection: pw.TextDirection.rtl,
          tableDirection: pw.TextDirection.rtl,
        ),
        pw.SizedBox(height: 10),
        MlBullet(text: 'النقطة الأولى'),
        MlBullet(text: 'النقطة الثانية مع نص أطول قليلاً لاختبار التفاف الأسطر'),
      ],
    ),
  );
  return doc.save();
}

const _rtl = {'العربية', 'اردو'};

/// One font per script, with fallback chosen per character.
Future<Uint8List> manyLanguages(FontBytes fonts) {
  final all = [
    for (final name in [
      'NotoSans-Regular',
      'NotoSansBengali-Regular',
      'NotoSansDevanagari-Regular',
      'NotoSansTamil-Regular',
      'NotoSansThai-Regular',
      'NotoSansKhmer-Regular',
      'NotoNaskhArabic-Regular',
    ])
      _f(fonts, name),
  ];
  final style = pw.TextStyle(font: all.first, fontFallback: all.sublist(1), fontSize: 14);
  const lines = {
    'English': 'The quick brown fox jumps over the lazy dog.',
    'বাংলা': 'আমার সোনার বাংলা, আমি তোমায় ভালোবাসি।',
    'हिन्दी': 'सभी मनुष्यों को गौरव और अधिकारों के मामले में जन्मजात स्वतन्त्रता प्राप्त है।',
    'தமிழ்': 'யாதும் ஊரே யாவரும் கேளிர்.',
    'ไทย': 'ภาษาไทย\u200Bไม่มี\u200Bการ\u200Bเว้นวรรค\u200Bระหว่าง\u200Bคำ',
    'ខ្មែរ': 'ភាសាខ្មែរគឺជាភាសាផ្លូវការរបស់ប្រទេសកម្ពុជា។',
    'العربية': 'اللغة العربية جميلة.',
    'اردو': 'اردو ایک خوبصورت زبان ہے۔',
  };
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          for (final e in lines.entries) ...[
            MlText(
              e.key,
              style: style.copyWith(fontSize: 10, color: PdfColors.grey700),
              textDirection: _rtl.contains(e.key) ? pw.TextDirection.rtl : null,
            ),
            MlText(
              e.value,
              style: style,
              textDirection: _rtl.contains(e.key) ? pw.TextDirection.rtl : null,
            ),
            pw.SizedBox(height: 10),
          ],
        ],
      ),
    ),
  );
  return doc.save();
}

/// A long document; build it with MultilingualPdf.generate so the UI stays
/// responsive.
Future<Uint8List> largeDocument(FontBytes fonts) {
  final doc = pw.Document(
    theme: MultilingualTheme.withFonts(
      base: _f(fonts, 'NotoSansBengali-Regular'),
      fallback: [_f(fonts, 'NotoSans-Regular')],
    ),
  );
  const para = 'বাংলা ভাষা দক্ষিণ এশিয়ার বঙ্গ অঞ্চলের মানুষের স্থানীয় ভাষা। '
      'মাতৃভাষীর সংখ্যায় বাংলা বিশ্বের সপ্তম বৃহত্তম ভাষা। ';
  doc.addPage(
    pw.MultiPage(
      build: (context) => [
        for (var i = 1; i <= 1200; i++) ...[
          if (i % 40 == 1) MlHeader(level: 1, text: 'অধ্যায় ${(i ~/ 40) + 1}'),
          MlParagraph(text: '$i. ${para * 3}'),
        ],
      ],
    ),
  );
  return doc.save();
}
