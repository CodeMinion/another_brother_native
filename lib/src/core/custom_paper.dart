import 'dart:typed_data';
import 'c_parity_extensions.dart';

/// Custom Paper Command & BCD Parameter Calculator.
///
/// Replaces `br::custom_paper::InfoParametersCalculator` and
/// `br::custom_paper::createCustomPaperInfoCommand` (`0x001a6b00`).
class CustomPaperInfo {
  final String labelName;
  final int tapeWidthMm;
  final double paperWidthInches;
  final double paperLengthInches;
  final int widthDots;
  final int lengthDots;
  final int pitchDots;
  final int marginTopDots;
  final int marginBottomDots;
  final int marginLeftDots;
  final int marginRightDots;
  final int markPositionDots;
  final int markLengthDots;
  final int paperKind;
  final int sensorType;

  const CustomPaperInfo({
    this.labelName = 'CUSTOM',
    required this.tapeWidthMm,
    this.paperWidthInches = 0.0,
    this.paperLengthInches = 0.0,
    required this.widthDots,
    required this.lengthDots,
    this.pitchDots = 0,
    this.marginTopDots = 0,
    this.marginBottomDots = 0,
    this.marginLeftDots = 0,
    this.marginRightDots = 0,
    this.markPositionDots = 0,
    this.markLengthDots = 0,
    this.paperKind = 1, // 1 = Die-cut, 2 = Continuous roll, 3 = Marked roll
    this.sensorType = 0,
  });

  /// Converts a decimal value to Packed BCD (`convertToHexadecimalFromDecimal`).
  static int convertToHexadecimalFromDecimal(int decimalValue) =>
      decimalValue.toBcd();

  /// Splits a 16-bit unsigned integer into 2 Big-Endian bytes (`devideUint16DataInto2Uint8Data`).
  static Uint8List devideUint16DataInto2Uint8Data(int value) =>
      value.toBigEndianBytes16();

  /// Formats a double inch dimension via single-precision IEEE 754 float with 2 decimals.
  static String convertToStringAfterRoundedInchValue(double inches) =>
      formatSinglePrecisionInchValue(inches);

  /// Truncates custom paper label name to at most 31 ASCII characters (32-byte fixed buffer).
  String get sanitizedLabelName =>
      labelName.length > 31 ? labelName.substring(0, 31) : labelName;
}

/// Result object returned by [CustomPaperCommandBuilder.create].
class CustomPaperCommandResult {
  final Uint8List commandBytes;
  final int errorCode;
  final List<String> parameterErrors;

  const CustomPaperCommandResult({
    required this.commandBytes,
    this.errorCode = 1, // ERROR_NONE
    this.parameterErrors = const [],
  });

  bool get isSuccess => errorCode == 1 && parameterErrors.isEmpty;
}

/// Synthesizes binary Custom Paper Info ESC/P commands.
class CustomPaperCommandBuilder {
  const CustomPaperCommandBuilder._();

  /// Builds the custom paper configuration command sequence (`ESC i d` / `ESC i U` format).
  static CustomPaperCommandResult create(CustomPaperInfo info) {
    final errors = <String>[];
    if (info.widthDots <= 0 || info.widthDots > 0xFFFF) {
      errors.add('Invalid widthDots: ${info.widthDots}');
    }
    if (info.lengthDots < 0 || info.lengthDots > 0xFFFF) {
      errors.add('Invalid lengthDots: ${info.lengthDots}');
    }
    if (info.tapeWidthMm <= 0 || info.tapeWidthMm > 255) {
      errors.add('Invalid tapeWidthMm: ${info.tapeWidthMm}');
    }
    if (errors.isNotEmpty) {
      return CustomPaperCommandResult(
        commandBytes: Uint8List(0),
        errorCode: 39, // ERROR_INVALID_PARAMETER
        parameterErrors: errors,
      );
    }

    final b = BytesBuilder();
    // Header: ESC i U d (Custom paper definition block)
    b.add(const [0x1B, 0x69, 0x55, 0x64]);
    // Paper kind & sensor type
    b.addByte(info.paperKind.toUint8());
    b.addByte(info.sensorType.toUint8());
    // BCD encoded tape width in mm
    b.addByte(CustomPaperInfo.convertToHexadecimalFromDecimal(info.tapeWidthMm).toUint8());
    // Big-endian 16-bit dot geometry parameters
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.widthDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.lengthDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.pitchDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.marginTopDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.marginBottomDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.marginLeftDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.marginRightDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.markPositionDots));
    b.add(CustomPaperInfo.devideUint16DataInto2Uint8Data(info.markLengthDots));

    // Fixed 32-byte null-padded ASCII label name
    final nameBytes = Uint8List(32);
    final safeName = info.sanitizedLabelName;
    for (int i = 0; i < safeName.length; i++) {
      nameBytes[i] = safeName.codeUnitAt(i) & 0x7F;
    }
    b.add(nameBytes);

    return CustomPaperCommandResult(commandBytes: b.toBytes());
  }
}

/// Decoded binary custom paper definition parsed from a Brother `.bin` custom paper file
/// (e.g. `RJ4250WB-RD4inch.bin`).
///
/// Matches `BasePrinter::getCustomPaperinfo` (`0x001ad190` in `libcreatedata.so`),
/// which scans for the 16-byte `ESC i U O` model header and the `ESC i U w 0x01`
/// geometry payload.
class CustomPaperBinDefinition {
  /// Paper ID assigned to custom paper (`0xFE` / `254` in `BasePrinter::getCustomPaperinfo`).
  final int paperId;

  /// Target printer series byte at `ESC i U O` offset `+5` (e.g. `0x37` / `'7'` for RJ-4000 series).
  final int seriesCode;

  /// Target printer model byte at `ESC i U O` offset `+6` (e.g. `0x44` / `'D'` for RJ-4250WB).
  final int modelCode;

  /// Paper kind code at `ESC i U w 0x01` payload offset `+1` (e.g. `0x04`).
  final int paperKindCode;

  /// Physical tape/roll width in mm (`payload[2]`, e.g. `102` for 4-inch roll).
  final int tapeWidthMm;

  /// Physical label length in mm (`uint16LE` at `payload[3..4]`, `0` for continuous roll).
  final int tapeLengthMm;

  /// `ESC i z` width byte (`payload[5]`, e.g. `102`).
  final int escIzWidthMm;

  /// Right printhead pin offset in dots (`uint16LE` at `payload[6..7]`, e.g. `22` dots).
  final int rightPinOffsetDots;

  /// Right printhead pin offset in bytes (`rightPinOffsetDots >> 3`, e.g. `2` bytes).
  final int rightPinOffsetBytes;

  /// Printable width in dots (`uint16LE` at `payload[8..9]`, e.g. `788` dots on RJ-4250WB 4" roll).
  final int widthDots;

  /// Printable length in dots (`uint16LE` at `payload[10..11]`, `0` for continuous roll).
  final int lengthDots;

  /// Total paper width in dots (`(dpi * tapeWidthMm / 25.4).toInt()`, e.g. `815` dots @ 203 DPI).
  final int paperWidthDots;

  /// Total paper length in dots (`lengthDots > 0 ? lengthDots + feedMarginDots * 2 : 0`).
  final int paperLengthDots;

  /// Computed left margin in dots (`((paperWidthDots + 1) - widthDots) ~/ 2`, e.g. `14` dots).
  final int marginLeftDots;

  /// Top/bottom feed margin in dots (`uint16LE` at `payload[0x73..0x74]`, e.g. `24` dots).
  final int feedMarginDots;

  /// Metric width label embedded in the `.bin` payload (e.g. `"102mm"`).
  final String metricDisplayName;

  /// Imperial width label embedded in the `.bin` payload (e.g. `"4\""`).
  final String inchDisplayName;

  /// Raw `.bin` command bytes (`ESC i a 0x01` + `ESC i U O ...` + `ESC i U w ...` + `ESC i a 0xFF`).
  final Uint8List rawBytes;

  const CustomPaperBinDefinition({
    this.paperId = 0xFE,
    required this.seriesCode,
    required this.modelCode,
    required this.paperKindCode,
    required this.tapeWidthMm,
    required this.tapeLengthMm,
    required this.escIzWidthMm,
    required this.rightPinOffsetDots,
    required this.rightPinOffsetBytes,
    required this.widthDots,
    required this.lengthDots,
    required this.paperWidthDots,
    required this.paperLengthDots,
    required this.marginLeftDots,
    required this.feedMarginDots,
    required this.metricDisplayName,
    required this.inchDisplayName,
    required this.rawBytes,
  });

  bool get isContinuousRoll => lengthDots == 0 && tapeLengthMm == 0;
}

/// Binary Custom Paper (`.bin`) Parser implementing `BasePrinter::getCustomPaperinfo` (`0x001ad190`).
class CustomPaperBinParser {
  const CustomPaperBinParser._();

  /// Parses a Brother `.bin` custom paper file (such as `RJ4250WB-RD4inch.bin`) and extracts
  /// its exact geometry and model identifiers. Returns `null` if the buffer does not contain
  /// a valid `ESC i U O` + `ESC i U w 0x01` custom paper block.
  static CustomPaperBinDefinition? tryParse(
    Uint8List binBytes, {
    int dpi = 203,
  }) {
    if (binBytes.length <= 0x16) return null;

    // 1. Locate 16-byte `ESC i U O` header (`1B 69 55 4F`)
    int uoOffset = -1;
    for (int i = 0; i <= binBytes.length - 0x10; i++) {
      if (binBytes[i] == 0x1B &&
          binBytes[i + 1] == 0x69 &&
          binBytes[i + 2] == 0x55 &&
          binBytes[i + 3] == 0x4F) {
        uoOffset = i;
        break;
      }
    }
    if (uoOffset < 0) return null;

    final seriesCode = binBytes[uoOffset + 5];
    final modelCode = binBytes[uoOffset + 6];

    // 2. Locate `ESC i U w 0x01` payload (`1B 69 55 77 01`) after the 16-byte `ESC i U O` block
    int uwPayloadOffset = -1;
    for (int j = uoOffset + 0x10; j <= binBytes.length - 6; j++) {
      if (binBytes[j] == 0x1B &&
          binBytes[j + 1] == 0x69 &&
          binBytes[j + 2] == 0x55 &&
          binBytes[j + 3] == 0x77 &&
          binBytes[j + 4] == 0x01) {
        uwPayloadOffset = j + 5;
        break;
      }
    }
    if (uwPayloadOffset < 0 || uwPayloadOffset + 12 > binBytes.length) {
      return null;
    }

    final base = uwPayloadOffset;
    final paperKindCode = binBytes[base + 1];
    final tapeWidthMm = binBytes[base + 2];
    final tapeLengthMm = binBytes[base + 3] | (binBytes[base + 4] << 8);
    final escIzWidthMm = binBytes[base + 5] != 0 ? binBytes[base + 5] : tapeWidthMm;
    final rightPinOffsetDots = binBytes[base + 6] | (binBytes[base + 7] << 8);
    final rightPinOffsetBytes = rightPinOffsetDots >> 3;
    final widthDots = binBytes[base + 8] | (binBytes[base + 9] << 8);
    final lengthDots = binBytes[base + 10] | (binBytes[base + 11] << 8);

    final paperWidthDots = ((dpi * tapeWidthMm) / 25.4).toInt();
    final marginLeftDots = ((paperWidthDots + 1) - widthDots) ~/ 2;

    final feedMarginDots = (base + 0x74 < binBytes.length)
        ? (binBytes[base + 0x73] | (binBytes[base + 0x74] << 8))
        : 24;
    final paperLengthDots =
        lengthDots != 0 ? (lengthDots + feedMarginDots * 2) : 0;

    final metricDisplayName = _readCString(binBytes, base + 0x4D, 16);
    final inchDisplayName = _readCString(binBytes, base + 0x5D, 16);

    return CustomPaperBinDefinition(
      seriesCode: seriesCode,
      modelCode: modelCode,
      paperKindCode: paperKindCode,
      tapeWidthMm: tapeWidthMm,
      tapeLengthMm: tapeLengthMm,
      escIzWidthMm: escIzWidthMm,
      rightPinOffsetDots: rightPinOffsetDots,
      rightPinOffsetBytes: rightPinOffsetBytes,
      widthDots: widthDots,
      lengthDots: lengthDots,
      paperWidthDots: paperWidthDots,
      paperLengthDots: paperLengthDots,
      marginLeftDots: marginLeftDots,
      feedMarginDots: feedMarginDots,
      metricDisplayName: metricDisplayName,
      inchDisplayName: inchDisplayName,
      rawBytes: Uint8List.fromList(binBytes),
    );
  }

  static String _readCString(Uint8List bytes, int start, int maxLen) {
    if (start < 0 || start >= bytes.length) return '';
    final end = (start + maxLen < bytes.length) ? start + maxLen : bytes.length;
    final chars = <int>[];
    for (int i = start; i < end; i++) {
      final b = bytes[i];
      if (b == 0) break;
      chars.add(b);
    }
    return String.fromCharCodes(chars);
  }
}

