import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:another_brother_native/src/adapters/tcp_printer_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('disconnect after listen does not throw StreamSink is bound', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close());
    server.listen((client) {
      client.listen((_) {}, onDone: client.destroy);
    });

    final transport = TcpPrinterTransport(
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
    );
    await transport.connect();
    expect(transport.isConnected, isTrue);

    await transport.disconnect();
    expect(transport.isConnected, isFalse);
  });

  test(
    'printer closing the socket does not throw from onDone disconnect',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close());
      final accepted = Completer<Socket>();
      server.listen(accepted.complete);

      final transport = TcpPrinterTransport(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
      );
      await transport.connect();
      final peer = await accepted.future;

      peer.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.isConnected, isFalse);
    },
  );

  test('onDone disconnect during an in-flight flush does not throw StreamSink bound', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close());
    final accepted = Completer<Socket>();
    server.listen((client) {
      // Leave the accepted socket unread so the client flush stays bound.
      accepted.complete(client);
    });

    final transport = TcpPrinterTransport(
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
    );
    await transport.connect();
    final peer = await accepted.future;

    final write = transport.write(Uint8List(256 * 1024));
    peer.destroy();
    try {
      await write;
    } on SocketException {
      // Remote close during flush is a transport error, not the StreamSink crash.
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(transport.isConnected, isFalse);
  });
}
