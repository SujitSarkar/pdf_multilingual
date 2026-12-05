// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:async';
import 'dart:typed_data';

import 'worker.dart';

const bool supportsIsolates = false;

Future<Uint8List> runOnce<T>(PdfBuilder<T> builder, T input) async =>
    builder(input);

Future<PdfWorker> spawnWorker(String debugName) async => _InlineWorker();

final class _InlineWorker implements PdfWorker {
  Future<void> _queue = Future.value();
  bool _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  Future<Uint8List> run<T>(PdfBuilder<T> builder, T input) {
    if (_closed) throw StateError('PdfWorker is closed');
    final result = _queue.then((_) async => builder(input));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<void> close() {
    _closed = true;
    return _queue;
  }
}
