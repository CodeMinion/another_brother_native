import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:another_brother_native/src/adapters/wifi_printer_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'printer TCP close does not surface as an uncaught zone error',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close());
      final accepted = Completer<Socket>();
      server.listen(accepted.complete);

      final transport = WifiPrinterTransport(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        fallbackReadyStatus: Uint8List(32),
      );
      await transport.connect();
      final peer = await accepted.future;

      final uncaught = <Object>[];
      await runZonedGuarded(
        () async {
          peer.destroy();
          try {
            await transport.write(Uint8List(64 * 1024));
          } on SocketException {
            // Print path already maps this to a communication error.
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        },
        (error, _) {
          uncaught.add(error);
        },
      );

      expect(uncaught, isEmpty);
      await transport.disconnect();
    },
  );
}
