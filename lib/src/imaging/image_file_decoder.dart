import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/io.dart';

/// Decoded RGBA image buffer (`width * height * 4` bytes).
class DecodedRgbaImage {
  final Uint8List rgbaPixels;
  final int width;
  final int height;

  const DecodedRgbaImage({
    required this.rgbaPixels,
    required this.width,
    required this.height,
  });
}

/// Optional custom decoder signature for turning raw image file bytes (`.png`, `.jpg`, `.bmp`, etc.)
/// into a 32-bit RGBA pixel buffer.
typedef ImageFileDecoder = Future<DecodedRgbaImage?> Function(
  Uint8List fileBytes,
  String filePath,
);

/// Pure-Dart cross-platform image file decoder supporting:
/// - **BMP** (`BM` 24-bit BGR, 32-bit BGRA, 8-bit indexed/grayscale, 1-bit monochrome; top-down & bottom-up)
/// - **PNG** (`\x89PNG\r\n\x1A\n`, 8-bit RGB, RGBA, Grayscale, Grayscale+Alpha, Palette via `dart:io` `ZLibCodec`)
/// - **Netpbm** (`P4` 1-bit PBM, `P5` 8-bit PGM, `P6` 24-bit PPM)
///
/// Works in both pure Dart (`dart test`) and Flutter without requiring native C plugins.
class PureDartImageDecoder {
  const PureDartImageDecoder._();

  /// Decodes [bytes] into a [DecodedRgbaImage], returning `null` if the format is unrecognized
  /// or corrupted.
  static DecodedRgbaImage? tryDecode(Uint8List bytes, {String? filePath}) {
    if (bytes.length < 8) return null;

    // 1. BMP signature: 'B' (0x42), 'M' (0x4D)
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return _tryDecodeBmp(bytes);
    }

    // 2. PNG signature: 89 50 4E 47 0D 0A 1A 0A
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return _tryDecodePng(bytes);
    }

    // 3. Netpbm P4 / P5 / P6 signature: 'P' (0x50), '4'|'5'|'6'
    if (bytes[0] == 0x50 &&
        (bytes[1] == 0x34 || bytes[1] == 0x35 || bytes[1] == 0x36)) {
      return _tryDecodeNetpbm(bytes);
    }

    return null;
  }

  static DecodedRgbaImage? _tryDecodeBmp(Uint8List bytes) {
    if (bytes.length < 54) return null;
    final bd = ByteData.sublistView(bytes);
    final pixelOffset = bd.getUint32(10, Endian.little);
    final dibHeaderSize = bd.getUint32(14, Endian.little);
    if (dibHeaderSize < 40 || bytes.length < 14 + dibHeaderSize) return null;

    final width = bd.getInt32(18, Endian.little);
    final rawHeight = bd.getInt32(22, Endian.little);
    final bpp = bd.getUint16(28, Endian.little);
    final compression = bd.getUint32(30, Endian.little);

    if (width <= 0 || rawHeight == 0) return null;
    if (compression != 0 && compression != 3) return null; // BI_RGB or BI_BITFIELDS

    final topDown = rawHeight < 0;
    final height = rawHeight.abs();
    final out = Uint8List(width * height * 4);

    final paletteOffset = 14 + dibHeaderSize;
    final rowStride = ((width * bpp + 31) ~/ 32) * 4;
    if (pixelOffset + rowStride * height > bytes.length) return null;

    for (int y = 0; y < height; y++) {
      final srcRow = topDown ? y : (height - 1 - y);
      final rowStart = pixelOffset + srcRow * rowStride;
      final dstRowOffset = y * width * 4;

      if (bpp == 32) {
        for (int x = 0; x < width; x++) {
          final srcIdx = rowStart + x * 4;
          final dstIdx = dstRowOffset + x * 4;
          out[dstIdx] = bytes[srcIdx + 2]; // R
          out[dstIdx + 1] = bytes[srcIdx + 1]; // G
          out[dstIdx + 2] = bytes[srcIdx]; // B
          out[dstIdx + 3] = bytes[srcIdx + 3]; // A
        }
      } else if (bpp == 24) {
        for (int x = 0; x < width; x++) {
          final srcIdx = rowStart + x * 3;
          final dstIdx = dstRowOffset + x * 4;
          out[dstIdx] = bytes[srcIdx + 2]; // R
          out[dstIdx + 1] = bytes[srcIdx + 1]; // G
          out[dstIdx + 2] = bytes[srcIdx]; // B
          out[dstIdx + 3] = 0xFF;
        }
      } else if (bpp == 8) {
        for (int x = 0; x < width; x++) {
          final colorIdx = bytes[rowStart + x];
          final palEntry = paletteOffset + colorIdx * 4;
          final dstIdx = dstRowOffset + x * 4;
          if (palEntry + 3 <= pixelOffset && palEntry + 3 < bytes.length) {
            out[dstIdx] = bytes[palEntry + 2];
            out[dstIdx + 1] = bytes[palEntry + 1];
            out[dstIdx + 2] = bytes[palEntry];
            out[dstIdx + 3] = 0xFF;
          } else {
            out[dstIdx] = colorIdx;
            out[dstIdx + 1] = colorIdx;
            out[dstIdx + 2] = colorIdx;
            out[dstIdx + 3] = 0xFF;
          }
        }
      } else if (bpp == 1) {
        for (int x = 0; x < width; x++) {
          final byteVal = bytes[rowStart + (x >> 3)];
          final bit = (byteVal >> (7 - (x & 7))) & 1;
          final palEntry = paletteOffset + bit * 4;
          final dstIdx = dstRowOffset + x * 4;
          if (palEntry + 3 <= pixelOffset && palEntry + 3 < bytes.length) {
            out[dstIdx] = bytes[palEntry + 2];
            out[dstIdx + 1] = bytes[palEntry + 1];
            out[dstIdx + 2] = bytes[palEntry];
            out[dstIdx + 3] = 0xFF;
          } else {
            final v = bit == 0 ? 0x00 : 0xFF;
            out[dstIdx] = v;
            out[dstIdx + 1] = v;
            out[dstIdx + 2] = v;
            out[dstIdx + 3] = 0xFF;
          }
        }
      } else {
        return null;
      }
    }

    return DecodedRgbaImage(rgbaPixels: out, width: width, height: height);
  }

  static DecodedRgbaImage? _tryDecodePng(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    int offset = 8;
    int width = 0;
    int height = 0;
    int bitDepth = 0;
    int colorType = 0;
    int interlace = 0;
    Uint8List? palette;
    final idatChunks = BytesBuilder(copy: false);

    while (offset + 8 <= bytes.length) {
      final chunkLen = bd.getUint32(offset, Endian.big);
      final typeCode = ascii.decode(
        bytes.sublist(offset + 4, offset + 8),
        allowInvalid: true,
      );
      final dataStart = offset + 8;
      final dataEnd = dataStart + chunkLen;
      if (dataEnd + 4 > bytes.length) return null;

      if (typeCode == 'IHDR') {
        if (chunkLen < 13) return null;
        width = bd.getUint32(dataStart, Endian.big);
        height = bd.getUint32(dataStart + 4, Endian.big);
        bitDepth = bytes[dataStart + 8];
        colorType = bytes[dataStart + 9];
        interlace = bytes[dataStart + 12];
      } else if (typeCode == 'PLTE') {
        palette = Uint8List.sublistView(bytes, dataStart, dataEnd);
      } else if (typeCode == 'IDAT') {
        idatChunks.add(Uint8List.sublistView(bytes, dataStart, dataEnd));
      } else if (typeCode == 'IEND') {
        break;
      }
      offset = dataEnd + 4; // Skip 4-byte CRC
    }

    if (width <= 0 || height <= 0 || bitDepth != 8 || interlace != 0) {
      return null;
    }

    final int bpp;
    switch (colorType) {
      case 0: // Grayscale
        bpp = 1;
        break;
      case 2: // Truecolor RGB
        bpp = 3;
        break;
      case 3: // Indexed-color
        if (palette == null) return null;
        bpp = 1;
        break;
      case 4: // Grayscale + Alpha
        bpp = 2;
        break;
      case 6: // Truecolor RGBA
        bpp = 4;
        break;
      default:
        return null;
    }

    final List<int> decompressed;
    try {
      decompressed = zlib.decode(idatChunks.takeBytes());
    } catch (_) {
      return null;
    }

    final scanlineBytes = width * bpp;
    final expectedTotal = height * (1 + scanlineBytes);
    if (decompressed.length < expectedTotal) return null;

    final recon = Uint8List(height * scanlineBytes);
    for (int y = 0; y < height; y++) {
      final filterType = decompressed[y * (1 + scanlineBytes)];
      final srcRowStart = y * (1 + scanlineBytes) + 1;
      final dstRowStart = y * scanlineBytes;
      final prevRowStart = (y - 1) * scanlineBytes;

      for (int i = 0; i < scanlineBytes; i++) {
        final raw = decompressed[srcRowStart + i] & 0xFF;
        final a = i >= bpp ? recon[dstRowStart + i - bpp] : 0;
        final b = y > 0 ? recon[prevRowStart + i] : 0;
        final c = (y > 0 && i >= bpp) ? recon[prevRowStart + i - bpp] : 0;

        int val;
        switch (filterType) {
          case 0: // None
            val = raw;
            break;
          case 1: // Sub
            val = (raw + a) & 0xFF;
            break;
          case 2: // Up
            val = (raw + b) & 0xFF;
            break;
          case 3: // Average
            val = (raw + ((a + b) >> 1)) & 0xFF;
            break;
          case 4: // Paeth
            val = (raw + _paethPredictor(a, b, c)) & 0xFF;
            break;
          default:
            return null;
        }
        recon[dstRowStart + i] = val;
      }
    }

    final out = Uint8List(width * height * 4);
    for (int i = 0; i < width * height; i++) {
      final dst = i * 4;
      switch (colorType) {
        case 0: // Grayscale
          final g = recon[i];
          out[dst] = g;
          out[dst + 1] = g;
          out[dst + 2] = g;
          out[dst + 3] = 0xFF;
          break;
        case 2: // RGB
          final src = i * 3;
          out[dst] = recon[src];
          out[dst + 1] = recon[src + 1];
          out[dst + 2] = recon[src + 2];
          out[dst + 3] = 0xFF;
          break;
        case 3: // Palette
          final idx = recon[i] * 3;
          if (idx + 2 < palette!.length) {
            out[dst] = palette[idx];
            out[dst + 1] = palette[idx + 1];
            out[dst + 2] = palette[idx + 2];
            out[dst + 3] = 0xFF;
          }
          break;
        case 4: // Grayscale + Alpha
          final src = i * 2;
          final g = recon[src];
          out[dst] = g;
          out[dst + 1] = g;
          out[dst + 2] = g;
          out[dst + 3] = recon[src + 1];
          break;
        case 6: // RGBA
          final src = i * 4;
          out[dst] = recon[src];
          out[dst + 1] = recon[src + 1];
          out[dst + 2] = recon[src + 2];
          out[dst + 3] = recon[src + 3];
          break;
      }
    }

    return DecodedRgbaImage(rgbaPixels: out, width: width, height: height);
  }

  static int _paethPredictor(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  static DecodedRgbaImage? _tryDecodeNetpbm(Uint8List bytes) {
    final format = bytes[1]; // '4' = PBM, '5' = PGM, '6' = PPM
    int pos = 2;
    final tokens = <int>[];
    final neededTokens = format == 0x34 ? 2 : 3;

    while (pos < bytes.length && tokens.length < neededTokens) {
      // Skip whitespace and '#' comments
      while (pos < bytes.length) {
        final b = bytes[pos];
        if (b == 0x23) {
          // '#' comment until newline
          while (pos < bytes.length && bytes[pos] != 0x0A) {
            pos++;
          }
        } else if (b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A) {
          pos++;
        } else {
          break;
        }
      }
      int start = pos;
      while (pos < bytes.length && bytes[pos] >= 0x30 && bytes[pos] <= 0x39) {
        pos++;
      }
      if (pos == start) return null;
      final val = int.tryParse(ascii.decode(bytes.sublist(start, pos)));
      if (val == null) return null;
      tokens.add(val);
    }

    if (tokens.length < neededTokens || pos >= bytes.length) return null;
    // Skip single whitespace character after header
    pos++;

    final width = tokens[0];
    final height = tokens[1];
    if (width <= 0 || height <= 0) return null;
    final out = Uint8List(width * height * 4);

    if (format == 0x34) {
      // P4 1-bit PBM (1 = black, 0 = white)
      final rowBytes = (width + 7) >> 3;
      if (pos + rowBytes * height > bytes.length) return null;
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final byteVal = bytes[pos + y * rowBytes + (x >> 3)];
          final bit = (byteVal >> (7 - (x & 7))) & 1;
          final v = bit == 1 ? 0x00 : 0xFF;
          final dst = (y * width + x) * 4;
          out[dst] = v;
          out[dst + 1] = v;
          out[dst + 2] = v;
          out[dst + 3] = 0xFF;
        }
      }
      return DecodedRgbaImage(rgbaPixels: out, width: width, height: height);
    } else if (format == 0x35) {
      // P5 8-bit PGM
      if (pos + width * height > bytes.length) return null;
      for (int i = 0; i < width * height; i++) {
        final g = bytes[pos + i];
        final dst = i * 4;
        out[dst] = g;
        out[dst + 1] = g;
        out[dst + 2] = g;
        out[dst + 3] = 0xFF;
      }
      return DecodedRgbaImage(rgbaPixels: out, width: width, height: height);
    } else if (format == 0x36) {
      // P6 24-bit PPM
      if (pos + width * height * 3 > bytes.length) return null;
      for (int i = 0; i < width * height; i++) {
        final src = pos + i * 3;
        final dst = i * 4;
        out[dst] = bytes[src];
        out[dst + 1] = bytes[src + 1];
        out[dst + 2] = bytes[src + 2];
        out[dst + 3] = 0xFF;
      }
      return DecodedRgbaImage(rgbaPixels: out, width: width, height: height);
    }

    return null;
  }
}

