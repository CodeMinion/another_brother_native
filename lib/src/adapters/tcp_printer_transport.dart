import 'dart:async';
import 'dart:typed_data';

import 'package:universal_io/io.dart';

import '../ports/printer_transport.dart';

/// TCP / Wi-Fi Socket Transport Adapter (`dart:io` - Pure Dart).
///
/// Connects to Brother network printers over raw JetDirect / RAW socket port `9100`.
class TcpPrinterTransport implements PrinterTransport {
  final String host;
  final int port;
  final Duration timeout;

  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  bool _disconnecting = false;
  final StreamController<Uint8List> _streamController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];

  TcpPrinterTransport({
    required this.host,
    this.port = 9100,
    this.timeout = const Duration(seconds: 5),
  });

  @override
  Future<void> connect() async {
    _socket = await Socket.connect(host, port, timeout: timeout);
    _subscription = _socket!.listen(
      (Uint8List data) {
        final copy = Uint8List.fromList(data);
        _pendingBuffer.addAll(copy);
        if (!_streamController.isClosed) {
          _streamController.add(copy);
        }
      },
      onError: (Object e, StackTrace st) {
        // Broadcast addError with no listener is an uncaught zone error.
        if (!_streamController.isClosed && _streamController.hasListener) {
          _streamController.addError(e, st);
        }
      },
      // The printer can close TCP while write() is still in Socket.flush().
      // flush() binds the IOSink, so Socket.close() throws
      // "StreamSink is bound to a stream". destroy() tears the socket down
      // without closing that bound sink.
      onDone: () {
        unawaited(disconnect());
      },
    );
  }

  @override
  Future<void> write(Uint8List data) async {
    if (_socket == null) {
      throw StateError('Transport not connected');
    }
    _socket!.add(data);
    await _socket!.flush();
  }

  @override
  Stream<Uint8List> get readStream => _streamController.stream;

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (_pendingBuffer.length >= count) {
      final result = Uint8List.fromList(_pendingBuffer.sublist(0, count));
      _pendingBuffer.removeRange(0, count);
      return result;
    }

    final completer = Completer<Uint8List>();
    late StreamSubscription<Uint8List> sub;

    sub = readStream.listen(
      (_) {
        if (_pendingBuffer.length >= count && !completer.isCompleted) {
          sub.cancel();
          final result = Uint8List.fromList(_pendingBuffer.sublist(0, count));
          _pendingBuffer.removeRange(0, count);
          completer.complete(result);
        }
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) {
          sub.cancel();
          completer.completeError(e, st);
        }
      },
    );

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        sub.cancel();
        throw TimeoutException(
          'Timed out waiting for $count bytes from printer',
          timeout,
        );
      },
    );
  }

  @override
  Future<void> disconnect() async {
    if (_disconnecting) return;
    _disconnecting = true;
    final socket = _socket;
    final subscription = _subscription;
    _socket = null;
    _subscription = null;
    try {
      await subscription?.cancel();
      // Do not Socket.close(): an in-flight flush() binds the StreamSink.
      socket?.destroy();
    } finally {
      _disconnecting = false;
    }
  }

  @override
  bool get isConnected => _socket != null;
}
