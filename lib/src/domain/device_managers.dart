import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/io.dart';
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
  final int rawDateTimeWord;
  final int checksum;

  const TemplateInfo({
    required this.key,
    required this.name,
    required this.fileSize,
    this.modifiedDate,
    this.rawDateTimeWord = 0,
    this.checksum = 0,
  });
}

/// Result of a file/template/firmware transfer operation (`FileTransfer::transfer` at `0x00240300`).
class FileTransferResult {
  final bool isSuccess;
  final int errorCode;
  final int bytesTransferred;
  final int segmentsTransferred;

  const FileTransferResult({
    required this.isSuccess,
    required this.errorCode,
    this.bytesTransferred = 0,
    this.segmentsTransferred = 0,
  });

  String get message => BrotherErrorCodes.messageForCode(errorCode);
}

/// Result code from a `BasePrinter::DC1Command::sendReceive` (`0x001b0e10`) transaction.
enum Dc1CommandStatus {
  /// `0`: Valid payload returned.
  success(0),

  /// `1`: Printer returned status byte `0x01` (empty/unsupported field).
  emptyPayload(1),

  /// `2`: Incomplete header or command NACK (`b1 == 0x01`).
  commandRejected(2),

  /// `3`: Malformed header (`b1 != 0x01`).
  invalidHeader(3),

  /// `4`: Payload length exceeded maximum buffer size.
  responseTooLong(4),

  /// `5`: Failed to send request bytes.
  sendFailed(5),

  /// `6`: Failed to receive response bytes.
  receiveFailed(6),

  /// `7`: Transport not connected.
  noSocket(7);

  final int code;
  const Dc1CommandStatus(this.code);
}

/// Framed `DC1` (`0x11`) command helper (`BasePrinter::DC1Command::sendReceive` at `0x001b0e10`).
///
/// Used by `FileTransfer::getFirmVerByRasterCommand` (`0x00237850`),
/// `BasePrinter::getSerialNumberFromRasterCommand` (`0x001b1470`), and
/// `CWSConnect::getCutPauseTime` (`0x002179c0`).
class Dc1CommandHelper {
  const Dc1CommandHelper._();

  /// `ESC i \x11 I V \0 \x01 \0 \0` (`FileTransfer::getFirmVerByRasterCommand` at `0x00237850`).
  static final Uint8List firmVerRasterCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x11,
    0x49,
    0x56,
    0x00,
    0x01,
    0x00,
    0x00,
  ]);

  /// `ESC i \x11 I S \0 \0 \0` (`BasePrinter::getSerialNumberFromRasterCommand` at `0x001b1470`).
  static final Uint8List serialNumberRasterCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x11,
    0x49,
    0x53,
    0x00,
    0x00,
    0x00,
  ]);

  /// `ESC i \x11 S C \0 \0 \0` (`CWSConnect::getCutPauseTime` at `0x002179c0`).
  static final Uint8List getCutPauseTimeCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x11,
    0x53,
    0x43,
    0x00,
    0x00,
    0x00,
  ]);

  /// Sends [request] and reads the 5-byte `DC1` response header (`[b0, b1, status, len_lo, len_hi]`)
  /// followed by `len` payload bytes (`BasePrinter::DC1Command::sendReceive` at `0x001b0e10`).
  static Future<({Dc1CommandStatus status, Uint8List payload, String text})>
      sendReceive(
    PrinterTransport transport,
    Uint8List request, {
    int maxResponseBytes = 64,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      return (
        status: Dc1CommandStatus.noSocket,
        payload: Uint8List(0),
        text: '',
      );
    }
    try {
      await transport.write(request);
    } catch (_) {
      return (
        status: Dc1CommandStatus.sendFailed,
        payload: Uint8List(0),
        text: '',
      );
    }

    Uint8List header;
    try {
      header = await transport.readExact(5, timeout: timeout);
    } on TimeoutException {
      return (
        status: Dc1CommandStatus.receiveFailed,
        payload: Uint8List(0),
        text: '',
      );
    }

    if (header.length < 5) {
      return (
        status: header.length > 1 && header[1] != 0x01
            ? Dc1CommandStatus.invalidHeader
            : Dc1CommandStatus.commandRejected,
        payload: Uint8List(0),
        text: '',
      );
    }

    final statusByte = header[2];
    if (statusByte == 0x01) {
      return (
        status: Dc1CommandStatus.emptyPayload,
        payload: Uint8List(0),
        text: '',
      );
    }
    if (statusByte != 0x00) {
      return (
        status: header[1] != 0x01
            ? Dc1CommandStatus.invalidHeader
            : Dc1CommandStatus.commandRejected,
        payload: Uint8List(0),
        text: '',
      );
    }

    final payloadLen = header[3] + (header[4] << 8);
    if (5 + payloadLen > maxResponseBytes) {
      return (
        status: Dc1CommandStatus.responseTooLong,
        payload: Uint8List(0),
        text: '',
      );
    }

    if (payloadLen == 0) {
      return (
        status: Dc1CommandStatus.success,
        payload: Uint8List(0),
        text: '',
      );
    }

    try {
      final payload = await transport.readExact(payloadLen, timeout: timeout);
      final nullIdx = payload.indexOf(0);
      final cleanSlice =
          nullIdx >= 0 ? payload.sublist(0, nullIdx) : payload;
      final text = latin1.decode(cleanSlice, allowInvalid: true);
      return (
        status: Dc1CommandStatus.success,
        payload: payload,
        text: text,
      );
    } on TimeoutException {
      return (
        status: Dc1CommandStatus.receiveFailed,
        payload: Uint8List(0),
        text: '',
      );
    }
  }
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
/// (`transferTemplateJNI`, `removeTemplateJNI`, `getTemplateListJNI`, `FileTransfer::transfer`).
class TemplateManager {
  final PrinterTransport transport;

  /// `ESC i F I` (`FileTransfer::initTemplateTransfer` at `0x00239d00`).
  static final Uint8List initTemplateTransferCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x46, 0x49]);

  /// `ESC i F L 0x00` (`FileTransfer::getTemplateListFromESPCommand` at `0x0023b440`).
  static final Uint8List requestTemplateListCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x46, 0x4C, 0x00]);

  /// `ESC i F D` (`FileTransfer::transferPd3` at `0x0023ea40`).
  static final Uint8List templateDataPrefixCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x46, 0x44]);

  /// `ESC i F M` (`FileTransfer::changeTransferMode` at `0x0023e2f0` & `transferTemplateForPTE500` at `0x00240da0`).
  static final Uint8List enterTransferModeCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x46, 0x4D]);

  /// 7-byte delimiter (`ESC i F I ESC i F`) separating segments in `.blf` archives
  /// (`FileTransfer::transferBlf` at `0x0023fd80`).
  static const List<int> blfSegmentDelimiter = <int>[
    0x1B,
    0x69,
    0x46,
    0x49,
    0x1B,
    0x69,
    0x46,
  ];

  /// Maximum chunk payload size (`0xA000` = 40,960 bytes) per `FileTransfer::sendTemplate` (`0x00239f60`).
  static const int maxPd3ChunkSize = 0xA000;

  const TemplateManager(this.transport);

  /// Transfers a `.blf` or `.pd3` template package to printer flash memory
  /// with a 16-bit modulo 65,536 additive checksum (`transferTemplateJNI`, `0x001a9ae0`).
  Future<Uint8List> transferTemplate(Uint8List templateData) async {
    final packet = Pd3Checksum.appendChecksum(templateData);
    await transport.write(packet);
    return packet;
  }

  /// Executes the full protocol-aware file/template transfer (`FileTransfer::transfer` at `0x00240300`,
  /// `FileTransfer::transferPd3` at `0x0023ea40`, `FileTransfer::transferBlf` at `0x0023fd80`,
  /// and `FileTransfer::transferTemplateForPTE500` at `0x00240da0`).
  ///
  /// Supports `.pd3` (with `ESC i F I`, `ESC i F D`, header, and 4-byte LE length-framed `0xA000` chunks),
  /// `.blf` multi-segment packages, and the PT-E500 handshake (`isPtE500: true`).
  Future<FileTransferResult> transfer(
    Uint8List fileData, {
    String? fileName,
    bool isPtE500 = false,
    bool verifyTransferModeStatus = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (fileData.isEmpty) {
      return const FileTransferResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorFileEmpty,
      );
    }

    if (!transport.isConnected) {
      await transport.connect();
    }

    final lowerName = (fileName ?? '').toLowerCase();
    final isBlf = lowerName.endsWith('.blf') || _looksLikeBlf(fileData);
    final isPd3 = lowerName.endsWith('.pd3') ||
        (!isBlf && (lowerName.isEmpty || _looksLikePd3(fileData)));

    if (!isBlf && !isPd3) {
      return const FileTransferResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorUnsupportedFile,
      );
    }

    int totalSent = 0;

    if (isPtE500) {
      // `FileTransfer::transferTemplateForPTE500` (`0x00240da0`)
      await transport.write(enterTransferModeCommand);
      totalSent += enterTransferModeCommand.length;
      if (verifyTransferModeStatus) {
        try {
          final statusResp = await transport.readExact(32, timeout: timeout);
          if (statusResp.length < 19 || statusResp[18] != 0x01) {
            return FileTransferResult(
              isSuccess: false,
              errorCode: BrotherErrorCodes.errorOutOfMemory, // 0x28 (40)
              bytesTransferred: totalSent,
            );
          }
        } on TimeoutException {
          return FileTransferResult(
            isSuccess: false,
            errorCode: BrotherErrorCodes.errorCommunicationFailure,
            bytesTransferred: totalSent,
          );
        }
      }

      if (fileData.length >= 4 &&
          (fileData[2] != 0x30 || fileData[3] != 0x65)) {
        // Must have '0' (0x30) and 'e' (0x65) at offsets 2..3 for PT-E500
        return FileTransferResult(
          isSuccess: false,
          errorCode: BrotherErrorCodes.errorNotTargetModel, // 0x1D (29)
          bytesTransferred: totalSent,
        );
      }
    }

    // 1. Send `ESC i F I` (`FileTransfer::initTemplateTransfer` at `0x00239d00`)
    await transport.write(initTemplateTransferCommand);
    totalSent += initTemplateTransferCommand.length;

    if (isBlf) {
      // `FileTransfer::transferBlf` (`0x0023fd80`) splits multi-segment BLF files
      final segments = splitBlfSegments(fileData);
      for (final seg in segments) {
        await transport.write(seg);
        totalSent += seg.length;
      }
      return FileTransferResult(
        isSuccess: true,
        errorCode: BrotherErrorCodes.errorNone,
        bytesTransferred: totalSent,
        segmentsTransferred: segments.length,
      );
    }

    // `.pd3` transfer (`FileTransfer::transferPd3` at `0x0023ea40` & `sendTemplate` at `0x00239f60`)
    final headerLen =
        (fileData.length > 1 && fileData[1] > 0 && fileData[1] <= fileData.length)
            ? fileData[1]
            : (fileData.length >= 16 ? 16 : fileData.length);

    // Send `ESC i F D` + header slice
    await transport.write(templateDataPrefixCommand);
    totalSent += templateDataPrefixCommand.length;

    final headerSlice = Uint8List.sublistView(fileData, 0, headerLen);
    await transport.write(headerSlice);
    totalSent += headerSlice.length;

    // Stream remaining body in `0xA000` chunks prefixed with 4-byte LE chunk length
    int offset = headerLen;
    int chunks = 0;
    while (offset < fileData.length) {
      final remaining = fileData.length - offset;
      final chunkLen =
          remaining > maxPd3ChunkSize ? maxPd3ChunkSize : remaining;
      final lenPrefix = Uint8List(4);
      ByteData.sublistView(lenPrefix).setUint32(0, chunkLen, Endian.little);
      await transport.write(lenPrefix);
      totalSent += 4;

      final chunk =
          Uint8List.sublistView(fileData, offset, offset + chunkLen);
      await transport.write(chunk);
      totalSent += chunk.length;
      offset += chunkLen;
      chunks++;
    }

    return FileTransferResult(
      isSuccess: true,
      errorCode: BrotherErrorCodes.errorNone,
      bytesTransferred: totalSent,
      segmentsTransferred: chunks == 0 ? 1 : chunks,
    );
  }

  static bool _looksLikeBlf(Uint8List data) {
    if (data.length < 7) return false;
    for (int i = 0; i <= data.length - blfSegmentDelimiter.length; i++) {
      bool match = true;
      for (int j = 0; j < blfSegmentDelimiter.length; j++) {
        if (data[i + j] != blfSegmentDelimiter[j]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    return false;
  }

  static bool _looksLikePd3(Uint8List data) {
    return data.isNotEmpty;
  }

  /// Splits a `.blf` archive on the 7-byte `ESC i F I ESC i F` boundary
  /// (`FileTransfer::transferBlf` at `0x0023fd80`).
  static List<Uint8List> splitBlfSegments(Uint8List blfBytes) {
    if (blfBytes.length < blfSegmentDelimiter.length) {
      return <Uint8List>[blfBytes];
    }

    final splitOffsets = <int>[];
    for (int i = 0; i <= blfBytes.length - blfSegmentDelimiter.length; i++) {
      bool match = true;
      for (int j = 0; j < blfSegmentDelimiter.length; j++) {
        if (blfBytes[i + j] != blfSegmentDelimiter[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        splitOffsets.add(i);
      }
    }

    if (splitOffsets.length <= 1) {
      return <Uint8List>[blfBytes];
    }

    final headerPrefix = Uint8List.sublistView(blfBytes, 0, splitOffsets.first);
    final segments = <Uint8List>[];
    for (int idx = 0; idx < splitOffsets.length; idx++) {
      final start = splitOffsets[idx];
      final end = (idx + 1 < splitOffsets.length)
          ? splitOffsets[idx + 1]
          : blfBytes.length;
      final out = BytesBuilder(copy: false)
        ..add(headerPrefix)
        ..add(Uint8List.sublistView(blfBytes, start, end));
      segments.add(out.takeBytes());
    }
    return segments;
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

  /// Queries the printer's stored template list over [transport]
  /// (`FileTransfer::getTemplateList` at `0x0023d540` & `getTemplateListFromESPCommand` at `0x0023b440`).
  ///
  /// Sequence:
  /// 1. Sends `ESC i F I` (`initTemplateTransfer`).
  /// 2. Sends `ESC i F L 0x00` (`getTemplateListFromESPCommand`).
  /// 3. Reads the 2-byte Little-Endian template count `count` followed by `count * 64` bytes
  ///    of 64-byte `TemplateHeader` records (or 22-byte compact records).
  Future<({int errorCode, List<TemplateInfo> templates})> getTemplateList({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }
    await transport.write(initTemplateTransferCommand);
    await transport.write(requestTemplateListCommand);

    try {
      final countBytes = await transport.readExact(2, timeout: timeout);
      final count = countBytes[0] | (countBytes[1] << 8);
      if (count == 0) {
        return (
          errorCode: BrotherErrorCodes.errorTemplateNotExist, // 0x2A (42)
          templates: const <TemplateInfo>[],
        );
      }
      if (count >= 100) {
        return (
          errorCode: BrotherErrorCodes.errorCommunicationFailure, // 6
          templates: const <TemplateInfo>[],
        );
      }
      final payloadBytes =
          await transport.readExact(count * 64, timeout: timeout);
      // Reconstruct the normalized buffer as in `getTemplateListFromESPCommand` (`0x0023b440` line 254):
      final normalized = Uint8List.fromList(payloadBytes);
      for (int i = 0; i < count; i++) {
        final recordStart = i * 64;
        if (recordStart + 1 < normalized.length) {
          normalized[recordStart + 1] = 0x40; // '@' (64-byte record stride)
        }
      }
      final parsed = parseTemplateDirectory(normalized);
      if (parsed.isEmpty) {
        return (
          errorCode: BrotherErrorCodes.errorTemplateNotExist,
          templates: const <TemplateInfo>[],
        );
      }
      return (
        errorCode: BrotherErrorCodes.errorNone,
        templates: parsed,
      );
    } on TimeoutException {
      return (
        errorCode: BrotherErrorCodes.errorCommunicationFailure,
        templates: const <TemplateInfo>[],
      );
    }
  }

  /// Decodes the 64-bit timestamp word from `TemplateHeader::modified_date_filetime` (`0x00237580`)
  /// or Windows `FILETIME` (100-nanosecond intervals since January 1, 1601 UTC).
  static DateTime? decodeTemplateFiletime(int raw64) {
    if (raw64 <= 0) return null;
    // Windows FILETIME epoch: 1601-01-01T00:00:00Z -> 11644473600000 ms before Unix epoch
    const filetimeEpochDiffMs = 11644473600000;
    final msSince1601 = raw64 ~/ 10000;
    if (msSince1601 > filetimeEpochDiffMs) {
      final unixMs = msSince1601 - filetimeEpochDiffMs;
      if (unixMs > 0 && unixMs < 4102444800000) {
        return DateTime.fromMillisecondsSinceEpoch(unixMs, isUtc: true);
      }
    }
    return null;
  }

  /// Validates a 64-byte `TemplateHeader` block (`FileTransfer::checkTemplateHeaderInfo` at `0x002375e0`).
  static bool isValid64ByteTemplateHeader(Uint8List bytes, int offset) {
    if (offset + 64 > bytes.length) return false;
    final b0 = bytes[offset];
    final b1 = bytes[offset + 1];
    final sig6 = bytes[offset + 6] | (bytes[offset + 7] << 8);
    return b0 == 0x90 && sig6 == 0x0100 && ((b1 - 0x40) & 0xBF) == 0;
  }

  /// Parses a binary template directory listing into [TemplateInfo] records
  /// (`FileTransfer::convertTemplateInfoFromByte` at `0x0023ce30` & `getTemplateListJNI` at `0x001aa010`).
  ///
  /// Supports both:
  /// 1. Authentic 64-byte (`0x40`) hardware `TemplateHeader` blocks (`0x90 0x40 ...` with `0x0100` at `+0x06`,
  ///    `key` at `+0x0C`, `fileSize` at `+0x10`, `modified_date_filetime` at `+0x14..0x1B`, and 16-byte ASCII name at `+0x20..0x2F`).
  /// 2. Compact 22-byte synthetic entries (`[key_lo, key_hi, size(4B LE), name(16B null-padded)]`).
  static List<TemplateInfo> parseTemplateDirectory(Uint8List responseBytes) {
    final results = <TemplateInfo>[];
    if (responseBytes.isEmpty) return results;

    final bd = ByteData.sublistView(responseBytes);

    // Check if the buffer contains 64-byte hardware TemplateHeader records (`0x0023ce30`)
    if (responseBytes.length >= 64 &&
        ((responseBytes[1] - 0x40) & 0xBF) == 0 &&
        (responseBytes[0] == 0x90 || responseBytes.length % 64 == 0)) {
      final stride = responseBytes[1] >= 64 ? responseBytes[1] : 64;
      for (int offset = 0;
          offset + 64 <= responseBytes.length;
          offset += stride) {
        if (responseBytes[offset] == 0x90 &&
            !isValid64ByteTemplateHeader(responseBytes, offset)) {
          continue;
        }
        final key = bd.getUint16(offset + 0x0C, Endian.little);
        final checksum = bd.getUint16(offset + 0x0E, Endian.little);
        final size = bd.getUint32(offset + 0x10, Endian.little);

        // `TemplateHeader::modified_date_filetime` (`0x00237580`)
        int rawFiletime = 0;
        for (int b = 0; b < 8; b++) {
          rawFiletime = (rawFiletime << 8) | responseBytes[offset + 0x14 + b];
        }
        final leFiletime = bd.getUint64(offset + 0x14, Endian.little);
        final modifiedDate = decodeTemplateFiletime(rawFiletime) ??
            decodeTemplateFiletime(leFiletime);

        final nameSlice = responseBytes.sublist(offset + 0x20, offset + 0x30);
        final nullIdx = nameSlice.indexOf(0);
        final effectiveSlice =
            nullIdx >= 0 ? nameSlice.sublist(0, nullIdx) : nameSlice;
        // `Util::checkAscii` (`0x0023ce30` line 212) verifies printable ASCII
        final isAsciiValid =
            effectiveSlice.every((byte) => byte >= 0x20 && byte <= 0x7E);
        final name = isAsciiValid ? latin1.decode(effectiveSlice) : '';

        results.add(
          TemplateInfo(
            key: key,
            name: name,
            fileSize: size,
            modifiedDate: modifiedDate,
            rawDateTimeWord: rawFiletime,
            checksum: checksum,
          ),
        );
      }
      return results;
    }

    // Fallback: 22-byte compact entry format `[key_lo, key_hi, size(4B LE), name(16B null-padded)]`
    const entrySize = 22;
    for (int offset = 0;
        offset + entrySize <= responseBytes.length;
        offset += entrySize) {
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

/// Printer configuration keys (`PrinterSettingItem` / C++ `_DeviceConfigID` in
/// `PrinterSetting::getPrinterSetting` at `0x00232de0` and `setPrinterSetting` at `0x00236820`).
enum PrinterSettingItem {
  netBootMode(1, '458877'),
  netInterface(2, '458878'),
  netUsedIpv6(3, '458879'),
  netPriorityIpv6(4, '458881'),
  netIpv4BootMethod(5, '459337'),
  netStaticIpv4Address(6, '458880'),
  netSubnetMask(7, '458885'),
  netGateway(8, '458887.1'),
  netDnsIpv4BootMethod(9, '458888.1'),
  netPrimaryDnsIpv4Address(10, '458889.1'),
  netSecondaryDnsIpv4Address(11, '458890'),
  netIpv6BootMethod(12, '458883'),
  netStaticIpv6Address(13, '458884'),
  netPrimaryDnsIpv6Address(14, '458961.2'),
  netSecondaryDnsIpv6Address(15, '458950.2'),
  netIpv6AddressList(16, '458951.2'),
  netCommunicationMode(17, '458952.2'),
  netSsid(18, '458970.2'),
  netChannel(19, '458967.2'),
  netAuthenticationMethod(20, '458968.2'),
  netEncryptionMode(21, '458969.2'),
  netWepKey(22, '458971.2'),
  netPassphrase(23, '458949'),
  netUserId(24, '459010'),
  netPassword(25, '458985.2'),
  netNodeName(26, '458983.2'),
  wirelessDirectEnable(27, '458989.2.1'),
  wirelessDirectConnectMethod(28, '458988.2.1'),
  wirelessDirectSsid(29, '458991.2'),
  wirelessDirectKey(30, '458992.2'),
  btIsDiscoverable(0x1E), // 30 in BT table
  btDeviceName(0x1F), // 31
  btBootMode(0x22), // 34
  powerInactivityTimeAc(0x23), // 35
  powerInactivityTimeBattery(0x24), // 36
  printDensity(0x25), // 37
  printSpeed(0x26), // 38
  printJpegHalftone(0x27), // 39
  printJpegScale(0x28), // 40
  printCutPauseTime(0x29), // 41
  wirelessDirectAutoGeneration(0x2A), // 42
  wirelessOnBoot(0x2B), // 43
  btAutoConnection(0x2C), // 44
  btPinCode(0x2D); // 45

  final int id;
  final String? mibSubOid;

  const PrinterSettingItem(this.id, [this.mibSubOid]);
}

/// Bluetooth power-saving mode (`BluetoothPreference$PowerSaveMode` in `BluetoothPreference.java`).
enum BtPowerSaveMode {
  connectionMode(0),
  standardMode(1),
  ecoMode(2),
  preConnectionMode(3),
  preStandardMode(4),
  preEcoMode(5),
  noChange(255);

  /// Alias for [preConnectionMode] (legacy power-save mode value `3`).
  static const BtPowerSaveMode legacyMode = preConnectionMode;

  final int code;
  const BtPowerSaveMode(this.code);

  /// Maps a raw command byte (`0..5`, `255`) from the printer to [BtPowerSaveMode]
  /// (`BluetoothPreference$PowerSaveMode.getPowerSaveMode`).
  static BtPowerSaveMode fromCommand(int command) {
    for (final mode in values) {
      if (mode.code == command) return mode;
    }
    return BtPowerSaveMode.noChange;
  }

  /// Normalizes pre-modes (`3..5`) to standard modes (`0..2`)
  /// (`Bluetooth_21.convertNewPowerSaveModeCommand`).
  BtPowerSaveMode toStandardMode() {
    switch (this) {
      case BtPowerSaveMode.preConnectionMode:
        return BtPowerSaveMode.connectionMode;
      case BtPowerSaveMode.preStandardMode:
        return BtPowerSaveMode.standardMode;
      case BtPowerSaveMode.preEcoMode:
        return BtPowerSaveMode.ecoMode;
      default:
        return this;
    }
  }
}

/// Bluetooth Simple Secure Pairing (SSP) setting (`BluetoothPreference$SSP` in `BluetoothPreference.java`).
enum BtSsp {
  enable(0x30), // '0' (48)
  disable(0x31), // '1' (49)
  noChange(0xFF); // 255

  final int code;
  const BtSsp(this.code);

  /// Maps a raw command byte (`0x30`, `0x31`, `0xFF`) from the printer to [BtSsp]
  /// (`BluetoothPreference$SSP.getSsp`).
  static BtSsp fromCommand(int command) {
    for (final ssp in values) {
      if (ssp.code == command) return ssp;
    }
    return BtSsp.noChange;
  }
}

/// Bluetooth SSP / PIN authentication mode (`BluetoothPreference$AuthMode` in `BluetoothPreference.java`).
enum BtAuthMode {
  /// `AUTH_NO_ENC_NO(0)` — No authentication, no encryption (used when SSP is enabled).
  noAuth(0),

  /// `AUTH_OFF_ENC_OFF(48)` (`'0'`).
  authOffEncOff(0x30),

  /// `AUTH_ON_ENC_OFF(50)` (`'2'`).
  authOnEncOff(0x32),

  /// `AUTH_ON_ENC_ON(51)` (`'3'`) — Legacy PIN authentication and encryption enabled (used when SSP is disabled).
  pinCode(0x33),

  ///Legacy/alias values retained for backwards compatibility.
  sspJustWorks(2),
  sspNumericComparison(3),
  sspPasskeyEntry(4),

  /// `NOCHANGE(255)`.
  noChange(0xFF);

  /// Alias for [noAuth] matching `BluetoothPreference$AuthMode.AUTH_NO_ENC_NO`.
  static const BtAuthMode authNoEncNo = noAuth;

  /// Alias for [pinCode] matching `BluetoothPreference$AuthMode.AUTH_ON_ENC_ON`.
  static const BtAuthMode authOnEncOn = pinCode;

  final int code;
  const BtAuthMode(this.code);

  /// Maps a raw command byte (`0`, `0x30`, `0x32`, `0x33`, `0xFF`) to [BtAuthMode]
  /// (`BluetoothPreference$AuthMode.getAuthMode`).
  static BtAuthMode fromCommand(int command) {
    for (final mode in values) {
      if (mode.code == command) return mode;
    }
    return BtAuthMode.noChange;
  }
}

/// Typed Bluetooth configuration preference (`getBluetoothPreference`, `updateBluetoothPreference`).
///
/// Combines both:
/// - The `Bluetooth_21` MW-series Bluetooth preferences (`enableSsp`, `powerSaveMode`, `authMode`)
///   from `com.brother.ptouch.sdk.BluetoothPreference` / `Bluetooth_21.java`.
/// - The NVRAM `PrinterSettingItem` Bluetooth keys (`enableOnBoot`, `isDiscoverable`,
///   `deviceName`, `autoConnection`, `pinCode`) from `PrinterSetting::GetBluetoothConfigData_forWrite`
///   (`0x0022ebe0`) and `PrinterSetting::AddBluetoothConfigData_forWrite` (`0x0022d1a0`).
class BluetoothPreference {
  final bool? enableOnBoot;
  final bool? isDiscoverable;
  final String? deviceName;
  final bool? autoConnection;
  final BtSsp? enableSsp;
  final BtPowerSaveMode? powerSaveMode;
  final BtAuthMode? authMode;
  final String? pinCode;

  const BluetoothPreference({
    this.enableOnBoot,
    this.isDiscoverable,
    this.deviceName,
    this.autoConnection,
    this.enableSsp,
    this.powerSaveMode,
    this.authMode,
    this.pinCode,
  });
}

/// Manager for Printer NVRAM / EEPROM Settings (`setPrinterSettingJNI` at `0x001a81a0`,
/// `getPrinterSettingJNI` at `0x001a7f00`, `getBluetoothPreference`, `updateBluetoothPreference`).
class PrinterSettingManager {
  final PrinterTransport transport;

  const PrinterSettingManager(this.transport);

  // ===========================================================================
  // Static Command Builders (`CWSConnect` in `batch_049`..`batch_051`)
  // ===========================================================================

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

  /// Formats the Wi-Fi Direct Static SSID command (`CWSConnect::sendESWFDStaticSSID_W` at `0x00222bb0`).
  ///
  /// Enforces `ssid.length <= 32` (`0x20`).
  /// Packet format: `0x1B 'i' 'X' '*' '1' <len + 2> 0x00 0x01 0x02 <ssid_bytes>`.
  static Uint8List buildWifiDirectSsidCommand(String ssid) {
    final ssidBytes = latin1.encode(ssid);
    if (ssidBytes.length > 0x20) {
      throw ArgumentError.value(
        ssid,
        'ssid',
        'Wi-Fi Direct SSID exceeds 32 bytes (ERROR_ARGUMENT_TOO_LONG = 39)',
      );
    }
    final payloadLen = ssidBytes.length + 2;
    final b = BytesBuilder()
      ..add(const [0x1B, 0x69, 0x58, 0x2A, 0x31]) // ESC i X * 1
      ..addByte(payloadLen & 0xFF)
      ..addByte((payloadLen >> 8) & 0xFF)
      ..addByte(0x01)
      ..addByte(0x02)
      ..add(ssidBytes);
    return b.toBytes();
  }

  /// Formats the Wi-Fi Direct Enable command (`CWSConnect::sendESWFDenable_W` at `0x0021fbc0`).
  ///
  /// Packet format: `0x1B 'i' 'X' '*' '1' 0x03 0x00 0x01 0x00 <mode: 0|1|2>`.
  static Uint8List buildWifiDirectEnableCommand(int mode) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x2A,
        0x31,
        0x03,
        0x00,
        0x01,
        0x00,
        (mode == 1 || mode == 2) ? mode : 0,
      ]);

  /// Formats the Wi-Fi Direct Connect Method command (`CWSConnect::sendESWFDConnectMethod_W` at `0x0021ffd0`).
  ///
  /// Packet format: `0x1B 'i' 'X' '*' '1' 0x03 0x00 0x01 0x04 <method: 0|1|2>`.
  static Uint8List buildWifiDirectConnectMethodCommand(int method) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x2A,
        0x31,
        0x03,
        0x00,
        0x01,
        0x04,
        (method == 1 || method == 2) ? method : 0,
      ]);

  /// Formats the Wi-Fi Direct Key Auto-Generation command (`CWSConnect::sendESWFDAutoGeneration_W` at `0x002203e0`).
  ///
  /// Packet format: `0x1B 'i' 'X' '*' '1' 0x03 0x00 0x01 0x05 <0|1>`.
  static Uint8List buildWifiDirectAutoGenerationCommand({
    required bool autoGenerate,
  }) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x2A,
        0x31,
        0x03,
        0x00,
        0x01,
        0x05,
        autoGenerate ? 0x01 : 0x00,
      ]);

  /// Formats the Wireless On Boot write command (`CWSConnect::setWirelessOnBoot` at `0x00221760`).
  ///
  /// Packet format: `0x1B 'i' 'X' 'K' '2' 0x01 0x00 <mode>`.
  static Uint8List buildWirelessOnBootCommand(int mode) => Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x4B,
        0x32,
        0x01,
        0x00,
        mode & 0xFF,
      ]);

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

  /// Formats the Bluetooth Discoverability / Visibility write command
  /// (`CWSConnect::sendESBTVisibility_W` at `0x0021f0f0`).
  ///
  /// Packet format: `0x1B 'i' 'X' 'B' '2' 0x01 0x00 0x02 <0|1>`.
  static Uint8List buildBluetoothVisibilityCommand({
    required bool discoverable,
  }) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x42,
        0x32,
        0x01,
        0x00,
        0x02,
        discoverable ? 0x01 : 0x00,
      ]);

  /// Formats the Bluetooth Device Name write command (`CWSConnect::sendESBTDevName_W` at `0x00222840`).
  ///
  /// Enforces `deviceName.length <= 30` (`0x1E`).
  /// Packet format: `0x1B 'i' 'X' 'B' '2' 0x01 0x00 0x01 <len> <name_bytes>`.
  static Uint8List buildBluetoothDeviceNameCommand(String deviceName) {
    final nameBytes = latin1.encode(deviceName);
    if (nameBytes.length > 0x1E) {
      throw ArgumentError.value(
        deviceName,
        'deviceName',
        'Bluetooth device name exceeds 30 bytes (ERROR_ARGUMENT_TOO_LONG = 39)',
      );
    }
    final b = BytesBuilder()
      ..add(const [0x1B, 0x69, 0x58, 0x42, 0x32, 0x01, 0x00, 0x01])
      ..addByte(nameBytes.length & 0xFF)
      ..add(nameBytes);
    return b.toBytes();
  }

  /// Formats the Bluetooth Auto-Reconnection write command
  /// (`CWSConnect::setBluetoothReconnection` at `0x00221290`).
  ///
  /// In `CWSConnect::setBluetoothReconnection`, `mode` is `1` (off / `"0"`) or `2` (on / `"1"`).
  /// Packet format: `0x1B 'i' 'X' 'B' '2' 0x01 0x00 0x08 <1|2>`.
  static Uint8List buildBluetoothReconnectionCommand({
    required bool autoReconnect,
  }) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x42,
        0x32,
        0x01,
        0x00,
        0x08,
        autoReconnect ? 0x02 : 0x01,
      ]);

  /// Formats the Bluetooth Enable On Boot write command (`CWSConnect::sendESBTenable_W` at `0x0021f480`).
  ///
  /// Packet format: `0x1B 'i' 'X' '2' '2' 0x02 0x00 0x00 0x03 <0|1>`.
  static Uint8List buildBluetoothOnBootCommand({required bool enableOnBoot}) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x58,
        0x32,
        0x32,
        0x02,
        0x00,
        0x00,
        0x03,
        enableOnBoot ? 0x01 : 0x00,
      ]);

  /// Formats the Print Speed write command (`CWSConnect::setSpeedOther` at `0x00225c00`).
  ///
  /// Enforces `speed` in `0..6`.
  /// Packet format: `0x1B 'i' 'X' 'u' '2' 0x03 0x00 0x00 0x00 <speed>`.
  static Uint8List buildPrintSpeedCommand(int speed) {
    if (speed < 0 || speed > 6) {
      throw RangeError.range(speed, 0, 6, 'speed');
    }
    return Uint8List.fromList([
      0x1B,
      0x69,
      0x58,
      0x75,
      0x32,
      0x03,
      0x00,
      0x00,
      0x00,
      speed & 0xFF,
    ]);
  }

  /// Formats the Print Density write command (`CWSConnect::setDensityOther` at `0x00226140`).
  ///
  /// Enforces `density` in `-5..5`, encoded as `(density + 0x80) & 0xFF`.
  /// Packet format: `0x1B 'i' 'X' 'e' '2' 0x01 0x00 <density + 0x80>`.
  static Uint8List buildPrintDensityCommand(int density) {
    if (density < -5 || density > 5) {
      throw RangeError.range(density, -5, 5, 'density');
    }
    return Uint8List.fromList([
      0x1B,
      0x69,
      0x58,
      0x65,
      0x32,
      0x01,
      0x00,
      (density + 0x80) & 0xFF,
    ]);
  }

  /// Formats the JPEG Halftone write command (`CWSConnect::setJPEGHalfOther` at `0x00224c60`).
  ///
  /// Enforces `halftone` in `0..1`.
  /// Packet format: `0x1B 'i' 'X' 'J' '2' 0x01 0x00 <0|1>`.
  static Uint8List buildJpegHalftoneCommand(int halftone) {
    if (halftone < 0 || halftone > 1) {
      throw RangeError.range(halftone, 0, 1, 'halftone');
    }
    return Uint8List.fromList([
      0x1B,
      0x69,
      0x58,
      0x4A,
      0x32,
      0x01,
      0x00,
      halftone & 0xFF,
    ]);
  }

  /// Formats the JPEG Scale write command (`CWSConnect::setJPEGScale` at `0x00225490`).
  ///
  /// Enforces `scale` in `0..1`.
  /// Packet format: `0x1B '~' 'e' 'a' 0x01 <0|1>`.
  static Uint8List buildJpegScaleCommand(int scale) {
    if (scale < 0 || scale > 1) {
      throw RangeError.range(scale, 0, 1, 'scale');
    }
    return Uint8List.fromList([
      0x1B,
      0x7E,
      0x65,
      0x61,
      0x01,
      scale & 0xFF,
    ]);
  }

  /// Formats the Cut Pause Time write command (`CWSConnect::setCutPauseTime` at `0x002207d0`).
  ///
  /// Packet format: `0x1B 'i' 0x11 'S' 'C' 0x01 0x01 0x00 <pauseTime>`.
  static Uint8List buildCutPauseTimeCommand(int pauseTime) =>
      Uint8List.fromList([
        0x1B,
        0x69,
        0x11,
        0x53,
        0x43,
        0x01,
        0x01,
        0x00,
        pauseTime & 0xFF,
      ]);

  /// Formats the Power Auto-Off Time write command (`CWSConnect::setAutoOffESCCommandPT` at `0x00223670`).
  ///
  /// Enforces `seconds` in `0..2550` (encoded in 10-second units `seconds ~/ 10`).
  /// Packet format: `0x1B 'i' 'U' 'A' 0x00 <0x00=Battery|0x01=AC> <seconds ~/ 10>`.
  static Uint8List buildAutoOffCommand(
    int seconds, {
    required bool isBattery,
  }) {
    if (seconds < 0 || seconds > 2550) {
      throw RangeError.range(seconds, 0, 2550, 'seconds');
    }
    return Uint8List.fromList([
      0x1B,
      0x69,
      0x55,
      0x41,
      0x00,
      isBattery ? 0x00 : 0x01,
      (seconds ~/ 10) & 0xFF,
    ]);
  }

  /// Formats a PJL SET variable assignment (`CWSConnect::createSetIntData` at `0x0021a570`).
  static Uint8List buildPjlSetCommand(String key, String value) =>
      Uint8List.fromList(
        ascii.encode('\x1B%-12345X@PJL SET $key=$value\r\n\x1B%-12345X'),
      );

  // ===========================================================================
  // Read Inquiry Command Constants (`CWSConnect` in `batch_048`..`batch_051`)
  // ===========================================================================

  /// `ESC i X B 1 0x01 0x00 0x02` (`CWSConnect::sendESBTVisibility_R` at `0x00226940`).
  static final Uint8List readBtVisibilityCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x42,
    0x31,
    0x01,
    0x00,
    0x02,
  ]);

  /// `ESC i X B 1 0x01 0x00 0x01` (`CWSConnect::sendESBTDevName_R` at `0x0021c8d0`).
  static final Uint8List readBtDeviceNameCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x42,
    0x31,
    0x01,
    0x00,
    0x01,
  ]);

  /// `ESC i X 2 1 0x02 0x00 0x00 0x03` (`CWSConnect::sendESBTenable_R` at `0x00226bf0`).
  static final Uint8List readBtOnBootCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x32,
    0x31,
    0x02,
    0x00,
    0x00,
    0x03,
  ]);

  /// `ESC i X B 1 0x01 0x00 0x08` (`CWSConnect::getBluetoothReconnection` at `0x002150f0`).
  static final Uint8List readBtReconnectionCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x42,
    0x31,
    0x01,
    0x00,
    0x08,
  ]);

  /// `ESC i X B 1 0x01 0x00 0x00` (`CWSConnect::sendESBTPinCode_R` at `0x0021eae0`).
  static final Uint8List readBtPinCodeCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x42,
    0x31,
    0x01,
    0x00,
    0x00,
  ]);

  /// `ESC i X * 1 0x02 0x00 0x00 0x00` (`CWSConnect::sendESWFDenable_R` at `0x00214d40`).
  static final Uint8List readWfdEnableCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x2A,
    0x31,
    0x02,
    0x00,
    0x00,
    0x00,
  ]);

  /// `ESC i X * 1 0x02 0x00 0x00 0x04` (`CWSConnect::sendESWFDConnectMethod_R` at `0x002188e0`).
  static final Uint8List readWfdConnectMethodCommand =
      Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x2A,
    0x31,
    0x02,
    0x00,
    0x00,
    0x04,
  ]);

  /// `ESC i X * 1 0x02 0x00 0x00 0x05` (`CWSConnect::sendESWFDAutoGeneration_R` at `0x00218680`).
  static final Uint8List readWfdAutoGenerationCommand =
      Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x2A,
    0x31,
    0x02,
    0x00,
    0x00,
    0x05,
  ]);

  /// `ESC i X * 1 0x02 0x00 0x00 0x02` (`CWSConnect::sendESWFDStaticSSID_R` at `0x00226cf0`).
  static final Uint8List readWfdSsidCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x2A,
    0x31,
    0x02,
    0x00,
    0x00,
    0x02,
  ]);

  /// `ESC i X * 1 0x02 0x00 0x00 0x01` (`CWSConnect::sendESWFDStaticKey_R` at `0x0021d220`).
  static final Uint8List readWfdStaticKeyCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x2A,
    0x31,
    0x02,
    0x00,
    0x00,
    0x01,
  ]);

  /// `ESC i X u 1 0x03 0x00 0x00 0x00 0x00` (`CWSConnect::getSpeedOther` at `0x002183f0`).
  static final Uint8List readPrintSpeedCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x75,
    0x31,
    0x03,
    0x00,
    0x00,
    0x00,
    0x00,
  ]);

  /// `ESC i X e 1 0x01 0x00` (`CWSConnect::getDensityOther` at `0x0021a200`).
  static final Uint8List readPrintDensityCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x65,
    0x31,
    0x01,
    0x00,
  ]);

  /// `ESC i X J 1 0x01 0x00` (`CWSConnect::getJPEGHalfOther` at `0x00217f10`).
  static final Uint8List readJpegHalftoneCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x4A,
    0x31,
    0x01,
    0x00,
  ]);

  /// `ESC ~ e a 0x00 0x00` (`CWSConnect::getJPEGScale` at `0x00217780`).
  static final Uint8List readJpegScaleCommand = Uint8List.fromList(const [
    0x1B,
    0x7E,
    0x65,
    0x61,
    0x00,
    0x00,
  ]);

  /// `ESC i U x` hardware reset/apply command (`CWSConnect::sendSetData` at `0x00227fb0` line 370).
  static final Uint8List applyResetCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x55, 0x78]);

  /// `ESC i a 0x01 0x55 0x0D 0x8A` (`Bluetooth_21.getBluetoothSettingFromPrinter`: query SSP).
  static final Uint8List readBtSspCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0x01,
    0x55,
    0x0D,
    0x8A,
  ]);

  /// `ESC i a 0x01 0x55 0x0D 0x88` (`Bluetooth_21.getBluetoothSettingFromPrinter`: query PowerSaveMode).
  static final Uint8List readBtPowerSaveModeCommand =
      Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0x01,
    0x55,
    0x0D,
    0x88,
  ]);

  /// `ESC i X S 1 0x01 0x00` (`Bluetooth_21.needBluetoothAuthChange`: query 32-byte MW-145BT firmware info).
  static final Uint8List readMw145BtFirmInfoCommand =
      Uint8List.fromList(const [
    0x1B,
    0x69,
    0x58,
    0x53,
    0x31,
    0x01,
    0x00,
  ]);

  /// MW-series model IDs that use `Bluetooth_21` (`0x55 0x0D`) Bluetooth commands
  /// (`Printer.getBluetoothPreference` / `Printer.updateBluetoothPreference`):
  /// `MW-145BT` (`1`), `MW-260` (`2`), `MW-145MFi` (`34`), `MW-260MFi` (`35`), `MW-170` (`66`).
  static const Set<int> bluetooth21SupportedModelIds = {1, 2, 34, 35, 66};

  /// Checks whether [modelId] is an MW-series printer using `Bluetooth_21` (`0x55 0x0D`) commands.
  static bool isBluetooth21Model(int? modelId) =>
      modelId != null && bluetooth21SupportedModelIds.contains(modelId);

  /// Builds the `Bluetooth_21` setting change command packet (`Bluetooth_21.createSettingChangeCommand`).
  ///
  /// Returns `null` if no settings need to be changed.
  static Uint8List? buildBluetooth21SettingChangeCommand(
    BluetoothPreference desired, {
    BluetoothPreference? current,
    bool isMw145Bt = false,
    bool needAuthChange = false,
  }) {
    BtSsp targetSsp = desired.enableSsp ?? BtSsp.noChange;
    if (targetSsp == BtSsp.noChange && desired.authMode != null) {
      if (desired.authMode == BtAuthMode.noAuth) {
        targetSsp = BtSsp.enable;
      } else if (desired.authMode == BtAuthMode.pinCode ||
          desired.authMode == BtAuthMode.authOnEncOff ||
          desired.authMode == BtAuthMode.authOffEncOff) {
        targetSsp = BtSsp.disable;
      }
    }

    final currentSsp = current?.enableSsp ?? BtSsp.noChange;
    final targetPower = desired.powerSaveMode ?? BtPowerSaveMode.noChange;
    final currentPower = current?.powerSaveMode ?? BtPowerSaveMode.noChange;

    final body = <int>[];

    // 1. `createUpdateEnabledSspCommand`: `0x55 0x0D 0x0A <ssp_cmd>`
    if (targetSsp != BtSsp.noChange && targetSsp != currentSsp) {
      body.addAll([0x55, 0x0D, 0x0A, targetSsp.code & 0xFF]);
    }

    // 2. `createUpdateAuthCommand`: `0x55 0x0D 0x09 <auth_cmd>`
    // Executed on MW-145BT with firmware "1.00" (`isMw145Bt && needAuthChange`),
    // or when an explicit `authMode` is provided by the caller.
    if (isMw145Bt && needAuthChange) {
      if (targetSsp == BtSsp.enable) {
        body.addAll([0x55, 0x0D, 0x09, BtAuthMode.noAuth.code & 0xFF]);
      } else if (targetSsp == BtSsp.disable) {
        body.addAll([0x55, 0x0D, 0x09, BtAuthMode.pinCode.code & 0xFF]);
      }
    } else if (desired.authMode != null &&
        desired.authMode != BtAuthMode.noChange &&
        desired.authMode != current?.authMode) {
      body.addAll([0x55, 0x0D, 0x09, desired.authMode!.code & 0xFF]);
    }

    // 3. `createUpdatePowerSaveModeCommand`: `0x55 0x0D 0x08 <power_cmd>`
    if (targetPower != BtPowerSaveMode.noChange &&
        targetPower != currentPower) {
      if (currentPower == BtPowerSaveMode.noChange ||
          currentPower.code <= 2 ||
          targetPower.code > 2) {
        body.addAll([0x55, 0x0D, 0x08, targetPower.code & 0xFF]);
      } else if (currentPower.code > 2 && targetPower.code <= 2) {
        // When printer reports a PRE_* mode (3..5) and user requests a standard mode (0..2),
        // Brother's `createUpdatePowerSaveModeCommand` shifts target command by +3 if not equal.
        final shifted = targetPower.code + 3;
        if (shifted != currentPower.code) {
          body.addAll([0x55, 0x0D, 0x08, shifted & 0xFF]);
        }
      }
    }

    if (body.isEmpty) {
      return null;
    }

    return Uint8List.fromList([
      ...CommandCreator.setRasterModeCommand, // 1B 69 61 01
      ...body,
      0x55,
      0x0D,
      0x03, // commit/save Bluetooth_21 settings
      ...CommandCreator.setDefaultModeCommand, // 1B 69 61 FF
    ]);
  }

  // ===========================================================================
  // High-Level Operations (`getPrinterSettings`, `updatePrinterSettings`, BT Prefs)
  // ===========================================================================

  /// Queries the specified [keys] from the printer's NVRAM/EEPROM
  /// (`PrinterSetting::getPrinterSetting` at `0x00232de0` / `getPrinterSettingJNI` at `0x001a7f00`).
  ///
  /// Sequence:
  /// 1. Switches to Raster Mode (`ESC i a 0x01`).
  /// 2. Queries each requested [PrinterSettingItem] using its `CWSConnect` inquiry command.
  /// 3. Restores default mode (`ESC i a 0xFF`).
  Future<({int errorCode, Map<PrinterSettingItem, String> settings})>
      getPrinterSettings(
    List<PrinterSettingItem> keys, {
    bool isPjSeries = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }

    final results = <PrinterSettingItem, String>{};
    await transport.write(
      isPjSeries
          ? CommandCreator.setRasterModePJCommand
          : CommandCreator.setRasterModeCommand,
    );

    int errorCode = BrotherErrorCodes.errorNone;

    try {
      for (final key in keys) {
        final val = await _readSingleSetting(key, timeout: timeout);
        if (val == null) {
          errorCode = BrotherErrorCodes.errorCommunicationFailure;
          break;
        }
        results[key] = val;
      }
    } finally {
      await transport.write(CommandCreator.setDefaultModeCommand);
    }

    return (errorCode: errorCode, settings: results);
  }

  Future<String?> _readSingleSetting(
    PrinterSettingItem key, {
    required Duration timeout,
  }) async {
    try {
      switch (key) {
        case PrinterSettingItem.btIsDiscoverable:
          // `CWSConnect::sendESBTVisibility_R` (`0x00226940`): send 8B, read 1B
          await transport.write(readBtVisibilityCommand);
          final resp = await transport.readExact(1, timeout: timeout);
          return resp[0].toString();

        case PrinterSettingItem.btDeviceName:
          // `CWSConnect::sendESBTDevName_R` (`0x0021c8d0`): send 8B, read 1B length L <= 30, then L bytes
          await transport.write(readBtDeviceNameCommand);
          final lenByte = await transport.readExact(1, timeout: timeout);
          final len = lenByte[0];
          if (len > 0x1E) return null;
          if (len == 0) return '';
          final nameBytes = await transport.readExact(len, timeout: timeout);
          final nullIdx = nameBytes.indexOf(0);
          return latin1.decode(
            nullIdx >= 0 ? nameBytes.sublist(0, nullIdx) : nameBytes,
            allowInvalid: true,
          );

        case PrinterSettingItem.btBootMode:
          // `CWSConnect::sendESBTenable_R` (`0x00226bf0`): send 9B, read 3B (value at index 2)
          await transport.write(readBtOnBootCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          return resp[2].toString();

        case PrinterSettingItem.btAutoConnection:
          // `CWSConnect::getBluetoothReconnection` (`0x002150f0`) & `PrinterSetting::getBluetoothReconnection` (`0x0022e430`):
          // send 8B, read 1B: 1 -> "0", 2 -> "1"
          await transport.write(readBtReconnectionCommand);
          final resp = await transport.readExact(1, timeout: timeout);
          if (resp[0] == 1) return '0';
          if (resp[0] == 2) return '1';
          return resp[0].toString();

        case PrinterSettingItem.btPinCode:
          // `CWSConnect::sendESBTPinCode_R` (`0x0021eae0`): send 8B, read 4B PIN
          await transport.write(readBtPinCodeCommand);
          final resp = await transport.readExact(4, timeout: timeout);
          final nullIdx = resp.indexOf(0);
          return latin1.decode(
            nullIdx >= 0 ? resp.sublist(0, nullIdx) : resp,
            allowInvalid: true,
          );

        case PrinterSettingItem.wirelessOnBoot:
          // `CWSConnect::getWirelessOnBootEsc` (`0x00218dc0`): send 7B, read 1B
          await transport.write(CommandCreator.getWirelessOnBootCommand);
          final resp = await transport.readExact(1, timeout: timeout);
          return resp[0].toString();

        case PrinterSettingItem.wirelessDirectEnable:
          // `CWSConnect::sendESWFDenable_R` (`0x00214d40`): send 9B, read 3B (value at index 2)
          await transport.write(readWfdEnableCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          final v = resp[2];
          return (v == 1 || v == 2) ? v.toString() : '0';

        case PrinterSettingItem.wirelessDirectConnectMethod:
          // `CWSConnect::sendESWFDConnectMethod_R` (`0x002188e0`): send 9B, read 3B (value at index 2)
          await transport.write(readWfdConnectMethodCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          final v = resp[2];
          return (v == 1 || v == 2) ? v.toString() : '0';

        case PrinterSettingItem.wirelessDirectAutoGeneration:
          // `CWSConnect::sendESWFDAutoGeneration_R` (`0x00218680`): send 9B, read 3B (value at index 2)
          await transport.write(readWfdAutoGenerationCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          return resp[2] == 1 ? '1' : '0';

        case PrinterSettingItem.wirelessDirectSsid:
          // `CWSConnect::sendESWFDStaticSSID_R` (`0x00226cf0`): send 9B, read 2B LE length + SSID bytes
          await transport.write(readWfdSsidCommand);
          final lenBytes = await transport.readExact(2, timeout: timeout);
          final len = lenBytes[0] | (lenBytes[1] << 8);
          if (len == 0) return '';
          if (len > 32) return null;
          final ssidBytes = await transport.readExact(len, timeout: timeout);
          final nullIdx = ssidBytes.indexOf(0);
          return latin1.decode(
            nullIdx >= 0 ? ssidBytes.sublist(0, nullIdx) : ssidBytes,
            allowInvalid: true,
          );

        case PrinterSettingItem.wirelessDirectKey:
          // `CWSConnect::sendESWFDStaticKey_R` (`0x0021d220`): send 9B, read 2B length + key bytes
          await transport.write(readWfdStaticKeyCommand);
          final lenBytes = await transport.readExact(2, timeout: timeout);
          final len = lenBytes[0] | (lenBytes[1] << 8);
          if (len == 0) return '';
          if (len > 64) return null;
          final keyBytes = await transport.readExact(len, timeout: timeout);
          final nullIdx = keyBytes.indexOf(0);
          return latin1.decode(
            nullIdx >= 0 ? keyBytes.sublist(0, nullIdx) : keyBytes,
            allowInvalid: true,
          );

        case PrinterSettingItem.printSpeed:
          // `CWSConnect::getSpeedOther` (`0x002183f0`): send 10B, read 3B (value at index 2)
          await transport.write(readPrintSpeedCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          return resp[2].toString();

        case PrinterSettingItem.printDensity:
          // `CWSConnect::getDensityOther` (`0x0021a200`): send 7B, read 3B (signed density = resp[2] - 0x80)
          await transport.write(readPrintDensityCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          final signedDensity = resp[2] - 0x80;
          return signedDensity.toString();

        case PrinterSettingItem.printJpegHalftone:
          // `CWSConnect::getJPEGHalfOther` (`0x00217f10`): send 7B, read 3B (value at index 2)
          await transport.write(readJpegHalftoneCommand);
          final resp = await transport.readExact(3, timeout: timeout);
          return resp[2].toString();

        case PrinterSettingItem.printJpegScale:
          // `CWSConnect::getJPEGScale` (`0x00217780`): send 6B, read 1B
          await transport.write(readJpegScaleCommand);
          final resp = await transport.readExact(1, timeout: timeout);
          return resp[0].toString();

        case PrinterSettingItem.printCutPauseTime:
          // `CWSConnect::getCutPauseTime` (`0x002179c0`): framed DC1 command
          final dc1 = await Dc1CommandHelper.sendReceive(
            transport,
            Dc1CommandHelper.getCutPauseTimeCommand,
            timeout: timeout,
          );
          if (dc1.status != Dc1CommandStatus.success || dc1.payload.isEmpty) {
            return null;
          }
          return dc1.payload[0].toString();

        case PrinterSettingItem.powerInactivityTimeAc:
        case PrinterSettingItem.powerInactivityTimeBattery:
          // `CWSConnect::getAutoOffEscCommandPT` (`0x00227a40`): send 6B `ESC i U A 0x01 <0=Bat|1=AC>`, read 1B (* 10s)
          final isBat = key == PrinterSettingItem.powerInactivityTimeBattery;
          final cmd = Uint8List.fromList([
            0x1B,
            0x69,
            0x55,
            0x41,
            0x01,
            isBat ? 0x00 : 0x01,
          ]);
          await transport.write(cmd);
          final resp = await transport.readExact(1, timeout: timeout);
          return (resp[0] * 10).toString();

        default:
          // Network / PJL / MIB variable inquiry (`CWSConnect::sendGetStringDataFromPJL` at `0x0021c550`)
          final pjlCmd =
              FirmwareAndDeviceManager.buildPjlInquiryCommand(key.name);
          await transport.write(pjlCmd);
          final lenByte = await transport.readExact(1, timeout: timeout);
          final len = lenByte[0];
          if (len == 0) return '';
          final valBytes = await transport.readExact(len, timeout: timeout);
          return latin1.decode(valBytes, allowInvalid: true).trim();
      }
    } on TimeoutException {
      return null;
    }
  }

  /// Encodes a single [PrinterSettingItem] and [value] into its binary command representation
  /// (`PrinterSetting::setPrinterSetting` at `0x00236820`).
  static Uint8List encodeSettingWriteCommand(
    PrinterSettingItem key,
    String value,
  ) {
    switch (key) {
      case PrinterSettingItem.btIsDiscoverable:
        final enabled = value == '1' || value.toLowerCase() == 'true';
        return buildBluetoothVisibilityCommand(discoverable: enabled);

      case PrinterSettingItem.btDeviceName:
        return buildBluetoothDeviceNameCommand(value);

      case PrinterSettingItem.btBootMode:
        final enabled = value == '1' || value.toLowerCase() == 'true';
        return buildBluetoothOnBootCommand(enableOnBoot: enabled);

      case PrinterSettingItem.btAutoConnection:
        final enabled = value == '1' ||
            value == '2' ||
            value.toLowerCase() == 'true';
        return buildBluetoothReconnectionCommand(autoReconnect: enabled);

      case PrinterSettingItem.btPinCode:
        return buildBluetoothPinCommand(value);

      case PrinterSettingItem.wirelessDirectEnable:
        return buildWifiDirectEnableCommand(int.tryParse(value) ?? 0);

      case PrinterSettingItem.wirelessDirectConnectMethod:
        return buildWifiDirectConnectMethodCommand(int.tryParse(value) ?? 0);

      case PrinterSettingItem.wirelessDirectAutoGeneration:
        final enabled = value == '1' || value.toLowerCase() == 'true';
        return buildWifiDirectAutoGenerationCommand(autoGenerate: enabled);

      case PrinterSettingItem.wirelessDirectSsid:
        return buildWifiDirectSsidCommand(value);

      case PrinterSettingItem.wirelessDirectKey:
        return buildWifiDirectPassphraseCommand(value);

      case PrinterSettingItem.wirelessOnBoot:
        return buildWirelessOnBootCommand(int.tryParse(value) ?? 0);

      case PrinterSettingItem.printSpeed:
        final speed = int.tryParse(value);
        if (speed == null) {
          throw ArgumentError.value(value, 'value', 'Invalid print speed');
        }
        return buildPrintSpeedCommand(speed);

      case PrinterSettingItem.printDensity:
        final density = int.tryParse(value);
        if (density == null) {
          throw ArgumentError.value(value, 'value', 'Invalid print density');
        }
        return buildPrintDensityCommand(density);

      case PrinterSettingItem.printJpegHalftone:
        final half = int.tryParse(value);
        if (half == null) {
          throw ArgumentError.value(value, 'value', 'Invalid JPEG halftone');
        }
        return buildJpegHalftoneCommand(half);

      case PrinterSettingItem.printJpegScale:
        final scale = int.tryParse(value);
        if (scale == null) {
          throw ArgumentError.value(value, 'value', 'Invalid JPEG scale');
        }
        return buildJpegScaleCommand(scale);

      case PrinterSettingItem.printCutPauseTime:
        final pause = int.tryParse(value);
        if (pause == null) {
          throw ArgumentError.value(value, 'value', 'Invalid cut pause time');
        }
        return buildCutPauseTimeCommand(pause);

      case PrinterSettingItem.powerInactivityTimeAc:
        final sec = int.tryParse(value);
        if (sec == null) {
          throw ArgumentError.value(value, 'value', 'Invalid AC auto-off time');
        }
        return buildAutoOffCommand(sec, isBattery: false);

      case PrinterSettingItem.powerInactivityTimeBattery:
        final sec = int.tryParse(value);
        if (sec == null) {
          throw ArgumentError.value(
            value,
            'value',
            'Invalid battery auto-off time',
          );
        }
        return buildAutoOffCommand(sec, isBattery: true);

      default:
        return buildPjlSetCommand(key.mibSubOid ?? key.name, value);
    }
  }

  /// Updates the specified printer settings in NVRAM/EEPROM
  /// (`PrinterSetting::setPrinterSetting` at `0x00236820` & `CWSConnect::sendSetData` at `0x00227fb0`).
  ///
  /// Sequence (`CWSConnect::sendSetData`):
  /// 1. Emits Raster Mode switch (`ESC i a 0x01` or `ESC i a 0x00` for PJ).
  /// 2. Optionally emits the 16-byte `ESC i U O` wireless command envelope header
  ///    when [includeWirelessHeader] is true.
  /// 3. Appends each encoded setting command from [settings].
  /// 4. Appends `ESC ~ S` (`CommandCreator.saveWirelessCommand`) when [saveSettings] is true.
  /// 5. Restores default mode (`ESC i a 0xFF`) and optionally appends `ESC i U x` ([applyReset]).
  Future<({int errorCode, Uint8List bytesSent})> updatePrinterSettings(
    Map<PrinterSettingItem, String> settings, {
    bool isPjSeries = false,
    bool includeWirelessHeader = false,
    bool saveSettings = true,
    bool applyReset = false,
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }

    final bodyBuilder = BytesBuilder(copy: false);
    try {
      for (final entry in settings.entries) {
        if (entry.value.isEmpty) continue;
        bodyBuilder.add(encodeSettingWriteCommand(entry.key, entry.value));
      }
    } on Object {
      return (
        errorCode: BrotherErrorCodes.errorInvalidParameter, // 0x27 (39)
        bytesSent: Uint8List(0),
      );
    }

    final bodyBytes = bodyBuilder.takeBytes();
    final packetBuilder = BytesBuilder(copy: false);

    // 1. Switch to Raster Mode (`CWSConnect::addESRaster` at `0x00214790`)
    packetBuilder.add(
      isPjSeries
          ? CommandCreator.setRasterModePJCommand
          : CommandCreator.setRasterModeCommand,
    );

    // 2. Optional 16-byte `byES_SendCommands` header (`0x003bc050`) with payload length at bytes 8..11
    if (includeWirelessHeader) {
      final header =
          Uint8List.fromList(CommandCreator.wirelessSendCommandsHeader);
      final totalInnerLen = bodyBytes.length + (saveSettings ? 3 : 0);
      ByteData.sublistView(header)
          .setUint32(8, totalInnerLen, Endian.little);
      packetBuilder.add(header);
    }

    // 3. Setting command payloads
    packetBuilder.add(bodyBytes);

    // 4. `byES_SaveCommand` (`ESC ~ S` at `0x003bc040`)
    if (saveSettings && bodyBytes.isNotEmpty) {
      packetBuilder.add(CommandCreator.saveWirelessCommand);
    }

    // 5. Restore default mode (`ESC i a 0xFF`) + optional `ESC i U x` reset (`0x00227fb0` line 370)
    packetBuilder.add(CommandCreator.setDefaultModeCommand);
    if (applyReset) {
      packetBuilder.add(applyResetCommand);
    }

    final packet = packetBuilder.takeBytes();
    await transport.write(packet);
    return (
      errorCode: BrotherErrorCodes.errorNone,
      bytesSent: packet,
    );
  }

  /// Queries the printer's `Bluetooth_21` (`0x55 0x0D`) SSP, AuthMode, and PowerSaveMode settings
  /// (`Bluetooth_21.getBluetoothSettingFromPrinter` in `Bluetooth_21.java`).
  Future<({int errorCode, BluetoothPreference preference})>
      _getBluetooth21Preference({
    required Duration timeout,
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }

    int errorCode = BrotherErrorCodes.errorNone;
    BtSsp enableSsp = BtSsp.noChange;
    BtPowerSaveMode powerSaveMode = BtPowerSaveMode.noChange;
    BtAuthMode? authMode;

    // 1. Query SSP (`1B 69 61 01 55 0D 8A` -> read 1B -> `1B 69 61 FF`)
    try {
      await transport.write(readBtSspCommand);
      final sspResp = await transport.readExact(1, timeout: timeout);
      await transport.write(CommandCreator.setDefaultModeCommand);
      enableSsp = BtSsp.fromCommand(sspResp[0]);
      if (enableSsp == BtSsp.enable) {
        authMode = BtAuthMode.noAuth;
      } else if (enableSsp == BtSsp.disable) {
        authMode = BtAuthMode.pinCode;
      }
    } on TimeoutException {
      await transport.write(CommandCreator.setDefaultModeCommand);
      errorCode = BrotherErrorCodes.errorCommunicationFailure;
    }

    // 2. Query PowerSaveMode (`1B 69 61 01 55 0D 88` -> read 1B -> `1B 69 61 FF`)
    try {
      await transport.write(readBtPowerSaveModeCommand);
      final powerResp = await transport.readExact(1, timeout: timeout);
      await transport.write(CommandCreator.setDefaultModeCommand);
      powerSaveMode = BtPowerSaveMode.fromCommand(powerResp[0]);
    } on TimeoutException {
      await transport.write(CommandCreator.setDefaultModeCommand);
      errorCode = BrotherErrorCodes.errorCommunicationFailure;
    }

    return (
      errorCode: errorCode,
      preference: BluetoothPreference(
        enableSsp: enableSsp,
        powerSaveMode: powerSaveMode,
        authMode: authMode,
      ),
    );
  }

  /// Checks whether an `MW-145BT` (`modelId == 1`) requires the explicit `0x55 0x0D 0x09`
  /// authentication mode command (`Bluetooth_21.needBluetoothAuthChange` in `Bluetooth_21.java`).
  ///
  /// Sends `1B 69 58 53 31 01 00`, reads 32 bytes, and checks if the string contains `"1.00"`.
  Future<({int errorCode, bool needsAuthChange})> _needBluetoothAuthChange({
    int? modelId,
    required Duration timeout,
  }) async {
    if (modelId != 1) {
      return (errorCode: BrotherErrorCodes.errorNone, needsAuthChange: false);
    }
    try {
      await transport.write(readMw145BtFirmInfoCommand);
      final resp = await transport.readExact(32, timeout: timeout);
      final str = latin1.decode(resp, allowInvalid: true);
      return (
        errorCode: BrotherErrorCodes.errorNone,
        needsAuthChange: str.contains('1.00'),
      );
    } on TimeoutException {
      return (
        errorCode: BrotherErrorCodes.errorCommunicationFailure,
        needsAuthChange: false,
      );
    }
  }

  /// Queries the printer's Bluetooth configuration (`getBluetoothPreference`:
  /// `Bluetooth_21.getBluetoothSettingFromPrinter` for MW-series `0x55 0x0D` SSP & PowerSaveMode,
  /// and `PrinterSetting::GetBluetoothConfigData_forWrite` at `0x0022ebe0` for NVRAM Bluetooth keys).
  ///
  /// - When [modelId] is one of [bluetooth21SupportedModelIds] (`MW-145BT`, `MW-145MFi`, `MW-260`,
  ///   `MW-260MFi`, `MW-170`) or [queryBluetooth21] is `true`, executes the `Bluetooth_21`
  ///   queries (`1B 69 61 01 55 0D 8A` for `enableSsp`/`authMode` and `1B 69 61 01 55 0D 88` for
  ///   `powerSaveMode`).
  /// - For non-MW models (unless [queryBluetooth21] is explicitly `false`), queries the 4 NVRAM
  ///   Bluetooth `PrinterSettingItem` keys (`btIsDiscoverable`, `btDeviceName`, `btBootMode`,
  ///   `btAutoConnection`) and optionally queries `Bluetooth_21` when [queryBluetooth21] is `true`.
  Future<({int errorCode, BluetoothPreference preference})>
      getBluetoothPreference({
    int? modelId,
    bool? queryBluetooth21,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final isMwBt21 = isBluetooth21Model(modelId);
    final shouldQueryBt21 = queryBluetooth21 ?? isMwBt21;
    final shouldQueryNvram = !isMwBt21;

    int errorCode = BrotherErrorCodes.errorNone;
    bool? isDiscoverable;
    String? deviceName;
    bool? enableOnBoot;
    bool? autoConnection;
    BtSsp? enableSsp;
    BtPowerSaveMode? powerSaveMode;
    BtAuthMode? authMode;

    if (shouldQueryNvram) {
      final res = await getPrinterSettings(
        const <PrinterSettingItem>[
          PrinterSettingItem.btIsDiscoverable,
          PrinterSettingItem.btDeviceName,
          PrinterSettingItem.btBootMode,
          PrinterSettingItem.btAutoConnection,
        ],
        timeout: timeout,
      );
      errorCode = res.errorCode;
      final map = res.settings;
      isDiscoverable = map.containsKey(PrinterSettingItem.btIsDiscoverable)
          ? map[PrinterSettingItem.btIsDiscoverable] == '1'
          : null;
      deviceName = map[PrinterSettingItem.btDeviceName];
      enableOnBoot = map.containsKey(PrinterSettingItem.btBootMode)
          ? map[PrinterSettingItem.btBootMode] == '1'
          : null;
      autoConnection = map.containsKey(PrinterSettingItem.btAutoConnection)
          ? map[PrinterSettingItem.btAutoConnection] == '1'
          : null;
    }

    if (shouldQueryBt21 &&
        (!shouldQueryNvram || errorCode == BrotherErrorCodes.errorNone)) {
      final bt21Res = await _getBluetooth21Preference(timeout: timeout);
      if (bt21Res.errorCode != BrotherErrorCodes.errorNone) {
        errorCode = bt21Res.errorCode;
      }
      enableSsp = bt21Res.preference.enableSsp;
      powerSaveMode = bt21Res.preference.powerSaveMode;
      authMode = bt21Res.preference.authMode;
    }

    return (
      errorCode: errorCode,
      preference: BluetoothPreference(
        isDiscoverable: isDiscoverable,
        deviceName: deviceName,
        enableOnBoot: enableOnBoot,
        autoConnection: autoConnection,
        enableSsp: enableSsp,
        powerSaveMode: powerSaveMode,
        authMode: authMode,
      ),
    );
  }

  /// Updates the printer's Bluetooth configuration (`updateBluetoothPreference`:
  /// `Bluetooth_21.updatePrinterBluetoothSetting` for `enableSsp`, `powerSaveMode`, and `authMode`,
  /// and `PrinterSetting::AddBluetoothConfigData_forWrite` at `0x0022d1a0` for NVRAM Bluetooth keys).
  ///
  /// When [preference] specifies `enableSsp`, `powerSaveMode`, or `authMode` (or [modelId] is one of
  /// [bluetooth21SupportedModelIds]), it executes the `Bluetooth_21` protocol:
  /// 1. If [queryCurrentBeforeUpdate] is `true` ( matching `Bluetooth_21.updatePrinterBluetoothSetting`),
  ///    queries the current SSP & PowerSaveMode from the printer first (and checks MW-145BT firmware
  ///    `"1.00"` via `needBluetoothAuthChange` when `modelId == 1`).
  /// 2. Emits `1B 69 61 01` + (`55 0D 0A <ssp>`) + (`55 0D 09 <auth>`) + (`55 0D 08 <power>`) +
  ///    `55 0D 03` + `1B 69 61 FF`.
  Future<({int errorCode, Uint8List bytesSent})> updateBluetoothPreference(
    BluetoothPreference preference, {
    int? modelId,
    bool saveSettings = true,
    bool queryCurrentBeforeUpdate = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final settings = <PrinterSettingItem, String>{};
    if (preference.isDiscoverable != null) {
      settings[PrinterSettingItem.btIsDiscoverable] =
          preference.isDiscoverable! ? '1' : '0';
    }
    if (preference.deviceName != null) {
      settings[PrinterSettingItem.btDeviceName] = preference.deviceName!;
    }
    if (preference.enableOnBoot != null) {
      settings[PrinterSettingItem.btBootMode] =
          preference.enableOnBoot! ? '1' : '0';
    }
    if (preference.autoConnection != null) {
      settings[PrinterSettingItem.btAutoConnection] =
          preference.autoConnection! ? '1' : '0';
    }
    if (preference.pinCode != null) {
      settings[PrinterSettingItem.btPinCode] = preference.pinCode!;
    }

    final hasBt21Fields = (preference.enableSsp != null &&
            preference.enableSsp != BtSsp.noChange) ||
        (preference.powerSaveMode != null &&
            preference.powerSaveMode != BtPowerSaveMode.noChange) ||
        (preference.authMode != null &&
            preference.authMode != BtAuthMode.noChange);

    final totalBytesSent = BytesBuilder(copy: false);

    if (settings.isNotEmpty) {
      final nvramRes =
          await updatePrinterSettings(settings, saveSettings: saveSettings);
      if (nvramRes.errorCode != BrotherErrorCodes.errorNone) {
        return nvramRes;
      }
      totalBytesSent.add(nvramRes.bytesSent);
    }

    if (hasBt21Fields || (settings.isEmpty && isBluetooth21Model(modelId))) {
      if (!hasBt21Fields) {
        return (
          errorCode: BrotherErrorCodes.errorNone,
          bytesSent: totalBytesSent.takeBytes(),
        );
      }
      if (!transport.isConnected) {
        await transport.connect();
      }

      BluetoothPreference? currentPref;
      bool needAuthChange = false;
      if (queryCurrentBeforeUpdate) {
        final currentRes = await _getBluetooth21Preference(timeout: timeout);
        if (currentRes.errorCode != BrotherErrorCodes.errorNone) {
          return (
            errorCode: currentRes.errorCode,
            bytesSent: totalBytesSent.takeBytes(),
          );
        }
        currentPref = currentRes.preference;

        final authCheck = await _needBluetoothAuthChange(
          modelId: modelId,
          timeout: timeout,
        );
        if (authCheck.errorCode != BrotherErrorCodes.errorNone) {
          return (
            errorCode: authCheck.errorCode,
            bytesSent: totalBytesSent.takeBytes(),
          );
        }
        needAuthChange = authCheck.needsAuthChange;
      }

      final bt21Packet = buildBluetooth21SettingChangeCommand(
        preference,
        current: currentPref,
        isMw145Bt: modelId == 1,
        needAuthChange: needAuthChange,
      );
      if (bt21Packet != null) {
        await transport.write(bt21Packet);
        totalBytesSent.add(bt21Packet);
      }
    }

    return (
      errorCode: BrotherErrorCodes.errorNone,
      bytesSent: totalBytesSent.takeBytes(),
    );
  }
}

/// Factory firmware version query variant (`FileTransfer::getFirmVerByFactoryCommandOrWiFi` at `0x0023aaa0`).
enum FirmVerFactoryCommandType {
  /// Default `DC1` raster command: `ESC i \x11 I V \0 \x01 \0 \0` (`0x00237850`).
  dc1Raster,

  /// Factory Variant 1 (`*(this + 0x1c0) == 1`): `1B 69 61 FA 55 0F 01 01` (8B -> 5B response).
  factoryVariant1,

  /// Factory Variant 2 (`*(this + 0x1c0) == 2`): `1B 69 61 FA 55 0E 01` (7B -> 16B response).
  factoryVariant2,

  /// Factory Variant 3 (`*(this + 0x1c0) == 3`): `1B 69 61 FA 55 0F 02 01` (8B -> length-prefixed response).
  factoryVariant3,

  /// Factory Variant 4 (`*(this + 0x1c0) == 4`): `1B 69 61 FA 55 0E 01` (7B -> 5B response).
  factoryVariant4,
}

/// Manager for Firmware, Media Version, Serial Number, Boot Mode, and System Report
/// (`getFirmVerJNI`, `getMediaVerJNI`, `getSerialNumberJNI`, `getBootModeJNI`,
/// `getPageCounterJNI`, `getSystemReportJNI`, `updateFirmJNI`).
class FirmwareAndDeviceManager {
  final PrinterTransport transport;

  /// `ESC i U v` (`BasePrinter::getMediaVer` at `0x001ade80`).
  static final Uint8List getMediaVerCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x55, 0x76]);

  /// `ESC i a 0xFA 0x55 0x0C 0x82 ESC i a 0xFF` (`BasePrinter::getSerialNumberFromESCPCommand` at `0x001b0400`).
  static final Uint8List getSerialNumberEscpCommand = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0xFA,
    0x55,
    0x0C,
    0x82,
    0x1B,
    0x69,
    0x61,
    0xFF,
  ]);

  /// `ESC i F i 0x01` (`FileTransfer::getBootMode` at `0x002396a0`).
  static final Uint8List getBootModeCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x46, 0x69, 0x01]);

  /// `ESC i X G` (`BasePrinter::getSystemReport` at `0x001b0a60`).
  static final Uint8List getSystemReportCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x58, 0x47]);

  /// Factory firmware inquiry command 1 (`0x0023aaa0` line 210): `1B 69 61 FA 55 0F 01 01`.
  static final Uint8List firmVerFactoryCmd1 = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0xFA,
    0x55,
    0x0F,
    0x01,
    0x01,
  ]);

  /// Factory firmware inquiry command 2 & 4 (`0x0023aaa0` line 330): `1B 69 61 FA 55 0E 01`.
  static final Uint8List firmVerFactoryCmd2 = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0xFA,
    0x55,
    0x0E,
    0x01,
  ]);

  /// Factory firmware inquiry command 3 (`0x0023aaa0` line 353): `1B 69 61 FA 55 0F 02 01`.
  static final Uint8List firmVerFactoryCmd3 = Uint8List.fromList(const [
    0x1B,
    0x69,
    0x61,
    0xFA,
    0x55,
    0x0F,
    0x02,
    0x01,
  ]);

  const FirmwareAndDeviceManager(this.transport);

  /// Extracts a version string from a binary `.bin`, `.pd3`, or `.blf` firmware/media header buffer
  /// (`getFirmFileVerJNI` at `0x001a9490`, `getMediaFileVerJNI` at `0x001a8ed0`,
  /// `FileTransfer::getFileVersion` at `0x0023df90`).
  static String extractVersionFromPackageHeader(Uint8List packageBytes) {
    final text = latin1.decode(
      packageBytes.length > 256 ? packageBytes.sublist(0, 256) : packageBytes,
      allowInvalid: true,
    );
    final match = RegExp(r'V?\d+\.\d+(?:\.\d+)?').firstMatch(text);
    return match?.group(0) ?? '0.00';
  }

  /// Extracts the firmware version from a local `.pd3`, `.blf`, or `.bin` file path
  /// (`getFirmFileVer` / `getFirmFileVerJNI` at `0x001a9490`).
  static Future<String> getFirmFileVer(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return '';
    final bytes = await file.readAsBytes();
    return extractVersionFromPackageHeader(bytes);
  }

  /// Extracts the media data version from a local `.pd3`, `.blf`, or `.bin` file path
  /// (`getMediaFileVer` / `getMediaFileVerJNI` at `0x001a8ed0`).
  static Future<String> getMediaFileVer(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return '';
    final bytes = await file.readAsBytes();
    return extractVersionFromPackageHeader(bytes);
  }

  /// Queries the printer's installed firmware version over [transport]
  /// (`FileTransfer::getFirmVer` at `0x0023b3d0`, `getFirmVerByRasterCommand` at `0x00237850`,
  /// `getFirmVerByFactoryCommandOrWiFi` at `0x0023aaa0`, `getFirmVerJNI` at `0x001a9390`).
  Future<String> getFirmVersion({
    FirmVerFactoryCommandType commandType = FirmVerFactoryCommandType.dc1Raster,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }

    if (commandType == FirmVerFactoryCommandType.dc1Raster) {
      final res = await Dc1CommandHelper.sendReceive(
        transport,
        Dc1CommandHelper.firmVerRasterCommand,
        maxResponseBytes: 32,
        timeout: timeout,
      );
      if (res.status == Dc1CommandStatus.success) {
        return res.text.trim();
      }
      return '';
    }

    // Factory command variants (`FileTransfer::getFirmVerByFactoryCommandOrWiFi` at `0x0023aaa0`)
    try {
      Uint8List rawResp;
      switch (commandType) {
        case FirmVerFactoryCommandType.factoryVariant1:
          await transport.write(firmVerFactoryCmd1);
          rawResp = await transport.readExact(5, timeout: timeout);
          break;
        case FirmVerFactoryCommandType.factoryVariant2:
          await transport.write(firmVerFactoryCmd2);
          rawResp = await transport.readExact(16, timeout: timeout);
          break;
        case FirmVerFactoryCommandType.factoryVariant4:
          await transport.write(firmVerFactoryCmd2);
          rawResp = await transport.readExact(5, timeout: timeout);
          break;
        case FirmVerFactoryCommandType.factoryVariant3:
          await transport.write(firmVerFactoryCmd3);
          final lenByte = await transport.readExact(1, timeout: timeout);
          rawResp = await transport.readExact(lenByte[0], timeout: timeout);
          break;
        case FirmVerFactoryCommandType.dc1Raster:
          return '';
      }

      // Restore default mode (`ESC i a 0xFF`)
      await transport.write(CommandCreator.setDefaultModeCommand);

      final nullIdx = rawResp.indexOf(0);
      final clean =
          nullIdx >= 0 ? rawResp.sublist(0, nullIdx) : rawResp;
      final rawStr = latin1.decode(clean, allowInvalid: true).trim();
      if (rawStr.isEmpty) return '';

      final tokens =
          rawStr.split(' ').where((t) => t.trim().isNotEmpty).toList();
      if (tokens.isEmpty) return '';

      // Strip 'FIRMVER=', '"', '\r', '\n', '.', 'V' (`0x0023aaa0` lines 169-196)
      return tokens.last
          .replaceAll('FIRMVER=', '')
          .replaceAll('"', '')
          .replaceAll('\r', '')
          .replaceAll('\n', '')
          .replaceAll('.', '')
          .replaceAll('V', '');
    } on TimeoutException {
      return '';
    }
  }

  /// Queries the printer's installed media configuration version (`BasePrinter::getMediaVer`
  /// at `0x001ade80`, `getMediaVerJNI` at `0x001a8dd0`).
  ///
  /// Wire protocol:
  /// 1. Sends `ESC i U v` (`[0x1B, 0x69, 0x55, 0x76]`).
  /// 2. Reads up to 8 bytes: `buf[0]` is the string length `L` (`L < 8`), followed by `L` ASCII bytes.
  Future<String> getMediaVersion({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }
    await transport.write(getMediaVerCommand);
    try {
      final lenByte = await transport.readExact(1, timeout: timeout);
      final len = lenByte[0];
      if (len == 0 || len >= 8) {
        return '';
      }
      final payload = await transport.readExact(len, timeout: timeout);
      final nullIdx = payload.indexOf(0);
      return latin1.decode(
        nullIdx >= 0 ? payload.sublist(0, nullIdx) : payload,
        allowInvalid: true,
      );
    } on TimeoutException {
      return '';
    }
  }

  /// Queries the printer's hardware serial number (`BasePrinter::getSerialNumber` at `0x001b16b0`,
  /// `getSerialNumberFromRasterCommand` at `0x001b1470`, `getSerialNumberFromESCPCommand` at `0x001b0400`,
  /// `getSerialNumberJNI` at `0x001a9290`).
  ///
  /// When [useEscpCommand] is false (default), sends the 8-byte `DC1` raster inquiry
  /// `ESC i \x11 I S \0 \0 \0` and parses the 5-byte `DC1Command` header + payload.
  /// When [useEscpCommand] is true, sends the 11-byte factory ESC/P inquiry
  /// `ESC i a 0xFA 0x55 0x0C 0x82 ESC i a 0xFF` and reads a 1-byte length prefix `L` followed by `L` bytes.
  Future<String> getSerialNumber({
    bool useEscpCommand = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }

    if (!useEscpCommand) {
      final res = await Dc1CommandHelper.sendReceive(
        transport,
        Dc1CommandHelper.serialNumberRasterCommand,
        maxResponseBytes: 64,
        timeout: timeout,
      );
      if (res.status == Dc1CommandStatus.success) {
        return res.text.trim();
      }
      return '';
    }

    // `BasePrinter::getSerialNumberFromESCPCommand` (`0x001b0400`)
    await transport.write(getSerialNumberEscpCommand);
    try {
      final lenByte = await transport.readExact(1, timeout: timeout);
      final len = lenByte[0];
      if (len == 0) return '';
      final payload = await transport.readExact(len, timeout: timeout);
      final nullIdx = payload.indexOf(0);
      return latin1.decode(
        nullIdx >= 0 ? payload.sublist(0, nullIdx) : payload,
        allowInvalid: true,
      );
    } on TimeoutException {
      return '';
    }
  }

  /// Queries the printer's current boot mode (`FileTransfer::getBootMode` at `0x002396a0`,
  /// `getBootModeJNI` at `0x001a9a10`).
  ///
  /// Sends `ESC i F i 0x01` (`[0x1B, 0x69, 0x46, 0x69, 0x01]`) and reads 1 byte:
  /// - `0`: Normal mode
  /// - `1`: Boot / Flash mode
  /// - `-1`: Communication failure / timeout
  Future<int> getBootMode({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }
    await transport.write(getBootModeCommand);
    try {
      final resp = await transport.readExact(1, timeout: timeout);
      return resp[0];
    } on TimeoutException {
      return -1;
    }
  }

  /// Queries the printer's full self-test system report (`BasePrinter::getSystemReport` at `0x001b0a60`,
  /// `getSystemReportJNI` at `0x001a8450`).
  ///
  /// Wire protocol:
  /// 1. Sends `ESC i X G` (`[0x1B, 0x69, 0x58, 0x47]`).
  /// 2. Reads a 2-byte Little-Endian report byte length `reportLen`.
  /// 3. Reads `reportLen` bytes and sanitizes any byte `> 0x7E` to `'?'` (`0x3F`)
  ///    matching `BasePrinter::getSystemReport` lines 162–164.
  Future<String> getSystemReport({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await transport.connect();
    }
    await transport.write(getSystemReportCommand);
    try {
      final lenBytes = await transport.readExact(2, timeout: timeout);
      final reportLen = lenBytes[0] | (lenBytes[1] << 8);
      if (reportLen <= 0) return '';
      final rawReport = await transport.readExact(reportLen, timeout: timeout);
      final sanitized = Uint8List(rawReport.length);
      for (int i = 0; i < rawReport.length; i++) {
        final b = rawReport[i];
        sanitized[i] = b > 0x7E ? 0x3F : b;
      }
      return latin1.decode(sanitized);
    } on TimeoutException {
      return '';
    }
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

  /// Executes the full protocol-aware firmware update workflow (`FileTransfer::updateFirm`
  /// at `0x002408c0` and `FileTransfer::changeTransferMode` at `0x0023e2f0`).
  ///
  /// Sequence:
  /// 1. Optionally switches transfer mode (`changeTransferMode`: queries boot mode `ESC i F i 0x01`,
  ///    and if in normal mode `0x01`, sends `ESC i F M` and verifies the 32-byte status packet has `raw[18] == 0x01`).
  /// 2. Sends `ESC i F I` (`initTemplateTransfer`) and streams the `.pd3` or `.blf` firmware package
  ///    via [TemplateManager.transfer].
  Future<FileTransferResult> updateFirm(
    Uint8List firmwareBytes, {
    String? fileName,
    bool changeTransferMode = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (firmwareBytes.isEmpty) {
      return const FileTransferResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorFileEmpty,
      );
    }

    if (!transport.isConnected) {
      await transport.connect();
    }

    int extraBytes = 0;
    if (changeTransferMode) {
      // `FileTransfer::changeTransferMode` (`0x0023e2f0`)
      final mode = await getBootMode(timeout: timeout);
      extraBytes += getBootModeCommand.length;
      if (mode < 0) {
        return FileTransferResult(
          isSuccess: false,
          errorCode: BrotherErrorCodes.errorCommunicationFailure,
          bytesTransferred: extraBytes,
        );
      }
      if (mode == 1) {
        await transport.write(TemplateManager.enterTransferModeCommand);
        extraBytes += TemplateManager.enterTransferModeCommand.length;
        try {
          final statusResp = await transport.readExact(32, timeout: timeout);
          if (statusResp.length < 19 || statusResp[18] != 0x01) {
            return FileTransferResult(
              isSuccess: false,
              errorCode: BrotherErrorCodes.errorOutOfMemory, // 0x28 (40)
              bytesTransferred: extraBytes,
            );
          }
        } on TimeoutException {
          return FileTransferResult(
            isSuccess: false,
            errorCode: BrotherErrorCodes.errorCommunicationFailure,
            bytesTransferred: extraBytes,
          );
        }
      }
    }

    final tm = TemplateManager(transport);
    final res = await tm.transfer(
      firmwareBytes,
      fileName: fileName,
      timeout: timeout,
    );
    return FileTransferResult(
      isSuccess: res.isSuccess,
      errorCode: res.errorCode,
      bytesTransferred: extraBytes + res.bytesTransferred,
      segmentsTransferred: res.segmentsTransferred,
    );
  }
}
