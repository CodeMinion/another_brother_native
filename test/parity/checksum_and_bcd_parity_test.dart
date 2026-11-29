import 'package:universal_io/io.dart';
import 'dart:typed_data';
import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

void main() {
  group('4.3 Additive Checksum Modulo 65,536 Vectors (CK-01..CK-07)', () {
    test('CK-01: Empty Payload -> 0x0000 [0x00, 0x00]', () {
      final empty = Uint8List(0);
      expect(Pd3Checksum.computeValue(empty), equals(0x0000));
      expect(Pd3Checksum.computeBytes(empty), equals(Uint8List.fromList([0x00, 0x00])));
    });

    test('CK-02: Standard Mode Command (1B 69 61 01) -> 0x00E6 [0xE6, 0x00]', () {
      final cmd = CommandCreator.setRasterModeCommand;
      expect(Pd3Checksum.computeValue(cmd), equals(230)); // 0x00E6
      expect(Pd3Checksum.computeBytes(cmd), equals(Uint8List.fromList([0xE6, 0x00])));
    });

    test('CK-03: Small Raster Strip (0xAA * 100) -> 0x4268 [0x68, 0x42]', () {
      final buf = Uint8List(100)..fillRange(0, 100, 0xAA);
      expect(Pd3Checksum.computeValue(buf), equals(0x4268));
      expect(Pd3Checksum.computeBytes(buf), equals(Uint8List.fromList([0x68, 0x42])));
    });

    test('CK-04: Max Non-Wrapping Buffer (0xFF * 257) -> 0xFFFF [0xFF, 0xFF]', () {
      final buf = Uint8List(257)..fillRange(0, 257, 0xFF);
      expect(Pd3Checksum.computeValue(buf), equals(0xFFFF));
      expect(Pd3Checksum.computeBytes(buf), equals(Uint8List.fromList([0xFF, 0xFF])));
    });

    test('CK-05: Exact Modulo Wrap Overflow (0x01 * 65536) -> 0x0000 [0x00, 0x00]', () {
      final buf = Uint8List(65536)..fillRange(0, 65536, 0x01);
      expect(Pd3Checksum.computeValue(buf), equals(0x0000));
      expect(Pd3Checksum.computeBytes(buf), equals(Uint8List.fromList([0x00, 0x00])));
    });

    test('CK-06: High-Volume Overflow (0x01 * 70000 fixture) -> 0x1170 [0x70, 0x11]', () async {
      final buf = await File('test/fixtures/checksums/large_payload_70k.bin').readAsBytes();
      expect(buf.length, equals(70000));
      expect(Pd3Checksum.computeValue(buf), equals(0x1170));
      expect(Pd3Checksum.computeBytes(buf), equals(Uint8List.fromList([0x70, 0x11])));
    });

    test('CK-07: Large Multi-Page PRN (0xFF * 100000) -> 0x1960 [0x60, 0x19]', () {
      final buf = Uint8List(100000)..fillRange(0, 100000, 0xFF);
      expect(Pd3Checksum.computeValue(buf), equals(0x1960));
      expect(Pd3Checksum.computeBytes(buf), equals(Uint8List.fromList([0x60, 0x19])));
      final withCk = Pd3Checksum.appendChecksum(buf);
      expect(Pd3Checksum.verifyWithTrailingChecksum(withCk), isTrue);
    });
  });

  group('4.6 Custom Paper BCD & Big-Endian Conversion Vectors (CP-01..CP-04)', () {
    test('Validates BCD and Big-Endian 16-bit split across CP-01..CP-04', () {
      final vectors = <({
        String id,
        int decInput,
        int expectedBcd,
        int dotsInput,
        List<int> expectedBe,
      })>[
        (id: 'CP-01', decInput: 12, expectedBcd: 0x12, dotsInput: 1200, expectedBe: [0x04, 0xB0]),
        (id: 'CP-02', decInput: 25, expectedBcd: 0x25, dotsInput: 720, expectedBe: [0x02, 0xD0]),
        (id: 'CP-03', decInput: 62, expectedBcd: 0x62, dotsInput: 1417, expectedBe: [0x05, 0x89]),
        (id: 'CP-04', decInput: 99, expectedBcd: 0x99, dotsInput: 3000, expectedBe: [0x0B, 0xB8]),
      ];

      for (final v in vectors) {
        expect(
          CustomPaperInfo.convertToHexadecimalFromDecimal(v.decInput),
          equals(v.expectedBcd),
          reason: '${v.id} BCD conversion',
        );
        expect(
          CustomPaperInfo.devideUint16DataInto2Uint8Data(v.dotsInput),
          equals(Uint8List.fromList(v.expectedBe)),
          reason: '${v.id} Big-Endian split',
        );
      }
    });

    test('Synthesizes authentic 156-byte custom paper command & validates label truncation', () {
      const info = CustomPaperInfo(
        labelName: 'VERY_LONG_CUSTOM_LABEL_NAME_EXCEEDING_31_CHARS',
        tapeWidthMm: 62,
        widthDots: 720,
        lengthDots: 1200,
      );
      expect(info.sanitizedLabelName.length, equals(31));
      final res = CustomPaperCommandBuilder.create(info, modelId: 60); // RJ-4250WB
      expect(res.isSuccess, isTrue);
      expect(res.commandBytes.length, equals(156));
      // Prefix: ESC i a 0x01
      expect(res.commandBytes.sublist(0, 4), equals([0x1B, 0x69, 0x61, 0x01]));
      // Header: ESC i U O 0x10 [series=0x37] [model=0x44] 0x00 [len=132 LE]
      expect(
        res.commandBytes.sublist(4, 16),
        equals([0x1B, 0x69, 0x55, 0x4F, 0x10, 0x37, 0x44, 0x00, 0x84, 0x00, 0x00, 0x00]),
      );
      // Body header: ESC i U w 0x01
      expect(res.commandBytes.sublist(20, 25), equals([0x1B, 0x69, 0x55, 0x77, 0x01]));
      // Suffix: ESC i a 0xFF
      expect(res.commandBytes.sublist(152, 156), equals([0x1B, 0x69, 0x61, 0xFF]));

      final parsed = CustomPaperBinParser.tryParse(res.commandBytes, dpi: 203);
      expect(parsed, isNotNull);
      expect(parsed!.seriesCode, equals(0x37));
      expect(parsed.modelCode, equals(0x44));
      expect(parsed.tapeWidthMm, equals(62));
      expect(parsed.widthDots, equals(720));
      expect(parsed.lengthDots, equals(1200));
      expect(parsed.rightPinOffsetDots, equals((832 - 720) ~/ 2)); // 56 dots
      expect(parsed.isContinuousRoll, isFalse);
    });

    test('Synthesizes custom roll/die-cut/mark-roll via legacy factory API & matches PrinterSession wire stream', () async {
      // Legacy example:
      // CustomPaperInfo.newCustomRollPaper(Model.RJ_4250WB (60), Unit.Mm, 102.0, 0.0, 0.0, 0.0)
      final rollInfo = CustomPaperInfo.newCustomRollPaper(
        60, // RJ-4250WB
        Unit.Mm,
        102.0,
        0.0,
        0.0,
        0.0,
      );
      final rollCmd = CustomPaperCommandBuilder.create(rollInfo);
      expect(rollCmd.isSuccess, isTrue);
      expect(rollCmd.commandBytes.length, equals(156));

      final rollParsed = CustomPaperBinParser.tryParse(rollCmd.commandBytes, dpi: 203);
      expect(rollParsed, isNotNull);
      expect(rollParsed!.seriesCode, equals(0x37));
      expect(rollParsed.modelCode, equals(0x44));
      expect(rollParsed.tapeWidthMm, equals(102));
      expect(rollParsed.tapeLengthMm, equals(0));
      expect(rollParsed.widthDots, equals(815)); // convertToDotFromMm(102.0, 203)
      expect(rollParsed.rightPinOffsetDots, equals(8)); // (832 - 815) ~/ 2
      expect(rollParsed.feedMarginDots, equals(24)); // default 3.0mm @ 203dpi
      expect(rollParsed.metricDisplayName, equals('102mm'));
      expect(rollParsed.inchDisplayName, equals('4.02"'));
      expect(rollParsed.isContinuousRoll, isTrue);

      // Die-cut paper in inches on TD-4550DNWB (modelId 65, 300 DPI, 1280 pins)
      final dieCutInfo = CustomPaperInfo.newCustomDieCutPaper(
        'TD_4550DNWB',
        Unit.Inch,
        4.0,
        6.0,
        0.05,
        0.05,
        0.1,
        0.1,
        0.12,
      );
      final dieCutCmd = CustomPaperCommandBuilder.create(dieCutInfo);
      expect(dieCutCmd.isSuccess, isTrue);
      expect(dieCutCmd.commandBytes.length, equals(156));
      final dieCutParsed = CustomPaperBinParser.tryParse(dieCutCmd.commandBytes, dpi: 300);
      expect(dieCutParsed, isNotNull);
      expect(dieCutParsed!.seriesCode, equals(0x35));
      expect(dieCutParsed.modelCode, equals(0x42));
      expect(dieCutParsed.tapeWidthMm, equals(102));
      expect(dieCutParsed.tapeLengthMm, equals(152));
      expect(dieCutParsed.widthDots, equals(1200 - 30)); // 1170
      expect(dieCutParsed.lengthDots, equals(1800 - 60)); // 1740
      expect(dieCutParsed.isContinuousRoll, isFalse);

      // Verify PrinterSession treats customPaperInfo identically to customPaperCommandBytes
      final rgba = Uint8List.fromList(List<int>.filled(16 * 8 * 4, 0));
      for (int i = 0; i < rgba.length; i += 4) {
        rgba[i + 3] = 255; // opaque black pixels
      }

      final transportInfo = MockPrinterTransport();
      final sessionInfo = PrinterSession(transport: transportInfo, modelId: 60);
      final resInfo = await sessionInfo.printImage(
        rgba,
        16,
        8,
        PrintSettings(
          modelId: 60,
          customPaperInfo: rollInfo,
          verifyStatusBeforePrint: false,
        ),
      );
      expect(resInfo.isSuccess, isTrue);

      final transportBytes = MockPrinterTransport();
      final sessionBytes = PrinterSession(transport: transportBytes, modelId: 60);
      final resBytes = await sessionBytes.printImage(
        rgba,
        16,
        8,
        PrintSettings(
          modelId: 60,
          customPaperCommandBytes: rollCmd.commandBytes,
          verifyStatusBeforePrint: false,
        ),
      );
      expect(resBytes.isSuccess, isTrue);

      final sentInfo = transportInfo.sentBuffer.toBytes();
      final sentBytes = transportBytes.sentBuffer.toBytes();
      expect(sentInfo, equals(sentBytes));
      // Verify 350 zero-byte preamble followed immediately by the 156-byte custom paper definition
      expect(sentInfo.sublist(350, 350 + 156), equals(rollCmd.commandBytes));
    });

    test('Parses RJ4250WB-RD4inch.bin with 100% BasePrinter::getCustomPaperinfo parity', () async {
      final assetFile = File('example/assets/custom_paper/RJ4250WB-RD4inch.bin');
      final binBytes = await assetFile.readAsBytes();
      expect(binBytes.length, equals(156));

      final def = CustomPaperBinParser.tryParse(binBytes, dpi: 203);
      expect(def, isNotNull);
      expect(def!.paperId, equals(0xFE)); // 254 (CUSTOM)
      expect(def.seriesCode, equals(0x37)); // '7' (RJ-4000 series)
      expect(def.modelCode, equals(0x44)); // 'D' (RJ-4250WB)
      expect(def.tapeWidthMm, equals(102)); // 102 mm (4 inch)
      expect(def.tapeLengthMm, equals(0)); // Continuous roll
      expect(def.rightPinOffsetDots, equals(22)); // 0x0016
      expect(def.rightPinOffsetBytes, equals(2)); // 22 >> 3
      expect(def.widthDots, equals(788)); // 0x0314 printable width dots
      expect(def.lengthDots, equals(0));
      expect(def.paperWidthDots, equals(815)); // (203 * 102 / 25.4).toInt()
      expect(def.marginLeftDots, equals(14)); // ((815 + 1) - 788) ~/ 2
      expect(def.feedMarginDots, equals(24)); // 0x0018
      expect(def.metricDisplayName, equals('102mm'));
      expect(def.inchDisplayName, equals('4"'));
      expect(def.isContinuousRoll, isTrue);
    });
  });
}

