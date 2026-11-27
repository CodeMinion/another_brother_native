import 'dart:typed_data';

/// Abstract bi-directional stream connecting the protocol engine to a physical printer.
abstract class PrinterTransport {
  /// Establishes the physical link (socket connect, RFCOMM open, GATT connect).
  Future<void> connect();

  /// Closes the physical link.
  Future<void> disconnect();

  /// Transmits raw binary bytes to the printer endpoint.
  Future<void> write(Uint8List data);

  /// Continuous incoming stream of raw bytes received from the printer.
  Stream<Uint8List> get readStream;

  /// Reads an exact number of bytes (e.g. 32 bytes for status packet) with timeout.
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  });

  /// Returns true if the underlying transport is currently connected.
  bool get isConnected;
}

