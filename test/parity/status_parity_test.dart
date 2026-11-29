import 'package:universal_io/io.dart';
import 'dart:typed_data';
import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

Uint8List _buildPacket({
  int series = 0x34,
  int model = 0x39,
  int b7 = 0x00,
  int b8 = 0x00,
  int b9 = 0x00,
}) {
  final pkt = Uint8List(32);
  pkt[0] = 0x80;
  pkt[1] = 0x20;
  pkt[2] = 0x42; // 'B'
  pkt[3] = series;
  pkt[4] = model;
  pkt[5] = 0x30;
  pkt[6] = 0x04;
  pkt[7] = b7;
  pkt[8] = b8;
  pkt[9] = b9;
  pkt[10] = 62;
  pkt[11] = 0x0A;
  return pkt;
}

void main() {
  group('4.2 Status Packet Bitmask & Error Code Vectors (ST-01..ST-18)', () {
    test('Parses 32-byte ready status packet identically to JNI (ST-01)', () async {
      final bytes = await File('test/fixtures/status_packets/ready_32b.bin').readAsBytes();
      final status = StatusParser.parse(bytes);

      expect(status.errorCode, equals(1)); // ERROR_NONE
      expect(status.isReady, isTrue);
      expect(status.isCoverOpen, isFalse);
      expect(status.isPaperJam, isFalse);
      expect(status.modelId, equals(52)); // QL-810W (series 0x34, model 0x39 -> index 6 -> ID 52)
      expect(status.modelName, equals('QL-810W'));
      expect(status.mediaWidthMm, equals(62));
      expect(status.toJson(), contains('"modelName":"QL-810W"'));
    });

    test('Replicates exact SDK bug on dual concurrent error flags (ST-13)', () async {
      final bytes = await File('test/fixtures/status_packets/dual_error_32b.bin').readAsBytes();
      final bugCompatible = StatusParser.parse(bytes, mode: StatusParseMode.sdkBugCompatible);
      final enhanced = StatusParser.parse(bytes, mode: StatusParseMode.enhancedBitmask);

      expect(bugCompatible.errorCode, equals(1)); // Ignored due to == bug on 0x05!
      expect(enhanced.errorCode, equals(4)); // ERROR_COVER_OPEN
      expect(enhanced.isCoverOpen, isTrue);
      expect(enhanced.isPaperJam, isTrue);
    });

    test('Validates all 18 Status Packet Error Vectors (ST-01 through ST-18)', () {
      final vectors = <({String id, int b7, int b8, int b9, int bugErr, int enhErr})>[
        (id: 'ST-01', b7: 0x00, b8: 0x00, b9: 0x04, bugErr: 1, enhErr: 1),
        (id: 'ST-02', b7: 0x00, b8: 0x01, b9: 0x00, bugErr: 4, enhErr: 4),
        (id: 'ST-03', b7: 0x00, b8: 0x02, b9: 0x00, bugErr: 4, enhErr: 4),
        (id: 'ST-04', b7: 0x00, b8: 0x04, b9: 0x00, bugErr: 8, enhErr: 8),
        (id: 'ST-05', b7: 0x00, b8: 0x08, b9: 0x00, bugErr: 5, enhErr: 5),
        (id: 'ST-06', b7: 0x00, b8: 0x20, b9: 0x00, bugErr: 6, enhErr: 6),
        (id: 'ST-07', b7: 0x00, b8: 0x40, b9: 0x00, bugErr: 9, enhErr: 9),
        (id: 'ST-08', b7: 0x00, b8: 0x80, b9: 0x00, bugErr: 12, enhErr: 12),
        (id: 'ST-09', b7: 0x00, b8: 0x00, b9: 0x01, bugErr: 32, enhErr: 32),
        (id: 'ST-10', b7: 0x00, b8: 0x00, b9: 0x02, bugErr: 44, enhErr: 44),
        (id: 'ST-11', b7: 0x00, b8: 0x00, b9: 0x10, bugErr: 31, enhErr: 31),
        (id: 'ST-12', b7: 0x00, b8: 0x00, b9: 0x20, bugErr: 7, enhErr: 7),
        (id: 'ST-13', b7: 0x00, b8: 0x05, b9: 0x00, bugErr: 1, enhErr: 4),
        (id: 'ST-14', b7: 0x14, b8: 0x00, b9: 0x00, bugErr: 46, enhErr: 46),
        (id: 'ST-15', b7: 0x1D, b8: 0x00, b9: 0x00, bugErr: 49, enhErr: 49),
        (id: 'ST-16', b7: 0x1E, b8: 0x00, b9: 0x00, bugErr: 50, enhErr: 50),
        (id: 'ST-17', b7: 0x1F, b8: 0x00, b9: 0x00, bugErr: 51, enhErr: 51),
        (id: 'ST-18', b7: 0x23, b8: 0x00, b9: 0x00, bugErr: 54, enhErr: 54),
      ];

      for (final v in vectors) {
        final pkt = _buildPacket(b7: v.b7, b8: v.b8, b9: v.b9);
        final bugRes = StatusParser.parse(pkt, mode: StatusParseMode.sdkBugCompatible);
        final enhRes = StatusParser.parse(pkt, mode: StatusParseMode.enhancedBitmask);

        expect(bugRes.errorCode, equals(v.bugErr), reason: '${v.id} bug-compatible mode');
        expect(enhRes.errorCode, equals(v.enhErr), reason: '${v.id} enhanced bitmask mode');
      }
    });

    test('Parses mediaLengthMm from byte 17 (0x11) and detects loaded paper via PrintStatusManager::getLabelInfo', () {
      // Die-cut W62H100 (62mm x 100mm) on QL-1110NWB (0x34, 0x44 -> modelId 55)
      final pkt = _buildPacket(series: 0x34, model: 0x44)
        ..[10] = 62 // 62mm width
        ..[11] = 0x0B // Die-cut
        ..[12] = 0x00 // Reserved
        ..[17] = 100; // 100mm length in byte 17 (DAT_003bc450._1_1_)

      final status = StatusParser.parse(pkt);
      expect(status.modelId, equals(55));
      expect(status.mediaWidthMm, equals(62));
      expect(status.mediaLengthMm, equals(100));
      expect(status.mediaType, equals(0x0B));

      final loaded = PaperDatabase.detectLoadedPaper(
        55,
        mediaWidthMm: status.mediaWidthMm,
        mediaLengthMm: status.mediaLengthMm,
        mediaType: status.mediaType,
      );
      expect(loaded, isNotNull);
      expect(loaded!.paperId, equals(10)); // W62H100 (enumId 10)
      expect(loaded.paperName, equals('W62H100'));

      // Check notification / phase-change error evaluation (checkNotification & checkPhaseChange)
      final coverNotifPkt = _buildPacket(series: 0x34, model: 0x44)
        ..[18] = 0x05 // Notification statusType
        ..[22] = 0x01; // Cover open notification
      expect(
        StatusParser.parse(coverNotifPkt).errorCode,
        equals(BrotherErrorCodes.errorCoverOpenDuringPrint), // 31
      );

      final coolingNotifPkt = _buildPacket(series: 0x34, model: 0x44)
        ..[18] = 0x05
        ..[22] = 0x03; // Overheat cooling started
      expect(
        StatusParser.parse(coolingNotifPkt).errorCode,
        equals(BrotherErrorCodes.errorOverheat), // 7
      );
    });
  });
}

