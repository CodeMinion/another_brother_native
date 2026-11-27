import 'dart:typed_data';

/// Extension utilities providing exact C/C++ integer, bit-shift, BCD, and
/// floating-point parity with `libcreatedata.so`.
extension IntCParityExtensions on int {
  /// Emulates C++ `uint8_t` truncation (`0..255`).
  int toUint8() => this & 0xFF;

  /// Emulates C++ `int8_t` sign extension (`-128..127`).
  int toInt8() => toSigned(8);

  /// Emulates C++ `uint16_t` truncation (`0..65535`).
  int toUint16() => this & 0xFFFF;

  /// Emulates C++ `int16_t` sign extension (`-32768..32767`).
  int toInt16() => toSigned(16);

  /// Emulates C++ `uint32_t` truncation (`0..4294967295`).
  int toUint32() => this & 0xFFFFFFFF;

  /// Emulates C++ `int32_t` sign extension.
  int toInt32() => toSigned(32);

  /// Emulates C++ `uint32_t` logical right shift (`>>>` after 32-bit mask).
  int uShiftRight32(int n) => (this & 0xFFFFFFFF) >>> n;

  /// Emulates C++ truncated modulo (`%` rounds toward zero rather than floor).
  int cRem(int divisor) => remainder(divisor).toInt();

  /// Converts a decimal integer to Packed Binary-Coded Decimal (BCD).
  ///
  /// Replaces `br::custom_paper::InfoParametersCalculator::convertToHexadecimalFromDecimal`
  /// (`0x00280860`), which formatted decimal to `std::stringstream` and parsed back
  /// with `strtol(str, NULL, 16)` (e.g. `12` -> `0x12`, `25` -> `0x25`, `99` -> `0x99`).
  int toBcd() {
    if (this < 0) return -(-this).toBcd();
    if (this == 0) return 0;
    int val = this;
    int bcd = 0;
    int shift = 0;
    while (val > 0) {
      bcd |= (val % 10) << shift;
      val ~/= 10;
      shift += 4;
    }
    return bcd;
  }

  /// Splits a 16-bit unsigned integer into 2 bytes in Big-Endian order (`[high, low]`).
  ///
  /// Replaces `br::custom_paper::InfoParametersCalculator::devideUint16DataInto2Uint8Data`
  /// (`0x00287200`).
  Uint8List toBigEndianBytes16() {
    final u16 = this & 0xFFFF;
    return Uint8List.fromList([(u16 >> 8) & 0xFF, u16 & 0xFF]);
  }

  /// Splits a 16-bit unsigned integer into 2 bytes in Little-Endian order (`[low, high]`).
  Uint8List toLittleEndianBytes16() {
    final u16 = this & 0xFFFF;
    return Uint8List.fromList([u16 & 0xFF, (u16 >> 8) & 0xFF]);
  }
}

/// Precomputed 256-byte bit-reversal lookup table (MSB <-> LSB).
///
/// Replaces `RasterData::reverseByte` (`0x001f4140`).
final Uint8List kBitReverseTable = Uint8List.fromList(
  List<int>.generate(256, (int b) {
    int r = 0;
    for (int i = 0; i < 8; i++) {
      if ((b & (1 << i)) != 0) {
        r |= 1 << (7 - i);
      }
    }
    return r;
  }),
);

/// Reverses the bit order of a single byte (`0..255`).
int reverseByte(int b) => kBitReverseTable[b & 0xFF];

/// Formats a floating-point inch value with single-precision IEEE 754 `float`
/// truncation and 2 decimal places (`std::fixed` + `std::setprecision(2)`).
///
/// Replaces `br::custom_paper::InfoParametersCalculator::convertToStringAfterRoundedInchValue`
/// (`0x00287f30`).
String formatSinglePrecisionInchValue(double val) {
  final bd = ByteData(4)..setFloat32(0, val, Endian.little);
  final f32 = bd.getFloat32(0, Endian.little);
  return f32.toStringAsFixed(2);
}

/// Unpacks a 32-bit ARGB pixel integer into 3 RGB bytes (`[R, G, B]`) at [offset].
///
/// Replaces `RasterData::writeByteToPixel` (`0x001f41c0`).
void unpackArgbToRgb(int argb, Uint8List out, int offset) {
  out[offset] = (argb >> 16) & 0xFF;
  out[offset + 1] = (argb >> 8) & 0xFF;
  out[offset + 2] = argb & 0xFF;
}
