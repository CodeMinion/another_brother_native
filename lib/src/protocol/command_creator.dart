import 'dart:typed_data';

/// Static & Dynamic Brother ESC/P, ESC/P Raster, and Wireless Setup Command Creator.
///
/// Replaces `bpes::CommandCreator` (`batch_058_bpes_commandprotocol.md`) and `.data`
/// static command sequences (`0x003bc018`–`0x003bc070`).
class CommandCreator {
  const CommandCreator._();

  // ===========================================================================
  // Static .data Command Byte Sequences (0x003bc018 - 0x003bc070)
  // ===========================================================================

  /// `setDefaultModeCommand` (`0x003bc018`): `ESC i a 0xFF`
  static final Uint8List setDefaultModeCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x61, 0xFF]);

  /// `setRasterModeCommand` (`0x003bc01c`): `ESC i a 0x01`
  static final Uint8List setRasterModeCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x61, 0x01]);

  /// `setRasterModePJCommand` (`0x003bc020`): `ESC i a 0x00`
  static final Uint8List setRasterModePJCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x61, 0x00]);

  /// `getBatteryTypePJCommand` (`0x003bc024`): `ESC ~ e P 0x05 0x00`
  static final Uint8List getBatteryTypePJCommand =
      Uint8List.fromList(const [0x1B, 0x7E, 0x65, 0x50, 0x05, 0x00]);

  /// `getBatteryPowerPJCommand` (`0x003bc02a`): `ESC ~ e P 0x04 0x04`
  static final Uint8List getBatteryPowerPJCommand =
      Uint8List.fromList(const [0x1B, 0x7E, 0x65, 0x50, 0x04, 0x04]);

  /// `getBatteryPowerMW260Command` (`0x003bc030`): `0x55 0x0E 0x05 0x00`
  static final Uint8List getBatteryPowerMW260Command =
      Uint8List.fromList(const [0x55, 0x0E, 0x05, 0x00]);

  /// `getBatteryPowerMW170Command` (`0x003bc034`): `0x55 0x0E 0x04 0xFF`
  static final Uint8List getBatteryPowerMW170Command =
      Uint8List.fromList(const [0x55, 0x0E, 0x04, 0xFF]);

  /// `getBatteryPowerCommand` (`0x003bc038`): `0x55 0x0E 0x04 0x01`
  static final Uint8List getBatteryPowerCommand =
      Uint8List.fromList(const [0x55, 0x0E, 0x04, 0x01]);

  /// `CWSConnect::byES_SaveCommand` (`0x003bc040`): `ESC ~ S`
  static final Uint8List saveWirelessCommand =
      Uint8List.fromList(const [0x1B, 0x7E, 0x53]);

  /// `CWSConnect::byES_SendCommands` (`0x003bc050`, 16 bytes)
  static final Uint8List wirelessSendCommandsHeader = Uint8List.fromList(const [
    0x1B, 0x69, 0x55, 0x4F, 0x10, 0xFF, 0xFF, 0x00,
    0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00,
  ]);

  /// `CWSConnect::byES_SetWirelessOnBoot` (`0x003bc060`, 8 bytes)
  static final Uint8List setWirelessOnBootCommand = Uint8List.fromList(const [
    0x1B, 0x69, 0x58, 0x4B, 0x32, 0x00, 0x00, 0xFF,
  ]);

  /// `CWSConnect::byES_GetWirelessOnBoot` (`0x003bc068`, 7 bytes)
  static final Uint8List getWirelessOnBootCommand = Uint8List.fromList(const [
    0x1B, 0x69, 0x58, 0x4B, 0x31, 0x00, 0x00,
  ]);

  /// `ESC @` (`0x1B 0x40`): Software Reset / Initialize printer engine.
  static final Uint8List initCommand = Uint8List.fromList(const [0x1B, 0x40]);

  /// `ESC i S` (`0x1B 0x69 0x53`): Status Request (triggers 32-byte response packet).
  static final Uint8List requestStatusCommand =
      Uint8List.fromList(const [0x1B, 0x69, 0x53]);

  /// `ESC q` (`0x1B 0x71`): Hardware error clear / cancel recovery.
  static final Uint8List clearErrorCommand =
      Uint8List.fromList(const [0x1B, 0x71]);

  /// `0x0C` (`FF`): Form Feed (print intermediate page in multi-page job).
  static final Uint8List formFeedCommand = Uint8List.fromList(const [0x0C]);

  /// `0x1A` (`SUB` / `Ctrl-Z`): Final Print & Eject page delimiter.
  static final Uint8List finalPrintCommand = Uint8List.fromList(const [0x1A]);

  /// `ESC ^ @` (`0x1B 0x5E 0x40`): Mode 9 Initialization (`RasterData::setInitCommandMode9` at `0x001f9b70`).
  static final Uint8List initMode9Command =
      Uint8List.fromList(const [0x1B, 0x5E, 0x40]);

  /// `ESC ~ \f` (`0x1B 0x7E 0x0C`): PocketJet (non-Mode 9) Form Feed & Eject Page (`PJRasterData::makeRasterDataTiff` at `0x001dc0b0`).
  static final Uint8List pjFormFeedCommand =
      Uint8List.fromList(const [0x1B, 0x7E, 0x0C]);

  /// `ESC ^ \f` (`0x1B 0x5E 0x0C`): Mode 9 Form Feed & Eject Page (`RasterPrint::createRasterData` at `0x00205690`).
  static final Uint8List mode9FormFeedCommand =
      Uint8List.fromList(const [0x1B, 0x5E, 0x0C]);

  /// PocketJet 11-level density lookup table (`PJRasterData::setDensity` at `0x001df220`).
  static const List<int> pjDensityTable = <int>[
    0x00,
    0x18,
    0x30,
    0x48,
    0x60,
    0x78,
    0x90,
    0xA8,
    0xC0,
    0xD8,
    0xFF,
  ];

  // ===========================================================================
  // Dynamic Parameterized ESC/P Raster Commands
  // ===========================================================================

  /// Generates a buffer clearing preamble of [length] zero bytes (typically 64 to 200 bytes)
  /// used to flush any partial command state before `ESC @`.
  static Uint8List createInvalidatePreamble({int length = 64}) =>
      Uint8List(length);

  /// `ESC i a [mode]`: Command Mode Switch (`0x00` = PJ Raster, `0x01` = Raster, `0xFF` = ESC/P).
  static Uint8List createSwitchModeCommand(int mode) =>
      Uint8List.fromList([0x1B, 0x69, 0x61, mode & 0xFF]);

  /// `ESC i ! [mode]`: Automatic status notification mode (`0x00` = Notify on, `0x01` = Notify off)
  /// (`RasterData::setChangeStatusMode` at `0x001f9960`).
  static Uint8List createChangeStatusModeCommand({bool notify = true}) =>
      Uint8List.fromList([0x1B, 0x69, 0x21, notify ? 0x00 : 0x01]);

  /// `ESC i z [10 bytes]` (`RasterData::setPrintInformation` at `0x001fb200`):
  /// Configures media type, media width (mm), media length (mm), total raster lines (32-bit LE),
  /// starting page flag (`0` = first page, `1` = subsequent page), and energy/recovery byte.
  ///
  /// Valid flag bits in byte 0 (`validFlags`):
  /// - `0x02`: Media type valid (`PI_KIND`)
  /// - `0x04`: Media width valid (`PI_WIDTH`)
  /// - `0x08`: Media length valid (`PI_LEN`, set for die-cut labels or when `validFlags` is omitted)
  /// - `0x40`: Quality priority (`PI_QUALITY`)
  /// - `0x80`: Printer recovery always on (`PI_RECOVER`)
  static Uint8List createPrintInfoCommand({
    int? validFlags,
    required int mediaType,
    required int mediaWidthMm,
    required int mediaLengthMm,
    required int rasterLineCount,
    int pageType = 0, // 0 = Starting page, 1 = Subsequent page, 2 = Final
    int errorRecovery = 0,
    bool qualityPriority = true,
  }) {
    final computedFlags = validFlags ??
        (0x80 |
            (qualityPriority ? 0x40 : 0x00) |
            0x04 |
            0x02 |
            (mediaLengthMm > 0 ? 0x08 : 0x00));
    final out = Uint8List(13);
    final bd = ByteData.sublistView(out);
    out[0] = 0x1B; // ESC
    out[1] = 0x69; // 'i'
    out[2] = 0x7A; // 'z'
    out[3] = computedFlags & 0xFF;
    out[4] = mediaType & 0xFF;
    out[5] = mediaWidthMm & 0xFF;
    out[6] = mediaLengthMm & 0xFF;
    bd.setUint32(7, rasterLineCount, Endian.little);
    out[11] = pageType & 0xFF;
    out[12] = errorRecovery & 0xFF;
    return out;
  }

  /// `ESC i M [flags]`: Auto-cut mode setting (`bit 6` = `0x40` enables auto-cut).
  static Uint8List createAutoCutCommand({required bool autoCut}) =>
      Uint8List.fromList([0x1B, 0x69, 0x4D, autoCut ? 0x40 : 0x00]);

  /// `ESC i A [interval]`: Auto-cut page interval (`1..255`).
  static Uint8List createCutIntervalCommand(int pageInterval) =>
      Uint8List.fromList([0x1B, 0x69, 0x41, pageInterval.clamp(1, 255)]);

  /// `ESC i K [flags]`: Expanded mode settings:
  /// - `bit 0` (`0x01`): Two-color printing (Black/Red)
  /// - `bit 2` (`0x04`): Half-cut
  /// - `bit 3` (`0x08`): No chain printing (cut at end)
  /// - `bit 4` (`0x10`): Special tape (no cut)
  /// - `bit 6` (`0x40`): High resolution (300x600 DPI)
  /// - `bit 7` (`0x80`): Do not clear buffer when printing
  static Uint8List createAdvancedCutCommand({
    bool twoColor = false,
    bool halfCut = false,
    bool cutAtEnd = true,
    bool specialTape = false,
    bool highResolution = false,
    bool preserveBuffer = false,
  }) {
    int flags = 0;
    if (twoColor) flags |= 0x01;
    if (halfCut) flags |= 0x04;
    if (cutAtEnd) flags |= 0x08;
    if (specialTape) flags |= 0x10;
    if (highResolution) flags |= 0x40;
    if (preserveBuffer) flags |= 0x80;
    return Uint8List.fromList([0x1B, 0x69, 0x4B, flags]);
  }

  /// `ESC i d [margin_lo] [margin_hi]`: Margin feed command in dots (16-bit Little-Endian).
  static Uint8List createMarginFeedCommand(int marginDots) {
    final m = marginDots.clamp(0, 0xFFFF);
    return Uint8List.fromList([
      0x1B,
      0x69,
      0x64,
      m & 0xFF,
      (m >> 8) & 0xFF,
    ]);
  }

  /// `M [mode]`: Compression mode selection (`0x00` = Uncompressed, `0x02` = TIFF PackBits).
  static Uint8List createCompressionModeCommand({required bool packBits}) =>
      Uint8List.fromList([0x4D, packBits ? 0x02 : 0x00]);

  // ===========================================================================
  // PocketJet (PJ-600 / PJ-700 / PJ-800 Series) ESC ~ Commands (`PJRasterData`)
  // ===========================================================================

  /// `ESC ~ e D [mode]`: PocketJet duplex mode (`0x00` = Off, `0x01` = On)
  /// (`PJRasterData::setDuplexMode` at `0x001dd020`).
  static Uint8List createPjDuplexModeCommand({bool duplex = false}) =>
      Uint8List.fromList([0x1B, 0x7E, 0x65, 0x44, duplex ? 0x01 : 0x00]);

  /// `ESC ~ d [val] 0x00`: PocketJet print density setting (`density` in `0..10`)
  /// (`PJRasterData::setDensity` at `0x001df220`).
  static Uint8List createPjDensityCommand(int density) {
    if (density < 0 || density > 10) return Uint8List(0);
    return Uint8List.fromList([
      0x1B,
      0x7E,
      0x64,
      pjDensityTable[density],
      0x00,
    ]);
  }

  /// `ESC ~ p [mode] 0x00`: PocketJet 2-ply carbon paper mode (`0x00` = Normal, `0x01` = 2-ply)
  /// (`PJRasterData::set2plyMode` at `0x001dce60`).
  static Uint8List createPj2PlyModeCommand({bool twoPly = false}) =>
      Uint8List.fromList([0x1B, 0x7E, 0x70, twoPly ? 0x01 : 0x00, 0x00]);

  /// `ESC ~ f [feedByte]`: PocketJet paper feed mode (`PJRasterData::setFeed` at `0x001dccb0`):
  /// - `0x00`: No feed / Free roll (`PJ_FEED_MODE_FREE` = 1)
  /// - `0x01`: Fixed page (`PJ_FEED_MODE_FIXEDPAGE` = 2)
  /// - `0x02`: End of page / Cut-sheet (`PJ_FEED_MODE_ENDPAGE` = 3)
  /// - `0x03`: End of page unlimited / Perforated roll (`PJ_FEED_MODE_ENDPAGEUNLIMITED` = 4)
  static Uint8List createPjFeedModeCommand(int feedByte) =>
      Uint8List.fromList([0x1B, 0x7E, 0x66, feedByte & 0xFF]);

  /// `ESC ~ - [mode]`: PocketJet dash-line print between pages (`0x00` = Off, `0x01` = On)
  /// (`PJRasterData::setDashLine` at `0x001dcb40`).
  static Uint8List createPjDashLineCommand({bool dashLine = false}) =>
      Uint8List.fromList([0x1B, 0x7E, 0x2D, dashLine ? 0x01 : 0x00]);

  /// `ESC ~ e V 0x01 [speed]`: PocketJet print speed (`speed` in `0..5`, default `2`)
  /// (`PJRasterData::setSpped` at `0x001df410`).
  static Uint8List createPjSpeedCommand(int speed) {
    if (speed < 0 || speed > 5) return Uint8List(0);
    return Uint8List.fromList([0x1B, 0x7E, 0x65, 0x56, 0x01, speed & 0xFF]);
  }

  /// `ESC ~ e R 0x01 [caseByte]`: PocketJet roll printer case setting
  /// (`PJRasterData::setPrinterCase` at `0x001dd1e0`):
  /// - `1` (`PJ_ROLLCASE_OFF`) -> `0x00`
  /// - `2` (`PJ_ROLLCASE_ON`) -> `0x01`
  /// - `3` (`PJ_ROLLCASE_WITHOUT_ANTICURL`) -> `0x02`
  /// - `4` (`PJ_ROLLCASE_SHORT_FEED`) -> `0x03`
  static Uint8List createPjRollPrinterCaseCommand(int caseSetting) {
    if (caseSetting < 1 || caseSetting > 4) return Uint8List(0);
    return Uint8List.fromList([
      0x1B,
      0x7E,
      0x65,
      0x52,
      0x01,
      (caseSetting - 1) & 0xFF,
    ]);
  }

  /// `ESC ~ h [word_lo] [word_hi]`: PocketJet fixed paper form factor
  /// (`PJRasterData::setPaper` at `0x001dee60`):
  /// - 300 DPI: A4 = `0x0CE4` (`3300`), Letter = `0x0C80` (`3200`), Legal = `0x1004` (`4100`)
  /// - 200 DPI: A4 = `0x0898` (`2200`), Letter = `0x0855` (`2133`), Legal = `0x0AAD` (`2733`)
  static Uint8List createPjPaperCommand(int paperTypeWord) =>
      Uint8List.fromList([
        0x1B,
        0x7E,
        0x68,
        paperTypeWord & 0xFF,
        (paperTypeWord >> 8) & 0xFF,
      ]);

  /// `ESC ~ w [word_lo] [word_hi] [bytes_lo] [bytes_hi]`: PocketJet variable/A5/Custom paper width
  /// (`PJRasterData::setPaperWidth` at `0x001deff0`).
  static Uint8List createPjPaperWidthCommand(
    int paperTypeWord,
    int widthBytes,
  ) =>
      Uint8List.fromList([
        0x1B,
        0x7E,
        0x77,
        paperTypeWord & 0xFF,
        (paperTypeWord >> 8) & 0xFF,
        widthBytes & 0xFF,
        (widthBytes >> 8) & 0xFF,
      ]);

  /// `ESC ~ l [len_lo] [len_hi]`: PocketJet paper/page length in dots
  /// (`PJRasterData::setPaperLength` at `0x001dddc0`).
  static Uint8List createPjPaperLengthCommand(int lengthDots) {
    final len = lengthDots.clamp(0, 0xFFFF);
    return Uint8List.fromList([
      0x1B,
      0x7E,
      0x6C,
      len & 0xFF,
      (len >> 8) & 0xFF,
    ]);
  }

  /// `ESC ~ J [lines]` / `ESC ~ \n`: PocketJet vertical dot-line feed
  /// (`PJRasterData::linefeed` at `0x001dbe20`).
  ///
  /// Matches `PJRasterData::linefeed`:
  /// - Emits `ESC ~ J 0xFF` chunks while `lines > 255`.
  /// - If remaining `lines == 1`, emits `ESC ~ \n` (`[0x1B, 0x7E, 0x0A]`).
  /// - Otherwise emits `ESC ~ J [lines]` (`[0x1B, 0x7E, 0x4A, lines]`).
  static Uint8List createPjLineFeedCommand(int lines) {
    final out = BytesBuilder(copy: false);
    int rem = lines < 0 ? 0 : lines;
    while (rem > 0xFF) {
      out.add(const [0x1B, 0x7E, 0x4A, 0xFF]);
      rem -= 0xFF;
    }
    if (rem == 1) {
      out.add(const [0x1B, 0x7E, 0x0A]);
    } else {
      out.add([0x1B, 0x7E, 0x4A, rem & 0xFF]);
    }
    return out.takeBytes();
  }

  /// `ESC ~ $ [offset_lo] [offset_hi]`: PocketJet horizontal dot offset before `ESC ~ *`
  /// (`RasterData::stripNullData` at `0x001f3dc0`).
  static Uint8List createPjHorizontalOffsetCommand(int dotOffset) {
    final off = dotOffset.clamp(0, 0xFFFF);
    return Uint8List.fromList([
      0x1B,
      0x7E,
      0x24,
      off & 0xFF,
      (off >> 8) & 0xFF,
    ]);
  }

  /// Builds the complete PocketJet start-page setup sequence
  /// (`PJRasterData::createStartPageCommand` at `0x001deb00` +
  /// `PJRasterData::setControlCodeBeforePageCommand` at `0x001df610`).
  ///
  /// Sequence:
  /// `ESC ~ d` -> `ESC ~ p` -> `ESC ~ f` -> `ESC ~ -` -> `[ESC ~ e V]` -> `[ESC ~ e R]`
  /// -> `ESC ~ h` (A4/Letter/Legal) or `ESC ~ w` (A5/A5_LANDSCAPE/CUSTOM) -> `ESC ~ l`.
  static Uint8List createPjStartPageCommand({
    required int enumId,
    required int resolutionDpi,
    required int printableWidthDots,
    required int marginRightDots,
    required int paperLengthDots,
    required bool isRoll,
    int density = 5,
    bool twoPly = false,
    int? feedModeByte,
    bool dashLine = false,
    bool supportsSpeed = true,
    int speed = 2,
    bool supportsRollCase = true,
    int rollPrinterCase = 1,
  }) {
    final out = BytesBuilder(copy: false);
    // 1. Density: ESC ~ d [val] 0x00
    out.add(createPjDensityCommand(density));
    // 2. 2-ply mode: ESC ~ p [0/1] 0x00
    out.add(createPj2PlyModeCommand(twoPly: twoPly));
    // 3. Feed mode: ESC ~ f [feedByte] (default 0x02 ENDPAGE for cut-sheet, 0x01 FIXEDPAGE for roll)
    final effectiveFeedByte = feedModeByte ?? (isRoll ? 0x01 : 0x02);
    out.add(createPjFeedModeCommand(effectiveFeedByte));
    // 4. Dash line: ESC ~ - [0/1]
    out.add(createPjDashLineCommand(dashLine: dashLine));
    // 5. Speed (PJ-700/800 series): ESC ~ e V 0x01 [speed]
    if (supportsSpeed) {
      out.add(createPjSpeedCommand(speed));
    }
    // 6. Roll printer case (PJ-700/800 series): ESC ~ e R 0x01 [caseByte]
    if (supportsRollCase) {
      out.add(createPjRollPrinterCaseCommand(rollPrinterCase));
    }
    // 7. Paper form factor: ESC ~ h (enumId 1=A4, 4=LETTER, 5=LEGAL) or ESC ~ w (enumId 2=A5, 3=A5_LANDSCAPE, 254=CUSTOM)
    final is300 = resolutionDpi >= 300;
    if (enumId == 1 || enumId == 4 || enumId == 5) {
      final int paperWord;
      if (enumId == 1) {
        paperWord = is300 ? 0x0CE4 : 0x0898; // A4
      } else if (enumId == 4) {
        paperWord = is300 ? 0x0C80 : 0x0855; // LETTER
      } else {
        paperWord = is300 ? 0x1004 : 0x0AAD; // LEGAL
      }
      out.add(createPjPaperCommand(paperWord));
    } else {
      final paperWord = is300 ? 0x1004 : 0x0855;
      final totalDots = marginRightDots + printableWidthDots;
      final widthBytes = (totalDots + 7) >> 3;
      out.add(createPjPaperWidthCommand(paperWord, widthBytes));
    }
    // 8. Paper length: ESC ~ l [len_lo] [len_hi]
    out.add(createPjPaperLengthCommand(paperLengthDots));
    return out.takeBytes();
  }
}

