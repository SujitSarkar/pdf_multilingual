import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_multilingual/pdf_multilingual.dart';
import 'package:printing/printing.dart';

import 'samples.dart';

void main() => runApp(const ExampleApp());

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'pdf_multilingual',
        theme: ThemeData(colorSchemeSeed: Colors.teal),
        home: const SamplesPage(),
      );
}

const _fontNames = [
  'NotoSans-Regular',
  'NotoSansBengali-Regular',
  'NotoSansDevanagari-Regular',
  'NotoSansTamil-Regular',
  'NotoSansThai-Regular',
  'NotoSansKhmer-Regular',
  'NotoNaskhArabic-Regular',
];

Future<FontBytes> _loadFonts() async => {
      for (final name in _fontNames)
        name: (await rootBundle.load('assets/fonts/$name.ttf'))
            .buffer
            .asUint8List(),
    };

class SamplesPage extends StatefulWidget {
  const SamplesPage({super.key});

  @override
  State<SamplesPage> createState() => _SamplesPageState();
}

class _SamplesPageState extends State<SamplesPage> {
  final Future<FontBytes> _fonts = _loadFonts();
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final sample = samples[_selected];
    return Scaffold(
      appBar: AppBar(
        title: const Text('pdf_multilingual'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                for (var i = 0; i < samples.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(samples[i].title),
                      selected: i == _selected,
                      onSelected: (_) => setState(() => _selected = i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      body: FutureBuilder<FontBytes>(
        future: _fonts,
        builder: (context, snapshot) {
          final fonts = snapshot.data;
          if (fonts == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return PdfPreview(
            key: ValueKey(_selected),
            pdfFileName: '${sample.title}.pdf',
            canChangePageFormat: false,
            canChangeOrientation: false,
            // Built in a background isolate, so the UI stays smooth.
            build: (_) => MultilingualPdf.generate(sample.build, fonts),
          );
        },
      ),
    );
  }
}
