import 'dart:convert';
import 'dart:typed_data';
import '../core/checksum.dart';
import '../core/status_parser.dart';
import '../ports/printer_transport.dart';
import '../protocol/command_creator.dart';

/// Health status of a Brother printer battery (`BatteryInfo$HealthStatus`).
enum BatteryHealthStatus {
  excellent,
  good,
  soonToReplace,
  replace,
  notInstalled,
}

/// Detailed battery telemetry (`getBatteryInfoJNI` at `0x001a8b70`, `getBatteryWeakJNI` at `0x001a9950`).
class BatteryInfo {
  final int chargeLevelPercent;
  final int healthLevel;
  final BatteryHealthStatus healthStatus;
  final bool isAcConnected;

  const BatteryInfo({
    required this.chargeLevelPercent,
    required this.healthLevel,
    required this.healthStatus,
    this.isAcConnected = false,
  });

  bool get isWeak => chargeLevelPercent < 25 && !isAcConnected;
}

/// Stored template metadata (`TemplateInfo`, returned by `getTemplateListJNI` at `0x001aa010`).
class TemplateInfo {
  final int key;
  final String name;
  final int fileSize;
  final DateTime? modifiedDate;
  final int checksum;

  const TemplateInfo({
    required this.key,
    required this.name,
    required this.fileSize,
    this.modifiedDate,
    this.checksum = 0,
  });
}

/// Manager for querying battery voltage, charge percentage, and health
/// (`getBatteryInfoJNI`, `getBatteryWeakJNI`).
class BatteryManager {
  final PrinterTransport transport;

  const BatteryManager(this.transport);

  /// Queries battery charge level and health status (`getBatteryInfoJNI`).
  Future<BatteryInfo> queryBatteryInfo({PrinterStatus? cachedStatus}) async {
    PrinterStatus status;
    if (cachedStatus != null) {
      status = cachedStatus;
    } else {
      await transport.write(CommandCreator.requestStatusCommand);
      final raw = await transport.readExact(32);
      status = StatusParser.parse(raw);
    }

    final norm = status.battery;
    final health = norm.rawLevel == 0xFF
        ? BatteryHealthStatus.notInstalled
        : (norm.transformedLevel2 == 0
            ? BatteryHealthStatus.excellent
            : BatteryHealthStatus.soonToReplace);

    return BatteryInfo(
      chargeLevelPercent: norm.transformedLevel1,
      healthLevel: norm.transformedLevel2,
      healthStatus: health,
      isAcConnected: norm.batteryState == 1,
    );
  }

  /// Returns true if the printer battery is weak (`getBatteryWeakJNI`).
  Future<bool> isBatteryWeak({PrinterStatus? cachedStatus}) async {
    final info = await queryBatteryInfo(cachedStatus: cachedStatus);
    return info.isWeak;
  }
}

/// Manager for P-Touch Template upload, removal, and enumeration
/// (`transferTemplateJNI`, `removeTemplateJNI`, `getTemplateListJNI`).
class TemplateManager {
  final PrinterTransport transport;

  const TemplateManager(this.transport);

  /// Transfers a `.blf` or `.pd3` template package to printer flash memory
  /// with a 16-bit modulo 65,536 additive checksum (`transferTemplateJNI`, `0x001a9ae0`).
  Future<Uint8List> transferTemplate(Uint8List templateData) async {
    final packet = Pd3Checksum.appendChecksum(templateData);
    await transport.write(packet);
    return packet;
  }

  /// Removes stored templates from printer flash memory by template key IDs
  /// (`removeTemplateJNI`, `0x001a9ee0`).
  Future<Uint8List> removeTemplates(List<int> templateIds) async {
    final b = BytesBuilder()
      ..add(const [0x1B, 0x69, 0x58, 0x64]); // ESC i X d (Delete template)
    b.addByte(templateIds.length & 0xFF);
    for (final id in templateIds) {
      b.addByte(id & 0xFF);
      b.addByte((id >> 8) & 0xFF);
    }
    final cmd = Pd3Checksum.appendChecksum(b.toBytes());
    await transport.write(cmd);
    return cmd;
  }

  /// Parses a binary template directory listing into [TemplateInfo] records
  /// (`getTemplateListJNI`, `0x001aa010`).
  static List<TemplateInfo> parseTemplateDirectory(Uint8List responseBytes) {
    final results = <TemplateInfo>[];
    if (responseBytes.isEmpty) return results;
    // Each template slot entry in response: [key_lo, key_hi, size(4B LE), name(16B null-padded)]
    const entrySize = 22;
    final bd = ByteData.sublistView(responseBytes);
    for (int offset = 0; offset + entrySize <= responseBytes.length; offset += entrySize) {
      final key = bd.getUint16(offset, Endian.little);
      final size = bd.getUint32(offset + 2, Endian.little);
      final nameSlice = responseBytes.sublist(offset + 6, offset + 22);
      final nullIdx = nameSlice.indexOf(0);
      final name = latin1.decode(
        nullIdx >= 0 ? nameSlice.sublist(0, nullIdx) : nameSlice,
      );
      results.add(TemplateInfo(key: key, name: name, fileSize: size));
    }
    return results;
  }
}

/// Manager for CSV Database deployment (`sendDatabaseDataJNI` at `0x001aa330`,
/// `CSVDatabaseCpp::tableContentsDeploy` at `0x002bb6c0`).
class DatabaseManager {
  final PrinterTransport transport;

  const DatabaseManager(this.transport);

  /// Parses a CSV string into a 2D table of cells and serializes it into a binary
  /// PD3 database deployment payload with a trailing 16-bit additive checksum.
  static Uint8List serializeCsvDatabase(String csvContent) {
    final rows = const LineSplitter()
        .convert(csvContent)
        .where((line) => line.trim().isNotEmpty)
        .map((line) => line.split(',').map((c) => c.trim()).toList())
        .toList();

    final b = BytesBuilder();
    // Header: ESC i D B [row_count_lo] [row_count_hi]
    b.add(const [0x1B, 0x69, 0x44, 0x42]);
    b.addByte(rows.length & 0xFF);
    b.addByte((rows.length >> 8) & 0xFF);

    for (final row in rows) {
      b.addByte(row.length & 0xFF);
      for (final cell in row) {
        final cellBytes = latin1.encode(cell);
        b.addByte(cellBytes.length & 0xFF);
        b.add(cellBytes);
      }
    }

    return Pd3Checksum.appendChecksum(b.toBytes());
  }

  /// Sends a CSV database table to the printer (`sendDatabaseDataJNI`).
  Future<Uint8List> sendDatabase(String csvContent) async {
    final payload = serializeCsvDatabase(csvContent);
    await transport.write(payload);
    return payload;
  }
}

/// Manager for Printer NVRAM / EEPROM Settings (`setPrinterSettingJNI` at `0x001a81a0`,
/// `getPrinterSettingJNI` at `0x001a7f00`, Bluetooth PIN, Wi-Fi Direct static key).
class PrinterSettingManager {
  final PrinterTransport transport;

  const PrinterSettingManager(this.transport);

  /// Formats the Wi-Fi Direct passphrase setting command (`CWSConnect::sendESWFDStaticKey_W`
  /// at `0x00222f20`).
  ///
  /// Enforces `passphrase.length <= 64`, throwing an [ArgumentError] (or returning error code `39`
  /// `ERROR_INVALID_PARAMETER`) if length exceeds 64 bytes.
  /// Packet format: `0x1B 'i' 'X' '*' '1' <len + 2> 0x00 0x01 0x01 <passphrase_bytes>`.
  static Uint8List buildWifiDirectPassphraseCommand(String passphrase) {
    final keyBytes = latin1.encode(passphrase);
    if (keyBytes.length > 0x40) {
      throw ArgumentError.value(
        passphrase,
        'passphrase',
        'Wi-Fi Direct key exceeds 64 bytes (ERROR_ARGUMENT_TOO_LONG = 39)',
      );
    }
    final payloadLen = keyBytes.length + 2;
    final b = BytesBuilder()
      ..add(const [0x1B, 0x69, 0x58, 0x2A, 0x31]) // ESC i X * 1
      ..addByte(payloadLen & 0xFF)
      ..addByte((payloadLen >> 8) & 0xFF)
      ..addByte(0x01)
      ..addByte(0x01)
      ..add(keyBytes);
    return b.toBytes();
  }

  /// Formats the Bluetooth 4-digit numeric PIN EEPROM command (`PrinterSetting::setBTPinCodeEE`
  /// at `0x0022e4c0`).
  ///
  /// Packet format: `0x1B 'i' 'X' 'B' '2' <pin_mode> <pin_digits>`.
  static Uint8List buildBluetoothPinCommand(String pinCode, {int pinMode = 1}) {
    if (!RegExp(r'^\d{4}$').hasMatch(pinCode)) {
      throw ArgumentError.value(
        pinCode,
        'pinCode',
        'Bluetooth PIN must be an exact 4-digit numeric string',
      );
    }
    final b = BytesBuilder()
      ..add(const [0x1B, 0x69, 0x58, 0x42, 0x32]) // ESC i X B 2
      ..addByte(pinMode & 0xFF)
      ..add(ascii.encode(pinCode));
    return b.toBytes();
  }
}

/// Manager for Firmware, Media Version, Serial Number, and Boot Mode
/// (`getFirmVerJNI`, `getMediaVerJNI`, `getSerialNumberJNI`, `getBootModeJNI`,
/// `getPageCounterJNI`, `getSystemReportJNI`, `updateFirmJNI`).
class FirmwareAndDeviceManager {
  final PrinterTransport transport;

  const FirmwareAndDeviceManager(this.transport);

  /// Extracts a version string from a binary `.bin` or `.blf` firmware/media header buffer
  /// (`getFirmFileVerJNI` at `0x001a9490`, `getMediaFileVerJNI` at `0x001a8ed0`).
  static String extractVersionFromPackageHeader(Uint8List packageBytes) {
    final text = latin1.decode(
      packageBytes.length > 256 ? packageBytes.sublist(0, 256) : packageBytes,
    );
    final match = RegExp(r'V?\d+\.\d+(?:\.\d+)?').firstMatch(text);
    return match?.group(0) ?? '0.00';
  }

  /// Builds a PJL inquiry command (`@PJL INQUIRE OBJBRNET` / system report query).
  static Uint8List buildPjlInquiryCommand(String variableName) {
    return Uint8List.fromList(
      ascii.encode('\x1B%-12345X@PJL INFO $variableName\r\n\x1B%-12345X'),
    );
  }

  /// Streams a firmware binary payload over [transport] (`updateFirmJNI`, `0x001a96a0`).
  Future<void> updateFirmware(Stream<Uint8List> firmwareStream) async {
    await for (final chunk in firmwareStream) {
      await transport.write(chunk);
    }
  }
}

