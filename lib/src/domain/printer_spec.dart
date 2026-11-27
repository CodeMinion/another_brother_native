import 'dart:convert';
import '../core/model_registry.dart';
import '../ports/printer_discovery.dart';

/// Hardware Capability Descriptor (`PrinterSpec`, 168-byte struct at `0x001e1000`).
///
/// Replaces:
/// - `getPrinterSpec` (`0x001a85d0` / `0x001ab3a0`)
/// - `getPrintSpecStaticSpecV4JNI` (`0x001a0d60` -> `bpes::PrinterSpec::getStaticSpec`)
/// - `getPaperList` (`0x001a8880` / `0x001aaf40`)
/// - `getLabelParamJNI` (`0x001a73e0` / `0x001ab1a0`)
class PrinterSpec {
  final int modelId;
  final String modelName;
  final PrinterSeries series;
  final List<PrinterPortType> supportedPorts;
  final int resolutionX;
  final int resolutionY;
  final int printHeadPins;
  final int maxPrintWidthDots;
  final bool autoCutSupported;
  final bool halfCutSupported;
  final bool chainPrintSupported;
  final bool twoColorSupported;
  final bool mode9Supported;
  final bool customPaperSupported;
  final int defaultFeedMarginDots;

  /// Graphic raster line command type (`*(int *)(this + 0x2c8)` in `libcreatedata.so`):
  /// - `1`: `'g'` (`0x67`, `[0x67, len_hi, len_lo, ...data]`) used by QL and RJ series.
  /// - `2`: `'G'` (`0x47`, `[0x47, len_lo, len_hi, ...data]`) used by PT/PJ/TD series.
  final int graphicCommandType;

  /// Number of `0x00` preamble flush bytes (`*(ushort *)(this + 0x2c6)` in `libcreatedata.so`),
  /// e.g. `350` on QL-1100/1110NWB/1115NWB and RJ series, and `200` on standard QL/PT models.
  final int initZeroBytes;

  /// Whether `ESC i ! 0x00` automatic status notification mode is supported (`this[0x3bc]`).
  final bool changeStatusModeSupported;

  /// Whether TIFF PackBits (`M 0x02`) compression is supported (`*(int *)(this + 0x3b8) == 2`).
  /// False on QL and RJ series (`compressMode == 1`), which use uncompressed (`M 0x00`) or Mode 9.
  final bool tiffPackBitsSupported;

  /// Whether `ESC i K` advanced cut/mode command is supported (`*(uint *)(this + 0x2d8) != 0`).
  /// False on RJ and PJ series where `advancedModeMask` is `0`.
  final bool advancedCutSupported;

  /// C++ `PrinterSpec` paper kind bitmask (`*(uint *)(this + 0xf0)` parsed by
  /// `PrinterSpecBuilder::parsePaperKind` at `0x001dfaf0` from tag `0x0c` in
  /// `PrinterSpecBuilder::getPrinterSpec` at `0x001e13c0`), used by
  /// `PaperBuilder::createPaperList` (`0x001dba70`) to build the exact paper list.
  final int paperKindFlags;

  const PrinterSpec({
    required this.modelId,
    required this.modelName,
    required this.series,
    required this.supportedPorts,
    required this.resolutionX,
    required this.resolutionY,
    required this.printHeadPins,
    required this.maxPrintWidthDots,
    required this.autoCutSupported,
    required this.halfCutSupported,
    required this.chainPrintSupported,
    required this.twoColorSupported,
    required this.mode9Supported,
    required this.customPaperSupported,
    this.defaultFeedMarginDots = 35,
    this.graphicCommandType = 2,
    this.initZeroBytes = 100,
    this.changeStatusModeSupported = true,
    this.tiffPackBitsSupported = true,
    this.advancedCutSupported = true,
    this.paperKindFlags = 0,
  });

  /// Resolves static hardware specifications for C++ `enum Model` [modelId] (`0..85`).
  factory PrinterSpec.forModel(int modelId) {
    final info = ModelRegistry.byId(modelId);
    return PrinterSpec._fromModelInfo(info);
  }

  /// Resolves static hardware specifications by `PrinterSpecBuilder::getPrinterSpec`
  /// native C++ `enum Model` ID (`param_3 = 0..84` at `0x001e13c0`).
  factory PrinterSpec.forSpecModelId(int specModelId) {
    final info = ModelRegistry.bySpecModelId(specModelId);
    return PrinterSpec._fromModelInfo(info);
  }

  /// Resolves static hardware specifications by commercial model name (e.g. `'TD-2135NWB'`).
  factory PrinterSpec.forModelName(String modelName) {
    final info = ModelRegistry.findByName(modelName) ??
        ModelRegistry.byId(ModelRegistry.fallbackModelId);
    return PrinterSpec._fromModelInfo(info);
  }

  /// Decodes the C++ `PrinterSpec` port bitmask (`*(byte *)(this + 0x2b8)` in `getPrinterSpec`
  /// at `0x001e13c0`, where bit 0 = USB `0x1`, bit 1 = Bluetooth Classic `0x2`,
  /// bit 2 = TCP/Network `0x4`, bit 3 = BLE `0x8`).
  static List<PrinterPortType> _portsFromMask(int mask) => <PrinterPortType>[
        if ((mask & 0x1) != 0) PrinterPortType.usb,
        if ((mask & 0x4) != 0) PrinterPortType.tcp,
        if ((mask & 0x2) != 0) PrinterPortType.bluetoothClassic,
        if ((mask & 0x8) != 0) PrinterPortType.ble,
      ];

  /// Exact per-model port bitmask (`local_b8[0x18]`) from `PrinterSpecBuilder::getPrinterSpec` (`0x001e13c0`).
  static int _portMaskForModel(PrinterModelInfo info) {
    switch (info.specModelId) {
      case 0: // MW-140BT
      case 1: // MW-145BT
      case 2: // MW-260
      case 34: // MW-145MFi
      case 35: // MW-260MFi
      case 66: // MW-170
      case 67: // MW-270
        return 0x3; // USB + BT
      case 3: // PJ-522
      case 4: // PJ-523
      case 5: // PJ-520
      case 9: // PJ-622
      case 10: // PJ-623
      case 20: // TD-2020
      case 30: // PJ-722
      case 31: // PJ-723
      case 51: // QL-800
      case 54: // QL-1100
      case 58: // PT-E500
      case 61: // TD-4410D
      case 63: // TD-4510D
      case 72: // PT-D410
      case 75: // PJ-822
      case 76: // PJ-823
      case 80: // TD-2030A
        return 0x1; // USB
      case 6: // PJ-560
      case 7: // PJ-562
      case 8: // PJ-563
      case 11: // PJ-662
      case 12: // PJ-663
      case 13: // RJ-4030
      case 26: // TD-4000
      case 27: // PJ-762
      case 28: // PJ-763
      case 41: // RJ-4030Ai
      case 45: // RJ-2030
      case 57: // PT-P710BT
      case 68: // PT-P910BT
      case 69: // PT-P715eBT
      case 73: // PT-D460BT
      case 74: // PT-D610BT
        return 0x3; // USB + BT
      case 14: // RJ-4040
      case 17: // QL-580N
      case 18: // QL-710W
      case 19: // QL-720NW
      case 23: // PT-E550W
      case 24: // PT-P750W
      case 29: // PJ-773
      case 33: // PJ-673
      case 37: // PT-E850TKW
      case 38: // PT-D800W
      case 39: // PT-P900W
      case 40: // PT-P950NW
      case 42: // PT-E800W
      case 47: // RJ-2140
      case 52: // QL-810W
      case 62: // TD-4420DN
      case 64: // TD-4520DN
        return 0x5; // USB + TCP
      case 15: // RJ-3150
      case 16: // RJ-3050
      case 21: // TD-2120N
      case 22: // TD-2130N
      case 25: // TD-4100N
      case 46: // RJ-2050
      case 48: // RJ-2150
      case 49: // RJ-3050Ai
      case 50: // RJ-3150Ai
      case 53: // QL-820NWB
      case 55: // QL-1110NWB
      case 56: // QL-1115NWB
      case 81: // TD-2125N
      case 83: // TD-2135N
        return 0x7; // USB + BT + TCP
      case 32: // PJ-763MFi
        return 0x9; // USB + BLE (or MFi BT)
      case 36: // PT-P300BT
        return 0x2; // BT only
      case 59: // RJ-4230B
      case 70: // RJ-3230B
      case 77: // PJ-862
      case 78: // PJ-863
        return 0xB; // USB + BT + BLE
      case 60: // RJ-4250WB
      case 65: // TD-4550DNWB
      case 71: // RJ-3250WB
      case 79: // PJ-883
      case 82: // TD-2125NWB
      case 84: // TD-2135NWB
        return 0xF; // USB + BT + TCP + BLE
      default:
        return 0xF;
    }
  }

  /// Exact per-model C++ `paperKind` bitmask (`*(uint *)(this + 0xf0)`, tag `0x0c` in
  /// `PrinterSpecBuilder::getPrinterSpec` at `0x001e13c0` parsed by `parsePaperKind` at `0x001dfaf0`).
  static int _paperKindFlagsForModel(PrinterModelInfo info) {
    switch (info.specModelId) {
      case 0: // MW-140BT
      case 1: // MW-145BT
      case 34: // MW-145MFi
      case 66: // MW-170
        return 0x00000001; // createA7PaperList
      case 2: // MW-260
      case 35: // MW-260MFi
      case 67: // MW-270
        return 0x00000002; // createA6PPaperList
      case 3: // PJ-522
      case 4: // PJ-523
      case 5: // PJ-520
      case 6: // PJ-560
      case 7: // PJ-562
      case 8: // PJ-563
      case 9: // PJ-622
      case 10: // PJ-623
      case 11: // PJ-662
      case 12: // PJ-663
      case 27: // PJ-762
      case 28: // PJ-763
      case 29: // PJ-773
      case 30: // PJ-722
      case 31: // PJ-723
      case 32: // PJ-763MFi
      case 33: // PJ-673
      case 75: // PJ-822
      case 76: // PJ-823
      case 77: // PJ-862
      case 78: // PJ-863
      case 79: // PJ-883
        return 0x00000004; // createPJPaperList / Roll / PerforatedRoll
      case 17: // QL-580N
      case 18: // QL-710W
      case 19: // QL-720NW
      case 51: // QL-800
      case 52: // QL-810W
      case 53: // QL-820NWB
        return 0x00000010; // createQLPaperList + createQL2ColorPaperList
      case 54: // QL-1100
      case 55: // QL-1110NWB
      case 56: // QL-1115NWB
        return 0x00000400; // createQL1000PaperList
      case 23: // PT-E550W
      case 24: // PT-P750W
        return 0x00010020; // createPTPaperList + createPTHS3PaperList
      case 36: // PT-P300BT
        return 0x00000040; // createPT3PaperList
      case 37: // PT-E850TKW
      case 38: // PT-D800W
      case 39: // PT-P900W
      case 40: // PT-P950NW
      case 42: // PT-E800W
        return 0x00020380; // createPT36PaperList + createTubePaperList + createFLePaperList + createPT36HS3PaperList
      case 57: // PT-P710BT
      case 58: // PT-E500
      case 69: // PT-P715eBT
        return 0x00000020; // createPTPaperList
      case 68: // PT-P910BT
        return 0x00000800; // createPTCUBE3PaperList
      case 72: // PT-D410
        return 0x00001000; // createPT18PaperList
      case 73: // PT-D460BT
        return 0x00009000; // createPT18PaperList + removePT3_5mmFromPaperList (0x8000)
      case 74: // PT-D610BT
        return 0x00008020; // createPTPaperList + removePT3_5mmFromPaperList (0x8000)
      default:
        // All RJ-* and TD-* models have tag 0x0c = 0x00000000 in getPrinterSpec
        return 0x00000000;
    }
  }

  factory PrinterSpec._fromModelInfo(PrinterModelInfo info) {
    final ports = _portsFromMask(_portMaskForModel(info));
    final paperKindFlags = _paperKindFlagsForModel(info);
    switch (info.series) {
      case PrinterSeries.ql:
        final isWide = info.name.contains('1050') ||
            info.name.contains('1060') ||
            info.name.contains('1100') ||
            info.name.contains('1110') ||
            info.name.contains('1115');
        final isTwoColor = info.name.contains('800') ||
            info.name.contains('810') ||
            info.name.contains('820');
        final pins = isWide ? 1296 : 720;
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: 300,
          resolutionY: 300,
          printHeadPins: pins,
          maxPrintWidthDots: pins,
          autoCutSupported: true,
          halfCutSupported: false,
          chainPrintSupported: true,
          twoColorSupported: isTwoColor,
          mode9Supported: false,
          customPaperSupported: true,
          defaultFeedMarginDots: 35,
          graphicCommandType: 1, // QL series uses 'g' (0x67)
          initZeroBytes: isWide ? 350 : 200,
          changeStatusModeSupported: true,
          tiffPackBitsSupported: false,
          advancedCutSupported: true,
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.pt:
        final isHighRes = info.name.contains('900') ||
            info.name.contains('910') ||
            info.name.contains('950') ||
            info.name.contains('9700') ||
            info.name.contains('9800') ||
            info.name.contains('E800') ||
            info.name.contains('E850') ||
            info.name.contains('D800');
        final dpi = isHighRes ? 360 : 180;
        final pins = isHighRes ? 560 : 128;
        final maxPrintWidth = isHighRes ? 454 : 128;
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: dpi,
          resolutionY: dpi,
          printHeadPins: pins,
          maxPrintWidthDots: maxPrintWidth,
          autoCutSupported: true,
          halfCutSupported: true,
          chainPrintSupported: true,
          twoColorSupported: false,
          mode9Supported: false,
          customPaperSupported: false,
          defaultFeedMarginDots: 14,
          initZeroBytes: 200,
          tiffPackBitsSupported: true,
          advancedCutSupported: true,
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.pj:
        final is300Dpi = info.name.contains('3') ||
            info.name.contains('520') ||
            info.name.contains('560') ||
            info.name.contains('883');
        final dpi = is300Dpi ? 300 : 200;
        final pins = is300Dpi ? 2464 : 1632; // 0x09A0 (300 DPI) or 0x0660 (200 DPI) in getPrinterSpec
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: dpi,
          resolutionY: dpi,
          printHeadPins: pins,
          maxPrintWidthDots: pins,
          autoCutSupported: false,
          halfCutSupported: false,
          chainPrintSupported: false,
          twoColorSupported: false,
          mode9Supported: true,
          customPaperSupported: true,
          defaultFeedMarginDots: 0,
          graphicCommandType: 4, // PJ series uses PJRasterData (local_b8[0x24] = 4)
          initZeroBytes: 700, // 0x02BC zero bytes (local_b8[0x22..0x23] = 0x02BC)
          changeStatusModeSupported: false,
          tiffPackBitsSupported: true,
          advancedCutSupported: false,
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.rj:
        final pins = info.name.contains('4')
            ? 832
            : (info.name.contains('3') ? 576 : 432);
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: 203, // All RJ models are 203x203 DPI (0xCB) in getPrinterSpec
          resolutionY: 203,
          printHeadPins: pins,
          maxPrintWidthDots: pins,
          autoCutSupported: false,
          halfCutSupported: false,
          chainPrintSupported: true,
          twoColorSupported: false,
          mode9Supported: true,
          customPaperSupported: true,
          defaultFeedMarginDots: 24,
          graphicCommandType: 1, // RJ series uses 'g' (0x67, DAT_0034d9c0 + 0x50)
          initZeroBytes: 350, // 0x015E zero bytes (DAT_0034d9c0 + 0x4E)
          changeStatusModeSupported: true,
          tiffPackBitsSupported: false, // Tag 0x14 = 1 (DAT_0034d9c0 + 0x9A)
          advancedCutSupported: false, // Tag 0x03 = 0 on RJ series
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.td:
        final is300Dpi = info.name.contains('2030') ||
            info.name.contains('2130') ||
            info.name.contains('2135') ||
            info.name.contains('4000') ||
            info.name.contains('4100') ||
            info.name.contains('45');
        final dpi = is300Dpi ? 300 : 203;
        final int pins;
        if (info.name.contains('4000') || info.name.contains('4100')) {
          pins = 1296; // 0x0510 in getPrinterSpec
        } else if (info.name.contains('45')) {
          pins = 1280; // 0x0500 in getPrinterSpec
        } else if (info.name.contains('44')) {
          pins = 832; // 0x0340 in getPrinterSpec
        } else if (is300Dpi) {
          pins = 672; // 0x02A0 in getPrinterSpec (TD-2030A, TD-2130N, TD-2135N, TD-2135NWB)
        } else {
          pins = 448; // 0x01C0 in getPrinterSpec (TD-2020, TD-2120N, TD-2125N, TD-2125NWB)
        }
        final is4Inch = info.name.contains('TD-4');
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: dpi,
          resolutionY: dpi,
          printHeadPins: pins,
          maxPrintWidthDots: pins,
          autoCutSupported: true,
          halfCutSupported: false,
          chainPrintSupported: true,
          twoColorSupported: false,
          mode9Supported: info.name.contains('2030') ||
              info.name.contains('2125') ||
              info.name.contains('2135') ||
              info.name.contains('44') ||
              info.name.contains('45'),
          customPaperSupported: true,
          defaultFeedMarginDots: 24,
          graphicCommandType: 1, // TD series uses 'g' (0x67, local_b8[0x24] = 1)
          initZeroBytes: is4Inch ? 350 : 200, // 0x015E (350) on TD-4xxx, 200 on TD-2xxx
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.mw:
        final isA6 = info.name.contains('260') || info.name.contains('270');
        final pins = isA6 ? 1152 : 816; // 0x0480 (A6) or 0x0330 (A7) in getPrinterSpec
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: ports,
          resolutionX: 300,
          resolutionY: 300,
          printHeadPins: pins,
          maxPrintWidthDots: pins,
          autoCutSupported: false,
          halfCutSupported: false,
          chainPrintSupported: false,
          twoColorSupported: false,
          mode9Supported: false,
          customPaperSupported: false,
          defaultFeedMarginDots: 0,
          initZeroBytes: 0,
          paperKindFlags: paperKindFlags,
        );
      case PrinterSeries.unknown:
        return PrinterSpec(
          modelId: info.id,
          modelName: info.name,
          series: info.series,
          supportedPorts: const [
            PrinterPortType.usb,
            PrinterPortType.bluetoothClassic,
          ],
          resolutionX: 300,
          resolutionY: 300,
          printHeadPins: 832,
          maxPrintWidthDots: 832,
          autoCutSupported: false,
          halfCutSupported: false,
          chainPrintSupported: false,
          twoColorSupported: false,
          mode9Supported: false,
          customPaperSupported: false,
          defaultFeedMarginDots: 0,
          paperKindFlags: paperKindFlags,
        );
    }
  }

  Map<String, dynamic> toJsonMap() => <String, dynamic>{
        'modelId': modelId,
        'modelName': modelName,
        'series': series.prefix,
        'supportedPorts': supportedPorts.map((p) => p.name).toList(),
        'resolutionX': resolutionX,
        'resolutionY': resolutionY,
        'printHeadPins': printHeadPins,
        'maxPrintWidthDots': maxPrintWidthDots,
        'autoCutSupported': autoCutSupported,
        'halfCutSupported': halfCutSupported,
        'chainPrintSupported': chainPrintSupported,
        'twoColorSupported': twoColorSupported,
        'mode9Supported': mode9Supported,
        'customPaperSupported': customPaperSupported,
        'defaultFeedMarginDots': defaultFeedMarginDots,
      };

  /// Serializes static hardware specifications to JSON (`getPrintSpecStaticSpecV4JNI`).
  String toJson() => jsonEncode(toJsonMap());
}

/// Media & Label Profile Record (`Paper`, 120-byte struct at `0x001ba3f0`).
class PaperProfile {
  final int paperId;
  final String paperName;
  final int widthDots;
  final int lengthDots;
  final int physicalWidthMm;
  final int physicalLengthMm;

  /// Exact `ESC i z` media width byte (`this[0xbe]` / `local_e2` in `createQL1000PaperList`),
  /// e.g. `104` (`0x68`) for W103 (`103.6mm` roll) and `62` (`0x3e`) for W62.
  final int escIzWidthMm;

  /// Exact `ESC i z` media length byte (`local_e1` in `createQL1000PaperList`).
  final int escIzLengthMm;

  /// Total paper width in dots (`mPaperWidthDot`, `*(ushort *)(this + 0x38)` / `local_f8`),
  /// including non-printable side margins (e.g. `732` for W62 vs `696` printable [widthDots]).
  final int paperWidthDots;

  /// Total paper length in dots (`mPaperHeightDot`, `*(ushort *)(this + 0x3a)` / `local_f6`).
  final int paperLengthDots;

  /// Printhead pin offset on the right before bit/byte reversal (`*(ushort *)(this + 0x3c)` / `local_f4`),
  /// e.g. `58` (`0x3a`) for W103 and `544` (`0x220`) for W62 on 1296-pin wide QL models.
  final int rightPinOffsetDots;

  /// Printhead pin offset on the left (`*(ushort *)(this + 0x3e)` / `local_f2`).
  final int leftPinOffsetDots;

  /// Native SDK enum ID (`mPaperId`, `*(ushort *)(this + 0x00)` / `local_138`),
  /// matching `LabelInfo.QL700`, `LabelInfo.QL1100`, `LabelInfo.QL1115`, `LabelInfo.PT`,
  /// `LabelInfo.PT3`, and `PrinterInfo.PaperSize` (`1..64`, `254`).
  final int enumId;

  /// Native firmware/cassette label ID (`*(ushort *)(this + 0x52)` / `local_da`, `257..468`).
  final int nativeLabelId;

  final int marginTopDots;
  final int marginBottomDots;
  final int marginLeftDots;
  final int marginRightDots;
  final int feedMarginDots;
  final int resolutionX;
  final int resolutionY;
  final bool isDieCut;
  final bool isRoll;
  final int mediaTypeByte; // 0x0A = Continuous roll, 0x0B = Die-cut label, 0x8A/0x8B = DT, 0x01/0x00 = TZe, 0x11 = HSe, 0x12 = Tube, 0x13 = FLe, 0x17 = HS3

  const PaperProfile({
    required this.paperId,
    required this.paperName,
    required this.widthDots,
    required this.lengthDots,
    required this.physicalWidthMm,
    required this.physicalLengthMm,
    int? escIzWidthMm,
    int? escIzLengthMm,
    int? paperWidthDots,
    int? paperLengthDots,
    this.rightPinOffsetDots = 0,
    this.leftPinOffsetDots = 0,
    int? enumId,
    int? nativeLabelId,
    this.marginTopDots = 0,
    this.marginBottomDots = 0,
    this.marginLeftDots = 0,
    this.marginRightDots = 0,
    this.feedMarginDots = 35,
    this.resolutionX = 300,
    this.resolutionY = 300,
    this.isDieCut = false,
    this.isRoll = true,
    int? mediaTypeByte,
  })  : escIzWidthMm = escIzWidthMm ?? physicalWidthMm,
        escIzLengthMm = escIzLengthMm ?? physicalLengthMm,
        paperWidthDots = paperWidthDots ?? widthDots,
        paperLengthDots = paperLengthDots ?? lengthDots,
        enumId = enumId ?? paperId,
        nativeLabelId = nativeLabelId ?? paperId,
        mediaTypeByte = mediaTypeByte ?? (isDieCut ? 0x0B : 0x0A);
}

/// Built-in Paper & Tape Media Catalog (`PaperBuilder::createPaperList` at `0x001dba70`,
/// `getPaperList` at `0x001a8880`, `getLabelParamJNI` at `0x001a73e0`).
///
/// Captures all 61 distinct paper/label media profiles and their resolution/printhead
/// variants across all 18 `PaperBuilder::create*PaperList` routines in `libcreatedata.so`.
class PaperDatabase {
  const PaperDatabase._();

  // ===========================================================================
  // 1. QL-1000 / QL-1100 / QL-1110NWB / QL-1115NWB Series (1296-pin Wide Head)
  //    Source: `PaperBuilder::createQL1000PaperList` (`0x001c10f0`)
  // ===========================================================================

  /// `W17H54` (17mm x 54mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W17H54DieCut = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 269,
    paperName: 'W17H54',
    widthDots: 165,
    lengthDots: 566,
    paperWidthDots: 201,
    paperLengthDots: 636,
    physicalWidthMm: 17,
    physicalLengthMm: 54,
    escIzWidthMm: 17,
    escIzLengthMm: 54,
    rightPinOffsetDots: 1087,
    leftPinOffsetDots: 44,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W17H87` (17mm x 87mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W17H87DieCut = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 270,
    paperName: 'W17H87',
    widthDots: 165,
    lengthDots: 956,
    paperWidthDots: 201,
    paperLengthDots: 1026,
    physicalWidthMm: 17,
    physicalLengthMm: 87,
    escIzWidthMm: 17,
    escIzLengthMm: 87,
    rightPinOffsetDots: 1087,
    leftPinOffsetDots: 44,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W23H23` (23mm x 23mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W23H23DieCut = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 370,
    paperName: 'W23H23',
    widthDots: 236,
    lengthDots: 202,
    paperWidthDots: 272,
    paperLengthDots: 272,
    physicalWidthMm: 23,
    physicalLengthMm: 23,
    escIzWidthMm: 23,
    escIzLengthMm: 23,
    rightPinOffsetDots: 975,
    leftPinOffsetDots: 85,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W29H42` (29mm x 42mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W29H42DieCut = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 358,
    paperName: 'W29H42',
    widthDots: 306,
    lengthDots: 425,
    paperWidthDots: 342,
    paperLengthDots: 495,
    physicalWidthMm: 29,
    physicalLengthMm: 42,
    escIzWidthMm: 29,
    escIzLengthMm: 42,
    rightPinOffsetDots: 939,
    leftPinOffsetDots: 50,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W29H90` (29mm x 90mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W29H90DieCut = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 271,
    paperName: 'W29H90',
    widthDots: 306,
    lengthDots: 991,
    paperWidthDots: 342,
    paperLengthDots: 1061,
    physicalWidthMm: 29,
    physicalLengthMm: 90,
    escIzWidthMm: 29,
    escIzLengthMm: 90,
    rightPinOffsetDots: 940,
    leftPinOffsetDots: 50,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W38H90` (38mm x 90mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W38H90DieCut = PaperProfile(
    paperId: 6,
    enumId: 6,
    nativeLabelId: 272,
    paperName: 'W38H90',
    widthDots: 413,
    lengthDots: 991,
    paperWidthDots: 449,
    paperLengthDots: 1061,
    physicalWidthMm: 38,
    physicalLengthMm: 90,
    escIzWidthMm: 38,
    escIzLengthMm: 90,
    rightPinOffsetDots: 827,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W39H48` (39mm x 48mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W39H48DieCut = PaperProfile(
    paperId: 7,
    enumId: 7,
    nativeLabelId: 367,
    paperName: 'W39H48',
    widthDots: 425,
    lengthDots: 495,
    paperWidthDots: 461,
    paperLengthDots: 565,
    physicalWidthMm: 39,
    physicalLengthMm: 48,
    escIzWidthMm: 39,
    escIzLengthMm: 48,
    rightPinOffsetDots: 821,
    leftPinOffsetDots: 50,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W52H29` (52mm x 29mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W52H29DieCut = PaperProfile(
    paperId: 8,
    enumId: 8,
    nativeLabelId: 374,
    paperName: 'W52H29',
    widthDots: 578,
    lengthDots: 271,
    paperWidthDots: 614,
    paperLengthDots: 341,
    physicalWidthMm: 52,
    physicalLengthMm: 29,
    escIzWidthMm: 52,
    escIzLengthMm: 29,
    rightPinOffsetDots: 674,
    leftPinOffsetDots: 44,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W60H86` (60mm x 87mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W60H86DieCut = PaperProfile(
    paperId: 17,
    enumId: 17,
    nativeLabelId: 376,
    paperName: 'W60H86',
    widthDots: 672,
    lengthDots: 954,
    paperWidthDots: 708,
    paperLengthDots: 1024,
    physicalWidthMm: 60,
    physicalLengthMm: 87,
    escIzWidthMm: 60,
    escIzLengthMm: 87,
    rightPinOffsetDots: 556,
    leftPinOffsetDots: 68,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H29` (62mm x 29mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql62x29DieCut = PaperProfile(
    paperId: 9,
    enumId: 9,
    nativeLabelId: 274,
    paperName: 'W62H29',
    widthDots: 696,
    lengthDots: 271,
    paperWidthDots: 732,
    paperLengthDots: 341,
    physicalWidthMm: 62,
    physicalLengthMm: 29,
    escIzWidthMm: 62,
    escIzLengthMm: 29,
    rightPinOffsetDots: 544,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H100` (62mm x 100mm Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql62x100DieCut = PaperProfile(
    paperId: 10,
    enumId: 10,
    nativeLabelId: 275,
    paperName: 'W62H100',
    widthDots: 696,
    lengthDots: 1109,
    paperWidthDots: 732,
    paperLengthDots: 1179,
    physicalWidthMm: 62,
    physicalLengthMm: 100,
    escIzWidthMm: 62,
    escIzLengthMm: 100,
    rightPinOffsetDots: 544,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W102H51` (101.6mm x 50.5mm Die-Cut, wide QL-1000/1100).
  static const PaperProfile ql102x51DieCut = PaperProfile(
    paperId: 41,
    enumId: 41,
    nativeLabelId: 365,
    paperName: 'W102H51',
    widthDots: 1164,
    lengthDots: 526,
    paperWidthDots: 1200,
    paperLengthDots: 596,
    physicalWidthMm: 102,
    physicalLengthMm: 51,
    escIzWidthMm: 102,
    escIzLengthMm: 51,
    rightPinOffsetDots: 76,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 36,
    feedMarginDots: 36,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W102H152` (101.6mm x 152.8mm Die-Cut, wide QL-1000/1100).
  static const PaperProfile ql102x152DieCut = PaperProfile(
    paperId: 48,
    enumId: 48,
    nativeLabelId: 366,
    paperName: 'W102H152',
    widthDots: 1164,
    lengthDots: 1660,
    paperWidthDots: 1200,
    paperLengthDots: 1804,
    physicalWidthMm: 102,
    physicalLengthMm: 153,
    escIzWidthMm: 102,
    escIzLengthMm: 153,
    rightPinOffsetDots: 76,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 72,
    feedMarginDots: 72,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W103H164` (103.6mm x 164.3mm Die-Cut, wide QL-1100/1110NWB/1115NWB).
  static const PaperProfile ql103x164DieCut = PaperProfile(
    paperId: 50,
    enumId: 50,
    nativeLabelId: 385,
    paperName: 'W103H164',
    widthDots: 1200,
    lengthDots: 1822,
    paperWidthDots: 1224,
    paperLengthDots: 1941,
    physicalWidthMm: 104,
    physicalLengthMm: 164,
    escIzWidthMm: 104,
    escIzLengthMm: 164,
    rightPinOffsetDots: 58,
    leftPinOffsetDots: 38,
    marginLeftDots: 12,
    marginTopDots: 59,
    feedMarginDots: 59,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `DT_W90` (89.9mm Direct Thermal Continuous Roll, QL-1115NWB).
  static const PaperProfile qlDt90mmContinuous = PaperProfile(
    paperId: 51,
    enumId: 51,
    nativeLabelId: 465,
    paperName: 'DT_W90',
    widthDots: 1026,
    lengthDots: 0,
    paperWidthDots: 1062,
    paperLengthDots: 0,
    physicalWidthMm: 90,
    physicalLengthMm: 0,
    escIzWidthMm: 90,
    escIzLengthMm: 0,
    rightPinOffsetDots: 145,
    leftPinOffsetDots: 125,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x8A,
  );

  /// `DT_W102` (101.6mm Direct Thermal Continuous Roll, QL-1115NWB).
  static const PaperProfile qlDt102mmContinuous = PaperProfile(
    paperId: 52,
    enumId: 52,
    nativeLabelId: 466,
    paperName: 'DT_W102',
    widthDots: 1164,
    lengthDots: 0,
    paperWidthDots: 1200,
    paperLengthDots: 0,
    physicalWidthMm: 102,
    physicalLengthMm: 0,
    escIzWidthMm: 102,
    escIzLengthMm: 0,
    rightPinOffsetDots: 76,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x8A,
  );

  /// `DT_W102H51` (101.6mm x 50.5mm Direct Thermal Die-Cut, QL-1115NWB).
  static const PaperProfile qlDt102x51DieCut = PaperProfile(
    paperId: 53,
    enumId: 53,
    nativeLabelId: 467,
    paperName: 'DT_W102H51',
    widthDots: 1164,
    lengthDots: 526,
    paperWidthDots: 1200,
    paperLengthDots: 596,
    physicalWidthMm: 102,
    physicalLengthMm: 51,
    escIzWidthMm: 102,
    escIzLengthMm: 51,
    rightPinOffsetDots: 76,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 36,
    feedMarginDots: 36,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x8B,
  );

  /// `DT_W102H152` (101.6mm x 152.8mm Direct Thermal Die-Cut, QL-1115NWB).
  static const PaperProfile qlDt102x152DieCut = PaperProfile(
    paperId: 54,
    enumId: 54,
    nativeLabelId: 468,
    paperName: 'DT_W102H152',
    widthDots: 1164,
    lengthDots: 1660,
    paperWidthDots: 1200,
    paperLengthDots: 1804,
    physicalWidthMm: 102,
    physicalLengthMm: 153,
    escIzWidthMm: 102,
    escIzLengthMm: 152,
    rightPinOffsetDots: 76,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 72,
    feedMarginDots: 72,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x8B,
  );

  /// `W12` (12mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W12Continuous = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 257,
    paperName: 'W12',
    widthDots: 106,
    lengthDots: 0,
    paperWidthDots: 142,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    escIzLengthMm: 0,
    rightPinOffsetDots: 1116,
    leftPinOffsetDots: 74,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W29` (29mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W29Continuous = PaperProfile(
    paperId: 12,
    enumId: 12,
    nativeLabelId: 258,
    paperName: 'W29',
    widthDots: 306,
    lengthDots: 0,
    paperWidthDots: 342,
    paperLengthDots: 0,
    physicalWidthMm: 29,
    physicalLengthMm: 0,
    escIzWidthMm: 29,
    escIzLengthMm: 0,
    rightPinOffsetDots: 940,
    leftPinOffsetDots: 50,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W38` (38mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W38Continuous = PaperProfile(
    paperId: 13,
    enumId: 13,
    nativeLabelId: 264,
    paperName: 'W38',
    widthDots: 413,
    lengthDots: 0,
    paperWidthDots: 449,
    paperLengthDots: 0,
    physicalWidthMm: 38,
    physicalLengthMm: 0,
    escIzWidthMm: 38,
    escIzLengthMm: 0,
    rightPinOffsetDots: 827,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W50` (50mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W50Continuous = PaperProfile(
    paperId: 14,
    enumId: 14,
    nativeLabelId: 262,
    paperName: 'W50',
    widthDots: 554,
    lengthDots: 0,
    paperWidthDots: 590,
    paperLengthDots: 0,
    physicalWidthMm: 50,
    physicalLengthMm: 0,
    escIzWidthMm: 50,
    escIzLengthMm: 0,
    rightPinOffsetDots: 686,
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W54` (53.8mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W54Continuous = PaperProfile(
    paperId: 15,
    enumId: 15,
    nativeLabelId: 261,
    paperName: 'W54',
    widthDots: 590,
    lengthDots: 0,
    paperWidthDots: 636,
    paperLengthDots: 0,
    physicalWidthMm: 54,
    physicalLengthMm: 0,
    escIzWidthMm: 54,
    escIzLengthMm: 0,
    rightPinOffsetDots: 662,
    leftPinOffsetDots: 44,
    marginLeftDots: 23,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W62` (62mm Continuous Roll, wide QL-1000/1100 pin offset).
  static const PaperProfile ql62mmContinuous = PaperProfile(
    paperId: 16,
    enumId: 16,
    nativeLabelId: 259,
    paperName: 'W62',
    widthDots: 696,
    lengthDots: 0,
    paperWidthDots: 732,
    paperLengthDots: 0,
    physicalWidthMm: 62,
    physicalLengthMm: 0,
    escIzWidthMm: 62, // 0x3e
    escIzLengthMm: 0,
    rightPinOffsetDots: 544, // 0x220 in createQL1000PaperList
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35, // 0x23
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W102` (101.6mm Continuous Roll, wide QL-1000/1100).
  static const PaperProfile ql102mmContinuous = PaperProfile(
    paperId: 40,
    enumId: 40,
    nativeLabelId: 260,
    paperName: 'W102',
    widthDots: 1164,
    lengthDots: 0,
    paperWidthDots: 1200,
    paperLengthDots: 0,
    physicalWidthMm: 102,
    physicalLengthMm: 0,
    escIzWidthMm: 102, // 0x66
    escIzLengthMm: 0,
    rightPinOffsetDots: 76, // 0x4c in createQL1000PaperList
    leftPinOffsetDots: 56,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W103` (103.6mm Continuous Roll, wide QL-1100/1110NWB/1115NWB).
  static const PaperProfile ql103mmContinuous = PaperProfile(
    paperId: 49,
    enumId: 49,
    nativeLabelId: 265,
    paperName: 'W103',
    widthDots: 1200,
    lengthDots: 0,
    paperWidthDots: 1224,
    paperLengthDots: 0,
    physicalWidthMm: 103,
    physicalLengthMm: 0,
    escIzWidthMm: 104, // 0x68 in createQL1000PaperList (103.6mm rounded by Brother firmware)
    escIzLengthMm: 0,
    rightPinOffsetDots: 58, // 0x3a in createQL1000PaperList
    leftPinOffsetDots: 38,
    marginLeftDots: 12,
    marginTopDots: 35,
    feedMarginDots: 35, // 0x23
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W12DIA` (12mm Round Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W12DiaDieCut = PaperProfile(
    paperId: 55,
    enumId: 55,
    nativeLabelId: 362,
    paperName: 'W12DIA',
    widthDots: 94,
    lengthDots: 94,
    paperWidthDots: 142,
    paperLengthDots: 142,
    physicalWidthMm: 12,
    physicalLengthMm: 12,
    escIzWidthMm: 12,
    escIzLengthMm: 12,
    rightPinOffsetDots: 1046,
    leftPinOffsetDots: 156,
    marginLeftDots: 24,
    marginTopDots: 24,
    feedMarginDots: 24,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W24DIA` (24mm Round Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W24DiaDieCut = PaperProfile(
    paperId: 56,
    enumId: 56,
    nativeLabelId: 363,
    paperName: 'W24DIA',
    widthDots: 236,
    lengthDots: 236,
    paperWidthDots: 284,
    paperLengthDots: 284,
    physicalWidthMm: 24,
    physicalLengthMm: 24,
    escIzWidthMm: 24,
    escIzLengthMm: 24,
    rightPinOffsetDots: 975,
    leftPinOffsetDots: 85,
    marginLeftDots: 24,
    marginTopDots: 24,
    feedMarginDots: 24,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W58DIA` (58.3mm Round Die-Cut, wide QL-1000/1100 pin offset).
  static const PaperProfile ql1000W58DiaDieCut = PaperProfile(
    paperId: 57,
    enumId: 57,
    nativeLabelId: 273,
    paperName: 'W58DIA',
    widthDots: 618,
    lengthDots: 618,
    paperWidthDots: 688,
    paperLengthDots: 688,
    physicalWidthMm: 58,
    physicalLengthMm: 58,
    escIzWidthMm: 58,
    escIzLengthMm: 58,
    rightPinOffsetDots: 584,
    leftPinOffsetDots: 94,
    marginLeftDots: 35,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  // ===========================================================================
  // 2. Standard QL-500 / 550 / 560 / 570 / 580N / 600 / 650TD / 700 / 710W /
  //    720NW / 800 / 810W / 820NWB Series (720-pin Standard Head)
  //    Sources:
  //    - `PaperBuilder::createQLPaperList` (`0x001c5510`)
  //    - `PaperBuilder::createQL2ColorPaperList` (`0x001c8b10`)
  // ===========================================================================

  /// `W17H54` (17mm x 54mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW17H54DieCut = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 269,
    paperName: 'W17H54',
    widthDots: 165,
    lengthDots: 566,
    paperWidthDots: 201,
    paperLengthDots: 636,
    physicalWidthMm: 17,
    physicalLengthMm: 54,
    escIzWidthMm: 17,
    escIzLengthMm: 54,
    rightPinOffsetDots: 555,
    leftPinOffsetDots: 0,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W17H87` (17mm x 87mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW17H87DieCut = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 270,
    paperName: 'W17H87',
    widthDots: 165,
    lengthDots: 956,
    paperWidthDots: 201,
    paperLengthDots: 1026,
    physicalWidthMm: 17,
    physicalLengthMm: 87,
    escIzWidthMm: 17,
    escIzLengthMm: 87,
    rightPinOffsetDots: 555,
    leftPinOffsetDots: 0,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W23H23` (23mm x 23mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW23H23DieCut = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 370,
    paperName: 'W23H23',
    widthDots: 236,
    lengthDots: 202,
    paperWidthDots: 272,
    paperLengthDots: 272,
    physicalWidthMm: 23,
    physicalLengthMm: 23,
    escIzWidthMm: 23,
    escIzLengthMm: 23,
    rightPinOffsetDots: 442,
    leftPinOffsetDots: 42,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W29H42` (29mm x 42mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW29H42DieCut = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 358,
    paperName: 'W29H42',
    widthDots: 306,
    lengthDots: 425,
    paperWidthDots: 342,
    paperLengthDots: 495,
    physicalWidthMm: 29,
    physicalLengthMm: 42,
    escIzWidthMm: 29,
    escIzLengthMm: 42,
    rightPinOffsetDots: 408,
    leftPinOffsetDots: 6,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W29H90` (29mm x 90mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW29H90DieCut = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 271,
    paperName: 'W29H90',
    widthDots: 306,
    lengthDots: 991,
    paperWidthDots: 342,
    paperLengthDots: 1061,
    physicalWidthMm: 29,
    physicalLengthMm: 90,
    escIzWidthMm: 29,
    escIzLengthMm: 90,
    rightPinOffsetDots: 408,
    leftPinOffsetDots: 6,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W38H90` (38mm x 90mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW38H90DieCut = PaperProfile(
    paperId: 6,
    enumId: 6,
    nativeLabelId: 272,
    paperName: 'W38H90',
    widthDots: 413,
    lengthDots: 991,
    paperWidthDots: 449,
    paperLengthDots: 1061,
    physicalWidthMm: 38,
    physicalLengthMm: 90,
    escIzWidthMm: 38,
    escIzLengthMm: 90,
    rightPinOffsetDots: 295,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W39H48` (39mm x 48mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW39H48DieCut = PaperProfile(
    paperId: 7,
    enumId: 7,
    nativeLabelId: 367,
    paperName: 'W39H48',
    widthDots: 425,
    lengthDots: 495,
    paperWidthDots: 461,
    paperLengthDots: 565,
    physicalWidthMm: 39,
    physicalLengthMm: 48,
    escIzWidthMm: 39,
    escIzLengthMm: 48,
    rightPinOffsetDots: 289,
    leftPinOffsetDots: 6,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W52H29` (52mm x 29mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW52H29DieCut = PaperProfile(
    paperId: 8,
    enumId: 8,
    nativeLabelId: 374,
    paperName: 'W52H29',
    widthDots: 578,
    lengthDots: 271,
    paperWidthDots: 614,
    paperLengthDots: 341,
    physicalWidthMm: 52,
    physicalLengthMm: 29,
    escIzWidthMm: 52,
    escIzLengthMm: 29,
    rightPinOffsetDots: 142,
    leftPinOffsetDots: 0,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W54H29` (54mm x 29mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW54H29DieCut = PaperProfile(
    paperId: 39,
    enumId: 39,
    nativeLabelId: 382,
    paperName: 'W54H29',
    widthDots: 602,
    lengthDots: 271,
    paperWidthDots: 638,
    paperLengthDots: 341,
    physicalWidthMm: 54,
    physicalLengthMm: 29,
    escIzWidthMm: 54,
    escIzLengthMm: 29,
    rightPinOffsetDots: 59,
    leftPinOffsetDots: 59,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W60H86` (60mm x 87mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW60H86DieCut = PaperProfile(
    paperId: 17,
    enumId: 17,
    nativeLabelId: 376,
    paperName: 'W60H86',
    widthDots: 672,
    lengthDots: 954,
    paperWidthDots: 708,
    paperLengthDots: 1024,
    physicalWidthMm: 60,
    physicalLengthMm: 87,
    escIzWidthMm: 60,
    escIzLengthMm: 87,
    rightPinOffsetDots: 24,
    leftPinOffsetDots: 24,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H29` (62mm x 29mm Die-Cut, standard 720-pin QL pin offset `12`).
  static const PaperProfile ql700W62x29DieCut = PaperProfile(
    paperId: 9,
    enumId: 9,
    nativeLabelId: 274,
    paperName: 'W62H29',
    widthDots: 696,
    lengthDots: 271,
    paperWidthDots: 732,
    paperLengthDots: 341,
    physicalWidthMm: 62,
    physicalLengthMm: 29,
    escIzWidthMm: 62,
    escIzLengthMm: 29,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H100` (62mm x 100mm Die-Cut, standard 720-pin QL pin offset `12`).
  static const PaperProfile ql700W62x100DieCut = PaperProfile(
    paperId: 10,
    enumId: 10,
    nativeLabelId: 275,
    paperName: 'W62H100',
    widthDots: 696,
    lengthDots: 1109,
    paperWidthDots: 732,
    paperLengthDots: 1179,
    physicalWidthMm: 62,
    physicalLengthMm: 100,
    escIzWidthMm: 62,
    escIzLengthMm: 100,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H60` (62mm x 60.6mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW62H60DieCut = PaperProfile(
    paperId: 58,
    enumId: 58,
    nativeLabelId: 388,
    paperName: 'W62H60',
    widthDots: 696,
    lengthDots: 645,
    paperWidthDots: 732,
    paperLengthDots: 716,
    physicalWidthMm: 62,
    physicalLengthMm: 61,
    escIzWidthMm: 62,
    escIzLengthMm: 61,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W62H75` (62mm x 75.4mm Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW62H75DieCut = PaperProfile(
    paperId: 59,
    enumId: 59,
    nativeLabelId: 274,
    paperName: 'W62H75',
    widthDots: 696,
    lengthDots: 820,
    paperWidthDots: 732,
    paperLengthDots: 891,
    physicalWidthMm: 62,
    physicalLengthMm: 75,
    escIzWidthMm: 62,
    escIzLengthMm: 75,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W12` (12mm Continuous Roll, standard 720-pin QL).
  static const PaperProfile qlW12Continuous = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 257,
    paperName: 'W12',
    widthDots: 106,
    lengthDots: 0,
    paperWidthDots: 142,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    escIzLengthMm: 0,
    rightPinOffsetDots: 585,
    leftPinOffsetDots: 29,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W29` (29mm Continuous Roll, standard 720-pin QL).
  static const PaperProfile qlW29Continuous = PaperProfile(
    paperId: 12,
    enumId: 12,
    nativeLabelId: 258,
    paperName: 'W29',
    widthDots: 306,
    lengthDots: 0,
    paperWidthDots: 342,
    paperLengthDots: 0,
    physicalWidthMm: 29,
    physicalLengthMm: 0,
    escIzWidthMm: 29,
    escIzLengthMm: 0,
    rightPinOffsetDots: 408,
    leftPinOffsetDots: 6,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W38` (38mm Continuous Roll, standard 720-pin QL).
  static const PaperProfile qlW38Continuous = PaperProfile(
    paperId: 13,
    enumId: 13,
    nativeLabelId: 264,
    paperName: 'W38',
    widthDots: 413,
    lengthDots: 0,
    paperWidthDots: 449,
    paperLengthDots: 0,
    physicalWidthMm: 38,
    physicalLengthMm: 0,
    escIzWidthMm: 38,
    escIzLengthMm: 0,
    rightPinOffsetDots: 295,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W50` (50mm Continuous Roll, standard 720-pin QL).
  static const PaperProfile qlW50Continuous = PaperProfile(
    paperId: 14,
    enumId: 14,
    nativeLabelId: 262,
    paperName: 'W50',
    widthDots: 554,
    lengthDots: 0,
    paperWidthDots: 590,
    paperLengthDots: 0,
    physicalWidthMm: 50,
    physicalLengthMm: 0,
    escIzWidthMm: 50,
    escIzLengthMm: 0,
    rightPinOffsetDots: 154,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W54` (53.8mm Continuous Roll, standard 720-pin QL).
  static const PaperProfile qlW54Continuous = PaperProfile(
    paperId: 15,
    enumId: 15,
    nativeLabelId: 261,
    paperName: 'W54',
    widthDots: 590,
    lengthDots: 0,
    paperWidthDots: 636,
    paperLengthDots: 0,
    physicalWidthMm: 54,
    physicalLengthMm: 0,
    escIzWidthMm: 54,
    escIzLengthMm: 0,
    rightPinOffsetDots: 130,
    leftPinOffsetDots: 0,
    marginLeftDots: 23,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W62` (62mm Continuous Roll, standard 720-pin QL pin offset `12`).
  static const PaperProfile ql700W62Continuous = PaperProfile(
    paperId: 16,
    enumId: 16,
    nativeLabelId: 259,
    paperName: 'W62',
    widthDots: 696,
    lengthDots: 0,
    paperWidthDots: 732,
    paperLengthDots: 0,
    physicalWidthMm: 62,
    physicalLengthMm: 0,
    escIzWidthMm: 62,
    escIzLengthMm: 0,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W62RB` (62mm Two-Color Red/Black Continuous Roll, `createQL2ColorPaperList` at `0x001c8b10`).
  static const PaperProfile ql62mmRedBlackContinuous = PaperProfile(
    paperId: 38,
    enumId: 38,
    nativeLabelId: 259,
    paperName: 'W62RB',
    widthDots: 696,
    lengthDots: 0,
    paperWidthDots: 732,
    paperLengthDots: 0,
    physicalWidthMm: 62,
    physicalLengthMm: 0,
    escIzWidthMm: 62,
    escIzLengthMm: 0,
    rightPinOffsetDots: 12,
    leftPinOffsetDots: 12,
    marginLeftDots: 18,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x0A,
  );

  /// `W12DIA` (12mm Round Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW12DiaDieCut = PaperProfile(
    paperId: 55,
    enumId: 55,
    nativeLabelId: 362,
    paperName: 'W12DIA',
    widthDots: 94,
    lengthDots: 94,
    paperWidthDots: 142,
    paperLengthDots: 142,
    physicalWidthMm: 12,
    physicalLengthMm: 12,
    escIzWidthMm: 12,
    escIzLengthMm: 12,
    rightPinOffsetDots: 513,
    leftPinOffsetDots: 113,
    marginLeftDots: 24,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W24DIA` (24mm Round Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW24DiaDieCut = PaperProfile(
    paperId: 56,
    enumId: 56,
    nativeLabelId: 363,
    paperName: 'W24DIA',
    widthDots: 236,
    lengthDots: 236,
    paperWidthDots: 284,
    paperLengthDots: 284,
    physicalWidthMm: 24,
    physicalLengthMm: 24,
    escIzWidthMm: 24,
    escIzLengthMm: 24,
    rightPinOffsetDots: 442,
    leftPinOffsetDots: 42,
    marginLeftDots: 24,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  /// `W58DIA` (58.3mm Round Die-Cut, standard 720-pin QL).
  static const PaperProfile qlW58DiaDieCut = PaperProfile(
    paperId: 57,
    enumId: 57,
    nativeLabelId: 273,
    paperName: 'W58DIA',
    widthDots: 618,
    lengthDots: 618,
    paperWidthDots: 688,
    paperLengthDots: 688,
    physicalWidthMm: 58,
    physicalLengthMm: 58,
    escIzWidthMm: 58,
    escIzLengthMm: 58,
    rightPinOffsetDots: 51,
    leftPinOffsetDots: 51,
    marginLeftDots: 35,
    marginTopDots: 35,
    feedMarginDots: 35,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x0B,
  );

  // ===========================================================================
  // 3. PT Series 180 DPI Standard & 18mm TZe + HSe 2:1 Heat-Shrink Tapes
  //    Sources:
  //    - `PaperBuilder::createPTPaperList` (`0x001c8ff0`)
  //    - `PaperBuilder::createPT18PaperList` (`0x001ca9b0`)
  // ===========================================================================

  /// `W3_5` (3.5mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt3_5mmTape = PaperProfile(
    paperId: 18,
    enumId: 18,
    nativeLabelId: 263,
    paperName: 'W3_5',
    widthDots: 24,
    lengthDots: 0,
    paperWidthDots: 24,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 4,
    rightPinOffsetDots: 52,
    leftPinOffsetDots: 52,
    marginLeftDots: 0,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W6` (6.0mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt6mmTape = PaperProfile(
    paperId: 19,
    enumId: 19,
    nativeLabelId: 257,
    paperName: 'W6',
    widthDots: 32,
    lengthDots: 0,
    paperWidthDots: 42,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 6,
    rightPinOffsetDots: 48,
    leftPinOffsetDots: 48,
    marginLeftDots: 5,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W9` (9.0mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt9mmTape = PaperProfile(
    paperId: 20,
    enumId: 20,
    nativeLabelId: 258,
    paperName: 'W9',
    widthDots: 50,
    lengthDots: 0,
    paperWidthDots: 64,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 39,
    leftPinOffsetDots: 39,
    marginLeftDots: 7,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W12` (12.0mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt12mmTape = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 259,
    paperName: 'W12',
    widthDots: 70,
    lengthDots: 0,
    paperWidthDots: 84,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 29,
    leftPinOffsetDots: 29,
    marginLeftDots: 7,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W18` (18.0mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt18mmTape = PaperProfile(
    paperId: 21,
    enumId: 21,
    nativeLabelId: 260,
    paperName: 'W18',
    widthDots: 112,
    lengthDots: 0,
    paperWidthDots: 128,
    paperLengthDots: 0,
    physicalWidthMm: 18,
    physicalLengthMm: 0,
    escIzWidthMm: 18,
    rightPinOffsetDots: 8,
    leftPinOffsetDots: 8,
    marginLeftDots: 8,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W24` (24.0mm TZe Tape, 180 DPI standard PT).
  static const PaperProfile pt24mmTape = PaperProfile(
    paperId: 22,
    enumId: 22,
    nativeLabelId: 261,
    paperName: 'W24',
    widthDots: 128,
    lengthDots: 0,
    paperWidthDots: 170,
    paperLengthDots: 0,
    physicalWidthMm: 24,
    physicalLengthMm: 0,
    escIzWidthMm: 24,
    rightPinOffsetDots: 0,
    leftPinOffsetDots: 0,
    marginLeftDots: 21,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `HS_W6` (5.8mm HSe 2:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs6mmTube = PaperProfile(
    paperId: 23,
    enumId: 23,
    nativeLabelId: 415,
    paperName: 'HS_W6',
    widthDots: 28,
    lengthDots: 0,
    paperWidthDots: 40,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 6,
    rightPinOffsetDots: 50,
    leftPinOffsetDots: 50,
    marginLeftDots: 6,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W9` (8.7mm HSe 2:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs9mmTube = PaperProfile(
    paperId: 24,
    enumId: 24,
    nativeLabelId: 416,
    paperName: 'HS_W9',
    widthDots: 48,
    lengthDots: 0,
    paperWidthDots: 62,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 40,
    leftPinOffsetDots: 40,
    marginLeftDots: 7,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W12` (11.7mm HSe 2:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs12mmTube = PaperProfile(
    paperId: 25,
    enumId: 25,
    nativeLabelId: 417,
    paperName: 'HS_W12',
    widthDots: 66,
    lengthDots: 0,
    paperWidthDots: 82,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 31,
    leftPinOffsetDots: 31,
    marginLeftDots: 8,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W18` (17.7mm HSe 2:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs18mmTube = PaperProfile(
    paperId: 26,
    enumId: 26,
    nativeLabelId: 418,
    paperName: 'HS_W18',
    widthDots: 106,
    lengthDots: 0,
    paperWidthDots: 126,
    paperLengthDots: 0,
    physicalWidthMm: 18,
    physicalLengthMm: 0,
    escIzWidthMm: 18,
    rightPinOffsetDots: 11,
    leftPinOffsetDots: 11,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W24` (23.6mm HSe 2:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs24mmTube = PaperProfile(
    paperId: 27,
    enumId: 27,
    nativeLabelId: 419,
    paperName: 'HS_W24',
    widthDots: 128,
    lengthDots: 0,
    paperWidthDots: 168,
    paperLengthDots: 0,
    physicalWidthMm: 24,
    physicalLengthMm: 0,
    escIzWidthMm: 24,
    rightPinOffsetDots: 0,
    leftPinOffsetDots: 0,
    marginLeftDots: 20,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  // ===========================================================================
  // 4. PT-P300BT (Cube) 180 DPI 12mm TZe Tapes
  //    Source: `PaperBuilder::createPT3PaperList` (`0x001d0260`)
  // ===========================================================================

  /// `W3_5` (3.5mm TZe Tape, PT-P300BT 64-dot printhead).
  static const PaperProfile pt3W3_5mmTape = PaperProfile(
    paperId: 18,
    enumId: 18,
    nativeLabelId: 263,
    paperName: 'W3_5',
    widthDots: 18,
    lengthDots: 0,
    paperWidthDots: 24,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 4,
    rightPinOffsetDots: 55,
    leftPinOffsetDots: 55,
    marginLeftDots: 4,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  /// `W12` (12.0mm TZe Tape, PT-P300BT 64-dot printable area).
  static const PaperProfile pt3W12mmTape = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 259,
    paperName: 'W12',
    widthDots: 64,
    lengthDots: 0,
    paperWidthDots: 84,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 32,
    leftPinOffsetDots: 32,
    marginLeftDots: 11,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x01,
  );

  // ===========================================================================
  // 5. PT Series 360 DPI High-Res (PT-E800W / E850TKW / D800W / P900W / P950NW /
  //    P910BT / 9700PC / 9800PCN / 3600 / 9600 / 9500PC)
  //    Sources:
  //    - `PaperBuilder::createPT36PaperList` (`0x001cc440`)
  //    - `PaperBuilder::createPTCUBE3PaperList` (`0x001d1410`)
  //    - `PaperBuilder::createPT9000PaperList` (`0x001d3130`)
  // ===========================================================================

  /// `W3_5` (3.38mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W3_5mmTape = PaperProfile(
    paperId: 18,
    enumId: 18,
    nativeLabelId: 263,
    paperName: 'W3_5',
    widthDots: 48,
    lengthDots: 0,
    paperWidthDots: 48,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 4,
    rightPinOffsetDots: 248,
    leftPinOffsetDots: 264,
    marginLeftDots: 0,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W6` (6.0mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W6mmTape = PaperProfile(
    paperId: 19,
    enumId: 19,
    nativeLabelId: 257,
    paperName: 'W6',
    widthDots: 64,
    lengthDots: 0,
    paperWidthDots: 84,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 6,
    rightPinOffsetDots: 240,
    leftPinOffsetDots: 256,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W9` (9.0mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W9mmTape = PaperProfile(
    paperId: 20,
    enumId: 20,
    nativeLabelId: 258,
    paperName: 'W9',
    widthDots: 106,
    lengthDots: 0,
    paperWidthDots: 128,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 219,
    leftPinOffsetDots: 235,
    marginLeftDots: 11,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W12` (12.0mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W12mmTape = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 259,
    paperName: 'W12',
    widthDots: 150,
    lengthDots: 0,
    paperWidthDots: 170,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 197,
    leftPinOffsetDots: 213,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W18` (18.0mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W18mmTape = PaperProfile(
    paperId: 21,
    enumId: 21,
    nativeLabelId: 260,
    paperName: 'W18',
    widthDots: 234,
    lengthDots: 0,
    paperWidthDots: 256,
    paperLengthDots: 0,
    physicalWidthMm: 18,
    physicalLengthMm: 0,
    escIzWidthMm: 18,
    rightPinOffsetDots: 155,
    leftPinOffsetDots: 171,
    marginLeftDots: 11,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W24` (24.0mm TZe Tape, 360 DPI PT36 / CUBE3).
  static const PaperProfile pt36W24mmTape = PaperProfile(
    paperId: 22,
    enumId: 22,
    nativeLabelId: 261,
    paperName: 'W24',
    widthDots: 320,
    lengthDots: 0,
    paperWidthDots: 340,
    paperLengthDots: 0,
    physicalWidthMm: 24,
    physicalLengthMm: 0,
    escIzWidthMm: 24,
    rightPinOffsetDots: 112,
    leftPinOffsetDots: 128,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W36` (36.09mm TZe Tape, 360 DPI PT36 / CUBE3, 454 printable dots).
  static const PaperProfile pt36W36mmTape = PaperProfile(
    paperId: 28,
    enumId: 28,
    nativeLabelId: 262,
    paperName: 'W36',
    widthDots: 454,
    lengthDots: 0,
    paperWidthDots: 512,
    paperLengthDots: 0,
    physicalWidthMm: 36,
    physicalLengthMm: 0,
    escIzWidthMm: 36,
    rightPinOffsetDots: 45,
    leftPinOffsetDots: 61,
    marginLeftDots: 29,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `HS_W6` (5.6mm HSe 2:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs6mmTube = PaperProfile(
    paperId: 23,
    enumId: 23,
    nativeLabelId: 415,
    paperName: 'HS_W6',
    widthDots: 56,
    lengthDots: 0,
    paperWidthDots: 80,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 6,
    rightPinOffsetDots: 244,
    leftPinOffsetDots: 260,
    marginLeftDots: 12,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W9` (8.7mm HSe 2:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs9mmTube = PaperProfile(
    paperId: 24,
    enumId: 24,
    nativeLabelId: 416,
    paperName: 'HS_W9',
    widthDots: 96,
    lengthDots: 0,
    paperWidthDots: 124,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 224,
    leftPinOffsetDots: 240,
    marginLeftDots: 14,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W12` (11.6mm HSe 2:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs12mmTube = PaperProfile(
    paperId: 25,
    enumId: 25,
    nativeLabelId: 417,
    paperName: 'HS_W12',
    widthDots: 132,
    lengthDots: 0,
    paperWidthDots: 164,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 206,
    leftPinOffsetDots: 222,
    marginLeftDots: 16,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W18` (17.8mm HSe 2:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs18mmTube = PaperProfile(
    paperId: 26,
    enumId: 26,
    nativeLabelId: 418,
    paperName: 'HS_W18',
    widthDots: 212,
    lengthDots: 0,
    paperWidthDots: 252,
    paperLengthDots: 0,
    physicalWidthMm: 18,
    physicalLengthMm: 0,
    escIzWidthMm: 18,
    rightPinOffsetDots: 166,
    leftPinOffsetDots: 182,
    marginLeftDots: 20,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  /// `HS_W24` (23.7mm HSe 2:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs24mmTube = PaperProfile(
    paperId: 27,
    enumId: 27,
    nativeLabelId: 419,
    paperName: 'HS_W24',
    widthDots: 256,
    lengthDots: 0,
    paperWidthDots: 336,
    paperLengthDots: 0,
    physicalWidthMm: 24,
    physicalLengthMm: 0,
    escIzWidthMm: 24,
    rightPinOffsetDots: 144,
    leftPinOffsetDots: 160,
    marginLeftDots: 40,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x11,
  );

  // --- PT-9000 Series 384-pin 360 DPI Variants (`createPT9000PaperList`, `0x001d3130`) ---

  /// `W3_5` (3.38mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W3_5mmTape = PaperProfile(
    paperId: 18,
    enumId: 18,
    nativeLabelId: 263,
    paperName: 'W3_5',
    widthDots: 48,
    lengthDots: 0,
    paperWidthDots: 48,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 4,
    rightPinOffsetDots: 168,
    leftPinOffsetDots: 168,
    marginLeftDots: 0,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W6` (6.0mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W6mmTape = PaperProfile(
    paperId: 19,
    enumId: 19,
    nativeLabelId: 257,
    paperName: 'W6',
    widthDots: 64,
    lengthDots: 0,
    paperWidthDots: 84,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 6,
    rightPinOffsetDots: 160,
    leftPinOffsetDots: 160,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W9` (9.0mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W9mmTape = PaperProfile(
    paperId: 20,
    enumId: 20,
    nativeLabelId: 258,
    paperName: 'W9',
    widthDots: 106,
    lengthDots: 0,
    paperWidthDots: 128,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 139,
    leftPinOffsetDots: 139,
    marginLeftDots: 11,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W12` (12.0mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W12mmTape = PaperProfile(
    paperId: 11,
    enumId: 11,
    nativeLabelId: 259,
    paperName: 'W12',
    widthDots: 150,
    lengthDots: 0,
    paperWidthDots: 170,
    paperLengthDots: 0,
    physicalWidthMm: 12,
    physicalLengthMm: 0,
    escIzWidthMm: 12,
    rightPinOffsetDots: 117,
    leftPinOffsetDots: 117,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W18` (18.0mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W18mmTape = PaperProfile(
    paperId: 21,
    enumId: 21,
    nativeLabelId: 260,
    paperName: 'W18',
    widthDots: 234,
    lengthDots: 0,
    paperWidthDots: 256,
    paperLengthDots: 0,
    physicalWidthMm: 18,
    physicalLengthMm: 0,
    escIzWidthMm: 18,
    rightPinOffsetDots: 75,
    leftPinOffsetDots: 75,
    marginLeftDots: 11,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W24` (24.0mm TZe Tape, PT-9000 384-pin 360 DPI).
  static const PaperProfile pt9000W24mmTape = PaperProfile(
    paperId: 22,
    enumId: 22,
    nativeLabelId: 261,
    paperName: 'W24',
    widthDots: 320,
    lengthDots: 0,
    paperWidthDots: 340,
    paperLengthDots: 0,
    physicalWidthMm: 24,
    physicalLengthMm: 0,
    escIzWidthMm: 24,
    rightPinOffsetDots: 32,
    leftPinOffsetDots: 32,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `W36` (36.09mm TZe Tape, PT-9000 384-pin 360 DPI, 384 printable dots).
  static const PaperProfile pt9000W36mmTape = PaperProfile(
    paperId: 28,
    enumId: 28,
    nativeLabelId: 262,
    paperName: 'W36',
    widthDots: 384,
    lengthDots: 0,
    paperWidthDots: 512,
    paperLengthDots: 0,
    physicalWidthMm: 36,
    physicalLengthMm: 0,
    escIzWidthMm: 36,
    rightPinOffsetDots: 0,
    leftPinOffsetDots: 0,
    marginLeftDots: 64,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // ===========================================================================
  // 6. PT Series PVC Tube, FLe Flag Label, and HSe 3:1 Heat-Shrink Tube Profiles
  //    Sources:
  //    - `PaperBuilder::createTubePaperList` (`0x001ce060`)
  //    - `PaperBuilder::createFLePaperList` (`0x001cfd80`)
  //    - `PaperBuilder::createPTHS3PaperList` (`0x001d4e50`)
  //    - `PaperBuilder::createPT36HS3PaperList` (`0x001d6000`)
  // ===========================================================================

  /// `R2_5` (PVC Dia 2.5mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR2_5mm = PaperProfile(
    paperId: 36,
    enumId: 36,
    nativeLabelId: 427,
    paperName: 'R2_5',
    widthDots: 30,
    lengthDots: 0,
    paperWidthDots: 78,
    paperLengthDots: 0,
    physicalWidthMm: 3,
    physicalLengthMm: 0,
    escIzWidthMm: 25,
    rightPinOffsetDots: 27,
    leftPinOffsetDots: 87,
    marginLeftDots: 24,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R3_0` (PVC Dia 3.0mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR3_0mm = PaperProfile(
    paperId: 35,
    enumId: 35,
    nativeLabelId: 428,
    paperName: 'R3_0',
    widthDots: 42,
    lengthDots: 0,
    paperWidthDots: 90,
    paperLengthDots: 0,
    physicalWidthMm: 3,
    physicalLengthMm: 0,
    escIzWidthMm: 30,
    rightPinOffsetDots: 25,
    leftPinOffsetDots: 77,
    marginLeftDots: 24,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R3_5` (PVC Dia 3.5mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR3_5mm = PaperProfile(
    paperId: 34,
    enumId: 34,
    nativeLabelId: 429,
    paperName: 'R3_5',
    widthDots: 48,
    lengthDots: 0,
    paperWidthDots: 100,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 35,
    rightPinOffsetDots: 26,
    leftPinOffsetDots: 70,
    marginLeftDots: 26,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R4_0` (PVC Dia 4.0mm / 4.2mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR4_0mm = PaperProfile(
    paperId: 33,
    enumId: 33,
    nativeLabelId: 430,
    paperName: 'R4_0',
    widthDots: 56,
    lengthDots: 0,
    paperWidthDots: 112,
    paperLengthDots: 0,
    physicalWidthMm: 4,
    physicalLengthMm: 0,
    escIzWidthMm: 40,
    rightPinOffsetDots: 27,
    leftPinOffsetDots: 61,
    marginLeftDots: 28,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R5_0` (PVC Dia 5.0mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR5_0mm = PaperProfile(
    paperId: 32,
    enumId: 32,
    nativeLabelId: 431,
    paperName: 'R5_0',
    widthDots: 68,
    lengthDots: 0,
    paperWidthDots: 134,
    paperLengthDots: 0,
    physicalWidthMm: 5,
    physicalLengthMm: 0,
    escIzWidthMm: 50,
    rightPinOffsetDots: 28,
    leftPinOffsetDots: 48,
    marginLeftDots: 33,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R6_0` (PVC Dia 6.0mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR6_0mm = PaperProfile(
    paperId: 31,
    enumId: 31,
    nativeLabelId: 432,
    paperName: 'R6_0',
    widthDots: 78,
    lengthDots: 0,
    paperWidthDots: 156,
    paperLengthDots: 0,
    physicalWidthMm: 6,
    physicalLengthMm: 0,
    escIzWidthMm: 60,
    rightPinOffsetDots: 29,
    leftPinOffsetDots: 37,
    marginLeftDots: 39,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `R6_5` (PVC Dia 6.5mm Tube, `createTubePaperList`).
  static const PaperProfile ptTubeR6_5mm = PaperProfile(
    paperId: 29,
    enumId: 29,
    nativeLabelId: 433,
    paperName: 'R6_5',
    widthDots: 86,
    lengthDots: 0,
    paperWidthDots: 166,
    paperLengthDots: 0,
    physicalWidthMm: 7,
    physicalLengthMm: 0,
    escIzWidthMm: 65,
    rightPinOffsetDots: 29,
    leftPinOffsetDots: 29,
    marginLeftDots: 40,
    marginTopDots: 28,
    feedMarginDots: 28,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x12,
  );

  /// `FLE_W21H45` (21mm x 45mm FLe Flag Die-Cut Label, `createFLePaperList`).
  static const PaperProfile ptFle21x45Label = PaperProfile(
    paperId: 37,
    enumId: 37,
    nativeLabelId: 447,
    paperName: 'FLE_W21H45',
    widthDots: 254,
    lengthDots: 496,
    paperWidthDots: 298,
    paperLengthDots: 638,
    physicalWidthMm: 21,
    physicalLengthMm: 45,
    escIzWidthMm: 21,
    escIzLengthMm: 45,
    rightPinOffsetDots: 146,
    leftPinOffsetDots: 160,
    marginLeftDots: 22,
    marginTopDots: 70,
    feedMarginDots: 70,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: true,
    isRoll: false,
    mediaTypeByte: 0x13,
  );

  // --- HSe 3:1 Heat-Shrink Tube 180 DPI (`createPTHS3PaperList`, `0x001d4e50`) ---

  /// `HS3_W5` (5.2mm HSe 3:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs3_5mmTube = PaperProfile(
    paperId: 60,
    enumId: 60,
    nativeLabelId: 420,
    paperName: 'HS3_W5',
    widthDots: 20,
    lengthDots: 0,
    paperWidthDots: 36,
    paperLengthDots: 0,
    physicalWidthMm: 5,
    physicalLengthMm: 0,
    escIzWidthMm: 5,
    rightPinOffsetDots: 54,
    leftPinOffsetDots: 54,
    marginLeftDots: 8,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W9` (9.0mm HSe 3:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs3_9mmTube = PaperProfile(
    paperId: 61,
    enumId: 61,
    nativeLabelId: 421,
    paperName: 'HS3_W9',
    widthDots: 44,
    lengthDots: 0,
    paperWidthDots: 64,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 42,
    leftPinOffsetDots: 42,
    marginLeftDots: 10,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W11` (11.2mm HSe 3:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs3_11mmTube = PaperProfile(
    paperId: 62,
    enumId: 62,
    nativeLabelId: 422,
    paperName: 'HS3_W11',
    widthDots: 50,
    lengthDots: 0,
    paperWidthDots: 80,
    paperLengthDots: 0,
    physicalWidthMm: 11,
    physicalLengthMm: 0,
    escIzWidthMm: 11,
    rightPinOffsetDots: 39,
    leftPinOffsetDots: 39,
    marginLeftDots: 15,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W21` (21.0mm HSe 3:1 Heat-Shrink Tube, 180 DPI PT).
  static const PaperProfile ptHs3_21mmTube = PaperProfile(
    paperId: 63,
    enumId: 63,
    nativeLabelId: 423,
    paperName: 'HS3_W21',
    widthDots: 120,
    lengthDots: 0,
    paperWidthDots: 148,
    paperLengthDots: 0,
    physicalWidthMm: 21,
    physicalLengthMm: 0,
    escIzWidthMm: 21,
    rightPinOffsetDots: 4,
    leftPinOffsetDots: 4,
    marginLeftDots: 14,
    marginTopDots: 14,
    feedMarginDots: 14,
    resolutionX: 180,
    resolutionY: 180,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  // --- HSe 3:1 Heat-Shrink Tube 360 DPI (`createPT36HS3PaperList`, `0x001d6000`) ---

  /// `HS3_W5` (5.2mm HSe 3:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs3_5mmTube = PaperProfile(
    paperId: 60,
    enumId: 60,
    nativeLabelId: 420,
    paperName: 'HS3_W5',
    widthDots: 40,
    lengthDots: 0,
    paperWidthDots: 74,
    paperLengthDots: 0,
    physicalWidthMm: 5,
    physicalLengthMm: 0,
    escIzWidthMm: 5,
    rightPinOffsetDots: 252,
    leftPinOffsetDots: 268,
    marginLeftDots: 17,
    marginTopDots: 0,
    feedMarginDots: 0,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W9` (9.0mm HSe 3:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs3_9mmTube = PaperProfile(
    paperId: 61,
    enumId: 61,
    nativeLabelId: 421,
    paperName: 'HS3_W9',
    widthDots: 88,
    lengthDots: 0,
    paperWidthDots: 128,
    paperLengthDots: 0,
    physicalWidthMm: 9,
    physicalLengthMm: 0,
    escIzWidthMm: 9,
    rightPinOffsetDots: 228,
    leftPinOffsetDots: 244,
    marginLeftDots: 20,
    marginTopDots: 0,
    feedMarginDots: 0,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W11` (11.2mm HSe 3:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs3_11mmTube = PaperProfile(
    paperId: 62,
    enumId: 62,
    nativeLabelId: 422,
    paperName: 'HS3_W11',
    widthDots: 100,
    lengthDots: 0,
    paperWidthDots: 160,
    paperLengthDots: 0,
    physicalWidthMm: 11,
    physicalLengthMm: 0,
    escIzWidthMm: 11,
    rightPinOffsetDots: 222,
    leftPinOffsetDots: 238,
    marginLeftDots: 30,
    marginTopDots: 0,
    feedMarginDots: 0,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W21` (21.0mm HSe 3:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs3_21mmTube = PaperProfile(
    paperId: 63,
    enumId: 63,
    nativeLabelId: 423,
    paperName: 'HS3_W21',
    widthDots: 240,
    lengthDots: 0,
    paperWidthDots: 298,
    paperLengthDots: 0,
    physicalWidthMm: 21,
    physicalLengthMm: 0,
    escIzWidthMm: 21,
    rightPinOffsetDots: 152,
    leftPinOffsetDots: 168,
    marginLeftDots: 29,
    marginTopDots: 0,
    feedMarginDots: 0,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  /// `HS3_W31` (31.0mm HSe 3:1 Heat-Shrink Tube, 360 DPI PT36).
  static const PaperProfile pt36Hs3_31mmTube = PaperProfile(
    paperId: 64,
    enumId: 64,
    nativeLabelId: 424,
    paperName: 'HS3_W31',
    widthDots: 360,
    lengthDots: 0,
    paperWidthDots: 440,
    paperLengthDots: 0,
    physicalWidthMm: 31,
    physicalLengthMm: 0,
    escIzWidthMm: 31,
    rightPinOffsetDots: 92,
    leftPinOffsetDots: 108,
    marginLeftDots: 40,
    marginTopDots: 0,
    feedMarginDots: 0,
    resolutionX: 360,
    resolutionY: 360,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x17,
  );

  // ===========================================================================
  // 7. PJ Series (PocketJet 300 DPI & 200 DPI Cut-Sheet, Roll, Perforated Roll)
  //    Sources:
  //    - `PaperBuilder::createPJPaperList` (`0x001db7c0`) & `_old` (`0x001bc5a0`)
  //    - `PaperBuilder::createPJRollPaperList` (`0x001db920`) & `_old` (`0x001be720`)
  //    - `PaperBuilder::createPJPerforatedRollPaperList` (`0x001db660`) & `_old` (`0x001ba3f0`)
  //    - `PaperBuilder::createPJPaper` (`0x001d7ce0`)
  // ===========================================================================

  /// `A4` Cut-Sheet (210mm x 297mm, 300 DPI PJ).
  static const PaperProfile pjA4Sheet = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 2400,
    lengthDots: 3300,
    paperWidthDots: 2480,
    paperLengthDots: 3507,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 40,
    marginTopDots: 30,
    feedMarginDots: 0,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `A5` Cut-Sheet (148mm x 210mm, 300 DPI PJ).
  static const PaperProfile pjA5Sheet = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1668,
    lengthDots: 2289,
    paperWidthDots: 1748,
    paperLengthDots: 2480,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    marginLeftDots: 40,
    marginRightDots: 40,
    marginTopDots: 30,
    feedMarginDots: 30,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Cut-Sheet (210mm x 148mm, 300 DPI PJ).
  static const PaperProfile pjA5LandscapeSheet = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 2400,
    lengthDots: 1566,
    paperWidthDots: 2480,
    paperLengthDots: 1748,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 40,
    marginRightDots: 40,
    marginTopDots: 152,
    feedMarginDots: 152,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Cut-Sheet (215.9mm x 279.4mm, 300 DPI PJ).
  static const PaperProfile pjLetterSheet = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 2464,
    lengthDots: 3200,
    paperWidthDots: 2550,
    paperLengthDots: 3300,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 43,
    marginTopDots: 30,
    feedMarginDots: 30,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Cut-Sheet (215.9mm x 355.6mm, 300 DPI PJ).
  static const PaperProfile pjLegalSheet = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 2464,
    lengthDots: 4100,
    paperWidthDots: 2550,
    paperLengthDots: 4200,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 43,
    marginTopDots: 30,
    feedMarginDots: 30,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `CUSTOM` Roll/Sheet (2464 x 65535 dots, 300 DPI PJ).
  static const PaperProfile pjCustomPaper = PaperProfile(
    paperId: 254,
    enumId: 254,
    nativeLabelId: 0,
    paperName: 'CUSTOM',
    widthDots: 2464,
    lengthDots: 65535,
    paperWidthDots: 2464,
    paperLengthDots: 65535,
    physicalWidthMm: 210,
    physicalLengthMm: 0,
    feedMarginDots: 0,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // --- PJ 300 DPI Continuous Roll Variants (`createPJRollPaperList`, `0x001db920`) ---

  /// `A4` Continuous Roll (210mm x 297mm, 300 DPI PJ).
  static const PaperProfile pjA4Roll = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 2400,
    lengthDots: 3297,
    paperWidthDots: 2480,
    paperLengthDots: 3507,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 40,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5` Continuous Roll (148mm x 210mm, 300 DPI PJ).
  static const PaperProfile pjA5Roll = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1668,
    lengthDots: 2270,
    paperWidthDots: 1748,
    paperLengthDots: 2480,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    marginLeftDots: 40,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Continuous Roll (210mm x 148mm, 300 DPI PJ).
  static const PaperProfile pjA5LandscapeRoll = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 2400,
    lengthDots: 1538,
    paperWidthDots: 2480,
    paperLengthDots: 1748,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 40,
    marginTopDots: 70,
    feedMarginDots: 70,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Continuous Roll (215.9mm x 279.4mm, 300 DPI PJ).
  static const PaperProfile pjLetterRoll = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 2464,
    lengthDots: 3090,
    paperWidthDots: 2550,
    paperLengthDots: 3300,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 43,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Continuous Roll (215.9mm x 355.6mm, 300 DPI PJ).
  static const PaperProfile pjLegalRoll = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 2464,
    lengthDots: 3990,
    paperWidthDots: 2550,
    paperLengthDots: 4200,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 43,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // --- PJ 300 DPI Perforated Roll Variants (`createPJPerforatedRollPaperList`, `0x001db660`) ---

  /// `A4` Perforated Roll (210mm x 297mm, 300 DPI PJ).
  static const PaperProfile pjA4PerforatedRoll = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 2400,
    lengthDots: 3177,
    paperWidthDots: 2480,
    paperLengthDots: 3507,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 40,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5` Perforated Roll (148mm x 210mm, 300 DPI PJ).
  static const PaperProfile pjA5PerforatedRoll = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1668,
    lengthDots: 2150,
    paperWidthDots: 1748,
    paperLengthDots: 2480,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    rightPinOffsetDots: 40,
    marginLeftDots: 40,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Perforated Roll (210mm x 148mm, 300 DPI PJ).
  static const PaperProfile pjA5LandscapePerforatedRoll = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 2400,
    lengthDots: 1418,
    paperWidthDots: 2480,
    paperLengthDots: 1748,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 40,
    marginTopDots: 190,
    feedMarginDots: 190,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Perforated Roll (215.9mm x 279.4mm, 300 DPI PJ).
  static const PaperProfile pjLetterPerforatedRoll = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 2464,
    lengthDots: 2970,
    paperWidthDots: 2550,
    paperLengthDots: 3300,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 43,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Perforated Roll (215.9mm x 355.6mm, 300 DPI PJ).
  static const PaperProfile pjLegalPerforatedRoll = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 2464,
    lengthDots: 3870,
    paperWidthDots: 2550,
    paperLengthDots: 4200,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 43,
    marginTopDots: 140,
    feedMarginDots: 140,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // --- PJ 200 DPI Cut-Sheet Variants (`createPJPaperList` + `createPJPaper` at `0x001d7ce0`) ---

  /// `A4` Cut-Sheet (210mm x 297mm, 200 DPI PJ).
  static const PaperProfile pj200A4Sheet = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 1600,
    lengthDots: 2200,
    paperWidthDots: 1653,
    paperLengthDots: 2338,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 27,
    marginTopDots: 20,
    feedMarginDots: 20,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `A5` Cut-Sheet (148mm x 210mm, 200 DPI PJ).
  static const PaperProfile pj200A5Sheet = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1111,
    lengthDots: 1526,
    paperWidthDots: 1165,
    paperLengthDots: 1653,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    marginLeftDots: 27,
    marginTopDots: 20,
    feedMarginDots: 20,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Cut-Sheet (210mm x 148mm, 200 DPI PJ).
  static const PaperProfile pj200A5LandscapeSheet = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 1600,
    lengthDots: 1044,
    paperWidthDots: 1653,
    paperLengthDots: 1165,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 27,
    marginTopDots: 101,
    feedMarginDots: 101,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Cut-Sheet (215.9mm x 279.4mm, 200 DPI PJ).
  static const PaperProfile pj200LetterSheet = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 1632,
    lengthDots: 2133,
    paperWidthDots: 1700,
    paperLengthDots: 2200,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 34,
    marginTopDots: 20,
    feedMarginDots: 20,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Cut-Sheet (215.9mm x 355.6mm, 200 DPI PJ).
  static const PaperProfile pj200LegalSheet = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 1632,
    lengthDots: 2733,
    paperWidthDots: 1700,
    paperLengthDots: 2800,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 34,
    marginTopDots: 20,
    feedMarginDots: 20,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `CUSTOM` Roll/Sheet (1632 x 65535 dots, 200 DPI PJ).
  static const PaperProfile pj200CustomPaper = PaperProfile(
    paperId: 254,
    enumId: 254,
    nativeLabelId: 0,
    paperName: 'CUSTOM',
    widthDots: 1632,
    lengthDots: 65535,
    paperWidthDots: 1632,
    paperLengthDots: 65535,
    physicalWidthMm: 210,
    physicalLengthMm: 0,
    feedMarginDots: 0,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // --- PJ 200 DPI Continuous Roll Variants (`createPJRollPaperList` + `createPJPaper` at `0x001d7ce0`) ---

  /// `A4` Continuous Roll (210mm x 297mm, 200 DPI PJ).
  static const PaperProfile pj200A4Roll = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 1600,
    lengthDots: 2198,
    paperWidthDots: 1653,
    paperLengthDots: 2338,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 27,
    marginTopDots: 93,
    feedMarginDots: 93,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5` Continuous Roll (148mm x 210mm, 200 DPI PJ).
  static const PaperProfile pj200A5Roll = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1111,
    lengthDots: 1520,
    paperWidthDots: 1165,
    paperLengthDots: 1653,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    marginLeftDots: 27,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Continuous Roll (210mm x 148mm, 200 DPI PJ).
  static const PaperProfile pj200A5LandscapeRoll = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 1600,
    lengthDots: 1032,
    paperWidthDots: 1653,
    paperLengthDots: 1165,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 27,
    marginTopDots: 47,
    feedMarginDots: 47,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Continuous Roll (215.9mm x 279.4mm, 200 DPI PJ).
  static const PaperProfile pj200LetterRoll = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 1632,
    lengthDots: 2067,
    paperWidthDots: 1700,
    paperLengthDots: 2200,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 34,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Continuous Roll (215.9mm x 355.6mm, 200 DPI PJ).
  static const PaperProfile pj200LegalRoll = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 1632,
    lengthDots: 2667,
    paperWidthDots: 1700,
    paperLengthDots: 2800,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 34,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // --- PJ 200 DPI Perforated Roll Variants (`createPJPerforatedRollPaperList` + `createPJPaper` at `0x001d7ce0`) ---

  /// `A4` Perforated Roll (210mm x 297mm, 200 DPI PJ).
  static const PaperProfile pj200A4PerforatedRoll = PaperProfile(
    paperId: 1,
    enumId: 1,
    nativeLabelId: 0,
    paperName: 'A4',
    widthDots: 1600,
    lengthDots: 2118,
    paperWidthDots: 1653,
    paperLengthDots: 2338,
    physicalWidthMm: 210,
    physicalLengthMm: 297,
    marginLeftDots: 27,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5` Perforated Roll (148mm x 210mm, 200 DPI PJ).
  static const PaperProfile pj200A5PerforatedRoll = PaperProfile(
    paperId: 2,
    enumId: 2,
    nativeLabelId: 0,
    paperName: 'A5',
    widthDots: 1111,
    lengthDots: 1433,
    paperWidthDots: 1165,
    paperLengthDots: 1653,
    physicalWidthMm: 148,
    physicalLengthMm: 210,
    marginLeftDots: 27,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `A5_LANDSCAPE` Perforated Roll (210mm x 148mm, 200 DPI PJ).
  static const PaperProfile pj200A5LandscapePerforatedRoll = PaperProfile(
    paperId: 3,
    enumId: 3,
    nativeLabelId: 0,
    paperName: 'A5_LANDSCAPE',
    widthDots: 1600,
    lengthDots: 945,
    paperWidthDots: 1653,
    paperLengthDots: 1165,
    physicalWidthMm: 210,
    physicalLengthMm: 148,
    marginLeftDots: 27,
    marginTopDots: 134,
    feedMarginDots: 134,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LETTER` Perforated Roll (215.9mm x 279.4mm, 200 DPI PJ).
  static const PaperProfile pj200LetterPerforatedRoll = PaperProfile(
    paperId: 4,
    enumId: 4,
    nativeLabelId: 0,
    paperName: 'LETTER',
    widthDots: 1632,
    lengthDots: 1980,
    paperWidthDots: 1700,
    paperLengthDots: 2200,
    physicalWidthMm: 216,
    physicalLengthMm: 279,
    marginLeftDots: 34,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  /// `LEGAL` Perforated Roll (215.9mm x 355.6mm, 200 DPI PJ).
  static const PaperProfile pj200LegalPerforatedRoll = PaperProfile(
    paperId: 5,
    enumId: 5,
    nativeLabelId: 0,
    paperName: 'LEGAL',
    widthDots: 1632,
    lengthDots: 2580,
    paperWidthDots: 1700,
    paperLengthDots: 2800,
    physicalWidthMm: 216,
    physicalLengthMm: 356,
    marginLeftDots: 34,
    marginTopDots: 86,
    feedMarginDots: 86,
    resolutionX: 200,
    resolutionY: 200,
    isDieCut: false,
    isRoll: true,
    mediaTypeByte: 0x00,
  );

  // ===========================================================================
  // 8. MW Series (MPrint A7 & A6 Cut-Sheet) & RJ / TD Default Roll
  //    Sources:
  //    - `PaperBuilder::createA7PaperList` (`0x001c0570`)
  //    - `PaperBuilder::createA6PPaperList` (`0x001c09d0`)
  // ===========================================================================

  /// `A7` Cut-Sheet (74mm x 105mm, MW-140BT / 145BT / 145MFi / 170).
  static const PaperProfile mwA7Sheet = PaperProfile(
    paperId: 6,
    enumId: 6,
    nativeLabelId: 0,
    paperName: 'A7',
    widthDots: 816,
    lengthDots: 1180,
    paperWidthDots: 874,
    paperLengthDots: 1240,
    physicalWidthMm: 74,
    physicalLengthMm: 105,
    marginLeftDots: 29,
    marginTopDots: 30,
    feedMarginDots: 30,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `A6` Cut-Sheet (105mm x 148mm, MW-260 / 260MFi / 270).
  static const PaperProfile mwA6Sheet = PaperProfile(
    paperId: 7,
    enumId: 7,
    nativeLabelId: 0,
    paperName: 'A6',
    widthDots: 1152,
    lengthDots: 1660,
    paperWidthDots: 1240,
    paperLengthDots: 1748,
    physicalWidthMm: 105,
    physicalLengthMm: 148,
    marginLeftDots: 44,
    marginTopDots: 44,
    feedMarginDots: 44,
    resolutionX: 300,
    resolutionY: 300,
    isDieCut: false,
    isRoll: false,
    mediaTypeByte: 0x00,
  );

  /// `RJ_W102` (102mm Continuous Roll default for RJ/TD series).
  static const PaperProfile rj102mmRoll = PaperProfile(
    paperId: 301,
    enumId: 301,
    nativeLabelId: 301,
    paperName: 'RJ_W102',
    widthDots: 832,
    lengthDots: 0,
    paperWidthDots: 832,
    paperLengthDots: 0,
    physicalWidthMm: 102,
    physicalLengthMm: 0,
    feedMarginDots: 24,
    resolutionX: 203,
    resolutionY: 203,
    isDieCut: false,
    isRoll: true,
  );

  // ===========================================================================
  // 9. Aggregate Builder Lists (Matching `PaperBuilder::create*PaperList`)
  // ===========================================================================

  /// All 29 profiles from `PaperBuilder::createQL1000PaperList` (`0x001c10f0`).
  static const List<PaperProfile> ql1000PaperList = <PaperProfile>[
    ql62mmContinuous,
    ql62x29DieCut,
    ql62x100DieCut,
    ql102mmContinuous,
    ql103mmContinuous,
    ql1000W17H54DieCut,
    ql1000W17H87DieCut,
    ql1000W23H23DieCut,
    ql1000W29H42DieCut,
    ql1000W29H90DieCut,
    ql1000W38H90DieCut,
    ql1000W39H48DieCut,
    ql1000W52H29DieCut,
    ql1000W60H86DieCut,
    ql102x51DieCut,
    ql102x152DieCut,
    ql103x164DieCut,
    qlDt90mmContinuous,
    qlDt102mmContinuous,
    qlDt102x51DieCut,
    qlDt102x152DieCut,
    ql1000W12Continuous,
    ql1000W29Continuous,
    ql1000W38Continuous,
    ql1000W50Continuous,
    ql1000W54Continuous,
    ql1000W12DiaDieCut,
    ql1000W24DiaDieCut,
    ql1000W58DiaDieCut,
  ];

  /// All 24 profiles from `PaperBuilder::createQLPaperList` (`0x001c5510`) +
  /// `PaperBuilder::createQL2ColorPaperList` (`0x001c8b10`).
  static const List<PaperProfile> qlStandardPaperList = <PaperProfile>[
    ql700W62Continuous,
    ql700W62x29DieCut,
    ql700W62x100DieCut,
    qlW17H54DieCut,
    qlW17H87DieCut,
    qlW23H23DieCut,
    qlW29H42DieCut,
    qlW29H90DieCut,
    qlW38H90DieCut,
    qlW39H48DieCut,
    qlW52H29DieCut,
    qlW54H29DieCut,
    qlW60H86DieCut,
    qlW12Continuous,
    qlW29Continuous,
    qlW38Continuous,
    qlW50Continuous,
    qlW54Continuous,
    ql62mmRedBlackContinuous,
    qlW12DiaDieCut,
    qlW24DiaDieCut,
    qlW58DiaDieCut,
    qlW62H60DieCut,
    qlW62H75DieCut,
  ];

  /// All 11 profiles from `PaperBuilder::createPTPaperList` (`0x001c8ff0`).
  static const List<PaperProfile> ptStandardPaperList = <PaperProfile>[
    pt12mmTape,
    pt24mmTape,
    pt3_5mmTape,
    pt6mmTape,
    pt9mmTape,
    pt18mmTape,
    ptHs6mmTube,
    ptHs9mmTube,
    ptHs12mmTube,
    ptHs18mmTube,
    ptHs24mmTube,
  ];

  /// All 9 profiles from `PaperBuilder::createPT18PaperList` (`0x001ca9b0`).
  static const List<PaperProfile> pt18PaperList = <PaperProfile>[
    pt12mmTape,
    pt3_5mmTape,
    pt6mmTape,
    pt9mmTape,
    pt18mmTape,
    ptHs6mmTube,
    ptHs9mmTube,
    ptHs12mmTube,
    ptHs18mmTube,
  ];

  /// All 4 profiles from `PaperBuilder::createPT3PaperList` (`0x001d0260`).
  static const List<PaperProfile> pt3PaperList = <PaperProfile>[
    pt3W12mmTape,
    pt3W3_5mmTape,
    pt6mmTape,
    pt9mmTape,
  ];

  /// All 12 profiles from `PaperBuilder::createPT36PaperList` (`0x001cc440`).
  static const List<PaperProfile> pt36PaperList = <PaperProfile>[
    pt36W12mmTape,
    pt36W24mmTape,
    pt36W3_5mmTape,
    pt36W6mmTape,
    pt36W9mmTape,
    pt36W18mmTape,
    pt36W36mmTape,
    pt36Hs6mmTube,
    pt36Hs9mmTube,
    pt36Hs12mmTube,
    pt36Hs18mmTube,
    pt36Hs24mmTube,
  ];

  /// All 7 profiles from `PaperBuilder::createPTCUBE3PaperList` (`0x001d1410`).
  static const List<PaperProfile> ptCube3PaperList = <PaperProfile>[
    pt36W12mmTape,
    pt36W24mmTape,
    pt36W3_5mmTape,
    pt36W6mmTape,
    pt36W9mmTape,
    pt36W18mmTape,
    pt36W36mmTape,
  ];

  /// All 7 profiles from `PaperBuilder::createPT9000PaperList` (`0x001d3130`).
  static const List<PaperProfile> pt9000PaperList = <PaperProfile>[
    pt9000W12mmTape,
    pt9000W24mmTape,
    pt9000W3_5mmTape,
    pt9000W6mmTape,
    pt9000W9mmTape,
    pt9000W18mmTape,
    pt9000W36mmTape,
  ];

  /// All 7 profiles from `PaperBuilder::createTubePaperList` (`0x001ce060`).
  static const List<PaperProfile> ptTubePaperList = <PaperProfile>[
    ptTubeR2_5mm,
    ptTubeR3_0mm,
    ptTubeR3_5mm,
    ptTubeR4_0mm,
    ptTubeR5_0mm,
    ptTubeR6_0mm,
    ptTubeR6_5mm,
  ];

  /// All 4 profiles from `PaperBuilder::createPTHS3PaperList` (`0x001d4e50`).
  static const List<PaperProfile> ptHs3PaperList = <PaperProfile>[
    ptHs3_5mmTube,
    ptHs3_9mmTube,
    ptHs3_11mmTube,
    ptHs3_21mmTube,
  ];

  /// All 5 profiles from `PaperBuilder::createPT36HS3PaperList` (`0x001d6000`).
  static const List<PaperProfile> pt36Hs3PaperList = <PaperProfile>[
    pt36Hs3_5mmTube,
    pt36Hs3_9mmTube,
    pt36Hs3_11mmTube,
    pt36Hs3_21mmTube,
    pt36Hs3_31mmTube,
  ];

  /// All 6 300-DPI Cut-Sheet profiles from `PaperBuilder::createPJPaperList` (`0x001db7c0`).
  static const List<PaperProfile> pj300SheetPaperList = <PaperProfile>[
    pjA4Sheet,
    pjA5Sheet,
    pjA5LandscapeSheet,
    pjLetterSheet,
    pjLegalSheet,
    pjCustomPaper,
  ];

  /// All 6 300-DPI Continuous Roll profiles from `PaperBuilder::createPJRollPaperList` (`0x001db920`).
  static const List<PaperProfile> pj300RollPaperList = <PaperProfile>[
    pjA4Roll,
    pjA5Roll,
    pjA5LandscapeRoll,
    pjLetterRoll,
    pjLegalRoll,
    pjCustomPaper,
  ];

  /// All 6 300-DPI Perforated Roll profiles from `PaperBuilder::createPJPerforatedRollPaperList` (`0x001db660`).
  static const List<PaperProfile> pj300PerforatedRollPaperList = <PaperProfile>[
    pjA4PerforatedRoll,
    pjA5PerforatedRoll,
    pjA5LandscapePerforatedRoll,
    pjLetterPerforatedRoll,
    pjLegalPerforatedRoll,
    pjCustomPaper,
  ];

  /// All 6 200-DPI Cut-Sheet profiles from `PaperBuilder::createPJPaperList_old` (`0x001bc5a0`).
  static const List<PaperProfile> pj200SheetPaperList = <PaperProfile>[
    pj200A4Sheet,
    pj200A5Sheet,
    pj200A5LandscapeSheet,
    pj200LetterSheet,
    pj200LegalSheet,
    pj200CustomPaper,
  ];

  /// All 6 200-DPI Continuous Roll profiles from `PaperBuilder::createPJRollPaperList_old` (`0x001be720`).
  static const List<PaperProfile> pj200RollPaperList = <PaperProfile>[
    pj200A4Roll,
    pj200A5Roll,
    pj200A5LandscapeRoll,
    pj200LetterRoll,
    pj200LegalRoll,
    pj200CustomPaper,
  ];

  /// All 6 200-DPI Perforated Roll profiles from `PaperBuilder::createPJPerforatedRollPaperList_old` (`0x001ba3f0`).
  static const List<PaperProfile> pj200PerforatedRollPaperList = <PaperProfile>[
    pj200A4PerforatedRoll,
    pj200A5PerforatedRoll,
    pj200A5LandscapePerforatedRoll,
    pj200LetterPerforatedRoll,
    pj200LegalPerforatedRoll,
    pj200CustomPaper,
  ];

  /// Complete catalog of all defined [PaperProfile] constants in [PaperDatabase].
  static const List<PaperProfile> allProfiles = <PaperProfile>[
    ...ql1000PaperList,
    ...qlStandardPaperList,
    ...ptStandardPaperList,
    ...pt3PaperList,
    ...pt36PaperList,
    ...pt9000PaperList,
    ...ptTubePaperList,
    ptFle21x45Label,
    ...ptHs3PaperList,
    ...pt36Hs3PaperList,
    ...pj300SheetPaperList,
    ...pj300RollPaperList,
    ...pj300PerforatedRollPaperList,
    ...pj200SheetPaperList,
    ...pj200RollPaperList,
    ...pj200PerforatedRollPaperList,
    mwA7Sheet,
    mwA6Sheet,
    rj102mmRoll,
  ];

  /// Lists supported paper profiles for [modelId] (`PaperBuilder::createPaperList`, `0x001dba70` /
  /// `getPaperList`, `0x001a8880`).
  ///
  /// Uses the exact C++ `PrinterSpec.paperKindFlags` (`*(uint *)(spec + 0xf0)`) bitmask
  /// parsed by `PrinterSpecBuilder::parsePaperKind` (`0x001dfaf0`).
  /// For PJ series models (`0x00000004`), [pjPaperKind] selects the paper feed mode
  /// (`*(int *)(option + 0x184)` in `createPaperList`):
  /// - `1`: Continuous Roll (`createPJRollPaperList`)
  /// - `2`: Cut-Sheet (`createPJPaperList`, default)
  /// - `3`: Perforated Roll (`createPJPerforatedRollPaperList`)
  static List<PaperProfile> getPaperList(
    int modelId, {
    int pjPaperKind = 2,
  }) {
    final spec = PrinterSpec.forModel(modelId);
    final flags = spec.paperKindFlags;

    if (flags != 0) {
      final result = <PaperProfile>[];
      if ((flags & 0x00001) != 0) {
        result.add(mwA7Sheet);
      }
      if ((flags & 0x00002) != 0) {
        result.add(mwA6Sheet);
      }
      if ((flags & 0x00004) != 0) {
        final is300 = spec.resolutionX == 300;
        if (pjPaperKind == 3) {
          result.addAll(
            is300 ? pj300PerforatedRollPaperList : pj200PerforatedRollPaperList,
          );
        } else if (pjPaperKind == 1) {
          result.addAll(is300 ? pj300RollPaperList : pj200RollPaperList);
        } else {
          result.addAll(is300 ? pj300SheetPaperList : pj200SheetPaperList);
        }
      }
      if ((flags & 0x00010) != 0) {
        // createQLPaperList + createQL2ColorPaperList
        result.addAll(qlStandardPaperList);
      }
      if ((flags & 0x00020) != 0) {
        result.addAll(ptStandardPaperList);
      }
      if ((flags & 0x00040) != 0) {
        result.addAll(pt3PaperList);
      }
      if ((flags & 0x00080) != 0) {
        result.addAll(pt36PaperList);
      }
      if ((flags & 0x00100) != 0) {
        result.addAll(ptTubePaperList);
      }
      if ((flags & 0x00200) != 0) {
        result.add(ptFle21x45Label);
      }
      if ((flags & 0x00400) != 0) {
        result.addAll(ql1000PaperList);
      }
      if ((flags & 0x00800) != 0) {
        result.addAll(ptCube3PaperList);
      }
      if ((flags & 0x01000) != 0) {
        result.addAll(pt18PaperList);
      }
      if ((flags & 0x04000) != 0) {
        result.addAll(pt9000PaperList);
      }
      if ((flags & 0x08000) != 0) {
        // PaperBuilder::removePT3_5mmFromPaperList (0x001d79f0) erases W3_5 (ID 18)
        result.removeWhere((p) => p.enumId == 18 || p.paperId == 18);
      }
      if ((flags & 0x10000) != 0) {
        result.addAll(ptHs3PaperList);
      }
      if ((flags & 0x20000) != 0) {
        result.addAll(pt36Hs3PaperList);
      }
      return result;
    }

    // Legacy ModelName::Number models outside enum Model 0..84 (e.g. PT-9700PC, QL-1050)
    // or RJ/TD custom paper printers (where C++ paperKind == 0):
    switch (spec.series) {
      case PrinterSeries.ql:
        return spec.printHeadPins > 720 ? ql1000PaperList : qlStandardPaperList;
      case PrinterSeries.pt:
        if (spec.modelName.contains('9700') ||
            spec.modelName.contains('9800') ||
            spec.modelName.contains('3600') ||
            spec.modelName.contains('9600') ||
            spec.modelName.contains('9500')) {
          return <PaperProfile>[
            ...pt9000PaperList,
            ptFle21x45Label,
          ];
        }
        if (spec.resolutionX == 360) {
          return <PaperProfile>[
            ...pt36PaperList,
            ...ptTubePaperList,
            ptFle21x45Label,
            ...pt36Hs3PaperList,
          ];
        }
        return ptStandardPaperList;
      case PrinterSeries.pj:
        return spec.resolutionX == 300
            ? pj300SheetPaperList
            : pj200SheetPaperList;
      case PrinterSeries.mw:
        return (spec.modelName.contains('260') || spec.modelName.contains('270'))
            ? const <PaperProfile>[mwA6Sheet]
            : const <PaperProfile>[mwA7Sheet];
      case PrinterSeries.rj:
      case PrinterSeries.td:
      case PrinterSeries.unknown:
        return const <PaperProfile>[rj102mmRoll, ql62mmContinuous];
    }
  }

  /// Legacy synthetic paper ID aliases (`101`, `248`, `251`, `259`, `260`, `263`, `275`, `276`)
  /// mapped to their canonical C++ `enumId` (`1..64`) for backward compatibility.
  static const Map<int, int> _legacyPaperIdAliases = <int, int>{
    101: 1, // A4
    248: 11, // PT W12
    251: 22, // PT W24
    259: 9, // QL W62H29
    260: 10, // QL W62H100
    263: 16, // QL W62
    275: 40, // QL W102
    276: 49, // QL W103
  };

  /// Gets the label parameters for [modelId] (`getLabelParamJNI`, `0x001a73e0`).
  ///
  /// Matches [paperId] against [PaperProfile.paperId], [PaperProfile.enumId],
  /// [PaperProfile.nativeLabelId], or legacy synthetic IDs, falling back to the
  /// model's default profile.
  static PaperProfile getLabelParam(
    int modelId, {
    int? paperId,
    int pjPaperKind = 2,
  }) {
    final list = getPaperList(modelId, pjPaperKind: pjPaperKind);
    if (paperId != null) {
      final resolvedId = _legacyPaperIdAliases[paperId] ?? paperId;
      for (final p in list) {
        if (p.paperId == paperId ||
            p.enumId == paperId ||
            p.paperId == resolvedId ||
            p.enumId == resolvedId) {
          return p;
        }
      }
      for (final p in list) {
        if (p.nativeLabelId == paperId) return p;
      }
      for (final p in allProfiles) {
        if (p.paperId == paperId ||
            p.enumId == paperId ||
            p.paperId == resolvedId ||
            p.enumId == resolvedId) {
          return p;
        }
      }
    }
    return list.first;
  }

  /// Identifies the [PaperProfile] currently loaded in the printer for [modelId]
  /// from its 32-byte status packet fields (`PrintStatusManager::getLabelInfo` at `0x001eca00`).
  ///
  /// Returns `null` if no media is loaded or if the loaded media does not match any
  /// profile in [getPaperList] for [modelId].
  static PaperProfile? detectLoadedPaper(
    int modelId, {
    required int mediaWidthMm,
    required int mediaLengthMm,
    required int mediaType,
    int inkColorByte = 0,
  }) {
    if ((mediaWidthMm == 0 && mediaLengthMm == 0) ||
        mediaType == 0 ||
        mediaType == 0xFF) {
      return null;
    }

    final candidates = getPaperList(modelId);
    PaperProfile? match;
    for (final p in candidates) {
      // Skip PVC tube profiles (29..36), which do not use cassette width/length
      if (p.paperId >= 29 && p.paperId <= 36) {
        continue;
      }
      final widthOk =
          mediaWidthMm == p.escIzWidthMm || mediaWidthMm == p.physicalWidthMm;
      final lengthOk = mediaLengthMm == p.physicalLengthMm ||
          mediaLengthMm == p.escIzLengthMm;
      if (!widthOk || !lengthOk) continue;

      // Media type checks from PrintStatusManager::getLabelInfo (0x001eca00 lines 313-315)
      if (mediaType == 0x11) {
        // 2:1 Heat-Shrink Tube
        if (p.mediaTypeByte != 0x11) continue;
      } else if (mediaType == 0x17) {
        // 3:1 Heat-Shrink Tube
        if (p.mediaTypeByte != 0x17) continue;
      } else if (p.mediaTypeByte == 0x11 || p.mediaTypeByte == 0x17) {
        continue;
      } else if (mediaType == 0x13 || mediaType == 0x16) {
        // FLe Flexible ID
        if (p.paperId != 37) continue;
      } else if (mediaType == 0x8A || mediaType == 0x8B) {
        // QL-1115NWB center-pin DT media
        if (p.mediaTypeByte != mediaType) continue;
      } else if (p.mediaTypeByte == 0x8A || p.mediaTypeByte == 0x8B) {
        continue;
      }

      // Two-color Red/Black (W62RB, paperId 38) vs Monochrome (W62, paperId 16)
      final isTwoColorMedia = mediaType == 0x81 || inkColorByte == 0x81;
      if (p.paperId == 38 && !isTwoColorMedia) continue;
      if (p.paperId != 38 && isTwoColorMedia) continue;

      match = p;
    }
    return match;
  }
}

