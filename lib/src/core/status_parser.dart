import 'dart:convert';
import 'dart:typed_data';
import 'model_registry.dart';

/// Controls how status error bytes 8 and 9 are evaluated.
enum StatusParseMode {
  /// Replicates the exact `libcreatedata.so` (`PrintStatusManager::getErrorInfo`)
  /// behavior where exact equality (`==`) is used instead of bitwise AND (`&`),
  /// causing concurrent bits in Error Byte 1 (e.g. `0x05` = Cover Open + Paper Jam)
  /// to fall through to `ERROR_NONE` (`1`).
  sdkBugCompatible,

  /// Evaluates Error Byte 1 and Error Byte 2 using prioritized bitwise AND (`&`)
  /// masks so multiple simultaneous hardware faults are always caught.
  enhancedBitmask,
}

/// Unified Brother SDK Error Codes (`1..58`) from `PrintStatusManager` (`0x001e9d10`..`0x001f19b0`).
class BrotherErrorCodes {
  const BrotherErrorCodes._();

  static const int errorNone = 1;

  /// `0x02`: Connected printer is not a target printer (`PrintStatusManager::checkPrinter` at `0x001e9d10`),
  /// or communication timeout on status read.
  static const int errorNotSameModel = 2;
  static const int errorTimeout = 2;

  /// `0x03`: Connected printer is not Brother (`PrintStatusManager::checkPrinter` at `0x001e9d10`),
  /// or invalid/corrupted bitmap data.
  static const int errorNotBrotherPrinter = 3;
  static const int errorBadFile = 3;

  static const int errorCoverOpen = 4;
  static const int errorOutOfPaper = 4;
  static const int errorBatteryLow = 5;
  static const int errorPowerOff = 6;
  static const int errorCommunicationFailure = 6;
  static const int errorBatteryEmpty = 7;
  static const int errorOverheat = 7;
  static const int errorPaperJam = 8;
  static const int errorWrongAdapter = 9;
  static const int errorFeedFailure = 11;
  static const int errorSystemFault = 12;

  /// `0x0D` (`13`): No media is in the printer (`PrintStatusManager::checkPaper` at `0x001f0c80`
  /// & `PrintStatusManager::getLabelInfo` at `0x001eca00`).
  static const int errorPaperEmpty = 13;
  static const int errorCommunicationError = 13;

  static const int errorCoverOpenDuringPrint = 31;

  /// `0x17` (`23`): File/data does not support file transfer (`FileTransfer::transfer` at `0x00240300`).
  static const int errorUnsupportedFile = 23;

  /// `0x1C` (`28`): File path is empty or cannot be loaded (`FileTransfer::transfer` at `0x00240300`).
  static const int errorFileEmpty = 28;

  /// `0x1D` (`29`): Not a target model for this function (`FileTransfer::transferTemplateForPTE500` at `0x00240da0`).
  static const int errorNotTargetModel = 29;

  /// `0x1E` (`30`): Firmware update is not supported with the current connection interface (`FileTransfer::updateFirm` at `0x002408c0`).
  static const int errorFirmUpdateUnsupported = 30;

  /// `0x20` (`32`): The media in the printer is different from print setting
  /// (`PrintStatusManager::checkPaper` at `0x001f0c80` & `PrintStatusManager::getErrorInfo` at `0x001ed9a0`).
  static const int errorWrongLabel = 32;
  static const int errorBufferFull = 32;

  static const int errorPrinterBusy = 35;
  static const int errorCancelled = 37;

  /// `0x26` (`38`): Get/Set printer settings is not supported (`PrinterSetting::getPrinterSetting` at `0x00232de0`).
  static const int errorSettingUnsupported = 38;

  static const int errorInvalidParameter = 39;
  static const int errorOutOfMemory = 40;

  /// `0x29` (`41`): Get template list is not supported with current interface (`FileTransfer::getTemplateList` at `0x0023d540`).
  static const int errorTemplateListUnsupported = 41;

  /// `0x2A` (`42`): The printer does not have a template (`FileTransfer::getTemplateListFromESPCommand` at `0x0023b440`).
  static const int errorTemplateNotExist = 42;

  static const int errorFeatureUnsupported = 44;
  static const int errorTubeInsertion = 45;
  static const int errorTubeRibbonEmpty = 46;
  static const int errorResolutionMismatch = 49;
  static const int errorAcUnplugged = 50;
  static const int errorBatteryChargeFail = 51;
  static const int errorUnsupportedMedia = 52;
  static const int errorTubeCutterJam = 53;
  static const int errorTwoColorUnsupported = 54;
  static const int errorMonoUnsupported = 55;
  static const int errorWrongTextColor = 57;
  static const int errorWrongBackgroundColor = 58;

  /// Human-readable diagnostic message for an SDK error code.
  static String messageForCode(int code) {
    switch (code) {
      case errorNone:
        return 'Ready.';
      case errorTimeout:
        return 'Communication timeout or connected printer is not the target model.';
      case errorBadFile:
        return 'Corrupted image, invalid raster data, or connected device is not a Brother printer.';
      case errorCoverOpen:
        return 'Cover is open or ran out of media.';
      case errorBatteryLow:
        return 'Battery level is too low to print.';
      case errorPowerOff:
        return 'Power is turned off or communication failed.';
      case errorBatteryEmpty:
        return 'Printer overheated or battery is depleted.';
      case errorPaperJam:
        return 'A paper jam has occurred.';
      case errorWrongAdapter:
        return 'Wrong power adapter.';
      case errorFeedFailure:
        return 'Printer cannot feed paper or paper is empty.';
      case errorSystemFault:
        return 'Printer is out of order (system voltage fault).';
      case errorPaperEmpty:
        return 'No media is in the printer.';
      case errorCoverOpenDuringPrint:
        return 'Cover opened during printing.';
      case errorUnsupportedFile:
        return 'File does not support file transfer.';
      case errorFileEmpty:
        return 'Argument file path is empty or cannot be loaded.';
      case errorNotTargetModel:
        return 'Not a target model for this function.';
      case errorFirmUpdateUnsupported:
        return 'Firmware update is not supported with the current connection interface.';
      case errorWrongLabel:
        return 'The media in the printer is different from print setting.';
      case errorPrinterBusy:
        return 'Printer is in operation.';
      case errorCancelled:
        return 'Print job or status check was cancelled.';
      case errorSettingUnsupported:
        return 'Get or set printer settings is not supported with the current connection interface.';
      case errorInvalidParameter:
        return 'Parameter exceeds allowed length or range.';
      case errorOutOfMemory:
        return 'Out of memory.';
      case errorTemplateListUnsupported:
        return 'Get template list is not supported with the current connection interface.';
      case errorTemplateNotExist:
        return 'The printer does not have a template.';
      case errorFeatureUnsupported:
        return 'Not enough memory in the printer or unsupported feature.';
      case errorTubeInsertion:
        return 'Tube is not inserted correctly or feed motor overheat.';
      case errorTubeRibbonEmpty:
        return 'Tube ribbon is not loaded or thermal head overheat.';
      case errorResolutionMismatch:
        return 'Cannot print at the selected resolution.';
      case errorAcUnplugged:
        return 'AC adapter was unplugged during printing.';
      case errorBatteryChargeFail:
        return 'Unable to charge battery.';
      case errorUnsupportedMedia:
        return 'Unsupported media is loaded.';
      case errorTubeCutterJam:
        return 'Tube cutter does not work.';
      case errorTwoColorUnsupported:
        return 'Paper does not support two-color printing.';
      case errorMonoUnsupported:
        return 'Paper does not support monochrome printing.';
      case errorWrongTextColor:
        return 'The text color of the media in the printer is different from print setting.';
      case errorWrongBackgroundColor:
        return 'The background color of the media in the printer is different from print setting.';
      default:
        return 'Unknown error ($code).';
    }
  }
}

/// Normalized battery telemetry word (`BatteryNormalized`, 16 bytes at `0x00265710`).
class BatteryNormalized {
  final int transformedLevel1;
  final int transformedLevel2;
  final int batteryState;
  final int rawLevel;

  const BatteryNormalized({
    required this.transformedLevel1,
    required this.transformedLevel2,
    required this.batteryState,
    required this.rawLevel,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'transformedLevel1': transformedLevel1,
        'transformedLevel2': transformedLevel2,
        'batteryState': batteryState,
        'rawLevel': rawLevel,
      };
}

/// Parsed 32-Byte Hardware Status Packet (`bpes::PrinterStatus::RawDataStructure`).
class PrinterStatus {
  /// Raw 32-byte payload received from the printer.
  final Uint8List rawBytes;

  /// Resolved numeric Brother error code (`1` = `ERROR_NONE`).
  final int errorCode;

  /// Resolved Brother model ID (`0..101`).
  final int modelId;

  /// Resolved commercial model name (e.g. `'QL-820NWB'`, `'PT-E550W'`).
  final String modelName;

  /// Series code byte (`rawBytes[3]`).
  final int seriesCode;

  /// Model code byte (`rawBytes[4]`).
  final int modelCode;

  /// Extended status byte (`rawBytes[7]`).
  final int extendedStatus;

  /// Error Byte 1 (`rawBytes[8]`).
  final int errorByte1;

  /// Error Byte 2 (`rawBytes[9]`).
  final int errorByte2;

  /// Physical media width in millimeters (`rawBytes[10]`).
  final int mediaWidthMm;

  /// Media type byte (`rawBytes[11]`, e.g., `0x0A` = Continuous, `0x0B` = Die-cut).
  final int mediaType;

  /// Media length in millimeters (`rawBytes[12] | (rawBytes[17] << 8)`).
  final int mediaLengthMm;

  /// Status notification type (`rawBytes[18]`: `0`=Reply, `1`=Print end, `2`=Error, `5`=Phase).
  final int statusType;

  /// Engine phase type (`rawBytes[19]`).
  final int phaseType;

  /// 16-bit Little-Endian phase number (`rawBytes[20..21]`).
  final int phaseNumber;

  /// Notification number (`rawBytes[22]`).
  final int notificationNumber;

  /// Expansion area byte (`rawBytes[23]` or `rawBytes[25]`).
  final int expansionArea;

  /// Normalized battery telemetry decoded from `rawBytes[6]` and `rawBytes[24..31]`.
  final BatteryNormalized battery;

  const PrinterStatus({
    required this.rawBytes,
    required this.errorCode,
    required this.modelId,
    required this.modelName,
    required this.seriesCode,
    required this.modelCode,
    required this.extendedStatus,
    required this.errorByte1,
    required this.errorByte2,
    required this.mediaWidthMm,
    required this.mediaType,
    required this.mediaLengthMm,
    required this.statusType,
    required this.phaseType,
    required this.phaseNumber,
    required this.notificationNumber,
    required this.expansionArea,
    required this.battery,
  });

  /// True if `errorCode == 1` (`ERROR_NONE`).
  bool get isReady => errorCode == BrotherErrorCodes.errorNone;

  /// Bitwise inspection of Error Byte 1 bit 0 (`0x01`).
  bool get isCoverOpen =>
      (errorByte1 & 0x01) != 0 ||
      errorCode == BrotherErrorCodes.errorCoverOpenDuringPrint;

  /// Bitwise inspection of Error Byte 1 bit 1 (`0x02`).
  bool get isOutOfPaper => (errorByte1 & 0x02) != 0;

  /// Bitwise inspection of Error Byte 1 bit 2 (`0x04`).
  bool get isPaperJam => (errorByte1 & 0x04) != 0;

  /// Bitwise inspection of Error Byte 1 bit 3 (`0x08`).
  bool get isBatteryLow => (errorByte1 & 0x08) != 0;

  /// Diagnostic error string matching `PrintStatusManager::getErrorInfo`.
  String get errorMessage => BrotherErrorCodes.messageForCode(errorCode);

  /// Serializes status telemetry to JSON (`bpes::PrinterStatus::jsonSerialized`, `0x002669c0`).
  Map<String, dynamic> toJsonMap() => <String, dynamic>{
        'errorCode': errorCode,
        'errorMessage': errorMessage,
        'modelId': modelId,
        'modelName': modelName,
        'seriesCode': seriesCode,
        'modelCode': modelCode,
        'extendedStatus': extendedStatus,
        'errorByte1': errorByte1,
        'errorByte2': errorByte2,
        'mediaWidthMm': mediaWidthMm,
        'mediaType': mediaType,
        'mediaLengthMm': mediaLengthMm,
        'statusType': statusType,
        'phaseType': phaseType,
        'phaseNumber': phaseNumber,
        'notificationNumber': notificationNumber,
        'expansionArea': expansionArea,
        'battery': battery.toJson(),
      };

  /// Returns JSON string representation (`getStatusV4JNI`, `0x001a86d0`).
  String toJson() => jsonEncode(toJsonMap());
}

/// Hardware 32-Byte Status Packet Parser.
///
/// Replaces `PrintStatusManager::getErrorInfo` (`0x001ed9a0`) and
/// `bpes::PrinterStatus::Analyzer::detectErrorCode` (`0x00265900`).
class StatusParser {
  const StatusParser._();

  /// Parses a 32-byte Brother status packet into a [PrinterStatus] value object.
  static PrinterStatus parse(
    List<int> bytes, {
    StatusParseMode mode = StatusParseMode.sdkBugCompatible,
  }) {
    if (bytes.length < 32) {
      throw ArgumentError.value(
        bytes.length,
        'bytes.length',
        'Brother status packet must be at least 32 bytes',
      );
    }
    final raw = Uint8List.fromList(bytes.sublist(0, 32));
    final bd = ByteData.sublistView(raw);

    final seriesCode = raw[3];
    final modelCode = raw[4];
    final rawBattery = raw[6];
    final extendedStatus = raw[7];
    final errorByte1 = raw[8];
    final errorByte2 = raw[9];
    final mediaWidthMm = raw[10];
    final mediaType = raw[11];
    // In Brother 32-byte status packets (`PrintStatusManager::checkPaper` at `0x001f0c80`
    // and `bpes::PrinterStatus::Analyzer::detectMediaInfoFromRawData` at `0x00265ab0`),
    // byte 17 (`raw[17]`, `DAT_003bc450._1_1_`) is the 1-byte media length in mm, while
    // byte 12 (`raw[12]`) is reserved (0x00). Fallback to `raw[12]` if `raw[17] == 0`.
    final mediaLengthMm = raw[17] != 0 ? raw[17] : raw[12];
    final statusType = raw[18];
    final phaseType = raw[19];
    final phaseNumber = bd.getUint16(20, Endian.little);
    final notificationNumber = raw[22];
    final expansionArea = raw[23];

    final modelId = ModelRegistry.detectModel(seriesCode, modelCode);
    final modelName = ModelRegistry.convertToString(modelId);

    int errorCode = evaluateErrorCode(
      extendedStatus: extendedStatus,
      errorByte1: errorByte1,
      errorByte2: errorByte2,
      mode: mode,
    );

    // Evaluate notification / phase-change errors (`PrintStatusManager::checkStatus` at `0x001efeb0`,
    // `checkNotification` at `0x001ea1b0`, `checkPhaseChange` at `0x001eb1d0`, and
    // `checkProcessResponse` at `0x001eb420`) when error bytes 7..9 have no bit set.
    if (errorCode == BrotherErrorCodes.errorNone) {
      if (notificationNumber == 0x01 ||
          (phaseType == 0x01 && raw[20] == 0x00 && raw[21] == 0x14)) {
        errorCode = BrotherErrorCodes.errorCoverOpenDuringPrint; // 31
      } else if (notificationNumber == 0x03) {
        errorCode = BrotherErrorCodes.errorOverheat; // 7
      } else if (statusType == 0x02 || statusType == 0x18) {
        errorCode = BrotherErrorCodes.errorCommunicationFailure; // 6
      }
    }

    final battery = normalizeBattery(rawBattery, raw[25]);

    return PrinterStatus(
      rawBytes: raw,
      errorCode: errorCode,
      modelId: modelId,
      modelName: modelName,
      seriesCode: seriesCode,
      modelCode: modelCode,
      extendedStatus: extendedStatus,
      errorByte1: errorByte1,
      errorByte2: errorByte2,
      mediaWidthMm: mediaWidthMm,
      mediaType: mediaType,
      mediaLengthMm: mediaLengthMm,
      statusType: statusType,
      phaseType: phaseType,
      phaseNumber: phaseNumber,
      notificationNumber: notificationNumber,
      expansionArea: expansionArea,
      battery: battery,
    );
  }

  /// Evaluates `extendedStatus` (`byte 7`), `errorByte1` (`byte 8`), and `errorByte2` (`byte 9`)
  /// in either [StatusParseMode.sdkBugCompatible] or [StatusParseMode.enhancedBitmask].
  static int evaluateErrorCode({
    required int extendedStatus,
    required int errorByte1,
    required int errorByte2,
    StatusParseMode mode = StatusParseMode.sdkBugCompatible,
  }) {
    final b7 = extendedStatus & 0xFF;
    final b8 = errorByte1 & 0xFF;
    final b9 = errorByte2 & 0xFF;

    // 1. Extended Status Switch (Byte 7)
    final extError = _parseExtendedStatus(b7);
    if (extError != null) {
      return extError;
    }

    // 2. Error Byte 1 (Byte 8)
    final err1 = mode == StatusParseMode.sdkBugCompatible
        ? _parseErrorByte1BugCompatible(b8)
        : _parseErrorByte1Enhanced(b8);
    if (err1 != BrotherErrorCodes.errorNone) {
      return err1;
    }

    // 3. Error Byte 2 (Byte 9)
    final err2 = mode == StatusParseMode.sdkBugCompatible
        ? _parseErrorByte2BugCompatible(b9)
        : _parseErrorByte2Enhanced(b9);
    if (err2 != BrotherErrorCodes.errorNone) {
      return err2;
    }

    return BrotherErrorCodes.errorNone;
  }

  static int? _parseExtendedStatus(int b7) {
    switch (b7) {
      case 0x14:
        return BrotherErrorCodes.errorTubeRibbonEmpty; // 46
      case 0x1D:
        return BrotherErrorCodes.errorResolutionMismatch; // 49
      case 0x1E:
        return BrotherErrorCodes.errorAcUnplugged; // 50
      case 0x1F:
        return BrotherErrorCodes.errorBatteryChargeFail; // 51
      case 0x20:
        return BrotherErrorCodes.errorTubeInsertion; // 45
      case 0x21:
        return BrotherErrorCodes.errorUnsupportedMedia; // 52
      case 0x22:
        return BrotherErrorCodes.errorTubeCutterJam; // 53
      case 0x23:
        return BrotherErrorCodes.errorTwoColorUnsupported; // 54
      case 0x24:
        return BrotherErrorCodes.errorMonoUnsupported; // 55
      case 0x25:
        return BrotherErrorCodes.errorTubeInsertion; // 45 (Feed motor overheat)
      case 0x26:
        return BrotherErrorCodes.errorTubeRibbonEmpty; // 46 (Thermal head overheat)
      default:
        return null;
    }
  }

  /// Exact equality (`==`) evaluation matching `PrintStatusManager::getErrorInfo` (`0x001ed9a0`).
  static int _parseErrorByte1BugCompatible(int b8) {
    if (b8 == 0x08) return BrotherErrorCodes.errorBatteryLow; // 5
    if (b8 < 9) {
      if (b8 == 0x02) return BrotherErrorCodes.errorOutOfPaper; // 4
      if (b8 == 0x04) return BrotherErrorCodes.errorPaperJam; // 8
      if (b8 == 0x01) return BrotherErrorCodes.errorCoverOpen; // 4
      return BrotherErrorCodes.errorNone; // e.g. 0x05 falls through to ERROR_NONE!
    }
    if (b8 == 0x10) return BrotherErrorCodes.errorPrinterBusy; // 35
    if (b8 == 0x20) return BrotherErrorCodes.errorPowerOff; // 6
    if (b8 == 0x40) return BrotherErrorCodes.errorWrongAdapter; // 9
    if (b8 == 0x80) return BrotherErrorCodes.errorSystemFault; // 12
    return BrotherErrorCodes.errorNone;
  }

  /// Prioritized bitmask (`&`) evaluation for Error Byte 1.
  static int _parseErrorByte1Enhanced(int b8) {
    if ((b8 & 0x40) != 0) return BrotherErrorCodes.errorWrongAdapter; // 9
    if ((b8 & 0x80) != 0) return BrotherErrorCodes.errorSystemFault; // 12
    if ((b8 & 0x01) != 0) return BrotherErrorCodes.errorCoverOpen; // 4
    if ((b8 & 0x04) != 0) return BrotherErrorCodes.errorPaperJam; // 8
    if ((b8 & 0x08) != 0) return BrotherErrorCodes.errorBatteryLow; // 5
    if ((b8 & 0x02) != 0) return BrotherErrorCodes.errorOutOfPaper; // 4
    if ((b8 & 0x20) != 0) return BrotherErrorCodes.errorPowerOff; // 6
    if ((b8 & 0x10) != 0) return BrotherErrorCodes.errorPrinterBusy; // 35
    return BrotherErrorCodes.errorNone;
  }

  /// Exact equality (`==`) evaluation for Error Byte 2.
  static int _parseErrorByte2BugCompatible(int b9) {
    if (b9 == 0x01) return BrotherErrorCodes.errorBufferFull; // 32
    if (b9 == 0x02) return BrotherErrorCodes.errorFeatureUnsupported; // 44
    if (b9 == 0x04) return BrotherErrorCodes.errorNone; // 1 (Normal ready flag)
    if (b9 == 0x10) return BrotherErrorCodes.errorCoverOpenDuringPrint; // 31
    if (b9 == 0x20) return BrotherErrorCodes.errorBatteryEmpty; // 7
    if (b9 == 0x40) return BrotherErrorCodes.errorFeedFailure; // 11
    if (b9 == 0x80) return BrotherErrorCodes.errorBatteryEmpty; // 7
    return BrotherErrorCodes.errorNone;
  }

  /// Prioritized bitmask (`&`) evaluation for Error Byte 2.
  static int _parseErrorByte2Enhanced(int b9) {
    if ((b9 & 0x20) != 0 || (b9 & 0x80) != 0) {
      return BrotherErrorCodes.errorBatteryEmpty; // 7
    }
    if ((b9 & 0x10) != 0) return BrotherErrorCodes.errorCoverOpenDuringPrint; // 31
    if ((b9 & 0x40) != 0) return BrotherErrorCodes.errorFeedFailure; // 11
    if ((b9 & 0x01) != 0) return BrotherErrorCodes.errorBufferFull; // 32
    if ((b9 & 0x02) != 0) return BrotherErrorCodes.errorFeatureUnsupported; // 44
    return BrotherErrorCodes.errorNone;
  }

  /// Normalizes battery level from status packet bytes (`detectBatteryStatus`, `0x00265710`).
  static BatteryNormalized normalizeBattery(int rawByte6, int acFlagByte25) {
    final raw = rawByte6 & 0xFF;
    final acConnected = (acFlagByte25 & 0x01) != 0;
    final percentage = raw <= 4 ? (raw * 25).clamp(0, 100) : raw.clamp(0, 100);
    return BatteryNormalized(
      transformedLevel1: percentage,
      transformedLevel2: percentage < 25 ? 1 : 0,
      batteryState: acConnected ? 1 : 0,
      rawLevel: raw,
    );
  }
}

