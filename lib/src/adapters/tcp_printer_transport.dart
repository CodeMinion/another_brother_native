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
    _socket!.listen(
      (Uint8List data) {
        final copy = Uint8List.fromList(data);
        _pendingBuffer.addAll(copy);
        _streamController.add(copy);
      },
      onError: (Object e, StackTrace st) => _streamController.addError(e, st),
      onDone: () => disconnect(),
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
    await _socket?.close();
    _socket?.destroy();
    _socket = null;
  }

  @override
  bool get isConnected => _socket != null;
}

