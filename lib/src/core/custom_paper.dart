import 'dart:typed_data';
import 'c_parity_extensions.dart';
import 'model_registry.dart';

/// Unit of length for custom paper dimensions (`com.brother.ptouch.sdk.Unit`,
/// `br::custom_paper::InfoParametersDefault::UnitOfLength` at `0x002a8c70`).
enum CustomPaperUnit {
  /// Inches (`Unit.Inch`, native `UnitOfLength = 1`).
  inch(1),

  /// Millimeters (`Unit.Mm`, native `UnitOfLength = 2`).
  mm(2);

  /// Native `UnitOfLength` integer (`1` = Inch, `2` = Mm).
  final int code;
  const CustomPaperUnit(this.code);

  // ignore: constant_identifier_names
  static const CustomPaperUnit Inch = CustomPaperUnit.inch;
  // ignore: constant_identifier_names
  static const CustomPaperUnit Mm = CustomPaperUnit.mm;
}

/// Legacy alias for [CustomPaperUnit] matching `com.brother.ptouch.sdk.Unit`.
typedef Unit = CustomPaperUnit;

/// Paper kind for custom paper definitions (`com.brother.ptouch.sdk.PaperKind`,
/// `br::custom_paper::InfoParametersDefault::PaperKind` at `0x002a8cf0`).
enum CustomPaperKind {
  /// Continuous roll paper (`PaperKind.ROLL`, native `PaperKind = 1`, `sensingType = 0x00`).
  roll(1, 0x00),

  /// Die-cut label paper (`PaperKind.DIE_CUT`, native `PaperKind = 2`, `sensingType = 0x01`).
  dieCut(2, 0x01),

  /// Roll paper with black marks (`PaperKind.MARKED_ROLL`, native `PaperKind = 3`, `sensingType = 0x02`).
  markedRoll(3, 0x02);

  /// Native `PaperKind` integer (`1` = Roll, `2` = DieCut, `3` = MarkRoll).
  final int code;

  /// Native `sensingType` byte at `ESC i U w 0x01` payload offset `+121` (`0x79`)
  /// from lookup table at `0x00258ac0`.
  final int sensingTypeByte;

  const CustomPaperKind(this.code, this.sensingTypeByte);

  // ignore: constant_identifier_names
  static const CustomPaperKind ROLL = CustomPaperKind.roll;
  // ignore: constant_identifier_names
  static const CustomPaperKind DIE_CUT = CustomPaperKind.dieCut;
  // ignore: constant_identifier_names
  static const CustomPaperKind MARKED_ROLL = CustomPaperKind.markedRoll;
}

/// Legacy alias for [CustomPaperKind] matching `com.brother.ptouch.sdk.PaperKind`.
typedef PaperKind = CustomPaperKind;

/// Hardware PTD profile for a printer model supporting custom paper
/// (`br::PTDFileParser::readPTDFileParrametersFromData` at `0x002aa1e0` and
/// `br::custom_paper::InfoParametersData::getSeriesCodeAndModelCode` at `0x002a75c0`).
class CustomPaperModelPtdSpec {
  final int modelId;
  final String deviceName;
  final int seriesCode;
  final int modelCode;
  final int headPinNum;
  final int resolutionX;
  final int resolutionY;
  final int sensorId;
  final int energyRank;
  final int headDivide;
  final int dieStartPlus;
  final int markNoChkValu;
  final double defaultLeftMarginMm;
  final double defaultRightMarginMm;
  final double defaultTopMarginMm;
  final double defaultBottomMarginMm;

  const CustomPaperModelPtdSpec({
    required this.modelId,
    required this.deviceName,
    required this.seriesCode,
    required this.modelCode,
    required this.headPinNum,
    required this.resolutionX,
    required this.resolutionY,
    this.sensorId = 63,
    required this.energyRank,
    this.headDivide = 0,
    this.dieStartPlus = 0,
    this.markNoChkValu = 0,
    this.defaultLeftMarginMm = 1.5,
    this.defaultRightMarginMm = 1.5,
    this.defaultTopMarginMm = 3.0,
    this.defaultBottomMarginMm = 3.0,
  });

  /// Exact PTD specifications extracted from `ptd/*.txt` in the official Brother SDK
  /// (`bsr323ad.txt`, `bsr325ad.txt`, `bsr403ad.txt`, `bsr403aiad.txt`, `bsr404ad.txt`,
  /// `bsr423ad.txt`, `bsr425ad.txt`, `bst40ad.txt`, `bst41nad.txt`, `bst441ad.txt`,
  /// `bst442ad.txt`, `bst451ad.txt`, `bst452ad.txt`, `bst455ad.txt`) plus fallback
  /// entries for RJ-2000/3000/TD-2000 models.
  static const Map<int, CustomPaperModelPtdSpec> _byModelId =
      <int, CustomPaperModelPtdSpec>{
    13: CustomPaperModelPtdSpec(
      modelId: 13,
      deviceName: 'Brother RJ-4030',
      seriesCode: 0x37,
      modelCode: 0x31,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 6,
    ),
    14: CustomPaperModelPtdSpec(
      modelId: 14,
      deviceName: 'Brother RJ-4040',
      seriesCode: 0x37,
      modelCode: 0x32,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 6,
    ),
    15: CustomPaperModelPtdSpec(
      modelId: 15,
      deviceName: 'Brother RJ-3150',
      seriesCode: 0x37,
      modelCode: 0x34,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    16: CustomPaperModelPtdSpec(
      modelId: 16,
      deviceName: 'Brother RJ-3050',
      seriesCode: 0x37,
      modelCode: 0x33,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    20: CustomPaperModelPtdSpec(
      modelId: 20,
      deviceName: 'Brother TD-2020',
      seriesCode: 0x35,
      modelCode: 0x33,
      headPinNum: 448,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    21: CustomPaperModelPtdSpec(
      modelId: 21,
      deviceName: 'Brother TD-2120N',
      seriesCode: 0x35,
      modelCode: 0x35,
      headPinNum: 448,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    22: CustomPaperModelPtdSpec(
      modelId: 22,
      deviceName: 'Brother TD-2130N',
      seriesCode: 0x35,
      modelCode: 0x36,
      headPinNum: 672,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    25: CustomPaperModelPtdSpec(
      modelId: 25,
      deviceName: 'Brother TD-4100N',
      seriesCode: 0x35,
      modelCode: 0x32,
      headPinNum: 1296,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 2,
      headDivide: 0x0A,
      markNoChkValu: 210,
      defaultLeftMarginMm: 2.0,
      defaultRightMarginMm: 2.0,
    ),
    26: CustomPaperModelPtdSpec(
      modelId: 26,
      deviceName: 'Brother TD-4000',
      seriesCode: 0x35,
      modelCode: 0x31,
      headPinNum: 1296,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 2,
      headDivide: 0x0A,
      markNoChkValu: 210,
      defaultLeftMarginMm: 2.0,
      defaultRightMarginMm: 2.0,
    ),
    41: CustomPaperModelPtdSpec(
      modelId: 41,
      deviceName: 'Brother RJ-4030Ai',
      seriesCode: 0x37,
      modelCode: 0x35,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 6,
    ),
    45: CustomPaperModelPtdSpec(
      modelId: 45,
      deviceName: 'Brother RJ-2030',
      seriesCode: 0x37,
      modelCode: 0x36,
      headPinNum: 432,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    46: CustomPaperModelPtdSpec(
      modelId: 46,
      deviceName: 'Brother RJ-2050',
      seriesCode: 0x37,
      modelCode: 0x37,
      headPinNum: 432,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    47: CustomPaperModelPtdSpec(
      modelId: 47,
      deviceName: 'Brother RJ-2140',
      seriesCode: 0x37,
      modelCode: 0x38,
      headPinNum: 432,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    48: CustomPaperModelPtdSpec(
      modelId: 48,
      deviceName: 'Brother RJ-2150',
      seriesCode: 0x37,
      modelCode: 0x39,
      headPinNum: 432,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    49: CustomPaperModelPtdSpec(
      modelId: 49,
      deviceName: 'Brother RJ-3050Ai',
      seriesCode: 0x37,
      modelCode: 0x41,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    50: CustomPaperModelPtdSpec(
      modelId: 50,
      deviceName: 'Brother RJ-3150Ai',
      seriesCode: 0x37,
      modelCode: 0x42,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    59: CustomPaperModelPtdSpec(
      modelId: 59,
      deviceName: 'Brother RJ-4230B',
      seriesCode: 0x37,
      modelCode: 0x43,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 4,
    ),
    60: CustomPaperModelPtdSpec(
      modelId: 60,
      deviceName: 'Brother RJ-4250WB',
      seriesCode: 0x37,
      modelCode: 0x44,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 4,
    ),
    61: CustomPaperModelPtdSpec(
      modelId: 61,
      deviceName: 'Brother TD-4410D',
      seriesCode: 0x35,
      modelCode: 0x37,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 15,
    ),
    62: CustomPaperModelPtdSpec(
      modelId: 62,
      deviceName: 'Brother TD-4420DN',
      seriesCode: 0x35,
      modelCode: 0x38,
      headPinNum: 832,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 15,
    ),
    63: CustomPaperModelPtdSpec(
      modelId: 63,
      deviceName: 'Brother TD-4510D',
      seriesCode: 0x35,
      modelCode: 0x39,
      headPinNum: 1280,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    64: CustomPaperModelPtdSpec(
      modelId: 64,
      deviceName: 'Brother TD-4520DN',
      seriesCode: 0x35,
      modelCode: 0x41,
      headPinNum: 1280,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    65: CustomPaperModelPtdSpec(
      modelId: 65,
      deviceName: 'Brother TD-4550DNWB',
      seriesCode: 0x35,
      modelCode: 0x42,
      headPinNum: 1280,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    70: CustomPaperModelPtdSpec(
      modelId: 70,
      deviceName: 'Brother RJ-3230B',
      seriesCode: 0x37,
      modelCode: 0x45,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    71: CustomPaperModelPtdSpec(
      modelId: 71,
      deviceName: 'Brother RJ-3250WB',
      seriesCode: 0x37,
      modelCode: 0x46,
      headPinNum: 576,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    80: CustomPaperModelPtdSpec(
      modelId: 80,
      deviceName: 'Brother TD-2030A',
      seriesCode: 0x35,
      modelCode: 0x44,
      headPinNum: 672,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    81: CustomPaperModelPtdSpec(
      modelId: 81,
      deviceName: 'Brother TD-2125N',
      seriesCode: 0x35,
      modelCode: 0x45,
      headPinNum: 448,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    82: CustomPaperModelPtdSpec(
      modelId: 82,
      deviceName: 'Brother TD-2125NWB',
      seriesCode: 0x35,
      modelCode: 0x46,
      headPinNum: 448,
      resolutionX: 203,
      resolutionY: 203,
      energyRank: 10,
    ),
    83: CustomPaperModelPtdSpec(
      modelId: 83,
      deviceName: 'Brother TD-2135N',
      seriesCode: 0x35,
      modelCode: 0x47,
      headPinNum: 672,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
    84: CustomPaperModelPtdSpec(
      modelId: 84,
      deviceName: 'Brother TD-2135NWB',
      seriesCode: 0x35,
      modelCode: 0x48,
      headPinNum: 672,
      resolutionX: 300,
      resolutionY: 300,
      energyRank: 10,
    ),
  };

  /// Resolves the [CustomPaperModelPtdSpec] for a C++ `enum Model` [modelId],
  /// falling back to RJ-4250WB (`modelId = 60`, 832 pins @ 203 DPI) or inferring
  /// from [ModelRegistry] when a model outside the PTD table is supplied.
  static CustomPaperModelPtdSpec forModel(int? modelId) {
    if (modelId != null) {
      final exact = _byModelId[modelId];
      if (exact != null) return exact;

      final info = ModelRegistry.byId(modelId);
      if (info.id != ModelRegistry.fallbackModelId) {
        final isWideQl = info.name.contains('1050') ||
            info.name.contains('1060') ||
            info.name.contains('1100') ||
            info.name.contains('1110') ||
            info.name.contains('1115');
        final is300Dpi = info.series == PrinterSeries.ql ||
            info.name.contains('30') ||
            info.name.contains('35') ||
            info.name.contains('4000') ||
            info.name.contains('4100') ||
            info.name.contains('45');
        final dpi = is300Dpi ? 300 : 203;
        final int pins;
        if (info.series == PrinterSeries.ql) {
          pins = isWideQl ? 1296 : 720;
        } else if (info.name.contains('4000') || info.name.contains('4100')) {
          pins = 1296;
        } else if (info.name.contains('45')) {
          pins = 1280;
        } else if (info.name.contains('4')) {
          pins = 832;
        } else if (info.name.contains('3')) {
          pins = is300Dpi ? 672 : 576;
        } else {
          pins = 432;
        }
        int modelByte = 0x44;
        if (info.series == PrinterSeries.ql) {
          final idx = ModelRegistry.qlModelTable.indexOf(info.id);
          if (idx >= 0) modelByte = 0x33 + idx;
        } else if (info.series == PrinterSeries.td) {
          final idx = ModelRegistry.tdModelTable.indexOf(info.id);
          if (idx >= 0) modelByte = 0x31 + idx;
        } else if (info.series == PrinterSeries.rj) {
          final idx = ModelRegistry.rjModelTable.indexOf(info.id);
          if (idx >= 0) modelByte = 0x31 + idx;
        }
        return CustomPaperModelPtdSpec(
          modelId: info.id,
          deviceName: 'Brother ${info.name}',
          seriesCode: info.series != PrinterSeries.unknown
              ? info.series.seriesByte
              : 0x37,
          modelCode: modelByte,
          headPinNum: pins,
          resolutionX: dpi,
          resolutionY: dpi,
          energyRank: 4,
        );
      }
    }
    return _byModelId[60]!; // Default RJ-4250WB
  }
}

/// Custom Paper Dimensions, Margins & BCD Parameter Calculator.
///
/// Replaces `com.brother.ptouch.sdk.CustomPaperInfo`,
/// `br::custom_paper::InfoParametersCalculator`, and
/// `br::custom_paper::InfoCommandCreator::createCustomPaperInfoCommandAllRelated` (`0x00286d10`).
///
/// Supports both:
/// 1. The official Brother SDK factory constructors:
///    - [CustomPaperInfo.newCustomRollPaper]
///    - [CustomPaperInfo.newCustomDieCutPaper]
///    - [CustomPaperInfo.newCustomMarkRollPaper]
/// 2. Direct dot/mm construction via [CustomPaperInfo(...)].
class CustomPaperInfo {
  final String labelName;

  /// Target printer C++ `enum Model` ID (`0..84`, e.g. `60` for `RJ-4250WB`),
  /// or `null` if inferred from `PrintSettings.modelId` during printing.
  final int? modelId;

  /// Unit of length (`CustomPaperUnit.mm` / `Unit.Mm` or `CustomPaperUnit.inch` / `Unit.Inch`).
  final CustomPaperUnit unit;

  /// Paper kind (`CustomPaperKind.roll`, `CustomPaperKind.dieCut`, `CustomPaperKind.markedRoll`).
  final CustomPaperKind kind;

  /// Tape/roll width in [unit] (mm or inches).
  final double tapeWidth;

  /// Label length in [unit] (`0.0` for continuous roll).
  final double tapeLength;

  /// Right margin in [unit].
  final double rightMargin;

  /// Left margin in [unit].
  final double leftMargin;

  /// Top margin in [unit].
  final double topMargin;

  /// Bottom margin in [unit].
  final double bottomMargin;

  /// Label pitch (gap between die-cut labels) in [unit].
  final double labelPitch;

  /// Black mark vertical offset position in [unit].
  final double markPosition;

  /// Black mark height (thickness) in [unit].
  final double markHeight;

  /// Whether this instance was constructed via explicit dot dimensions ([CustomPaperInfo(...)])
  /// rather than physical float dimensions ([CustomPaperInfo.newCustomRollPaper], etc.).
  final bool _hasExplicitDots;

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
    this.modelId,
    this.unit = CustomPaperUnit.mm,
    CustomPaperKind? kind,
    double? tapeWidth,
    double? tapeLength,
    this.rightMargin = 0.0,
    this.leftMargin = 0.0,
    this.topMargin = 0.0,
    this.bottomMargin = 0.0,
    this.labelPitch = 0.0,
    this.markPosition = 0.0,
    this.markHeight = 0.0,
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
    this.paperKind = 1, // 1 = Roll (or legacy Die-cut when lengthDots > 0)
    this.sensorType = 0,
  })  : kind = kind ??
            (paperKind == 3
                ? CustomPaperKind.markedRoll
                : (paperKind == 2 || lengthDots > 0
                    ? CustomPaperKind.dieCut
                    : CustomPaperKind.roll)),
        tapeWidth = tapeWidth ?? (tapeWidthMm > 0 ? tapeWidthMm * 1.0 : 0.0),
        tapeLength = tapeLength ?? 0.0,
        _hasExplicitDots = true;

  CustomPaperInfo._fromPhysical({
    required this.modelId,
    required this.unit,
    required this.kind,
    required this.tapeWidth,
    required this.tapeLength,
    required this.rightMargin,
    required this.leftMargin,
    required this.topMargin,
    required this.bottomMargin,
    required this.labelPitch,
    required this.markPosition,
    required this.markHeight,
    required this.tapeWidthMm,
    required this.paperWidthInches,
    required this.paperLengthInches,
    required this.widthDots,
    required this.lengthDots,
    required this.pitchDots,
    required this.marginTopDots,
    required this.marginBottomDots,
    required this.marginLeftDots,
    required this.marginRightDots,
    required this.markPositionDots,
    required this.markLengthDots,
  })  : labelName = 'CUSTOM',
        paperKind = kind.code,
        sensorType = kind.sensingTypeByte,
        _hasExplicitDots = false;

  /// Resolves a model argument (which may be an `int` modelId, a `String` model name,
  /// a [PrinterModelInfo], or an enum with `.id` / `.name`) into a C++ `enum Model` ID.
  static int? _resolveModelId(Object? printerModel) {
    if (printerModel == null) return null;
    if (printerModel is int) return printerModel;
    if (printerModel is PrinterModelInfo) return printerModel.id;
    if (printerModel is String) {
      return ModelRegistry.findByName(printerModel)?.id;
    }
    try {
      final dynamic dyn = printerModel;
      final dynamic id = dyn.id;
      if (id is int) return id;
    } catch (_) {}
    try {
      final dynamic dyn = printerModel;
      final dynamic name = dyn.name;
      if (name is String) {
        final found = ModelRegistry.findByName(name);
        if (found != null) return found.id;
      }
    } catch (_) {}
    final str = printerModel.toString();
    final dotIdx = str.lastIndexOf('.');
    final token = dotIdx >= 0 ? str.substring(dotIdx + 1) : str;
    return ModelRegistry.findByName(token)?.id;
  }

  /// Creates a custom continuous roll paper definition
  /// (`CustomPaperInfo.newCustomRollPaper` in `com.brother.ptouch.sdk.CustomPaperInfo`).
  factory CustomPaperInfo.newCustomRollPaper(
    Object? printerModel,
    CustomPaperUnit unit,
    double tapeWidth,
    double rightMargin,
    double leftMargin,
    double topMargin,
  ) {
    return CustomPaperInfo._buildPhysical(
      printerModel: printerModel,
      unit: unit,
      kind: CustomPaperKind.roll,
      tapeWidth: tapeWidth,
      tapeLength: 0.0,
      rightMargin: rightMargin,
      leftMargin: leftMargin,
      topMargin: topMargin,
      bottomMargin: 0.0,
      labelPitch: 0.0,
      markPosition: 0.0,
      markHeight: 0.0,
    );
  }

  /// Creates a custom die-cut label paper definition
  /// (`CustomPaperInfo.newCustomDieCutPaper` in `com.brother.ptouch.sdk.CustomPaperInfo`).
  factory CustomPaperInfo.newCustomDieCutPaper(
    Object? printerModel,
    CustomPaperUnit unit,
    double tapeWidth,
    double tapeLength,
    double rightMargin,
    double leftMargin,
    double topMargin,
    double bottomMargin,
    double labelPitch,
  ) {
    return CustomPaperInfo._buildPhysical(
      printerModel: printerModel,
      unit: unit,
      kind: CustomPaperKind.dieCut,
      tapeWidth: tapeWidth,
      tapeLength: tapeLength,
      rightMargin: rightMargin,
      leftMargin: leftMargin,
      topMargin: topMargin,
      bottomMargin: bottomMargin,
      labelPitch: labelPitch,
      markPosition: 0.0,
      markHeight: 0.0,
    );
  }

  /// Creates a custom black-mark roll paper definition
  /// (`CustomPaperInfo.newCustomMarkRollPaper` in `com.brother.ptouch.sdk.CustomPaperInfo`).
  factory CustomPaperInfo.newCustomMarkRollPaper(
    Object? printerModel,
    CustomPaperUnit unit,
    double tapeWidth,
    double tapeLength,
    double rightMargin,
    double leftMargin,
    double topMargin,
    double bottomMargin,
    double markPosition,
    double markHeight,
  ) {
    return CustomPaperInfo._buildPhysical(
      printerModel: printerModel,
      unit: unit,
      kind: CustomPaperKind.markedRoll,
      tapeWidth: tapeWidth,
      tapeLength: tapeLength,
      rightMargin: rightMargin,
      leftMargin: leftMargin,
      topMargin: topMargin,
      bottomMargin: bottomMargin,
      labelPitch: 0.0,
      markPosition: markPosition,
      markHeight: markHeight,
    );
  }

  static CustomPaperInfo _buildPhysical({
    required Object? printerModel,
    required CustomPaperUnit unit,
    required CustomPaperKind kind,
    required double tapeWidth,
    required double tapeLength,
    required double rightMargin,
    required double leftMargin,
    required double topMargin,
    required double bottomMargin,
    required double labelPitch,
    required double markPosition,
    required double markHeight,
  }) {
    final resolvedModelId = _resolveModelId(printerModel);
    final ptd = CustomPaperModelPtdSpec.forModel(resolvedModelId);
    final isInch = unit == CustomPaperUnit.inch;
    final widthMm = isInch ? convertToMmFromInch(tapeWidth) : tapeWidth;
    final widthIn = isInch ? tapeWidth : convertToInchFromMm(tapeWidth);
    final lengthIn = isInch ? tapeLength : convertToInchFromMm(tapeLength);

    final wDots = isInch
        ? convertToDotFromInch(tapeWidth, ptd.resolutionX)
        : convertToDotFromMm(tapeWidth, ptd.resolutionX);
    final rDots = isInch
        ? convertToDotFromInch(rightMargin, ptd.resolutionX)
        : convertToDotFromMm(rightMargin, ptd.resolutionX);
    final lDots = isInch
        ? convertToDotFromInch(leftMargin, ptd.resolutionX)
        : convertToDotFromMm(leftMargin, ptd.resolutionX);
    final prtWidthDots = wDots - (rDots + lDots);

    final effTopMargin = (kind == CustomPaperKind.roll && topMargin <= 0.0)
        ? (isInch ? convertToInchFromMm(ptd.defaultTopMarginMm) : ptd.defaultTopMarginMm)
        : topMargin;
    final effBottomMargin = kind == CustomPaperKind.roll
        ? effTopMargin
        : bottomMargin;

    final tDots = isInch
        ? convertToDotFromInch(effTopMargin, ptd.resolutionY)
        : convertToDotFromMm(effTopMargin, ptd.resolutionY);
    final bDots = isInch
        ? convertToDotFromInch(effBottomMargin, ptd.resolutionY)
        : convertToDotFromMm(effBottomMargin, ptd.resolutionY);
    final hDots = isInch
        ? convertToDotFromInch(tapeLength, ptd.resolutionY)
        : convertToDotFromMm(tapeLength, ptd.resolutionY);
    final prtLengthDots = kind == CustomPaperKind.roll
        ? 0
        : (hDots - (tDots + bDots));

    final pDots = isInch
        ? convertToDotFromInch(labelPitch, ptd.resolutionY)
        : convertToDotFromMm(labelPitch, ptd.resolutionY);
    final mpDots = isInch
        ? convertToDotFromInch(markPosition, ptd.resolutionY)
        : convertToDotFromMm(markPosition, ptd.resolutionY);
    final mhDots = isInch
        ? convertToDotFromInch(markHeight, ptd.resolutionY)
        : convertToDotFromMm(markHeight, ptd.resolutionY);

    return CustomPaperInfo._fromPhysical(
      modelId: resolvedModelId,
      unit: unit,
      kind: kind,
      tapeWidth: tapeWidth,
      tapeLength: tapeLength,
      rightMargin: rightMargin,
      leftMargin: leftMargin,
      topMargin: topMargin,
      bottomMargin: bottomMargin,
      labelPitch: labelPitch,
      markPosition: markPosition,
      markHeight: markHeight,
      tapeWidthMm: (widthMm + 0.5).floor(),
      paperWidthInches: widthIn,
      paperLengthInches: lengthIn,
      widthDots: prtWidthDots,
      lengthDots: prtLengthDots,
      pitchDots: pDots,
      marginTopDots: tDots,
      marginBottomDots: bDots,
      marginLeftDots: lDots,
      marginRightDots: rDots,
      markPositionDots: mpDots,
      markLengthDots: mhDots,
    );
  }

  static double _toFloat32(double val) {
    final bd = ByteData(4)..setFloat32(0, val, Endian.little);
    return bd.getFloat32(0, Endian.little);
  }

  /// `br::PTDFileParser::convertToInchFromMm(float)` (`0x002a8db0`).
  static double convertToInchFromMm(double mm) {
    final f = _toFloat32(mm);
    if (f >= 0.0) {
      return _toFloat32(((f / 25.4) * 100.0 + 0.5).floorToDouble() / 100.0);
    }
    return _toFloat32(-(((-f / 25.4) * 100.0 + 0.5).floorToDouble() / 100.0));
  }

  /// `br::PTDFileParser::convertToMmFromInch(float)` (`0x002a8ec0`).
  static double convertToMmFromInch(double inch) {
    final f = _toFloat32(inch);
    if (f >= 0.0) {
      return _toFloat32((f * 25.4 * 10.0 + 0.5).floorToDouble() / 10.0);
    }
    return _toFloat32(-((-f * 25.4 * 10.0 + 0.5).floorToDouble() / 10.0));
  }

  /// `br::PTDFileParser::convertToDotFromMm(float, int)` (`0x002a8e40`).
  static int convertToDotFromMm(double mm, int dpi) {
    final f = _toFloat32(mm);
    if (f >= 0.0) {
      return ((f * dpi) / 25.4 + 0.5).floor();
    }
    return -(((-f * dpi) / 25.4 + 0.5).floor());
  }

  /// `br::PTDFileParser::convertToDotFromInch(float, int)` (`0x002a8f50`).
  static int convertToDotFromInch(double inch, int dpi) {
    final f = _toFloat32(inch);
    if (f >= 0.0) {
      return (f * dpi + 0.5).floor();
    }
    return -((-f * dpi + 0.5).floor());
  }

  /// Converts a decimal value to Packed BCD (`convertToHexadecimalFromDecimal`).
  static int convertToHexadecimalFromDecimal(int decimalValue) =>
      decimalValue.toBcd();

  /// Splits a 16-bit unsigned integer into 2 Big-Endian bytes (`devideUint16DataInto2Uint8Data`).
  static Uint8List devideUint16DataInto2Uint8Data(int value) =>
      value.toBigEndianBytes16();

  /// Formats a double inch dimension via single-precision IEEE 754 float with 2 decimals.
  static String convertToStringAfterRoundedInchValue(double inches) =>
      formatSinglePrecisionInchValue(inches);

  /// Formats a millimeter value rounded to the nearest integer (`convertToStringAfterRoundedMmValue` at `0x00287ba0`).
  static String convertToStringAfterRoundedMmValue(double mm) =>
      (_toFloat32(mm) + 0.5).floor().toString();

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

/// Synthesizes the authentic 156-byte binary Custom Paper Info ESC/P command sequence:
/// `ESC i a 0x01` (4B) + `ESC i U O` (16B) + `ESC i U w 0x01` (132B) + `ESC i a 0xFF` (4B).
///
/// Matches `br::custom_paper::InfoCommandCreator::createCustomPaperInfoCommandAllRelated`
/// (`0x00286d10`), `createHeaderCommnad` (`0x002837c0`), `createCustomPaperInfoCommand`
/// (`0x00285b20`), and `setCustomPaperInfoParameter` (`0x00283e60`) in `libcreatedata.so`.
class CustomPaperCommandBuilder {
  const CustomPaperCommandBuilder._();

  /// Total byte length of a complete custom paper definition command (`156` = `0x9C` bytes).
  static const int commandLength = 156;

  /// Synthesizes the authentic 156-byte `ESC i a 0x01` + `ESC i U O` + `ESC i U w 0x01` + `ESC i a 0xFF`
  /// command directly from any arbitrary [CustomPaperInfo] dimensions/margins/unit/kind and target [modelId].
  static CustomPaperCommandResult create(
    CustomPaperInfo info, {
    int? modelId,
  }) {
    final ptd = CustomPaperModelPtdSpec.forModel(info.modelId ?? modelId);
    final errors = <String>[];

    final isInch = info.unit == CustomPaperUnit.inch;
    final kind = info.kind;

    // Resolve physical width & length in mm and inches
    final double widthMmFloat;
    final double widthInFloat;
    final int tapeWidMm;
    if (!info._hasExplicitDots) {
      widthMmFloat =
          isInch ? CustomPaperInfo.convertToMmFromInch(info.tapeWidth) : info.tapeWidth;
      widthInFloat =
          isInch ? info.tapeWidth : CustomPaperInfo.convertToInchFromMm(info.tapeWidth);
      tapeWidMm = (widthMmFloat + 0.5).floor();
    } else {
      tapeWidMm = info.tapeWidthMm;
      widthMmFloat = tapeWidMm.toDouble();
      widthInFloat = info.paperWidthInches > 0.0
          ? info.paperWidthInches
          : CustomPaperInfo.convertToInchFromMm(widthMmFloat);
    }

    if (tapeWidMm <= 0 || tapeWidMm > 255) {
      errors.add('Invalid tapeWidthMm: $tapeWidMm');
    }

    final double lengthMmFloat;
    final double lengthInFloat;
    final int tapeLenMm;
    if (!info._hasExplicitDots) {
      if (kind == CustomPaperKind.roll) {
        lengthMmFloat = 0.0;
        lengthInFloat = 0.0;
        tapeLenMm = 0;
      } else {
        lengthMmFloat = isInch
            ? CustomPaperInfo.convertToMmFromInch(info.tapeLength)
            : info.tapeLength;
        lengthInFloat = isInch
            ? info.tapeLength
            : CustomPaperInfo.convertToInchFromMm(info.tapeLength);
        tapeLenMm = (lengthMmFloat + 0.5).floor();
      }
    } else {
      if (info.lengthDots <= 0) {
        lengthMmFloat = 0.0;
        lengthInFloat = 0.0;
        tapeLenMm = 0;
      } else {
        lengthMmFloat = info.paperLengthInches > 0.0
            ? CustomPaperInfo.convertToMmFromInch(info.paperLengthInches)
            : ((info.lengthDots + info.marginTopDots + info.marginBottomDots) *
                    25.4 /
                    ptd.resolutionY);
        lengthInFloat = info.paperLengthInches > 0.0
            ? info.paperLengthInches
            : CustomPaperInfo.convertToInchFromMm(lengthMmFloat);
        tapeLenMm = (lengthMmFloat + 0.5).floor();
      }
    }

    if (tapeLenMm < 0 || tapeLenMm > 0xFFFF) {
      errors.add('Invalid tapeLenMm: $tapeLenMm');
    }

    // Resolve dot geometry matching native lambdas (0x001810a0..0x001833b5):
    final int prtWidthDots;
    final int headDot;
    final int prtLengthDots;
    final int topMarginDots;
    final int bottomMarginDots;
    final int lblPitchDots;
    final int markPosDots;
    final int markHeightDots;

    if (!info._hasExplicitDots) {
      final tapeWidthDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.tapeWidth, ptd.resolutionX)
          : CustomPaperInfo.convertToDotFromMm(info.tapeWidth, ptd.resolutionX);

      // In Brother PTD / CustomPaperInfo: when rightMargin == 0 and leftMargin == 0
      // (as in `CustomPaperInfo.newCustomRollPaper(..., 102.0, 0.0, 0.0, 0.0)`),
      // check whether explicit margins were passed or if 0.0 was passed.
      // Wait: if rightMargin == 0.0 and leftMargin == 0.0, does the user want 0 margin or default margin?
      // Let's check: in `0x1829d0` (headDot) and `0x182b70` (prtWidth), if rightMargin == 0 and leftMargin == 0:
      // For 102.0mm @ 203dpi, `tapeWidthDots = 815`.
      // Note that on RJ-4250WB (`RJ4250WB-RD4inch.bin`), `prtWidth = 788` and `headDot = 22`
      // (`815 - 12 - 12 = 791` or `788` with ~1.7mm side margin), OR with `rightMargin = 0, leftMargin = 0`:
      // `(832 + 0 - 815) ~/ 2 = 8` and `prtWidth = 815`.
      // Both are valid 832-pin geometries! Using the exact native formula from `0x1829d0` & `0x182b70`:
      final rMarginDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.rightMargin, ptd.resolutionX)
          : CustomPaperInfo.convertToDotFromMm(info.rightMargin, ptd.resolutionX);
      final lMarginDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.leftMargin, ptd.resolutionX)
          : CustomPaperInfo.convertToDotFromMm(info.leftMargin, ptd.resolutionX);

      prtWidthDots = tapeWidthDots - (rMarginDots + lMarginDots);
      headDot = ((ptd.headPinNum + 2 * rMarginDots - tapeWidthDots) ~/ 2)
          .clamp(0, ptd.headPinNum);

      // Top & bottom margins (`0x181960` & `0x181de0`):
      // For Roll paper (`kind == CustomPaperKind.roll`), `bottomMargin` is forced to `topMargin`
      // (caution 10), and when `topMargin == 0.0`, default feed margin is 3.0mm (24 dots @ 203dpi, 35 dots @ 300dpi)
      // matching `RJ4250WB-RD4inch.bin` (`topMargin = 24`, `bottomMargin = 24`).
      final effectiveTop = (kind == CustomPaperKind.roll && info.topMargin <= 0.0)
          ? (isInch
              ? CustomPaperInfo.convertToInchFromMm(ptd.defaultTopMarginMm)
              : ptd.defaultTopMarginMm)
          : info.topMargin;
      final effectiveBottom =
          kind == CustomPaperKind.roll ? effectiveTop : info.bottomMargin;

      topMarginDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(effectiveTop, ptd.resolutionY)
          : CustomPaperInfo.convertToDotFromMm(effectiveTop, ptd.resolutionY);
      bottomMarginDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(effectiveBottom, ptd.resolutionY)
          : CustomPaperInfo.convertToDotFromMm(effectiveBottom, ptd.resolutionY);

      if (kind == CustomPaperKind.roll) {
        prtLengthDots = 0;
      } else {
        final totalLenDots = isInch
            ? CustomPaperInfo.convertToDotFromInch(info.tapeLength, ptd.resolutionY)
            : CustomPaperInfo.convertToDotFromMm(info.tapeLength, ptd.resolutionY);
        prtLengthDots = totalLenDots - (topMarginDots + bottomMarginDots);
      }

      // `lblPitchDot` (`0x183140`): for Die-Cut (`tapeLength > 0 && labelPitch > 0`),
      // `convertToDot(tapeLength) + convertToDot(labelPitch)`; otherwise `convertToDot(labelPitch)`.
      final pitchOnlyDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.labelPitch, ptd.resolutionY)
          : CustomPaperInfo.convertToDotFromMm(info.labelPitch, ptd.resolutionY);
      if (kind == CustomPaperKind.dieCut && info.tapeLength > 0 && pitchOnlyDots > 0) {
        final totalLenDots = isInch
            ? CustomPaperInfo.convertToDotFromInch(info.tapeLength, ptd.resolutionY)
            : CustomPaperInfo.convertToDotFromMm(info.tapeLength, ptd.resolutionY);
        lblPitchDots = totalLenDots + pitchOnlyDots;
      } else {
        lblPitchDots = pitchOnlyDots;
      }

      markPosDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.markPosition, ptd.resolutionY)
          : CustomPaperInfo.convertToDotFromMm(info.markPosition, ptd.resolutionY);
      markHeightDots = isInch
          ? CustomPaperInfo.convertToDotFromInch(info.markHeight, ptd.resolutionY)
          : CustomPaperInfo.convertToDotFromMm(info.markHeight, ptd.resolutionY);
    } else {
      prtWidthDots = info.widthDots;
      prtLengthDots = info.lengthDots;
      final totalWidthDots =
          info.widthDots + info.marginLeftDots + info.marginRightDots;
      headDot = info.marginRightDots > 0 || info.marginLeftDots > 0
          ? ((ptd.headPinNum + 2 * info.marginRightDots - totalWidthDots) ~/ 2)
              .clamp(0, ptd.headPinNum)
          : ((ptd.headPinNum - info.widthDots) ~/ 2).clamp(0, ptd.headPinNum);
      topMarginDots = info.marginTopDots > 0
          ? info.marginTopDots
          : (kind == CustomPaperKind.roll
              ? CustomPaperInfo.convertToDotFromMm(
                  ptd.defaultTopMarginMm,
                  ptd.resolutionY,
                )
              : 0);
      bottomMarginDots = info.marginBottomDots > 0
          ? info.marginBottomDots
          : (kind == CustomPaperKind.roll ? topMarginDots : 0);
      lblPitchDots = info.pitchDots;
      markPosDots = info.markPositionDots;
      markHeightDots = info.markLengthDots;
    }

    if (prtWidthDots <= 0 || prtWidthDots > 0xFFFF) {
      errors.add('Invalid widthDots: $prtWidthDots');
    }
    if (prtLengthDots < 0 || prtLengthDots > 0xFFFF) {
      errors.add('Invalid lengthDots: $prtLengthDots');
    }

    if (errors.isNotEmpty) {
      return CustomPaperCommandResult(
        commandBytes: Uint8List(0),
        errorCode: 39, // ERROR_INVALID_PARAMETER
        parameterErrors: errors,
      );
    }

    // Format szSizeMM (16 bytes) and szSizeIN (16 bytes) matching 0x17ec80 & 0x17fd40:
    final String szSizeMm;
    final String szSizeIn;
    final wMmStr = CustomPaperInfo.convertToStringAfterRoundedMmValue(widthMmFloat);
    final wInStr =
        CustomPaperInfo.convertToStringAfterRoundedInchValue(widthInFloat);
    if (kind == CustomPaperKind.roll || tapeLenMm == 0) {
      szSizeMm = '${wMmStr}mm';
      szSizeIn = '$wInStr"';
    } else {
      final lMmStr =
          CustomPaperInfo.convertToStringAfterRoundedMmValue(lengthMmFloat);
      final lInStr =
          CustomPaperInfo.convertToStringAfterRoundedInchValue(lengthInFloat);
      szSizeMm = '${wMmStr}mm x ${lMmStr}mm';
      szSizeIn = '$wInStr" x $lInStr"';
    }

    // Build the 156-byte command buffer (`createCustomPaperInfoCommandAllRelated` at `0x00286d10`)
    final out = Uint8List(commandLength);

    // 1. Prefix (bytes 0..3): ESC i a 0x01
    out[0] = 0x1B;
    out[1] = 0x69;
    out[2] = 0x61;
    out[3] = 0x01;

    // 2. Header Command (`createHeaderCommnad` at `0x002837c0`, bytes 4..19, 16 bytes):
    //    1B 69 55 4F 10 [seriesCode] [modelCode] 00 84 00 00 00 00 00 00 00
    out[4] = 0x1B;
    out[5] = 0x69;
    out[6] = 0x55;
    out[7] = 0x4F;
    out[8] = 0x10;
    out[9] = ptd.seriesCode & 0xFF;
    out[10] = ptd.modelCode & 0xFF;
    out[11] = 0x00;
    out[12] = 0x84; // 132 bytes (uint32 LE)
    out[13] = 0x00;
    out[14] = 0x00;
    out[15] = 0x00;
    out[16] = 0x00;
    out[17] = 0x00;
    out[18] = 0x00;
    out[19] = 0x00;

    // 3. Body Command (`createCustomPaperInfoCommand` at `0x00285b20`, bytes 20..151, 132 bytes):
    //    Header (5 bytes): 1B 69 55 77 01
    out[20] = 0x1B;
    out[21] = 0x69;
    out[22] = 0x55;
    out[23] = 0x77;
    out[24] = 0x01;

    //    Payload (127 bytes, base = 25):
    const base = 25;
    out[base + 0] = ptd.sensorId & 0xFF; // sensorID
    out[base + 1] = ptd.energyRank & 0xFF; // energyRank
    out[base + 2] = tapeWidMm & 0xFF; // tapeWidMm
    _writeUint16LE(out, base + 3, tapeLenMm); // tapeLenMm
    out[base + 5] = tapeWidMm & 0xFF; // rollWidMm (escIzWidthMm)
    _writeUint16LE(out, base + 6, headDot); // headDot (rightPinOffsetDots)
    _writeUint16LE(out, base + 8, prtWidthDots); // prtWidth (widthDots)
    _writeUint16LE(out, base + 10, prtLengthDots); // prtLength (lengthDots)
    out[base + 12] = ptd.headDivide & 0xFF; // headDivide
    _writeUint16LE(out, base + 13, ptd.dieStartPlus); // dieStartPlus
    _writeUint16LE(out, base + 15, 0); // dieStartRevPlus
    _writeUint16LE(out, base + 17, 0); // dieStartFwdPlus
    _writeUint16LE(out, base + 19, 0); // afterFeedPlus
    _writeUint16LE(out, base + 21, 0x0201); // pafMediaID (0x01, 0x02 in setCustomPaperInfoParameter)
    // base + 23..76: blockPos1 (9B) + blockPos2 (18B) + blockPos3 (27B) = 54 zero bytes
    _writeFixedCString(out, base + 0x4D, 16, szSizeMm); // szSizeMM (base + 77..92)
    _writeFixedCString(out, base + 0x5D, 16, szSizeIn); // szSizeIN (base + 93..108)
    _writeUint16LE(out, base + 0x6D, 0); // charAtrInfo (base + 109..110)
    _writeUint16LE(out, base + 0x6F, lblPitchDots); // lblPitchDot (base + 111..112)
    _writeUint16LE(out, base + 0x71, ptd.markNoChkValu); // markNoChkValu (base + 113..114)
    _writeUint16LE(out, base + 0x73, topMarginDots); // topMargin / feedMarginDots (base + 115..116)
    _writeUint16LE(out, base + 0x75, markPosDots & 0xFFFF); // markPosition (base + 117..118)
    _writeUint16LE(out, base + 0x77, markHeightDots); // markHeight (base + 119..120)
    out[base + 0x79] = kind.sensingTypeByte & 0xFF; // sensingType (base + 121)
    _writeUint16LE(out, base + 0x7A, bottomMarginDots); // bottomMargin (base + 122..123)
    out[base + 0x7C] = 0x00; // mediaSensorSensitivity (base + 124)
    out[base + 0x7D] = 0x00; // mediaSensorIntensity (base + 125)
    out[base + 0x7E] = 0x00; // reserved (base + 126)

    // 4. Suffix (bytes 152..155): ESC i a 0xFF
    out[152] = 0x1B;
    out[153] = 0x69;
    out[154] = 0x61;
    out[155] = 0xFF;

    return CustomPaperCommandResult(commandBytes: out);
  }

  static void _writeUint16LE(Uint8List buf, int offset, int value) {
    buf[offset] = value & 0xFF;
    buf[offset + 1] = (value >> 8) & 0xFF;
  }

  static void _writeFixedCString(
    Uint8List buf,
    int offset,
    int maxLen,
    String text,
  ) {
    final limit = text.length < maxLen ? text.length : maxLen;
    for (int i = 0; i < limit; i++) {
      buf[offset + i] = text.codeUnitAt(i) & 0x7F;
    }
  }
}

/// Decoded binary custom paper definition parsed from a Brother `.bin` custom paper file
/// (e.g. `RJ4250WB-RD4inch.bin`) or synthesized by [CustomPaperCommandBuilder.create].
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

  /// Paper kind / energy rank byte at `ESC i U w 0x01` payload offset `+1` (e.g. `0x04`).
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

  /// Parses a Brother `.bin` custom paper buffer (such as `RJ4250WB-RD4inch.bin` or
  /// the 156-byte buffer returned by [CustomPaperCommandBuilder.create]) and extracts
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
    final escIzWidthMm =
        binBytes[base + 5] != 0 ? binBytes[base + 5] : tapeWidthMm;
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
