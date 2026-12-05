import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_multilingual/src/isolate/worker.dart';
import 'package:test/test.dart';

Future<Uint8List> _build(String text) async {
  final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Text(text)));
  return doc.save();
}

Future<Uint8List> _fail(String message) async => throw StateError(message);

Future<Uint8List> _failUnsendable(String message) async =>
    throw _Unsendable(message);

class _Unsendable implements Exception {
  _Unsendable(this.message);
  final String message;
  // A ReceivePort-like field is not needed; Finalizable types can't be sent.
  final Finalizer<int> finalizer = Finalizer((_) {});
  @override
  String toString() => 'Unsendable($message)';
}

int _counter = 0;
Future<Uint8List> _count(int _) async => Uint8List.fromList([++_counter]);

bool _isPdf(Uint8List b) =>
    b.length > 8 && String.fromCharCodes(b.sublist(0, 5)) == '%PDF-';

void main() {
  test('generate builds a PDF in another isolate', () async {
    final bytes = await MultilingualPdf.generate(_build, 'hello');
    expect(_isPdf(bytes), isTrue);
    expect(MultilingualPdf.usesIsolates, isTrue);
  });

  test('generate rethrows builder errors', () async {
    await expectLater(
      MultilingualPdf.generate(_fail, 'boom'),
      throwsA(isA<StateError>().having((e) => e.message, 'message', 'boom')),
    );
  });

  group('PdfWorker', () {
    late PdfWorker worker;
    setUp(() async => worker = await PdfWorker.spawn());
    tearDown(() => worker.close());

    test('runs jobs and keeps state between them', () async {
      expect(_isPdf(await worker.run(_build, 'a')), isTrue);
      final first = await worker.run(_count, 0);
      final second = await worker.run(_count, 0);
      expect(second[0], first[0] + 1, reason: 'isolate state persists');
      expect(_counter, 0, reason: 'state lives in the worker, not here');
    });

    test('runs concurrent submissions in order', () async {
      final results = await Future.wait([
        for (var i = 0; i < 20; i++) worker.run(_count, i),
      ]);
      final values = [for (final r in results) r[0]];
      expect(values, [for (var i = 0; i < 20; i++) values.first + i]);
    });

    test('reports errors and keeps working', () async {
      await expectLater(worker.run(_fail, 'x'), throwsA(isA<StateError>()));
      await expectLater(worker.run(_failUnsendable, 'y'), throwsA(anything));
      expect(_isPdf(await worker.run(_build, 'after error')), isTrue);
    });

    test('close waits for pending jobs then rejects new ones', () async {
      final pending = worker.run(_build, 'last');
      final closed = worker.close();
      expect(worker.isClosed, isTrue);
      expect(_isPdf(await pending), isTrue);
      await closed;
      expect(() => worker.run(_build, 'late'), throwsStateError);
      await worker.close(); // idempotent
    });
  });
}
