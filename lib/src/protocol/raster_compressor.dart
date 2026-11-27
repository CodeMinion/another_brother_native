import 'dart:typed_data';
import '../core/c_parity_extensions.dart';
import 'command_creator.dart';

/// TIFF PackBits and Brother Mode 9 Run-Length Encoding (RLE) Compressors.
///
/// Replaces:
/// - `bpes::RasterCompressor::compress` / `RasterData::createTiffData` (`0x001f5e00`)
/// - `PJRasterData::convertBitmapToTiff` (`0x001dc310`)
/// - `Mode9::compress1LineMode9` (`0x0020bc70`)
class RasterCompressor {
  const RasterCompressor._();

  /// Compresses a single raster line using the standard TIFF PackBits RLE algorithm.
  ///
  /// Format:
  /// - Header byte `n` in `0..127`: literal run of `n + 1` bytes follows.
  /// - Header byte `n` in `-127..-1` (`0x81..0xFF` unsigned): repeat run where the next
  ///   single byte is repeated `1 - n` (`257 - unsigned_n`) times.
  /// - Header byte `-128` (`0x80`): no-op.
  static Uint8List compressPackBits(List<int> input) {
    if (input.isEmpty) return Uint8List(0);
    final out = BytesBuilder(copy: false);
    final len = input.length;
    int i = 0;

    while (i < len) {
      // Check for a repeat run of at least 2 identical bytes
      int runEnd = i + 1;
      while (runEnd < len &&
          (runEnd - i) < 128 &&
          (input[runEnd] & 0xFF) == (input[i] & 0xFF)) {
        runEnd++;
      }
      final repeatCount = runEnd - i;

      // Use repeat encoding if:
      // - 3 or more identical bytes, OR
      // - 2 identical bytes at the start/isolated where literal merging isn't beneficial
      if (repeatCount >= 3 || (repeatCount == 2 && _shouldEncodeTwoByteRepeat(input, i, len))) {
        final header = (1 - repeatCount) & 0xFF; // -(repeatCount - 1) in 8-bit two's complement
        out.addByte(header);
        out.addByte(input[i] & 0xFF);
        i = runEnd;
      } else {
        // Collect literal run until we see a repeat run of >= 3 bytes (or reach 128 bytes)
        final litStart = i;
        while (i < len && (i - litStart) < 128) {
          if (i + 2 < len &&
              (input[i] & 0xFF) == (input[i + 1] & 0xFF) &&
              (input[i] & 0xFF) == (input[i + 2] & 0xFF)) {
            break;
          }
          i++;
        }
        final litCount = i - litStart;
        out.addByte((litCount - 1) & 0xFF);
        for (int k = litStart; k < i; k++) {
          out.addByte(input[k] & 0xFF);
        }
      }
    }

    return out.takeBytes();
  }

  static bool _shouldEncodeTwoByteRepeat(List<int> input, int index, int len) {
    // If the entire buffer is 2 identical bytes or followed by another repeat run of >= 2 bytes
    if (len == 2) return true;
    final nextIdx = index + 2;
    if (nextIdx >= len) return false;
    if (nextIdx + 1 < len && (input[nextIdx] & 0xFF) == (input[nextIdx + 1] & 0xFF)) {
      return true;
    }
    return false;
  }

  /// Decompresses a TIFF PackBits compressed raster line back into raw bytes.
  static Uint8List decompressPackBits(List<int> compressed) {
    final out = BytesBuilder(copy: false);
    int i = 0;
    final len = compressed.length;

    while (i < len) {
      final header = (compressed[i++] & 0xFF).toInt8();
      if (header >= 0) {
        final count = header + 1;
        for (int k = 0; k < count && i < len; k++) {
          out.addByte(compressed[i++] & 0xFF);
        }
      } else if (header != -128) {
        final count = 1 - header;
        if (i < len) {
          final val = compressed[i++] & 0xFF;
          for (int k = 0; k < count; k++) {
            out.addByte(val);
          }
        }
      }
    }
    return out.takeBytes();
  }

  /// Positions a 1-bit packed source row [src] (of [srcByteCount] bytes) inside a
  /// full-printhead row buffer of [printHeadBytes] bytes at bit offset [bitOffset]
  /// (`Util::setLeftMargin` at `0x00207740`), then reverses byte and bit order across
  /// the entire [printHeadBytes]-byte line (`RasterData::createTiffData` at `0x001f5e00`
  /// and `RasterData::createRawData` at `0x001f5280`).
  static Uint8List positionAndReversePrintHeadLine(
    List<int> src, {
    required int printHeadBytes,
    int bitOffset = 0,
  }) {
    final s = Uint8List(printHeadBytes);
    final srcLen = src.length;
    final byteOffset = bitOffset >= 0 ? (bitOffset >> 3) : ((bitOffset + 7) >> 3);
    final bitShift = bitOffset.remainder(8);

    if (bitShift <= 0) {
      final avail = printHeadBytes - byteOffset;
      if (avail > 0 && byteOffset >= 0) {
        final copyLen = srcLen < avail ? srcLen : avail;
        for (int i = 0; i < copyLen; i++) {
          s[byteOffset + i] = src[i] & 0xFF;
        }
      }
    } else {
      const masks = <int>[0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01];
      if (srcLen >= 1 && byteOffset >= 0 && byteOffset < printHeadBytes) {
        int i = 0;
        while (i < srcLen && (byteOffset + i) < printHeadBytes) {
          final shifted = (src[i] & 0xFF) >> bitShift;
          if (i == 0) {
            s[byteOffset] = shifted & masks[bitShift - 1];
          } else {
            final carry = ((src[i - 1] & 0xFF) << (8 - bitShift)) & 0xFF;
            s[byteOffset + i] = shifted | carry;
          }
          i++;
        }
        if (i == srcLen && (byteOffset + srcLen) < printHeadBytes) {
          s[byteOffset + srcLen] =
              ((src[srcLen - 1] & 0xFF) << (8 - bitShift)) & 0xFF;
        }
      }
    }

    return _reverseLineBitsAndBytes(s);
  }

  /// Encodes a single raster line into a Brother compressed raster command
  /// (`0x67` `'g'` when [graphicCommandType] == 1 for QL series, or `0x47` `'G'`
  /// when [graphicCommandType] == 2 for PT/PJ/RJ/TD series) or `0x5A` (`'Z'`)
  /// zero-line command when all bytes in the line are zero.
  ///
  /// Matches `RasterData::createTiffData` (`0x001f5e00`):
  /// - If [useZeroLineCommand] is true and every byte in [lineBytes] is `0x00`:
  ///   returns `[0x5A]` (`'Z'`).
  /// - Otherwise compresses [lineBytes] with PackBits and returns:
  ///   - For `graphicCommandType == 1` (`'g'`): `[0x67, len_hi, len_lo, ...compressedBytes]`
  ///     (i.e. `[0x67, 0x00, len, ...]` for QL series lines).
  ///   - For `graphicCommandType == 2` (`'G'`): `[0x47, len_lo, len_hi, ...compressedBytes]`.
  static Uint8List encodeRasterLineG(
    List<int> lineBytes, {
    bool useZeroLineCommand = true,
    bool reverseBitsAndBytes = false,
    int graphicCommandType = 2,
  }) {
    if (useZeroLineCommand && _isAllZeroes(lineBytes)) {
      return Uint8List.fromList(const [0x5A]); // 'Z' blank raster line
    }

    final prepared =
        reverseBitsAndBytes ? _reverseLineBitsAndBytes(lineBytes) : lineBytes;
    final compressed = compressPackBits(prepared);
    final len = compressed.length;
    final out = BytesBuilder(copy: false);
    if (graphicCommandType == 1) {
      out
        ..addByte(0x67) // 'g' (QL series)
        ..addByte((len >> 8) & 0xFF) // 0x00
        ..addByte(len & 0xFF)
        ..add(compressed);
    } else {
      out
        ..addByte(0x47) // 'G' (PT/PJ/RJ/TD series)
        ..addByte(len & 0xFF)
        ..addByte((len >> 8) & 0xFF)
        ..add(compressed);
    }
    return out.takeBytes();
  }

  /// Encodes an uncompressed raster line (`0x67 0x00 [len] [data...]` or `0x47 [len_lo] [len_hi] [data...]`).
  static Uint8List encodeUncompressedRasterLine(
    List<int> lineBytes, {
    bool legacyG67Format = false,
  }) {
    final len = lineBytes.length;
    final out = BytesBuilder(copy: false);
    if (legacyG67Format) {
      out
        ..addByte(0x67) // 'g'
        ..addByte(0x00)
        ..addByte(len & 0xFF)
        ..add(lineBytes);
    } else {
      out
        ..addByte(0x47) // 'G'
        ..addByte(len & 0xFF)
        ..addByte((len >> 8) & 0xFF)
        ..add(lineBytes);
    }
    return out.takeBytes();
  }

  /// Encodes a Two-Color (QL-800 series) raster line pair:
  /// - `0x77 0x01 [len] [...black]` (`'w'` command for first color / black)
  /// - `0x77 0x02 [len] [...red]` (`'w'` command for second color / red)
  static Uint8List encodeTwoColorRasterLine(
    List<int> blackLine,
    List<int> redLine, {
    bool compress = false,
  }) {
    final bData = compress ? compressPackBits(blackLine) : blackLine;
    final rData = compress ? compressPackBits(redLine) : redLine;
    final out = BytesBuilder(copy: false)
      ..addByte(0x77) // 'w'
      ..addByte(0x01) // First color (Black)
      ..addByte(bData.length & 0xFF)
      ..add(bData)
      ..addByte(0x77) // 'w'
      ..addByte(0x02) // Second color (Red)
      ..addByte(rData.length & 0xFF)
      ..add(rData);
    return out.takeBytes();
  }

  /// Compresses a single raster line using Brother's Mode 9 delta + RLE algorithm
  /// (`Mode9::compress1LineMode9` at `0x0020bc70` and `Mode9::writeMode9data` at `0x0020c0d0`).
  ///
  /// Mode 9 compares [currentLine] against [previousLine] (`m9replace` at `0x0020ba40` and
  /// `repeatMode9` at `0x0020bb40`) and prepends the 1-byte command count (`m9cmdsize` at
  /// `0x0020bc50`), or emits `0xFF` when the line is identical to [previousLine] (or all
  /// zeroes on line 0 when [isFirstLine] is true).
  static Uint8List encodeMode9Line(
    List<int> currentLine, {
    List<int>? previousLine,
    bool isFirstLine = false,
    bool wrapInEscFrame = true,
  }) {
    final payloadBytes = _compress1LineMode9Raw(
      currentLine,
      previousLine: previousLine,
      isFirstLine: isFirstLine,
    );
    if (!wrapInEscFrame) return payloadBytes;

    // Mode9::writeMode9data header: ESC ^ 9 [len_lo] [len_hi]
    final len = payloadBytes.length;
    final frame = BytesBuilder(copy: false)
      ..add(const [0x1B, 0x5E, 0x39])
      ..addByte(len & 0xFF)
      ..addByte((len >> 8) & 0xFF)
      ..add(payloadBytes);
    return frame.takeBytes();
  }

  /// Encodes a complete page of 1-bit packed raster lines using PocketJet's
  /// `PJRasterData::makeRasterDataTiff` (`0x001dc0b0`) and `PJRasterData::make1RasterData`
  /// (`0x001dbf20`) protocol:
  /// 1. [initZeroBytes] (`700` on PJ-600/700/800 series) of `0x00`.
  /// 2. `PJRasterData::linefeed(topMarginDots)` (`ESC ~ J` / `ESC ~ \n`).
  /// 3. For each row up to `min(height, paperLengthDots - topMarginDots)`:
  ///    - Blank rows (`whiteRows`) coalesce into a single `linefeed(count)`.
  ///    - Non-blank rows emit `ESC ~ $ [dotOffset_lo] [dotOffset_hi]` (`stripNullData`)
  ///      + `ESC ~ * [blockLen_lo] [blockLen_hi] [rawBytes...]` for each non-zero block,
  ///      skipping runs of `>= 6` consecutive `0x00` bytes (`RasterData::getBlock`).
  /// 4. Trailing `linefeed(pendingLineFeeds)` + `ESC ~ \f` (`[0x1B, 0x7E, 0x0C]`).
  static Uint8List encodePjRasterPage(
    Uint8List packed1Bit, {
    required int width,
    required int height,
    required int leftMarginDots,
    required int topMarginDots,
    required int printableLengthDots,
    int initZeroBytes = 700,
    bool includeFormFeed = true,
  }) {
    final out = BytesBuilder(copy: false);
    final bytesPerLine = (width + 7) >> 3;

    // 1. 700 zero bytes (this + 0x2c6 in PJRasterData::makeRasterDataTiff)
    if (initZeroBytes > 0) {
      out.add(Uint8List(initZeroBytes));
    }

    // 2. Top margin linefeed (this + 0x768)
    out.add(CommandCreator.createPjLineFeedCommand(topMarginDots));

    // 3. Clamp row count to (printableLengthDots - topMarginDots)
    int maxRows = height;
    if (printableLengthDots > topMarginDots &&
        (printableLengthDots - topMarginDots) <= maxRows) {
      maxRows = printableLengthDots - topMarginDots;
    }

    if (maxRows > 0) {
      int pendingLineFeeds = 0;
      for (int y = 0; y < maxRows; y++) {
        final rowStart = y * bytesPerLine;
        final rowEnd = rowStart + bytesPerLine;
        final row = Uint8List.sublistView(packed1Bit, rowStart, rowEnd);

        if (_isAllZeroes(row)) {
          pendingLineFeeds++;
        } else {
          if (pendingLineFeeds != 0) {
            out.add(CommandCreator.createPjLineFeedCommand(pendingLineFeeds));
          }
          pendingLineFeeds = 1;
          _appendPj1RasterData(out, row, bytesPerLine, leftMarginDots);
        }
      }
      // Flush trailing linefeeds
      out.add(CommandCreator.createPjLineFeedCommand(pendingLineFeeds));
    }

    // 4. Page end: ESC ~ \f (0x1B 0x7E 0x0C)
    if (includeFormFeed) {
      out.add(CommandCreator.pjFormFeedCommand);
    }

    return out.takeBytes();
  }

  /// Exact port of `PJRasterData::make1RasterData` (`0x001dbf20`),
  /// `RasterData::getBlock` (`0x001f3d50`), and `RasterData::stripNullData` (`0x001f3dc0`).
  ///
  /// Note: In `PJRasterData::make1RasterData` (`0x001dbf20`), `iVar5` counts consecutive
  /// `0x00` bytes between non-zero blocks, and `getBlock` stops when it encounters a run
  /// of `>= 6` zero bytes. We must reset `zeroRunAfterBlock` (`iVar5`) to `0` after each
  /// emitted block so subsequent blocks separated by `>= 6` zero bytes (such as the right
  /// border of a label after a wide white gap) do not misclassify a `>= 6` zero gap as `< 6`
  /// and subtract `iVar5` from `iVar7`!
  static void _appendPj1RasterData(
    BytesBuilder out,
    Uint8List row,
    int bytesPerLine,
    int leftMarginDots,
  ) {
    if (bytesPerLine <= 0) return;
    int iVar7 = 0;
    int iVar5 = 0;
    while (iVar7 < bytesPerLine) {
      while (row[iVar7] != 0) {
        if (iVar5 > 0 && iVar5 < 6) {
          iVar7 -= iVar5;
        }
        final dotOffset = leftMarginDots + iVar7 * 8;
        out.add(CommandCreator.createPjHorizontalOffsetCommand(dotOffset));
        final blockLen = _getPjBlockLength(row, iVar7, bytesPerLine);
        out
          ..addByte(0x1B) // ESC
          ..addByte(0x7E) // '~'
          ..addByte(0x2A) // '*'
          ..addByte(blockLen & 0xFF)
          ..addByte((blockLen >> 8) & 0xFF)
          ..add(Uint8List.sublistView(row, iVar7, iVar7 + blockLen));
        iVar7 += blockLen;
        iVar5 = 0;
        if (iVar7 >= bytesPerLine) return;
      }
      iVar7++;
      iVar5++;
    }
  }

  /// Exact port of `RasterData::getBlock` (`0x001f3d50`).
  static int _getPjBlockLength(Uint8List row, int startIdx, int totalLen) {
    if (totalLen <= startIdx) return 0;
    int zeroRun = 0;
    int idx = startIdx;
    int curZeroRun = 0;
    int byteVal = 0;
    do {
      byteVal = row[idx];
      curZeroRun = zeroRun + 1;
      zeroRun = 0;
      if (byteVal == 0) {
        zeroRun = curZeroRun;
      }
      idx++;
    } while (idx < totalLen && (byteVal != 0 || curZeroRun < 6));
    if (zeroRun < 5) {
      return idx - startIdx;
    }
    return (idx - startIdx) - zeroRun;
  }

  /// Encodes a full page of 1-bit raster lines using `Mode9::makeRasterDataMode9`
  /// (`0x0020c4e0`), buffering compressed lines and `0xFF` linefeeds into up-to-661-byte
  /// (`0x295`) `ESC ^ 9 [len_lo] [len_hi] [data...]` frames.
  static Uint8List encodeMode9Page(
    Uint8List packed1Bit, {
    required int width,
    required int height,
    required int commandWidthBytes,
    required int leftMarginDots,
    required int topMarginDots,
    required int printableLengthDots,
    int paperByteOffset = 0,
    bool flipAndAlignRight = true,
  }) {
    final out = BytesBuilder(copy: false);
    final bytesPerLine = (width + 7) >> 3;
    final lineBufferWidth = paperByteOffset + commandWidthBytes + 1;
    final frameBuf = BytesBuilder(copy: false);

    void flushFrame() {
      if (frameBuf.isEmpty) return;
      final chunk = frameBuf.takeBytes();
      final len = chunk.length;
      out
        ..add(const [0x1B, 0x5E, 0x39])
        ..addByte(len & 0xFF)
        ..addByte((len >> 8) & 0xFF)
        ..add(chunk);
    }

    void feedLines(int count) {
      if (count <= 0) return;
      flushFrame();
      int rem = count;
      while (rem > 0) {
        final n = rem > 0x295 ? 0x295 : rem;
        final ffChunk = Uint8List(n)..fillRange(0, n, 0xFF);
        out
          ..add(const [0x1B, 0x5E, 0x39])
          ..addByte(n & 0xFF)
          ..addByte((n >> 8) & 0xFF)
          ..add(ffChunk);
        rem -= n;
      }
    }

    int bottomFeedDots = 0;
    int maxRows = printableLengthDots - topMarginDots;
    if (height < maxRows) {
      bottomFeedDots = maxRows - height;
      maxRows = height;
    } else if (maxRows <= 0) {
      maxRows = height;
    }

    // 1. Top margin feedLineMode9
    feedLines(topMarginDots);

    // 2. Compress each row and pack into <= 0x295-byte ESC ^ 9 frames
    Uint8List? prevPositioned;
    for (int y = 0; y < maxRows; y++) {
      final rowStart = y * bytesPerLine;
      final rowEnd = rowStart + bytesPerLine;
      final rawRow = Uint8List.sublistView(packed1Bit, rowStart, rowEnd);
      final preparedRow =
          flipAndAlignRight ? _reverseLineBitsAndBytes(rawRow) : rawRow;

      // Util::setLeftMargin into lineBufferWidth
      final positioned = _setLeftMarginOnly(
        preparedRow,
        destLength: lineBufferWidth,
        bitOffset: leftMarginDots,
        extraByteOffset: paperByteOffset,
      );

      final compressedLine = _compress1LineMode9Raw(
        positioned,
        previousLine: prevPositioned,
        isFirstLine: y == 0,
        maxCommandWidth: commandWidthBytes,
      );
      prevPositioned = positioned;

      if (frameBuf.length + compressedLine.length >= 0x296) {
        flushFrame();
      }
      frameBuf.add(compressedLine);
    }

    flushFrame();

    // 3. Bottom margin feedLineMode9
    if (bottomFeedDots > 0) {
      feedLines(bottomFeedDots);
    }

    return out.takeBytes();
  }

  static Uint8List _setLeftMarginOnly(
    List<int> src, {
    required int destLength,
    int bitOffset = 0,
    int extraByteOffset = 0,
  }) {
    final s = Uint8List(destLength);
    final srcLen = src.length;
    final byteOffset = extraByteOffset +
        (bitOffset >= 0 ? (bitOffset >> 3) : ((bitOffset + 7) >> 3));
    final bitShift = bitOffset.remainder(8);

    if (bitShift <= 0) {
      final avail = destLength - byteOffset;
      if (avail > 0 && byteOffset >= 0) {
        final copyLen = srcLen < avail ? srcLen : avail;
        for (int i = 0; i < copyLen; i++) {
          s[byteOffset + i] = src[i] & 0xFF;
        }
      }
    } else {
      const masks = <int>[0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01];
      if (srcLen >= 1 && byteOffset >= 0 && byteOffset < destLength) {
        int i = 0;
        while (i < srcLen && (byteOffset + i) < destLength) {
          final shifted = (src[i] & 0xFF) >> bitShift;
          if (i == 0) {
            s[byteOffset] = shifted & masks[bitShift - 1];
          } else {
            final carry = ((src[i - 1] & 0xFF) << (8 - bitShift)) & 0xFF;
            s[byteOffset + i] = shifted | carry;
          }
          i++;
        }
        if (i == srcLen && (byteOffset + srcLen) < destLength) {
          s[byteOffset + srcLen] =
              ((src[srcLen - 1] & 0xFF) << (8 - bitShift)) & 0xFF;
        }
      }
    }
    return s;
  }

  /// Exact port of `Mode9::compress1LineMode9` (`0x0020bc70`), `Mode9::m9replace` (`0x0020ba40`),
  /// and `Mode9::repeatMode9` (`0x0020bb40`).
  static Uint8List _compress1LineMode9Raw(
    List<int> currentLine, {
    List<int>? previousLine,
    bool isFirstLine = false,
    int maxCommandWidth = 0x148,
  }) {
    final len = currentLine.length;
    if (len < 1) {
      return Uint8List.fromList(const [0xFF]);
    }
    if (isFirstLine && _isAllZeroes(currentLine)) {
      return Uint8List.fromList(const [0xFF]);
    }
    final prev = previousLine ?? currentLine;
    if (!isFirstLine && previousLine != null) {
      bool identical = prev.length == len;
      if (identical) {
        for (int i = 0; i < len; i++) {
          if ((currentLine[i] & 0xFF) != (prev[i] & 0xFF)) {
            identical = false;
            break;
          }
        }
      }
      if (identical) {
        return Uint8List.fromList(const [0xFF]);
      }
    }

    final cmds = BytesBuilder(copy: false);
    int cmdCount = 0;
    int srcCursor = 0;
    int i = 0;

    while (i < len) {
      // Skip bytes that match previousLine (when !isFirstLine) or leading 0x00 (when isFirstLine)
      final int skipTarget = isFirstLine ? 0x00 : (prev[i] & 0xFF);
      if ((currentLine[i] & 0xFF) == skipTarget) {
        i++;
        continue;
      }

      final diffStart = i;
      final offset = diffStart - srcCursor;

      // Measure how many consecutive identical bytes we have starting at diffStart
      int repeatLen = 1;
      while (diffStart + repeatLen < len &&
          (currentLine[diffStart + repeatLen] & 0xFF) ==
              (currentLine[diffStart] & 0xFF)) {
        repeatLen++;
      }

      if (repeatLen >= 3) {
        _appendMode9Repeat(
          cmds,
          offset,
          repeatLen,
          currentLine[diffStart] & 0xFF,
        );
        cmdCount++;
        i = diffStart + repeatLen;
        srcCursor = i;
      } else {
        // Collect literal slice until we see either a repeat run >= 3 or >= 2 matching prev bytes
        int litEnd = diffStart + 1;
        while (litEnd < len) {
          final b = currentLine[litEnd] & 0xFF;
          // Check for 3-byte repeat run
          if (litEnd + 2 < len &&
              b == (currentLine[litEnd + 1] & 0xFF) &&
              b == (currentLine[litEnd + 2] & 0xFF)) {
            break;
          }
          // Check for match with previous line (or 0x00 on first line) of >= 2 bytes
          final matchTarget0 = isFirstLine ? 0x00 : (prev[litEnd] & 0xFF);
          if (b == matchTarget0) {
            if (litEnd + 1 >= len) break;
            final matchTarget1 =
                isFirstLine ? 0x00 : (prev[litEnd + 1] & 0xFF);
            if ((currentLine[litEnd + 1] & 0xFF) == matchTarget1) {
              break;
            }
          }
          litEnd++;
        }
        final litLen = litEnd - diffStart;
        _appendMode9Replace(cmds, currentLine, diffStart, offset, litLen);
        cmdCount++;
        i = litEnd;
        srcCursor = i;
      }
    }

    if (cmdCount == 0) {
      return Uint8List.fromList(const [0xFF]);
    }

    final cmdBytes = cmds.takeBytes();
    if (cmdCount >= 0xFF || (1 + cmdBytes.length) >= maxCommandWidth) {
      // Fallback in compress1LineMode9 (LAB_0020bff0): single m9replace of entire line
      final fallback = BytesBuilder(copy: false)..addByte(0x01);
      _appendMode9Replace(fallback, currentLine, 0, 0, len);
      return fallback.takeBytes();
    }

    final out = Uint8List(1 + cmdBytes.length);
    out[0] = cmdCount & 0xFF;
    out.setRange(1, out.length, cmdBytes);
    return out;
  }

  /// Exact port of `Mode9::m9replace` (`0x0020ba40`).
  static void _appendMode9Replace(
    BytesBuilder out,
    List<int> line,
    int dataStart,
    int offset,
    int length,
  ) {
    int offRem = offset;
    final bool hasExtOff = offRem > 14;
    final int offBits = hasExtOff ? 0x78 : ((offRem & 0x0F) << 3);
    if (hasExtOff) {
      offRem -= 15;
    }

    int lenRem = length - 1;
    final bool hasExtLen = lenRem >= 7;
    final int lenBits = hasExtLen ? 0x07 : (lenRem & 0x07);
    if (hasExtLen) {
      lenRem = length - 8;
    }

    out.addByte((offBits | lenBits) & 0xFF);
    if (hasExtOff) {
      while (offRem > 0xFE) {
        out.addByte(0xFF);
        offRem -= 0xFF;
      }
      out.addByte(offRem & 0xFF);
    }
    if (hasExtLen) {
      while (lenRem > 0xFE) {
        out.addByte(0xFF);
        lenRem -= 0xFF;
      }
      out.addByte(lenRem & 0xFF);
    }
    for (int k = 0; k < length; k++) {
      out.addByte(line[dataStart + k] & 0xFF);
    }
  }

  /// Exact port of `Mode9::repeatMode9` (`0x0020bb40`).
  static void _appendMode9Repeat(
    BytesBuilder out,
    int offset,
    int count,
    int byteVal,
  ) {
    int offRem = offset;
    final bool hasExtOff = offRem > 2;
    final int offBits = hasExtOff ? 0xE0 : (0x80 | ((offRem & 0x03) << 5));
    if (hasExtOff) {
      offRem -= 3;
    }

    int countRem = count - 2;
    final bool hasExtCount = countRem >= 0x1F;
    final int countBits = hasExtCount ? 0x1F : (countRem & 0x1F);
    if (hasExtCount) {
      countRem = count - 0x21;
    }

    out.addByte((offBits | countBits) & 0xFF);
    if (hasExtOff) {
      while (offRem > 0xFE) {
        out.addByte(0xFF);
        offRem -= 0xFF;
      }
      out.addByte(offRem & 0xFF);
    }
    if (hasExtCount) {
      while (countRem > 0xFE) {
        out.addByte(0xFF);
        countRem -= 0xFF;
      }
      out.addByte(countRem & 0xFF);
    }
    out.addByte(byteVal & 0xFF);
  }

  static bool _isAllZeroes(List<int> bytes) {
    for (int i = 0; i < bytes.length; i++) {
      if ((bytes[i] & 0xFF) != 0) return false;
    }
    return true;
  }

  /// Reverses byte order and bit order across the line (`RasterData::createTiffData`, `0x001f5e00`).
  static Uint8List _reverseLineBitsAndBytes(List<int> lineBytes) {
    final len = lineBytes.length;
    final out = Uint8List(len);
    for (int i = 0; i < len; i++) {
      out[len - 1 - i] = reverseByte(lineBytes[i]);
    }
    return out;
  }
}

