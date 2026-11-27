import 'dart:typed_data';
import '../core/c_parity_extensions.dart';
import 'color_lut.dart';

/// Halftoning and Binarization Pipeline (`HTNLIB_NaiveBinarize`, `HTNLIB_Dither`,
/// `HTNLIB_ErrorDiffusion`, and `RasterData::getOneBitBitmap`).
///
/// Output convention of `HTNLIB_*` functions:
/// - `0xFF` (`255`) represents a **black (fired) thermal dot** (`-(gray < threshold)` in C++).
/// - `0x00` (`0`) represents **white (unfired) paper**.
/// When packed into 1-bit monochrome raster bytes via [packTo1BitRaster],
/// each black pixel sets its corresponding bit to `1`, and each white pixel sets `0`.
class HalftoneEngine {
  const HalftoneEngine._();

  /// Simple binary threshold (`HTNLIB_NaiveBinarize`, `0x0026a380`).
  ///
  /// Pixels with `gray < threshold` become `0xFF` (black/fired); others become `0x00` (white).
  static Uint8List naiveBinarize(
    Uint8List grayPixels,
    int width,
    int height, {
    int threshold = 0x80,
    int? stride,
  }) {
    if (width <= 0 || height <= 0) return Uint8List(0);
    final rowStride = stride ?? width;
    final out = Uint8List(rowStride * height);
    final thresh = threshold & 0xFFFF;

    for (int y = 0; y < height; y++) {
      final rowOff = y * rowStride;
      for (int x = 0; x < width; x++) {
        final gray = grayPixels[rowOff + x];
        out[rowOff + x] = gray < thresh ? 0xFF : 0x00;
      }
    }
    return out;
  }

  /// 8x8 Bayer dispersed-dot pattern dithering (`HTNLIB_Dither`, `0x0026a0a0`).
  ///
  /// Compares each pixel `grayPixels[y * stride + x]` against
  /// `tblDither[(x & 7) + ((y + initialLineOffset) & 7) * 8]`.
  /// Pixels `< threshold` become `0xFF` (black dot); `>= threshold` become `0x00` (white).
  static Uint8List bayerDither(
    Uint8List grayPixels,
    int width,
    int height, {
    int initialLineOffset = 0,
    int? stride,
  }) {
    if (width <= 0 || height <= 0) return Uint8List(0);
    final rowStride = stride ?? width;
    final out = Uint8List(rowStride * height);
    const ditherTable = GrayLutTables.tblDither;

    for (int y = 0; y < height; y++) {
      final rowOff = y * rowStride;
      final ditherRowOff = ((y + initialLineOffset) & 7) * 8;
      for (int x = 0; x < width; x++) {
        final gray = grayPixels[rowOff + x];
        final threshold = ditherTable[(x & 7) + ditherRowOff];
        out[rowOff + x] = gray < threshold ? 0xFF : 0x00;
      }
    }
    return out;
  }

  /// Error Diffusion dithering with 32x32 Blue Noise and 1024-element White Noise
  /// threshold perturbation (`HTNLIB_ErrorDiffusion`, `0x0026a160`).
  ///
  /// Replicates the exact 3-row circular error buffer (`3 * 0x8005` int16 elements)
  /// and kernel weights from `libcreatedata.so`:
  /// - Current row `x - 1`: weight `2 / 8`
  /// - Previous row `x - 1`: weight `1 / 8`, `x`: weight `2 / 8`, `x + 1`: weight `1 / 8`
  /// - 2 rows back `x - 2`: weight `1 / 8`, `x - 1`: weight `1 / 8`
  /// Note: In `HTNLIB_ErrorDiffusion`, output byte is `0x00` for black/fired dot and `0xFF`
  /// for white when `normalizeBlackToFF` is false, or normalized so `0xFF` = black dot when
  /// [normalizeBlackToFF] is true (default).
  static Uint8List errorDiffusion(
    Uint8List grayPixels,
    int width,
    int height, {
    int initialLineOffset = 0,
    int? stride,
    bool normalizeBlackToFF = true,
  }) {
    if (width <= 0 || height <= 0) return Uint8List(0);
    final rowStride = stride ?? width;
    final out = Uint8List(rowStride * height);

    // 3 circular error rows, padded by +6 columns so x+5 never overflows
    final errRowLen = width + 8;
    final errBuf = Int16List(3 * errRowLen);

    const blueNoise = GrayLutTables.tblBlueNoise;
    const whiteNoise = GrayLutTables.tblWhiteNoise;

    for (int y = 0; y < height; y++) {
      final uVar10 = (initialLineOffset + y) & 0xFFFF;
      final curRow = (uVar10 % 3) * errRowLen;
      final prev1Row = ((uVar10 + 1) % 3) * errRowLen;
      final prev2Row = ((uVar10 + 2) % 3) * errRowLen;

      // Clear target slots in prev2Row before writing new errors
      for (int i = 0; i < errRowLen; i++) {
        errBuf[prev2Row + i] = 0;
      }

      final rowOff = y * rowStride;
      final blueRow = (uVar10 & 0x1F) << 5;

      for (int x = 0; x < width; x++) {
        final bVar1 = grayPixels[rowOff + x];
        final diffused = (errBuf[prev1Row + x + 3] +
                errBuf[prev1Row + x + 5] +
                errBuf[prev2Row + x + 2] +
                errBuf[prev2Row + x + 3] +
                errBuf[curRow + x + 4] * 2 +
                errBuf[prev1Row + x + 4] * 2) >>
            3;
        final sVar9 = (diffused + bVar1).toInt16();

        final bn = blueNoise[(x & 0x1F) + blueRow].toInt8();
        final wn = whiteNoise[(uVar10 * width + x) & 0x3FF].toInt8();
        final perturbedThreshold = bn + 0x80 + wn;

        final isDark = bVar1 != 0xFF && sVar9 <= perturbedThreshold;
        final bVar3 = isDark ? 0xFF : 0x00;

        // Native HTNLIB_ErrorDiffusion assigns bVar11:
        // pure black (0) -> 0xFF (black), pure white (0xFF) -> 0x00 (white), else bVar3
        final isFiredBlack = bVar1 == 0 ? true : (bVar1 == 0xFF ? false : isDark);
        out[rowOff + x] = normalizeBlackToFF
            ? (isFiredBlack ? 0xFF : 0x00)
            : (bVar1 == 0 ? 0xFF : bVar3);

        final uVar4 = bVar1 == 0 ? 0xFF : bVar3;
        errBuf[prev2Row + x + 4] = (sVar9 - 0xFF + uVar4).toInt16();
      }
    }

    return out;
  }

  /// Executes the complete grayscale + LUT + halftoning pipeline on an RGBA image.
  static Uint8List processRgbaImage(
    Uint8List rgbaPixels,
    int width,
    int height, {
    required int modelId,
    required HalftoneMode mode,
    int threshold = 0x80,
  }) {
    final lutId = GrayLutTables.considerLut(modelId, mode.code);
    final gray = GrayLutTables.rgbaBufferToGray(rgbaPixels, lutId: lutId);
    switch (mode) {
      case HalftoneMode.binaryThreshold:
        return naiveBinarize(gray, width, height, threshold: threshold);
      case HalftoneMode.patternDither:
        return bayerDither(gray, width, height);
      case HalftoneMode.errorDiffusion:
        return errorDiffusion(gray, width, height);
    }
  }

  /// Packs a binarized byte buffer (`0xFF` = black dot, `0x00` = white) into
  /// 1-bit monochrome raster lines (`(width + 7) >> 3` bytes per line, MSB first).
  ///
  /// Replaces `RasterData::getOneBitBitmap` / `RasterData::makeOneBitBitmap` (`0x001fe110`).
  static Uint8List packTo1BitRaster(
    Uint8List binarizedPixels,
    int width,
    int height, {
    bool mirrorHorizontal = false,
    bool rotate180 = false,
  }) {
    if (width <= 0 || height <= 0) return Uint8List(0);
    final bytesPerLine = (width + 7) >> 3;
    final packed = Uint8List(bytesPerLine * height);

    for (int y = 0; y < height; y++) {
      final srcY = rotate180 ? (height - 1 - y) : y;
      final srcRowOff = srcY * width;
      final dstRowOff = y * bytesPerLine;

      for (int x = 0; x < width; x++) {
        final srcX = (mirrorHorizontal ^ rotate180) ? (width - 1 - x) : x;
        if (binarizedPixels[srcRowOff + srcX] != 0) {
          final byteIdx = dstRowOff + (x >> 3);
          final bitMask = 0x80 >> (x & 7);
          packed[byteIdx] |= bitMask;
        }
      }
    }
    return packed;
  }
}

/// Dual-Color (Black / Red) Ternary Plane Separation for QL-800/810W/820NWB Rolls.
///
/// Replaces `BiColorRasterData::getOneByte` (`0x00200120`) and
/// `MakeBicolorTernaryThreshold`.
class BiColorPlaneResult {
  /// 1-bit packed black plane (`(width + 7) >> 3` bytes per line).
  final Uint8List blackPlane;

  /// 1-bit packed red plane (`(width + 7) >> 3` bytes per line).
  final Uint8List redPlane;

  final int width;
  final int height;
  final int bytesPerLine;

  const BiColorPlaneResult({
    required this.blackPlane,
    required this.redPlane,
    required this.width,
    required this.height,
    required this.bytesPerLine,
  });
}

/// Decomposes an RGBA image into separate Black and Red 1-bit raster planes.
class BiColorSeparator {
  const BiColorSeparator._();

  /// Separates [rgbaPixels] into Black and Red 1-bit packed planes using red enhancement
  /// and luminance thresholds.
  static BiColorPlaneResult separateRgba(
    Uint8List rgbaPixels,
    int width,
    int height, {
    int redEnhancement = 128,
    int blackThreshold = 90,
    int redMinDominance = 60,
  }) {
    if (width <= 0 || height <= 0) {
      return BiColorPlaneResult(
        blackPlane: Uint8List(0),
        redPlane: Uint8List(0),
        width: 0,
        height: 0,
        bytesPerLine: 0,
      );
    }
    final bytesPerLine = (width + 7) >> 3;
    final blackPlane = Uint8List(bytesPerLine * height);
    final redPlane = Uint8List(bytesPerLine * height);

    for (int y = 0; y < height; y++) {
      final dstRowOff = y * bytesPerLine;
      for (int x = 0; x < width; x++) {
        final p = (y * width + x) * 4;
        final r = rgbaPixels[p];
        final g = rgbaPixels[p + 1];
        final b = rgbaPixels[p + 2];
        final a = rgbaPixels[p + 3];
        if (a < 128) continue; // Transparent -> White

        final boostedR = ((r * (128 + redEnhancement)) >> 8).clamp(0, 255);
        final gray = GrayLutTables.rgbToGray(r, g, b);

        final byteIdx = dstRowOff + (x >> 3);
        final bitMask = 0x80 >> (x & 7);

        if (boostedR - g >= redMinDominance && boostedR - b >= redMinDominance && r >= 100) {
          redPlane[byteIdx] |= bitMask;
        } else if (gray < blackThreshold) {
          blackPlane[byteIdx] |= bitMask;
        }
      }
    }

    return BiColorPlaneResult(
      blackPlane: blackPlane,
      redPlane: redPlane,
      width: width,
      height: height,
      bytesPerLine: bytesPerLine,
    );
  }
}

