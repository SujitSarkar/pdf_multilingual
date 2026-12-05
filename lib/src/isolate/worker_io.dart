// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'worker.dart';

const bool supportsIsolates = true;

Future<Uint8List> runOnce<T>(PdfBuilder<T> builder, T input) => Isolate.run(
  () async => _transfer(await builder(input)),
  debugName: 'pdf_multilingual',
).then((t) => t.materialize().asUint8List());

TransferableTypedData _transfer(Uint8List bytes) =>
    TransferableTypedData.fromList([bytes]);

Future<PdfWorker> spawnWorker(String debugName) async {
  final ready = ReceivePort();
  final errors = RawReceivePort();
  final isolate = await Isolate.spawn(
    _main,
    ready.sendPort,
    debugName: debugName,
    errorsAreFatal: false,
  );
  final commands = await ready.first as SendPort;
  ready.close();
  return _IoWorker(isolate, commands, errors);
}

final class _Job {
  _Job(this.id, this.run);
  final int id;
  final FutureOr<Uint8List> Function() run;
}

final class _IoWorker implements PdfWorker {
  _IoWorker(this._isolate, this._commands, this._errors) {
    _responses.handler = _onResponse;
    _errors.handler = (Object? message) {
      // Uncaught asynchronous errors in the worker: fail every pending job.
      final list = message as List<Object?>;
      final error = RemoteError('${list[0]}', '${list[1]}');
      for (final c in _pending.values) {
        c.completeError(error, error.stackTrace);
      }
      _pending.clear();
    };
    _isolate.addErrorListener(_errors.sendPort);
  }

  final Isolate _isolate;
  final SendPort _commands;
  final RawReceivePort _errors;
  final RawReceivePort _responses = RawReceivePort();
  final Map<int, Completer<Uint8List>> _pending = {};
  int _nextId = 0;
  bool _closed = false;
  Completer<void>? _closing;

  @override
  bool get isClosed => _closed;

  @override
  Future<Uint8List> run<T>(PdfBuilder<T> builder, T input) {
    if (_closed) throw StateError('PdfWorker is closed');
    final id = _nextId++;
    final completer = _pending[id] = Completer<Uint8List>();
    _commands.send((_Job(id, () => builder(input)), _responses.sendPort));
    return completer.future;
  }

  void _onResponse(Object? message) {
    final (id, result, error, stack) =
        message as (int, TransferableTypedData?, Object?, String?);
    final completer = _pending.remove(id);
    if (completer != null) {
      if (result != null) {
        completer.complete(result.materialize().asUint8List());
      } else {
        completer.completeError(
          error ?? StateError('PdfWorker job failed'),
          stack == null ? null : StackTrace.fromString(stack),
        );
      }
    }
    _maybeFinishClose();
  }

  void _maybeFinishClose() {
    if (_closing != null && _pending.isEmpty && !_closing!.isCompleted) {
      _commands.send(null);
      _responses.close();
      _errors.close();
      _isolate.kill(priority: Isolate.beforeNextEvent);
      _closing!.complete();
    }
  }

  @override
  Future<void> close() {
    if (_closing != null) return _closing!.future;
    _closed = true;
    _closing = Completer<void>();
    _maybeFinishClose();
    return _closing!.future;
  }
}

void _main(SendPort ready) {
  final commands = ReceivePort();
  ready.send(commands.sendPort);
  // Jobs run strictly in order.
  var queue = Future<void>.value();
  commands.listen((Object? message) {
    if (message == null) {
      commands.close();
      return;
    }
    final (job, reply) = message as (_Job, SendPort);
    queue = queue.then((_) async {
      try {
        final bytes = await job.run();
        reply.send((job.id, _transfer(bytes), null, null));
      } catch (e, s) {
        try {
          // Send the original error when it can cross isolates.
          reply.send((job.id, null, e, s.toString()));
        } catch (_) {
          reply.send((job.id, null, RemoteError('$e', '$s'), s.toString()));
        }
      }
    });
  });
}
