import 'dart:io';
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

    test('Synthesizes custom paper command & validates label truncation', () {
      const info = CustomPaperInfo(
        labelName: 'VERY_LONG_CUSTOM_LABEL_NAME_EXCEEDING_31_CHARS',
        tapeWidthMm: 62,
        widthDots: 720,
        lengthDots: 1200,
      );
      expect(info.sanitizedLabelName.length, equals(31));
      final res = CustomPaperCommandBuilder.create(info);
      expect(res.isSuccess, isTrue);
      expect(res.commandBytes.sublist(0, 4), equals([0x1B, 0x69, 0x55, 0x64]));
      expect(res.commandBytes[6], equals(0x62)); // BCD for 62mm
      expect(res.commandBytes.sublist(7, 9), equals([0x02, 0xD0])); // 720 BE
      expect(res.commandBytes.sublist(9, 11), equals([0x04, 0xB0])); // 1200 BE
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

