import 'dart:async';
import 'dart:typed_data';

import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

const int _ql820Nwb = 53;
const int _ptP910Bt = 68;
const int _pj773 = 29;

/// Solid page whose gray level and size make its raster data distinguishable.
DecodedRgbaImage _page(int width, int height, int gray) {
  final rgba = Uint8List(width * height * 4)
    ..fillRange(0, width * height * 4, gray);
  for (int i = 3; i < rgba.length; i += 4) {
    rgba[i] = 0xFF;
  }
  return DecodedRgbaImage(rgbaPixels: rgba, width: width, height: height);
}

/// Prints [pages] without status traffic and returns the bytes sent on the wire.
Future<Uint8List> _jobBytes(
  List<DecodedRgbaImage> pages,
  PrintSettings settings,
) async {
  final mock = MockPrinterTransport();
  final session = PrinterSession(transport: mock, modelId: settings.modelId);
  final result = await session.printDecodedPages(pages, settings);
  expect(result.isSuccess, isTrue);
  final bytes = mock.sentBuffer.toBytes();
  expect(result.bytesTransmitted, equals(bytes.length));
  return bytes;
}

/// Page type byte of every `ESC i z` print information command in [job].
List<int> _pageTypes(Uint8List job) => <int>[
  for (int i = 0; i + 12 < job.length; i++)
    if (job[i] == 0x1B && job[i + 1] == 0x69 && job[i + 2] == 0x7A) job[i + 11],
];

void main() {
  group('PrintSettings.copies', () {
    final black = _page(16, 8, 0x00);
    final white = _page(24, 5, 0xFF);

    test('printImage sends one page per copy in a single job', () async {
      final mock = MockPrinterTransport();
      final session = PrinterSession(transport: mock, modelId: _ql820Nwb);

      final result = await session.printImage(
        black.rgbaPixels,
        black.width,
        black.height,
        const PrintSettings(copies: 3, verifyStatusBeforePrint: false),
      );

      expect(result.isSuccess, isTrue);
      final job = mock.sentBuffer.toBytes();
      expect(_pageTypes(job), equals([0, 1, 1]));
      expect(job.last, equals(0x1A));
      expect(
        job,
        equals(
          await _jobBytes(
            [black, black, black],
            const PrintSettings(verifyStatusBeforePrint: false),
          ),
        ),
      );
    });

    test('multi-page jobs are collated', () async {
      expect(
        await _jobBytes(
          [black, white],
          const PrintSettings(copies: 2, verifyStatusBeforePrint: false),
        ),
        equals(
          await _jobBytes(
            [black, white, black, white],
            const PrintSettings(verifyStatusBeforePrint: false),
          ),
        ),
      );
    });

    for (final mode9 in [false, true]) {
      test('applies to PJ series (useMode9: $mode9)', () async {
        expect(
          await _jobBytes(
            [black],
            PrintSettings(
              modelId: _pj773,
              copies: 2,
              useMode9: mode9,
              verifyStatusBeforePrint: false,
            ),
          ),
          equals(
            await _jobBytes(
              [black, black],
              PrintSettings(
                modelId: _pj773,
                useMode9: mode9,
                verifyStatusBeforePrint: false,
              ),
            ),
          ),
        );
      });
    }

    test('values below 1 print a single copy', () async {
      final single = await _jobBytes(
        [black],
        const PrintSettings(verifyStatusBeforePrint: false),
      );
      expect(_pageTypes(single), equals([0]));
      for (final copies in [0, -1]) {
        expect(
          await _jobBytes(
            [black],
            PrintSettings(copies: copies, verifyStatusBeforePrint: false),
          ),
          equals(single),
        );
      }
    });

    test('pollCompletionAfterPrint waits for every copy', () async {
      final printDone = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x30
        ..[4] = 0x78 // PT-P910BT
        ..[10] = 36
        ..[11] = 0x01
        ..[18] = 0x01; // Print completed
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          for (int i = 0; i < 3; i++) {
            transport.simulateIncoming(printDone);
          }
        },
      );
      final session = PrinterSession(transport: mock, modelId: _ptP910Bt);

      final result = await session.printImage(
        black.rgbaPixels,
        black.width,
        black.height,
        const PrintSettings(
          modelId: _ptP910Bt,
          paperId: 28, // PT W36
          copies: 3,
          verifyStatusBeforePrint: false,
          pollCompletionAfterPrint: true,
        ),
      );

      expect(result.isSuccess, isTrue);
      // All 3 notifications were consumed, so nothing is left to read.
      await expectLater(
        mock.readExact(32, timeout: const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );
    });
  });
}
