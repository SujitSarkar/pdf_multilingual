// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:async';
import 'dart:typed_data';

import 'worker_web.dart' if (dart.library.isolate) 'worker_io.dart' as impl;

/// Builds a PDF and returns its bytes. Runs inside a worker isolate, so it
/// must be a top-level or static function, and [input] must be sendable
/// between isolates (plain data, `Uint8List` font bytes, …).
typedef PdfBuilder<T> = FutureOr<Uint8List> Function(T input);

/// Generates PDFs away from the UI isolate.
///
/// Text shaping and layout of a large document can take hundreds of
/// milliseconds; running it in a background isolate keeps a Flutter app's
/// animations smooth. On the web there are no isolates and the builder runs
/// on the main thread.
///
/// ```dart
/// Future<Uint8List> buildInvoice(Invoice invoice) async {
///   final font = MultilingualFont(invoice.fontBytes);
///   final doc = pw.Document(theme: MultilingualTheme.withFonts(base: font));
///   doc.addPage(pw.MultiPage(build: (_) => [MlText(invoice.body)]));
///   return doc.save();
/// }
///
/// final bytes = await MultilingualPdf.generate(buildInvoice, invoice);
/// ```
abstract final class MultilingualPdf {
  /// Whether [generate] and [PdfWorker] run in a separate isolate on this
  /// platform (false on the web).
  static bool get usesIsolates => impl.supportsIsolates;

  /// Runs [builder] with [input] in a new short-lived isolate and returns
  /// the PDF bytes. Errors thrown by [builder] are rethrown here.
  static Future<Uint8List> generate<T>(PdfBuilder<T> builder, T input) =>
      impl.runOnce(builder, input);
}

/// A long-lived background isolate that builds PDFs one job at a time.
///
/// Unlike [MultilingualPdf.generate], the isolate stays alive between jobs,
/// so fonts kept in top-level variables (parsed once, with their shaping
/// caches) are reused by later jobs:
///
/// ```dart
/// final _font = MultilingualFont(File('NotoSansBengali.ttf').readAsBytesSync());
///
/// Future<Uint8List> buildReport(String text) =>
///     (pw.Document(theme: MultilingualTheme.withFonts(base: _font))
///           ..addPage(pw.MultiPage(build: (_) => [MlParagraph(text: text)])))
///         .save();
///
/// final worker = await PdfWorker.spawn();
/// final a = await worker.run(buildReport, 'প্রথম প্রতিবেদন');
/// final b = await worker.run(buildReport, 'দ্বিতীয় প্রতিবেদন');
/// await worker.close();
/// ```
abstract interface class PdfWorker {
  /// Starts a worker. [debugName] names the isolate in tools.
  static Future<PdfWorker> spawn({String debugName = 'pdf_multilingual'}) =>
      impl.spawnWorker(debugName);

  /// Runs [builder] with [input] in the worker and returns the PDF bytes.
  /// Jobs run in the order they are submitted.
  Future<Uint8List> run<T>(PdfBuilder<T> builder, T input);

  /// Whether [close] has been called.
  bool get isClosed;

  /// Stops the worker after the jobs already submitted finish. Later calls
  /// to [run] throw a [StateError].
  Future<void> close();
}
