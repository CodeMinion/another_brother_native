import 'dart:convert';
import 'package:universal_io/io.dart';
import 'dart:typed_data';
import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

void main() {
  group('Phase 1: Device Metadata, Boot Mode & Telemetry Parity Tests', () {
    test('getFirmVersion uses DC1 raster command (1B 69 11 49 56 00 01 00 00) and factory fallback', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // 1. DC1 Raster command: 1B 69 11 49 56 00 01 00 00 (9 bytes)
          if (written.length == 9 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x11 &&
              written[3] == 0x49 &&
              written[4] == 0x56) {
            // Respond with 5-byte DC1 header [0x80, 0x01, 0x00, 0x04, 0x00] + "1.23"
            transport.simulateIncoming(
              Uint8List.fromList([0x80, 0x01, 0x00, 0x04, 0x00, ...ascii.encode('1.23')]),
            );
          }
          // 2. Factory Variant 2 command: 1B 69 61 FA 55 0E 01 (7 bytes)
          if (written.length == 7 &&
              written[0] == 0x1B &&
              written[3] == 0xFA &&
              written[5] == 0x0E) {
            final resp16 = Uint8List(16);
            final str = ascii.encode('QL-820NWB V01.08');
            resp16.setRange(0, str.length, str);
            transport.simulateIncoming(resp16);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final dc1Ver = await session.getFirmVersion();
      expect(dc1Ver, equals('1.23'));
      expect(
        mock.sentPackets.first,
        equals(
          Uint8List.fromList([0x1B, 0x69, 0x11, 0x49, 0x56, 0x00, 0x01, 0x00, 0x00]),
        ),
      );

      mock.reset();
      final factoryVer = await session.getFirmVersion(
        commandType: FirmVerFactoryCommandType.factoryVariant2,
      );
      expect(factoryVer, equals('0108'));
      expect(
        mock.sentPackets.last,
        equals(CommandCreator.setDefaultModeCommand),
      );
    });

    test('getMediaVersion sends ESC i U v (1B 69 55 76) and validates length < 8', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 4 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x55 &&
              written[3] == 0x76) {
            transport.simulateIncoming(
              Uint8List.fromList([0x04, ...ascii.encode('2.01')]),
            );
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final mediaVer = await session.getMediaVersion();
      expect(mediaVer, equals('2.01'));

      // Verify invalid length (>= 8) returns empty string as in BasePrinter::getMediaVer (0x001ade80)
      final badMock = MockPrinterTransport(
        onWrite: (_, transport) {
          transport.simulateIncoming(Uint8List.fromList([0x09, 1, 2, 3, 4]));
        },
      );
      final badSession = PrinterSession(transport: badMock, modelId: 53);
      expect(await badSession.getMediaVersion(), isEmpty);
    });

    test('getSerialNumber supports both DC1 raster (1B 69 11 49 53 00 00 00) and ESC/P factory commands', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // DC1 Raster Serial Number: 1B 69 11 49 53 00 00 00
          if (written.length == 8 &&
              written[2] == 0x11 &&
              written[3] == 0x49 &&
              written[4] == 0x53) {
            final sn = ascii.encode('E78901234');
            transport.simulateIncoming(
              Uint8List.fromList([0x80, 0x01, 0x00, sn.length, 0x00, ...sn]),
            );
          }
          // ESC/P Serial Number: 1B 69 61 FA 55 0C 82 1B 69 61 FF
          if (written.length == 11 &&
              written[3] == 0xFA &&
              written[5] == 0x0C &&
              written[6] == 0x82) {
            final sn = ascii.encode('A12345678');
            transport.simulateIncoming(
              Uint8List.fromList([sn.length, ...sn]),
            );
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      expect(await session.getSerialNumber(), equals('E78901234'));
      expect(await session.getSerialNumber(useEscpCommand: true), equals('A12345678'));
    });

    test('getBootMode sends ESC i F i 0x01 (1B 69 46 69 01) and reads 1-byte mode', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 5 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x46 &&
              written[3] == 0x69 &&
              written[4] == 0x01) {
            transport.simulateIncoming(Uint8List.fromList([0x01]));
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      expect(await session.getBootMode(), equals(1));
    });

    test('getSystemReport sends ESC i X G (1B 69 58 47), reads 2B LE length, and sanitizes bytes > 0x7E to ?', () async {
      final rawPayload = Uint8List.fromList([
        ...ascii.encode('ROM VER 1.05 '),
        0x80,
        0xFF,
        ...ascii.encode(' END'),
      ]);
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 4 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x58 &&
              written[3] == 0x47) {
            final resp = BytesBuilder()
              ..addByte(rawPayload.length & 0xFF)
              ..addByte((rawPayload.length >> 8) & 0xFF)
              ..add(rawPayload);
            transport.simulateIncoming(resp.toBytes());
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final report = await session.getSystemReport();
      expect(report, equals('ROM VER 1.05 ?? END'));
    });
  });

  group('Phase 2: Template Directory, File Transfer & Firmware Flashing Parity Tests', () {
    test('getTemplateList sends ESC i F I + ESC i F L 0x00 and parses 64-byte TemplateHeader records', () async {
      // Build two 64-byte hardware TemplateHeader blocks (`FileTransfer::convertTemplateInfoFromByte` at `0x0023ce30`)
      final header1 = Uint8List(64);
      final bd1 = ByteData.sublistView(header1);
      header1[0] = 0x90;
      header1[1] = 0x40; // 64-byte stride
      bd1.setUint16(0x06, 0x0100, Endian.little); // Magic 0x0100
      bd1.setUint16(0x0C, 7, Endian.little); // key = 7
      bd1.setUint16(0x0E, 0x1234, Endian.little); // checksum
      bd1.setUint32(0x10, 2048, Endian.little); // fileSize = 2048
      // Windows FILETIME for 2024-01-15T00:00:00Z = (1705276800000 + 11644473600000) * 10000 = 133497504000000000
      bd1.setUint64(0x14, 133497504000000000, Endian.little);
      final name1 = ascii.encode('SHIPPING_LBL');
      header1.setRange(0x20, 0x20 + name1.length, name1);

      final header2 = Uint8List(64);
      final bd2 = ByteData.sublistView(header2);
      header2[0] = 0x90;
      header2[1] = 0x40;
      bd2.setUint16(0x06, 0x0100, Endian.little);
      bd2.setUint16(0x0C, 12, Endian.little); // key = 12
      bd2.setUint32(0x10, 4096, Endian.little);
      final name2 = ascii.encode('PRICE_TAG');
      header2.setRange(0x20, 0x20 + name2.length, name2);

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // When ESC i F L 0x00 arrives, reply with 2B LE count (2) + 128 bytes
          if (written.length == 5 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x46 &&
              written[3] == 0x4C &&
              written[4] == 0x00) {
            final b = BytesBuilder()
              ..add(const [0x02, 0x00]) // count = 2
              ..add(header1)
              ..add(header2);
            transport.simulateIncoming(b.toBytes());
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);
      final res = await session.getTemplateList();
      expect(res.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(res.templates.length, equals(2));
      expect(res.templates[0].key, equals(7));
      expect(res.templates[0].name, equals('SHIPPING_LBL'));
      expect(res.templates[0].fileSize, equals(2048));
      expect(res.templates[0].modifiedDate?.year, equals(2024));
      expect(res.templates[1].key, equals(12));
      expect(res.templates[1].name, equals('PRICE_TAG'));
      expect(res.templates[1].fileSize, equals(4096));

      // Verify count == 0 returns errorTemplateNotExist (0x2A = 42)
      final emptyMock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 5 && written[3] == 0x4C) {
            transport.simulateIncoming(Uint8List.fromList([0x00, 0x00]));
          }
        },
      );
      final emptyRes =
          await PrinterSession(transport: emptyMock, modelId: 53).getTemplateList();
      expect(emptyRes.errorCode, equals(BrotherErrorCodes.errorTemplateNotExist));
      expect(emptyRes.templates, isEmpty);
    });

    test('transfer handles .pd3 chunked protocol, .blf multi-segment split, and PT-E500 handshake', () async {
      final mock = MockPrinterTransport();
      await mock.connect();
      final tm = TemplateManager(mock);

      // 1. .pd3 transfer: headerLen at byte[1] = 8, total = 20 bytes (body = 12 bytes)
      final pd3Data = Uint8List(20)
        ..[0] = 0x50
        ..[1] = 8 // header length
        ..[2] = 0x30 // '0'
        ..[3] = 0x65; // 'e'
      for (int i = 8; i < 20; i++) {
        pd3Data[i] = i;
      }

      final pd3Res = await tm.transfer(pd3Data, fileName: 'label.pd3');
      expect(pd3Res.isSuccess, isTrue);
      // Packet 0: ESC i F I (4B)
      expect(mock.sentPackets[0], equals(Uint8List.fromList([0x1B, 0x69, 0x46, 0x49])));
      // Packet 1: ESC i F D (4B)
      expect(mock.sentPackets[1], equals(Uint8List.fromList([0x1B, 0x69, 0x46, 0x44])));
      // Packet 2: 8-byte header
      expect(mock.sentPackets[2].length, equals(8));
      // Packet 3: 4-byte LE chunk length (12)
      expect(mock.sentPackets[3], equals(Uint8List.fromList([12, 0, 0, 0])));
      // Packet 4: 12-byte body chunk
      expect(mock.sentPackets[4].length, equals(12));

      // 2. .blf multi-segment split on 1B 69 46 49 1B 69 46
      mock.reset();
      final blfBuilder = BytesBuilder()
        ..add(const [0xAA, 0xBB, 0xCC, 0xDD]) // 4-byte archive prefix
        ..add(TemplateManager.blfSegmentDelimiter)
        ..add(const [0x01, 0x02, 0x03])
        ..add(TemplateManager.blfSegmentDelimiter)
        ..add(const [0x04, 0x05]);
      final blfRes = await tm.transfer(blfBuilder.toBytes(), fileName: 'package.blf');
      expect(blfRes.isSuccess, isTrue);
      expect(blfRes.segmentsTransferred, equals(2));

      // 3. PT-E500 model validation (rejects non-'0e' header with errorNotTargetModel = 29)
      mock.reset();
      final badPtE500 = Uint8List.fromList([0x50, 0x04, 0x39, 0x39, 0x01, 0x02]);
      final badRes = await tm.transfer(badPtE500, fileName: 'bad.pd3', isPtE500: true);
      expect(badRes.isSuccess, isFalse);
      expect(badRes.errorCode, equals(BrotherErrorCodes.errorNotTargetModel));
    });

    test('updateFirm executes boot mode check and transfer mode switch (ESC i F M)', () async {
      final statusWith0x01 = Uint8List(32)..[18] = 0x01;
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // Boot mode check: 1B 69 46 69 01 -> return 1 (normal mode)
          if (written.length == 5 && written[2] == 0x46 && written[3] == 0x69) {
            transport.simulateIncoming(Uint8List.fromList([0x01]));
          }
          // Enter transfer mode: 1B 69 46 4D -> return 32B status with raw[18] == 1
          if (written.length == 4 && written[2] == 0x46 && written[3] == 0x4D) {
            transport.simulateIncoming(statusWith0x01);
          }
        },
      );
      await mock.connect();

      final fm = FirmwareAndDeviceManager(mock);
      final firmBytes = Uint8List.fromList([0x50, 0x04, 0x30, 0x65, 0xAA, 0xBB, 0xCC, 0xDD]);
      final res = await fm.updateFirm(
        firmBytes,
        fileName: 'firmware.pd3',
        changeTransferMode: true,
      );
      expect(res.isSuccess, isTrue);
      expect(res.errorCode, equals(BrotherErrorCodes.errorNone));
      // Sent packets: getBootMode (5B) -> enterTransferMode (4B) -> initTemplateTransfer (4B) -> ESC i F D (4B) -> header (4B) -> len (4B) -> chunk (4B)
      expect(mock.sentPackets[0], equals(FirmwareAndDeviceManager.getBootModeCommand));
      expect(mock.sentPackets[1], equals(TemplateManager.enterTransferModeCommand));
      expect(mock.sentPackets[2], equals(TemplateManager.initTemplateTransferCommand));
    });
  });

  group('Phase 3: Printer EEPROM/NVRAM & Bluetooth Settings Parity Tests', () {
    test('getPrinterSettings and updatePrinterSettings round-trip Bluetooth, Wi-Fi Direct, Power, and Print settings', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // 1. BT Visibility read: 1B 69 58 42 31 01 00 02 -> 1B [0x01]
          if (written.length == 8 && written[3] == 0x42 && written[4] == 0x31 && written[7] == 0x02) {
            transport.simulateIncoming(Uint8List.fromList([0x01]));
          }
          // 2. BT Device Name read: 1B 69 58 42 31 01 00 01 -> 1B len + "QL-820NWB-BT"
          if (written.length == 8 && written[3] == 0x42 && written[4] == 0x31 && written[7] == 0x01) {
            final name = ascii.encode('QL-820NWB-BT');
            transport.simulateIncoming(Uint8List.fromList([name.length, ...name]));
          }
          // 3. BT On Boot read: 1B 69 58 32 31 02 00 00 03 -> 3B [0x00, 0x00, 0x01]
          if (written.length == 9 && written[3] == 0x32 && written[4] == 0x31) {
            transport.simulateIncoming(Uint8List.fromList([0x00, 0x00, 0x01]));
          }
          // 4. BT Auto-Reconnection read: 1B 69 58 42 31 01 00 08 -> 1B [0x02] ("1")
          if (written.length == 8 && written[3] == 0x42 && written[4] == 0x31 && written[7] == 0x08) {
            transport.simulateIncoming(Uint8List.fromList([0x02]));
          }
          // 5. Print Density read: 1B 69 58 65 31 01 00 -> 3B [0x00, 0x00, 0x7D] (-3 + 0x80 = 0x7D)
          if (written.length == 7 && written[3] == 0x65 && written[4] == 0x31) {
            transport.simulateIncoming(Uint8List.fromList([0x00, 0x00, 0x7D]));
          }
          // 6. Print Speed read: 1B 69 58 75 31 03 00 00 00 00 -> 3B [0x00, 0x00, 0x04]
          if (written.length == 10 && written[3] == 0x75 && written[4] == 0x31) {
            transport.simulateIncoming(Uint8List.fromList([0x00, 0x00, 0x04]));
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);

      // Test getBluetoothPreference
      final btPrefRes = await session.getBluetoothPreference();
      expect(btPrefRes.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(btPrefRes.preference.isDiscoverable, isTrue);
      expect(btPrefRes.preference.deviceName, equals('QL-820NWB-BT'));
      expect(btPrefRes.preference.enableOnBoot, isTrue);
      expect(btPrefRes.preference.autoConnection, isTrue);

      // Test getPrinterSettings for printDensity & printSpeed
      final printSetRes = await session.getPrinterSettings([
        PrinterSettingItem.printDensity,
        PrinterSettingItem.printSpeed,
      ]);
      expect(printSetRes.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(printSetRes.settings[PrinterSettingItem.printDensity], equals('-3'));
      expect(printSetRes.settings[PrinterSettingItem.printSpeed], equals('4'));

      // Test updateBluetoothPreference
      mock.reset();
      final updateBtRes = await session.updateBluetoothPreference(
        const BluetoothPreference(
          isDiscoverable: false,
          deviceName: 'RJ-4250',
          autoConnection: true,
          pinCode: '1234',
        ),
      );
      expect(updateBtRes.errorCode, equals(BrotherErrorCodes.errorNone));
      // Packet must begin with ESC i a 0x01 and end with ESC ~ S + ESC i a 0xFF
      expect(updateBtRes.bytesSent.sublist(0, 4), equals([0x1B, 0x69, 0x61, 0x01]));
      expect(
        updateBtRes.bytesSent.sublist(updateBtRes.bytesSent.length - 7),
        equals([0x1B, 0x7E, 0x53, 0x1B, 0x69, 0x61, 0xFF]),
      );
    });

    test('getBluetoothPreference and updateBluetoothPreference implement Bluetooth_21 (0x55 0x0D) SSP, AuthMode, and PowerSaveMode', () async {
      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          // 1. SSP read: 1B 69 61 01 55 0D 8A -> 1B [0x30] ('0' = BtSsp.enable / BtAuthMode.noAuth)
          if (written.length == 7 &&
              written[4] == 0x55 &&
              written[5] == 0x0D &&
              written[6] == 0x8A) {
            transport.simulateIncoming(Uint8List.fromList([0x30]));
          }
          // 2. PowerSaveMode read: 1B 69 61 01 55 0D 88 -> 1B [0x04] (BtPowerSaveMode.preStandardMode)
          if (written.length == 7 &&
              written[4] == 0x55 &&
              written[5] == 0x0D &&
              written[6] == 0x88) {
            transport.simulateIncoming(Uint8List.fromList([0x04]));
          }
          // 3. MW-145BT firmware check: 1B 69 58 53 31 01 00 -> 32B containing "1.00"
          if (written.length == 7 &&
              written[2] == 0x58 &&
              written[3] == 0x53 &&
              written[4] == 0x31) {
            final firmBytes = Uint8List(32);
            final ver = ascii.encode('Ver 1.00');
            firmBytes.setRange(0, ver.length, ver);
            transport.simulateIncoming(firmBytes);
          }
        },
      );

      // MW-145BT (modelId: 1)
      final mwSession = PrinterSession(transport: mock, modelId: 1);

      final getRes = await mwSession.getBluetoothPreference();
      expect(getRes.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(getRes.preference.enableSsp, equals(BtSsp.enable));
      expect(getRes.preference.authMode, equals(BtAuthMode.noAuth));
      expect(
        getRes.preference.powerSaveMode,
        equals(BtPowerSaveMode.preStandardMode),
      );
      expect(
        getRes.preference.powerSaveMode!.toStandardMode(),
        equals(BtPowerSaveMode.standardMode),
      );

      // Update with queryCurrentBeforeUpdate = true on MW-145BT (firmware 1.00):
      // Current is SSP=enable (0x30) & powerSaveMode=preStandardMode (4).
      // Desired is SSP=disable (0x31) & powerSaveMode=ecoMode (2 -> shifted to 2+3=5 because current > 2).
      // Because MW-145BT has firmware 1.00, it must also emit 55 0D 09 33 (AUTH_ON_ENC_ON).
      mock.reset();
      final updateRes = await mwSession.updateBluetoothPreference(
        const BluetoothPreference(
          enableSsp: BtSsp.disable,
          powerSaveMode: BtPowerSaveMode.ecoMode,
        ),
        queryCurrentBeforeUpdate: true,
      );
      expect(updateRes.errorCode, equals(BrotherErrorCodes.errorNone));
      expect(
        updateRes.bytesSent,
        equals(
          Uint8List.fromList([
            0x1B, 0x69, 0x61, 0x01, // ESC i a 0x01
            0x55, 0x0D, 0x0A, 0x31, // SSP = DISABLE ('1')
            0x55, 0x0D, 0x09, 0x33, // AuthMode = AUTH_ON_ENC_ON ('3') for MW-145BT 1.00
            0x55, 0x0D, 0x08, 0x05, // PowerSaveMode = ECO_MODE shifted +3 -> PRE_ECO_MODE (5)
            0x55, 0x0D, 0x03, // Commit Bluetooth_21 settings
            0x1B, 0x69, 0x61, 0xFF, // ESC i a 0xFF
          ]),
        ),
      );
    });
  });

  group('Phase 4 & 5: File-Based Printing (printFile / printFileList) & SNMP getNetPrinterInfo', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('brother_dart_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    /// Builds a valid uncompressed 24-bit BGR BMP file in memory.
    Uint8List build24BitBmp(int width, int height, {int r = 0, int g = 0, int b = 0}) {
      final rowStride = ((width * 24 + 31) ~/ 32) * 4;
      final pixelDataSize = rowStride * height;
      final fileSize = 54 + pixelDataSize;
      final bmp = Uint8List(fileSize);
      final bd = ByteData.sublistView(bmp);
      bmp[0] = 0x42; // 'B'
      bmp[1] = 0x4D; // 'M'
      bd.setUint32(2, fileSize, Endian.little);
      bd.setUint32(10, 54, Endian.little); // pixel offset
      bd.setUint32(14, 40, Endian.little); // BITMAPINFOHEADER
      bd.setInt32(18, width, Endian.little);
      bd.setInt32(22, height, Endian.little);
      bd.setUint16(26, 1, Endian.little); // planes
      bd.setUint16(28, 24, Endian.little); // 24 bpp
      for (int y = 0; y < height; y++) {
        final rowStart = 54 + y * rowStride;
        for (int x = 0; x < width; x++) {
          bmp[rowStart + x * 3] = b;
          bmp[rowStart + x * 3 + 1] = g;
          bmp[rowStart + x * 3 + 2] = r;
        }
      }
      return bmp;
    }

    test('printFile and printFileList decode BMP and PNM images and print heterogeneous multi-page jobs', () async {
      final bmpPath = '${tempDir.path}/page1.bmp';
      final pgmPath = '${tempDir.path}/page2.pgm';
      await File(bmpPath).writeAsBytes(build24BitBmp(16, 6, r: 0, g: 0, b: 0));

      // Create an 8x12 P5 PGM file (different dimensions from page1.bmp)
      final pgmHeader = ascii.encode('P5\n8 12\n255\n');
      final pgmPixels = Uint8List(8 * 12)..fillRange(0, 8 * 12, 0x00);
      await File(pgmPath).writeAsBytes(Uint8List.fromList([...pgmHeader, ...pgmPixels]));

      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42
        ..[3] = 0x34 // QL
        ..[4] = 0x41 // QL-820NWB (ID 53)
        ..[9] = 0x04
        ..[10] = 62
        ..[11] = 0x0A;

      final mock = MockPrinterTransport(
        onWrite: (written, transport) {
          if (written.length == 3 && written[2] == 0x53) {
            transport.simulateIncoming(readyPacket);
          }
        },
      );

      final session = PrinterSession(transport: mock, modelId: 53);

      // 1. Single file print
      final singleRes = await session.printFile(bmpPath);
      expect(singleRes.isSuccess, isTrue);
      expect(singleRes.errorCode, equals(BrotherErrorCodes.errorNone));

      // 2. Multi-file print with heterogeneous dimensions (16x6 and 8x12)
      mock.reset();
      final listRes = await session.printFileList([bmpPath, pgmPath]);
      expect(listRes.isSuccess, isTrue);
      expect(listRes.errorCode, equals(BrotherErrorCodes.errorNone));
      // Intermediate page ends with FormFeed 0x0C, final page ends with 0x1A
      expect(
        mock.sentPackets.any((p) => p.length == 1 && p[0] == 0x0C),
        isTrue,
      );
      expect(
        mock.sentPackets.last,
        equals(Uint8List.fromList([0x1A])),
      );
    });

    test('getNetPrinterInfo encodes SNMPv1 GetRequest-PDU and decodes Brother MIB GetResponse-PDU', () async {
      Uint8List? capturedRequest;
      final info = await PrinterSession.getNetPrinterInfo(
        '192.168.1.50',
        udpDelegate: (String host, int port, Uint8List requestPacket, Duration timeout) async {
          capturedRequest = requestPacket;
          expect(host, equals('192.168.1.50'));
          expect(port, equals(161));
          return SnmpPrinterClient.buildSnmpGetResponse({
            SnmpPrinterClient.oidBrotherModel: 'Brother QL-820NWB,MDL:QL-820NWB;',
            SnmpPrinterClient.oidBrotherSerialNumber: 'E123456789',
            SnmpPrinterClient.oidMacAddress:
                Uint8List.fromList([0x00, 0x80, 0x77, 0xAA, 0xBB, 0xCC]),
            SnmpPrinterClient.oidNodeName: 'BRW008077AABBCC',
            SnmpPrinterClient.oidLocation: 'Warehouse Desk 3',
          });
        },
      );

      expect(capturedRequest, isNotNull);
      expect(capturedRequest![0], equals(0x30)); // ASN.1 SEQUENCE
      expect(info.ipAddress, equals('192.168.1.50'));
      expect(info.modelName, equals('QL-820NWB'));
      expect(info.serNo, equals('E123456789'));
      expect(info.serialNumber, equals('E123456789'));
      expect(info.macAddress, equals('00:80:77:AA:BB:CC'));
      expect(info.nodeName, equals('BRW008077AABBCC'));
      expect(info.location, equals('Warehouse Desk 3'));
    });
  });
}
