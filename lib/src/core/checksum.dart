import 'dart:typed_data';

/// 16-bit Additive Checksum Calculator (Modulo 65,536).
///
/// Replaces `br::database::PD3DataCalculator::getCheckSum` (`0x002afa60`).
/// Accumulates all bytes modulo 65,536 (`0x10000`) and serializes the 16-bit
/// result in Little-Endian byte order (`[sum & 0xFF, (sum >> 8) & 0xFF]`).
class Pd3Checksum {
  const Pd3Checksum._();

  /// Computes the 16-bit unsigned additive sum modulo 65,536 (`0x0000..0xFFFF`).
  static int computeValue(List<int> payload) {
    int sum = 0;
    for (int i = 0; i < payload.length; i++) {
      sum = (sum + (payload[i] & 0xFF)) & 0xFFFF;
    }
    return sum;
  }

  /// Computes the 2-byte Little-Endian checksum `[lowByte, highByte]`.
  static Uint8List computeBytes(List<int> payload) {
    final sum = computeValue(payload);
    return Uint8List.fromList([sum & 0xFF, (sum >> 8) & 0xFF]);
  }

  /// Appends the 2-byte Little-Endian checksum to [payload] and returns the combined buffer.
  static Uint8List appendChecksum(Uint8List payload) {
    final checksum = computeBytes(payload);
    final builder = BytesBuilder(copy: false)
      ..add(payload)
      ..add(checksum);
    return builder.takeBytes();
  }

  /// Validates a buffer that ends with a 2-byte Little-Endian additive checksum.
  static bool verifyWithTrailingChecksum(Uint8List packet) {
    if (packet.length < 2) return false;
    final dataLen = packet.length - 2;
    int sum = 0;
    for (int i = 0; i < dataLen; i++) {
      sum = (sum + packet[i]) & 0xFFFF;
    }
    final expectedLo = packet[dataLen];
    final expectedHi = packet[dataLen + 1];
    return (sum & 0xFF) == expectedLo && ((sum >> 8) & 0xFF) == expectedHi;
  }
}

