import 'dart:async';
import 'dart:typed_data';
import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

void main() {
  group('4.4 Fixed-Point RGBtoGray & Halftone LUT Curves Vectors (CG-01..CG-10)', () {
    test('Validates fixed-point ITU-R BT.601 RGBtoGray across CG-01..CG-10', () {
      final vectors = <({String id, int r, int g, int b, int expectedGray})>[
        (id: 'CG-01 Pure Black', r: 0, g: 0, b: 0, expectedGray: 0),
        (id: 'CG-02 Pure White', r: 255, g: 255, b: 255, expectedGray: 255),
        (id: 'CG-03 Primary Red', r: 255, g: 0, b: 0, expectedGray: 76),
        (id: 'CG-04 Primary Green', r: 0, g: 255, b: 0, expectedGray: 150),
        (id: 'CG-05 Primary Blue', r: 0, g: 0, b: 255, expectedGray: 29),
        (id: 'CG-06 Midtone Neutral Gray', r: 128, g: 128, b: 128, expectedGray: 128),
        (id: 'CG-07 Dark Gray', r: 64, g: 64, b: 64, expectedGray: 64),
        (id: 'CG-08 Brother Cyan', r: 0, g: 255, b: 255, expectedGray: 179),
        (id: 'CG-09 Brother Magenta', r: 255, g: 0, b: 255, expectedGray: 105),
        (id: 'CG-10 Brother Yellow', r: 255, g: 255, b: 0, expectedGray: 226),
      ];

      for (final v in vectors) {
        expect(
          GrayLutTables.rgbToGray(v.r, v.g, v.b),
          equals(v.expectedGray),
          reason: v.id,
        );
      }
    });

    test('Validates 5 Grayscale TRC LUT Curves and considerLUT model selection', () {
      for (int id = 0; id <= 4; id++) {
        final lut = GrayLutTables.getGrayLutTable(id);
        expect(lut.length, equals(256));
        expect(lut[0], equals(0));
        expect(lut[255], equals(255));
      }

      // Case 0 is linear identity
      for (int i = 0; i < 256; i++) {
        expect(GrayLutTables.lutCase0[i], equals(i));
      }

      // Case 1 aggressive boost checkpoints from getGrayLUTTable
      expect(GrayLutTables.lutCase1[1], equals(8));
      expect(GrayLutTables.lutCase1[16], equals(0x2D)); // 45
      expect(GrayLutTables.lutCase1[128], equals(0xA6)); // 166

      // Case 3 smooth gamma checkpoints
      expect(GrayLutTables.lutCase3[1], equals(2));
      expect(GrayLutTables.lutCase3[16], equals(0x26)); // 38
      expect(GrayLutTables.lutCase3[128], equals(0x9E)); // 158

      // considerLut dispatch (C++ enum Model IDs)
      expect(GrayLutTables.considerLut(53, 0), equals(0)); // Raw threshold bypasses LUT
      expect(GrayLutTables.considerLut(53, 1), equals(1)); // QL-820NWB (ID 53) -> Case 1
      expect(GrayLutTables.considerLut(9, 1), equals(2)); // PJ-622 (ID 9) -> Case 2
      expect(GrayLutTables.considerLut(29, 1), equals(3)); // PJ-773 (ID 29) -> Case 3
      expect(GrayLutTables.considerLut(39, 1), equals(4)); // PT-P900W (ID 39) -> Case 4
    });

    test('Validates Bayer Dither, Error Diffusion, 1-Bit Packing, and BiColor Separation', () {
      expect(GrayLutTables.tblDither.length, equals(64));
      expect(GrayLutTables.tblBlueNoise.length, equals(1024));
      expect(GrayLutTables.tblWhiteNoise.length, equals(1024));

      // Create an 8x8 grayscale gradient
      final gray = Uint8List.fromList(List<int>.generate(64, (i) => i * 4));
      final bayer = HalftoneEngine.bayerDither(gray, 8, 8);
      final errDiff = HalftoneEngine.errorDiffusion(gray, 8, 8);
      final bin = HalftoneEngine.naiveBinarize(gray, 8, 8, threshold: 128);

      expect(bayer.length, equals(64));
      expect(errDiff.length, equals(64));
      expect(bin.length, equals(64));
      // Pixel 0 is 0 (pure black) -> must be 0xFF (black dot) across all 3 engines
      expect(bayer[0], equals(0xFF));
      expect(errDiff[0], equals(0xFF));
      expect(bin[0], equals(0xFF));

      final packed = HalftoneEngine.packTo1BitRaster(bin, 8, 8);
      expect(packed.length, equals(8)); // 1 byte per row * 8 rows
      expect(packed[0], equals(0xFF)); // Row 0 (gray 0..28 < 128) all black
      expect(packed[7], equals(0x00)); // Row 7 (gray 224..252 >= 128) all white

      // Bi-color test: 8x1 strip with 4 red pixels and 4 black pixels
      final rgba = Uint8List(8 * 4);
      for (int x = 0; x < 4; x++) {
        rgba[x * 4] = 255; // R
        rgba[x * 4 + 1] = 0;
        rgba[x * 4 + 2] = 0;
        rgba[x * 4 + 3] = 255;
      }
      for (int x = 4; x < 8; x++) {
        rgba[x * 4] = 0;
        rgba[x * 4 + 1] = 0;
        rgba[x * 4 + 2] = 0;
        rgba[x * 4 + 3] = 255;
      }
      final bi = BiColorSeparator.separateRgba(rgba, 8, 1);
      expect(bi.redPlane[0], equals(0xF0)); // First 4 bits Red
      expect(bi.blackPlane[0], equals(0x0F)); // Last 4 bits Black
    });
  });

  group('4.5 Protocol Command Serialization & Raster Compression Vectors (PB-01..PB-03)', () {
    test('Static protocol command byte sequences match .data section', () {
      expect(
        CommandCreator.setDefaultModeCommand,
        equals(Uint8List.fromList([0x1B, 0x69, 0x61, 0xFF])),
      );
      expect(
        CommandCreator.setRasterModeCommand,
        equals(Uint8List.fromList([0x1B, 0x69, 0x61, 0x01])),
      );
      expect(
        CommandCreator.setRasterModePJCommand,
        equals(Uint8List.fromList([0x1B, 0x69, 0x61, 0x00])),
      );
      expect(
        CommandCreator.requestStatusCommand,
        equals(Uint8List.fromList([0x1B, 0x69, 0x53])),
      );
    });

    test('PB-01: 8 consecutive zeroes -> [0xF9, 0x00]', () {
      final input = Uint8List(8);
      final compressed = RasterCompressor.compressPackBits(input);
      expect(compressed, equals(Uint8List.fromList([0xF9, 0x00])));
      expect(RasterCompressor.decompressPackBits(compressed), equals(input));
    });

    test('PB-02: 4 unrepeated bytes (12 34 56 78) -> [0x03, 0x12, 0x34, 0x56, 0x78]', () {
      final input = Uint8List.fromList([0x12, 0x34, 0x56, 0x78]);
      final compressed = RasterCompressor.compressPackBits(input);
      expect(
        compressed,
        equals(Uint8List.fromList([0x03, 0x12, 0x34, 0x56, 0x78])),
      );
      expect(RasterCompressor.decompressPackBits(compressed), equals(input));
    });

    test('PB-03: 10 zeroes followed by AA BB CC -> [0xF7, 0x00, 0x02, 0xAA, 0xBB, 0xCC]', () {
      final input = Uint8List.fromList([
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0xAA, 0xBB, 0xCC,
      ]);
      final compressed = RasterCompressor.compressPackBits(input);
      expect(
        compressed,
        equals(Uint8List.fromList([0xF7, 0x00, 0x02, 0xAA, 0xBB, 0xCC])),
      );
      expect(RasterCompressor.decompressPackBits(compressed), equals(input));
    });

    test('Raster line G/g command, printhead positioning & Z blank line optimization', () {
      final blankLine = Uint8List(90);
      expect(
        RasterCompressor.encodeRasterLineG(blankLine),
        equals(Uint8List.fromList([0x5A])), // 'Z'
      );

      final nonBlank = Uint8List.fromList([0x12, 0x34, 0x56, 0x78]);
      expect(
        RasterCompressor.encodeRasterLineG(nonBlank),
        equals(Uint8List.fromList([0x47, 0x05, 0x00, 0x03, 0x12, 0x34, 0x56, 0x78])),
      );

      // QL graphicCommandType == 1 ('g' 0x67)
      expect(
        RasterCompressor.encodeRasterLineG(nonBlank, graphicCommandType: 1),
        equals(Uint8List.fromList([0x67, 0x00, 0x05, 0x03, 0x12, 0x34, 0x56, 0x78])),
      );

      // QL-1110NWB (modelId 55, 1296 pins = 162 bytes per line) builds 165-byte 'g' lines
      final qlRgba = Uint8List(1200 * 2 * 4);
      final qlPayload = PrinterSession.buildRasterLinesPayload(
        qlRgba,
        1200,
        2,
        const PrintSettings(
          modelId: 55,
          paperId: 49, // W103 (rightPinOffsetDots: 58)
        ),
      );
      // 2 lines * (3-byte header [0x67, 0x00, 162] + 162 bytes) = 330 bytes
      expect(qlPayload.length, equals(330));
      expect(qlPayload.sublist(0, 3), equals([0x67, 0x00, 162]));

      // RJ-4250WB (modelId 60, 832 pins = 104 bytes per line) builds 107-byte 'g' lines
      // when Mode 9 is false (DAT_0034d9c0: graphicCommandType = 1, compressMode = 1)
      final rjSpec = PrinterSpec.forModel(60);
      expect(rjSpec.printHeadPins, equals(832));
      expect(rjSpec.graphicCommandType, equals(1));
      expect(rjSpec.initZeroBytes, equals(350));
      expect(rjSpec.tiffPackBitsSupported, isFalse);
      expect(rjSpec.advancedCutSupported, isFalse);

      final rjRgba = Uint8List(788 * 2 * 4);
      final rjPayload = PrinterSession.buildRasterLinesPayload(
        rjRgba,
        788,
        2,
        const PrintSettings(
          modelId: 60,
          useMode9: false,
          compressPackBits: true,
        ),
      );
      // 2 lines * (3-byte header [0x67, 0x00, 104] + 104 bytes) = 214 bytes
      expect(rjPayload.length, equals(214));
      expect(rjPayload.sublist(0, 3), equals([0x67, 0x00, 104]));
    });

    test('PJ-773 (PrinterSeries.pj) generates authentic PJRasterData ESC ~ and Mode 9 ESC ^ stream', () async {
      final pjSpec = PrinterSpec.forModel(29); // PJ-773
      expect(pjSpec.series, equals(PrinterSeries.pj));
      expect(pjSpec.resolutionX, equals(300));
      expect(pjSpec.printHeadPins, equals(2464));
      expect(pjSpec.initZeroBytes, equals(700));
      expect(pjSpec.changeStatusModeSupported, isFalse);

      // Verify start page header for 300 DPI A4 Cut-Sheet
      final startPage = CommandCreator.createPjStartPageCommand(
        enumId: PaperDatabase.pjA4Sheet.enumId,
        resolutionDpi: 300,
        printableWidthDots: PaperDatabase.pjA4Sheet.widthDots,
        marginRightDots: PaperDatabase.pjA4Sheet.marginRightDots,
        paperLengthDots: PaperDatabase.pjA4Sheet.paperLengthDots,
        isRoll: PaperDatabase.pjA4Sheet.isRoll,
      );
      // Expected sequence:
      // ESC ~ d 0x78 0x00 (density 5)
      // ESC ~ p 0x00 0x00 (2-ply off)
      // ESC ~ f 0x02      (ENDPAGE cut-sheet feed)
      // ESC ~ - 0x00      (dash line off)
      // ESC ~ e V 0x01 0x02 (speed 2)
      // ESC ~ e R 0x01 0x00 (roll case off)
      // ESC ~ h 0xE4 0x0C (A4 300 DPI = 0x0CE4 = 3300)
      // ESC ~ l 0xB3 0x0D (A4 paperLengthDots = 3507 = 0x0DB3)
      expect(
        startPage,
        equals(
          Uint8List.fromList([
            0x1B, 0x7E, 0x64, 0x78, 0x00, // ESC ~ d
            0x1B, 0x7E, 0x70, 0x00, 0x00, // ESC ~ p
            0x1B, 0x7E, 0x66, 0x02, // ESC ~ f
            0x1B, 0x7E, 0x2D, 0x00, // ESC ~ -
            0x1B, 0x7E, 0x65, 0x56, 0x01, 0x02, // ESC ~ e V
            0x1B, 0x7E, 0x65, 0x52, 0x01, 0x00, // ESC ~ e R
            0x1B, 0x7E, 0x68, 0xE4, 0x0C, // ESC ~ h (0x0CE4)
            0x1B, 0x7E, 0x6C, 0xB3, 0x0D, // ESC ~ l (0x0DB3 = 3507)
          ]),
        ),
      );

      // End-to-end PJ-773 print session over MockPrinterTransport
      final writtenChunks = <Uint8List>[];
      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x36 // '6' (PJ Series)
        ..[4] = 0x42 // 'B' (PJ-773, index 13 in pjModelTable -> modelId 29)
        ..[9] = 0x04;

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          writtenChunks.add(Uint8List.fromList(written));
          if (written.length == 3 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x53) {
            transport.simulateIncoming(readyPacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 29);
      // 16x4 image: row 0 is black, rows 1..3 are white
      final rgba = Uint8List(16 * 4 * 4)..fillRange(0, 16 * 4 * 4, 0xFF);
      for (int x = 0; x < 16; x++) {
        rgba[x * 4] = 0;
        rgba[x * 4 + 1] = 0;
        rgba[x * 4 + 2] = 0;
      }

      final result = await session.printImage(
        rgba,
        16,
        4,
        const PrintSettings(
          modelId: 29,
          paperId: 1, // PaperDatabase.pjA4Sheet (C++ enumId 1)
          halftoneMode: HalftoneMode.binaryThreshold,
          useMode9: false,
        ),
      );

      expect(result.isSuccess, isTrue);
      // Chunk 0: ESC i S (status check)
      // Chunk 1: ESC i a 0x00 + ESC @ (6 bytes, no leading 700 zeroes before ESC i a 0x00)
      expect(
        writtenChunks[1],
        equals(Uint8List.fromList([0x1B, 0x69, 0x61, 0x00, 0x1B, 0x40])),
      );
      // Chunk 2: Start page header (36 bytes, ESC ~ d ... ESC ~ l)
      expect(writtenChunks[2], equals(startPage));
      // Chunk 3: PJRasterData payload:
      //   700 zero bytes
      //   + ESC ~ J 30 (top margin 30 dots)
      //   + ESC ~ $ [offset_lo] [offset_hi] (leftMarginDots = (2400 - 16)/2 + 0 = 1192 = 0x04A8)
      //   + ESC ~ * 0x02 0x00 0xFF 0xFF
      //   + ESC ~ J 0x04 (1 linefeed for row 0 + 3 blank rows = 4)
      //   + ESC ~ \f (0x1B 0x7E 0x0C)
      final rasterChunk = writtenChunks[3];
      expect(rasterChunk.sublist(0, 700), equals(Uint8List(700)));
      expect(
        rasterChunk.sublist(700),
        equals(
          Uint8List.fromList([
            0x1B, 0x7E, 0x4A, 30, // ESC ~ J 30
            0x1B, 0x7E, 0x24, 0xA8, 0x04, // ESC ~ $ 1192
            0x1B, 0x7E, 0x2A, 0x02, 0x00, 0xFF, 0xFF, // ESC ~ * 2 [FF FF]
            0x1B, 0x7E, 0x4A, 4, // ESC ~ J 4
            0x1B, 0x7E, 0x0C, // ESC ~ \f
          ]),
        ),
      );
      // Chunk 4: ESC i a 0xFF (return to default mode)
      expect(
        writtenChunks[4],
        equals(Uint8List.fromList([0x1B, 0x69, 0x61, 0xFF])),
      );

      // Verify multi-block row with left and right borders separated by > 6 zero bytes
      // (regression test for _getPjBlockLength / _appendPj1RasterData right-border emission)
      final borderedRow = Uint8List(300);
      borderedRow[0] = 0x1F; // Left border (x = 3..7)
      borderedRow[1] = 0x80; // Left border (x = 8)
      borderedRow[298] = 0x01; // Right border (x = 2391)
      borderedRow[299] = 0xF8; // Right border (x = 2392..2396)
      final borderedEncoded = RasterCompressor.encodePjRasterPage(
        borderedRow,
        width: 2400,
        height: 1,
        leftMarginDots: 0,
        topMarginDots: 30,
        printableLengthDots: 3300,
        initZeroBytes: 0,
      );
      // Must emit two ESC ~ $ + ESC ~ * blocks:
      // 1) Left border at dotOffset = 0 + 0*8 = 0 (0x0000), len = 2, bytes = [0x1F, 0x80]
      // 2) Right border at dotOffset = 0 + 298*8 = 2384 (0x0950), len = 2, bytes = [0x01, 0xF8]
      expect(
        borderedEncoded,
        equals(
          Uint8List.fromList([
            0x1B, 0x7E, 0x4A, 30, // ESC ~ J 30
            0x1B, 0x7E, 0x24, 0x00, 0x00, // ESC ~ $ 0 (left border)
            0x1B, 0x7E, 0x2A, 0x02, 0x00, 0x1F, 0x80, // ESC ~ * 2 [1F 80]
            0x1B, 0x7E, 0x24, 0x50, 0x09, // ESC ~ $ 2384 (right border at byte 298)
            0x1B, 0x7E, 0x2A, 0x02, 0x00, 0x01, 0xF8, // ESC ~ * 2 [01 F8]
            0x1B, 0x7E, 0x0A, // ESC ~ \n (1 linefeed)
            0x1B, 0x7E, 0x0C, // ESC ~ \f
          ]),
        ),
      );
    });
  });

  group('4.7 End-to-End PrinterSession State Machine & PTT Template Tests', () {
    test('Executes complete single-page print state machine over MockPrinterTransport', () async {
      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34 // QL
        ..[4] = 0x41 // 'A' (QL-820NWB -> index 14 in qlModelTable -> ID 53)
        ..[9] = 0x04 // Ready
        ..[10] = 62 // Default first QL paper in qlStandardPaperList is W62 (62mm continuous roll)
        ..[11] = 0x0A; // Continuous roll

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // When session sends ESC i S (1B 69 53), reply with 32-byte ready status
          if (written.length == 3 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x53) {
            transport.simulateIncoming(readyPacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final rgba = Uint8List(16 * 8 * 4)..fillRange(0, 16 * 8 * 4, 0xFF);
      // Draw a dark bar at top row
      for (int i = 0; i < 16 * 4; i += 4) {
        rgba[i] = 0;
        rgba[i + 1] = 0;
        rgba[i + 2] = 0;
      }

      final result = await session.printImage(
        rgba,
        16,
        8,
        const PrintSettings(
          modelId: 53,
          pollCompletionAfterPrint: true,
        ),
      );

      expect(result.isSuccess, isTrue);
      expect(result.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(result.bytesTransmitted, greaterThan(80));
      expect(
        result.stateHistory,
        containsAllInOrder([
          PrinterSessionState.connecting,
          PrinterSessionState.connected,
          PrinterSessionState.inquiringStatus,
          PrinterSessionState.statusValid,
          PrinterSessionState.initializing,
          PrinterSessionState.configuringMedia,
          PrinterSessionState.streamingRaster,
          PrinterSessionState.finalizingPage,
          PrinterSessionState.pollingJobEnd,
          PrinterSessionState.jobComplete,
        ]),
      );
    });

    test('Aborts print job immediately when pre-print status reports Cover Open', () async {
      final coverOpenPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34
        ..[4] = 0x39
        ..[8] = 0x01; // Cover Open

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(coverOpenPacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final rgba = Uint8List(8 * 8 * 4);
      final result = await session.printImage(rgba, 8, 8);

      expect(result.isSuccess, isFalse);
      expect(result.errorCode, equals(BrotherErrorCodes.errorCoverOpen));
      expect(session.state, equals(PrinterSessionState.errorAborted));
    });

    test('Aborts before streaming raster data when wrong paper is selected on QL-1110NWB (PrintStatusManager::checkPaper)', () async {
      // Physical printer (QL-1110NWB, modelId 55) has 62mm continuous roll (W62) loaded
      final ql1110With62mmPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42 // 'B'
        ..[3] = 0x34 // '4' (QL)
        ..[4] = 0x44 // 'D' (QL-1110NWB -> modelId 55)
        ..[9] = 0x04 // Ready
        ..[10] = 62 // 62mm tape loaded in printer
        ..[11] = 0x0A // Continuous roll
        ..[17] = 0;

      final writtenChunks = <Uint8List>[];
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          writtenChunks.add(Uint8List.fromList(written));
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(ql1110With62mmPacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 55);
      final rgba = Uint8List(16 * 8 * 4);

      // User selected W103 (103mm roll, paperId 49) while 62mm roll is in the printer:
      final result = await session.printImage(
        rgba,
        16,
        8,
        const PrintSettings(
          modelId: 55, // QL-1110NWB
          paperId: 49, // W103 (103mm continuous roll)
        ),
      );

      expect(result.isSuccess, isFalse);
      expect(result.errorCode, equals(BrotherErrorCodes.errorWrongLabel)); // 32 (0x20)
      expect(result.message, contains('W62'));
      expect(result.message, contains('W103'));
      // Must abort before sending any print data (only the 3-byte ESC i S status request was sent),
      // preventing the printer firmware from faulting and flashing its red LED!
      expect(writtenChunks.length, equals(1));
      expect(result.bytesTransmitted, equals(0));
      expect(session.state, equals(PrinterSessionState.errorAborted));
    });

    test('Aborts when no media is loaded (code 13) or connected model mismatches target model (code 2)', () async {
      // 1. No media in QL-1110NWB (mediaWidthMm == 0, mediaType == 0)
      final emptyMediaPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34
        ..[4] = 0x44; // QL-1110NWB, no media

      final mockEmpty = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(emptyMediaPacket);
          }
        },
      );
      final sessionEmpty = PrinterSession(transport: mockEmpty, modelId: 55);
      final resEmpty = await sessionEmpty.printImage(
        Uint8List(8 * 8 * 4),
        8,
        8,
        const PrintSettings(modelId: 55, paperId: 49),
      );
      expect(resEmpty.isSuccess, isFalse);
      expect(resEmpty.errorCode, equals(BrotherErrorCodes.errorPaperEmpty)); // 13 (0x0D)
      expect(resEmpty.message, contains('No media is in the printer'));

      // 2. Model mismatch: QL-820NWB (0x34, 0x41 -> ID 53) connected when target is QL-1110NWB (ID 55)
      final wrongModelPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34
        ..[4] = 0x41 // QL-820NWB
        ..[10] = 62
        ..[11] = 0x0A;

      final mockWrongModel = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(wrongModelPacket);
          }
        },
      );
      final sessionWrongModel =
          PrinterSession(transport: mockWrongModel, modelId: 55);
      final resWrongModel = await sessionWrongModel.printImage(
        Uint8List(8 * 8 * 4),
        8,
        8,
        const PrintSettings(modelId: 55, paperId: 16),
      );
      expect(resWrongModel.isSuccess, isFalse);
      expect(resWrongModel.errorCode, equals(BrotherErrorCodes.errorNotSameModel)); // 2
      expect(resWrongModel.message, contains('QL-820NWB'));
      expect(resWrongModel.message, contains('QL-1110NWB'));
    });

    test('PttSession generates ^II, ^TS, ^OS, ^ON, ^DI, ^FF sequences and CSV database', () async {
      final mock = MockPrinterTransport();
      await mock.connect();

      final ptt = PttSession()
        ..initialize(12, settings: const TemplatePrintSettings(templateKey: 12, copies: 2))
        ..replaceText('HELLO')
        ..replaceTextByIndex(3, 'IDX3')
        ..replaceTextByName('PRICE', '\$9.99');

      final payload = await ptt.print(mock);
      final asciiStr = String.fromCharCodes(payload);
      expect(asciiStr, startsWith('^II^TS012^CN002^DI'));
      expect(asciiStr, contains('^OS03^DI'));
      expect(asciiStr, contains('^ONPRICE\x00^DI'));
      expect(asciiStr, endsWith('^FF'));

      // CSV Database serialization with trailing checksum
      final dbPayload = DatabaseManager.serializeCsvDatabase('ID,Name\n1,Alice\n2,Bob');
      expect(Pd3Checksum.verifyWithTrailingChecksum(dbPayload), isTrue);

      // Wi-Fi Direct key <= 64B guard
      expect(
        () => PrinterSettingManager.buildWifiDirectPassphraseCommand('A' * 65),
        throwsArgumentError,
      );
      expect(
        PrinterSettingManager.buildWifiDirectPassphraseCommand('ValidPass123').sublist(0, 5),
        equals([0x1B, 0x69, 0x58, 0x2A, 0x31]),
      );
    });

    test('printMultiPage PT-P910BT halfCut/cutAtEnd flags and waits for all page completions', () async {
      // PT-P910BT (modelId 68, series byte 0x50 'P', model byte 0x78 'x')
      // Ready status packet: mediaWidthMm = 36 (0x24), mediaType = 0x01 (laminated)
      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x30
        ..[4] = 0x78
        ..[10] = 36 // 36mm tape
        ..[11] = 0x01 // Laminated tape
        ..[18] = 0x00; // statusType 0x00 (Reply to status request)

      final printDonePacket = Uint8List.fromList(readyPacket)..[18] = 0x01;
      final List<Uint8List> writes = <Uint8List>[];

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          writes.add(written);
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(readyPacket);
          } else if (written.length > 10) {
            // Simulate 3 sequential page-complete notifications for the 3-page job
            transport.simulateIncoming(printDonePacket);
            transport.simulateIncoming(printDonePacket);
            transport.simulateIncoming(printDonePacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 68);
      final rgba = Uint8List(16 * 8 * 4)..fillRange(0, 16 * 8 * 4, 0xFF);
      final result = await session.printMultiPage(
        List<Uint8List>.filled(3, rgba),
        16,
        8,
        const PrintSettings(
          modelId: 68,
          paperId: 28, // PT W36
          autoCut: false,
          halfCut: true,
          cutAtEnd: true,
          pollCompletionAfterPrint: true,
        ),
      );

      expect(result.isSuccess, isTrue);
      // Verify all 3 printDonePackets were consumed (next read times out)
      await expectLater(
        mock.readExact(32, timeout: const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );

      // Verify ESC i K (0x1B 0x69 0x4B <flags>) and ESC i M (0x1B 0x69 0x4D <flags>) per page:
      // All pages: halfCut (0x04) + cutAtEnd (0x08) = 0x0C, autoCut=false (0x00)
      final jobBytes = writes.last;
      final escIKFlags = <int>[];
      final escIMFlags = <int>[];
      for (int i = 0; i <= jobBytes.length - 4; i++) {
        if (jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x4B) {
          escIKFlags.add(jobBytes[i + 3]);
        } else if (jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x4D) {
          escIMFlags.add(jobBytes[i + 3]);
        }
      }
      expect(escIKFlags, equals([0x0C, 0x0C, 0x0C]));
      expect(escIMFlags, equals([0x00, 0x00, 0x00]));
    });

    test('PrintSettings.copies <= 0 returns errorInvalidParameter without writing', () async {
      final writes = <Uint8List>[];
      final mock = MockPrinterTransport(
        onWrite: (written, _) => writes.add(written),
      );
      final session = PrinterSession(transport: mock, modelId: 53);
      final rgba = Uint8List(8 * 4 * 4);

      for (final invalidCopies in [0, -1, -5]) {
        final res = await session.printImage(
          rgba,
          8,
          4,
          PrintSettings(
            modelId: 53,
            paperId: 16,
            copies: invalidCopies,
            verifyStatusBeforePrint: false,
          ),
        );
        expect(res.isSuccess, isFalse);
        expect(res.errorCode, equals(BrotherErrorCodes.errorInvalidParameter));
        expect(res.bytesTransmitted, equals(0));
      }
      expect(writes, isEmpty);
    });

    test('PrintSettings.copies repeats single page with 0x0C/0x1A framing and polls all copies', () async {
      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34
        ..[4] = 0x41 // QL-820NWB (ID 53)
        ..[10] = 62
        ..[11] = 0x0A
        ..[18] = 0x00;
      final printDonePacket = Uint8List.fromList(readyPacket)..[18] = 0x01;
      final writes = <Uint8List>[];

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          writes.add(written);
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(readyPacket);
          } else if (written.length > 10) {
            // 3 copies -> 3 completion notifications
            transport.simulateIncoming(printDonePacket);
            transport.simulateIncoming(printDonePacket);
            transport.simulateIncoming(printDonePacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final rgba = Uint8List(16 * 6 * 4)..fillRange(0, 16 * 6 * 4, 0xFF);
      final result = await session.printImage(
        rgba,
        16,
        6,
        const PrintSettings(
          modelId: 53,
          paperId: 16,
          copies: 3,
          verifyStatusBeforePrint: true,
          pollCompletionAfterPrint: true,
        ),
      );

      expect(result.isSuccess, isTrue);
      // All 3 printDonePackets were consumed
      await expectLater(
        mock.readExact(32, timeout: const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );

      final jobBytes = writes.last;
      // ESC i a 0x01 (raster mode init) emitted exactly once
      int rasterModeInitCount = 0;
      // ESC i ! 0x00 (change status mode) emitted only on first output page
      int statusNotifyCount = 0;
      // ESC i z (13 bytes: 1B 69 7A <valid> <type> <w> <l> <lines4B> <pageType> 0x00)
      final escIzPageTypes = <int>[];
      final escIzOffsets = <int>[];

      for (int i = 0; i <= jobBytes.length - 4; i++) {
        if (jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x61 &&
            jobBytes[i + 3] == 0x01) {
          rasterModeInitCount++;
        } else if (jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x21 &&
            jobBytes[i + 3] == 0x00) {
          statusNotifyCount++;
        } else if (i <= jobBytes.length - 13 &&
            jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x7A) {
          escIzOffsets.add(i);
          escIzPageTypes.add(jobBytes[i + 11]);
        }
      }

      expect(rasterModeInitCount, equals(1));
      expect(statusNotifyCount, equals(1));
      expect(escIzPageTypes, equals([0, 1, 1]));
      // Intermediate copies terminate with 0x0C (right before next ESC i z), final copy with 0x1A
      expect(jobBytes[escIzOffsets[1] - 1], equals(0x0C));
      expect(jobBytes[escIzOffsets[2] - 1], equals(0x0C));
      expect(jobBytes.last, equals(0x1A));
    });

    test('PrintSettings.copies emits uncollated [P0, P0, P1, P1] order for multi-page jobs', () async {
      final writes = <Uint8List>[];
      final mock = MockPrinterTransport(
        onWrite: (written, _) => writes.add(written),
      );
      final session = PrinterSession(transport: mock, modelId: 53);

      // Two pages with distinct heights (5 lines and 9 lines) so ESC i z rasterLineCount proves order
      final page0 = DecodedRgbaImage(
        rgbaPixels: Uint8List(16 * 5 * 4),
        width: 16,
        height: 5,
      );
      final page1 = DecodedRgbaImage(
        rgbaPixels: Uint8List(16 * 9 * 4),
        width: 16,
        height: 9,
      );

      final result = await session.printDecodedPages(
        [page0, page1],
        const PrintSettings(
          modelId: 53,
          paperId: 16,
          copies: 2,
          verifyStatusBeforePrint: false,
        ),
      );

      expect(result.isSuccess, isTrue);
      final jobBytes = writes.single;
      final lineCounts = <int>[];
      final pageTypes = <int>[];
      final escIzOffsets = <int>[];

      for (int i = 0; i <= jobBytes.length - 13; i++) {
        if (jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x7A) {
          escIzOffsets.add(i);
          final lines = jobBytes[i + 7] |
              (jobBytes[i + 8] << 8) |
              (jobBytes[i + 9] << 16) |
              (jobBytes[i + 10] << 24);
          lineCounts.add(lines);
          pageTypes.add(jobBytes[i + 11]);
        }
      }

      // Uncollated: [P0 (5 lines), P0 (5 lines), P1 (9 lines), P1 (9 lines)]
      expect(lineCounts, equals([5, 5, 9, 9]));
      expect(pageTypes, equals([0, 1, 1, 1]));
      expect(jobBytes[escIzOffsets[1] - 1], equals(0x0C));
      expect(jobBytes[escIzOffsets[2] - 1], equals(0x0C));
      expect(jobBytes[escIzOffsets[3] - 1], equals(0x0C));
      expect(jobBytes.last, equals(0x1A));
    });

    test('PrintSettings.copies on PJ series emits start command once and default mode once at end', () async {
      final writes = <Uint8List>[];
      final mock = MockPrinterTransport(
        onWrite: (written, _) => writes.add(written),
      );
      // PJ-773 (modelId 29)
      final session = PrinterSession(transport: mock, modelId: 29);
      final rgba = Uint8List(16 * 4 * 4);

      final result = await session.printImage(
        rgba,
        16,
        4,
        const PrintSettings(
          modelId: 29,
          copies: 2,
          verifyStatusBeforePrint: false,
        ),
      );

      expect(result.isSuccess, isTrue);
      final jobBytes = writes.single;

      // Count ESC ~ d (density command inside createPjStartPageCommand) -> should be 1
      int pjDensityCmdCount = 0;
      // Count ESC ~ l (paper length command, emitted in start page AND common page) -> should be 2
      int pjPaperLengthCmdCount = 0;
      // Count ESC i a 0xFF (setDefaultModeCommand) -> should be 1, at the very end
      int defaultModeCount = 0;

      for (int i = 0; i <= jobBytes.length - 3; i++) {
        if (jobBytes[i] == 0x1B && jobBytes[i + 1] == 0x7E) {
          if (jobBytes[i + 2] == 0x64) pjDensityCmdCount++;
          if (jobBytes[i + 2] == 0x6C) pjPaperLengthCmdCount++;
        } else if (i <= jobBytes.length - 4 &&
            jobBytes[i] == 0x1B &&
            jobBytes[i + 1] == 0x69 &&
            jobBytes[i + 2] == 0x61 &&
            jobBytes[i + 3] == 0xFF) {
          defaultModeCount++;
        }
      }

      expect(pjDensityCmdCount, equals(1));
      expect(pjPaperLengthCmdCount, equals(2));
      expect(defaultModeCount, equals(1));
      expect(
        jobBytes.sublist(jobBytes.length - 4),
        equals([0x1B, 0x69, 0x61, 0xFF]),
      );
    });
  });
}

