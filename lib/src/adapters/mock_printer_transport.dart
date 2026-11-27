import 'dart:async';
import 'dart:typed_data';
import '../ports/printer_transport.dart';

/// In-Memory Duplex Mock Transport Adapter for Headless Unit & Parity Testing.
///
/// Captures all transmitted packets into [sentBuffer] / [sentPackets] and allows
/// tests to enqueue or inject simulated printer responses (e.g. 32-byte status packets)
/// via [simulateIncoming].
class MockPrinterTransport implements PrinterTransport {
  final BytesBuilder sentBuffer = BytesBuilder();
  final List<Uint8List> sentPackets = <Uint8List>[];
  final StreamController<Uint8List> _incomingController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingIncoming = <int>[];
  bool _connected = false;

  /// Optional callback invoked whenever the session writes bytes to the transport.
  /// Can be used to dynamically simulate printer responses when `ESC i S` arrives.
  void Function(Uint8List writtenData, MockPrinterTransport transport)? onWrite;

  MockPrinterTransport({this.onWrite});

  @override
  Future<void> connect() async {
    _connected = true;
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
  }

  @override
  Future<void> write(Uint8List data) async {
    if (!_connected) {
      throw StateError('Mock transport not connected');
    }
    final copy = Uint8List.fromList(data);
    sentBuffer.add(copy);
    sentPackets.add(copy);
    onWrite?.call(copy, this);
  }

  /// Injects simulated printer responses (e.g. 32-byte status packets) into the incoming stream.
  void simulateIncoming(Uint8List data) {
    final copy = Uint8List.fromList(data);
    _pendingIncoming.addAll(copy);
    _incomingController.add(copy);
  }

  /// Clears all recorded outgoing bytes and buffered incoming bytes.
  void reset() {
    sentBuffer.clear();
    sentPackets.clear();
    _pendingIncoming.clear();
  }

  @override
  Stream<Uint8List> get readStream => _incomingController.stream;

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (_pendingIncoming.length >= count) {
      final result = Uint8List.fromList(_pendingIncoming.sublist(0, count));
      _pendingIncoming.removeRange(0, count);
      return result;
    }

    final completer = Completer<Uint8List>();
    late StreamSubscription<Uint8List> sub;
    sub = readStream.listen((_) {
      if (_pendingIncoming.length >= count && !completer.isCompleted) {
        sub.cancel();
        final result = Uint8List.fromList(_pendingIncoming.sublist(0, count));
        _pendingIncoming.removeRange(0, count);
        completer.complete(result);
      }
    });

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        sub.cancel();
        throw TimeoutException(
          'Timed out waiting for $count bytes from mock printer',
          timeout,
        );
      },
    );
  }

  @override
  bool get isConnected => _connected;
}

