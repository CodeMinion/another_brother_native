/// Printer hardware family series codes.
enum PrinterSeries {
  pt(0x30, 'PT'), // ASCII '0'
  mw(0x32, 'MW'), // ASCII '2'
  ql(0x34, 'QL'), // ASCII '4'
  td(0x35, 'TD'), // ASCII '5'
  pj(0x36, 'PJ'), // ASCII '6'
  rj(0x37, 'RJ'), // ASCII '7'
  unknown(0xFF, 'UNKNOWN');

  final int seriesByte;
  final String prefix;
  const PrinterSeries(this.seriesByte, this.prefix);

  static PrinterSeries fromSeriesByte(int b) {
    switch (b & 0xFF) {
      case 0x30:
        return PrinterSeries.pt;
      case 0x32:
        return PrinterSeries.mw;
      case 0x34:
        return PrinterSeries.ql;
      case 0x35:
        return PrinterSeries.td;
      case 0x36:
        return PrinterSeries.pj;
      case 0x37:
        return PrinterSeries.rj;
      default:
        return PrinterSeries.unknown;
    }
  }
}

/// Descriptor for a registered Brother printer model.
///
/// The primary [id] corresponds directly to the C++ `enum Model` (`0..85`,
/// used by `PrinterSpecBuilder::getPrinterSpec` at `0x001e13c0`,
/// `bpes::PrinterSpec::getStaticSpec` at `0x002675c0`, `BasePrinter::BasePrinter`
/// at `0x001b4670`, and `bpes::PrinterStatus::Analyzer::detectModel` at `0x002650c0`).
///
/// The secondary [modelNameNumber] (`0..101`) corresponds to the separate C++
/// `bf::element::ModelName::Number` enumeration (`ModelName::convertToString` at
/// `0x0026d0f0` and `ModelName::convertToNumber` at `0x0026d450`) used by the
/// halftoning LUT subsystem (`br::lm_lut::_private::considerLUT` at `0x0026cbb0`).
class PrinterModelInfo {
  /// Primary C++ `enum Model` ID (`0..84` for active models, `85` for `UNSUPPORTED`).
  final int id;

  /// Canonical C++ model name string (e.g. `'QL-820NWB'`, `'PJ-673'`, `'TD-2135NWB'`).
  final String name;

  /// Hardware series family (`PT`, `MW`, `QL`, `TD`, `PJ`, `RJ`, or `UNKNOWN`).
  final PrinterSeries series;

  /// Native `PrinterSpecBuilder::getPrinterSpec` C++ `enum Model` ID (`0..84`),
  /// or `null` for `UNSUPPORTED` (`85`) and legacy desktop-only `ModelName::Number` entries.
  final int? specModelId;

  /// Separate C++ `bf::element::ModelName::Number` (`0..101`, or `102` = `__Null` when absent).
  final int? modelNameNumber;

  const PrinterModelInfo({
    required this.id,
    required this.name,
    required this.series,
    this.specModelId,
    this.modelNameNumber,
  });

  @override
  String toString() =>
      'PrinterModelInfo(id: $id, name: $name, series: ${series.prefix}'
      '${specModelId != null ? ', specModelId: $specModelId' : ''}'
      '${modelNameNumber != null ? ', modelNameNumber: $modelNameNumber' : ''})';
}

/// Complete Brother Printer Model Registry and Status-Packet Model Detector.
///
/// Replaces:
/// - `PrinterSpecBuilder::getPrinterSpec` (`0x001e13c0`, C++ `enum Model` `0..84`)
/// - `bpes::PrinterStatus::Analyzer::detectModel` (`0x002650c0`, C++ `enum Model` `0..85`)
/// - `bpes::detectPTModel` (`0x00265000`)
/// - `bpes::detectMWModel` (`0x00265020`)
/// - `bpes::detectQLModel` (`0x00265040`)
/// - `bpes::detectTDModel` (`0x00265060`)
/// - `bpes::detectPJModel` (`0x00265080`)
/// - `bpes::detectRJModel` (`0x002650a0`)
/// - `bf::element::ModelName::convertToString` (`0x0026d0f0`, `ModelName::Number` `0..101`)
/// - `bf::element::ModelName::convertToNumber` (`0x0026d450`, `ModelName::Number` `0..102`)
class ModelRegistry {
  const ModelRegistry._();

  /// Fallback C++ `enum Model` ID (`85` = `0x55` = `UNSUPPORTED`) returned by
  /// `detectPTModel`, `detectMWModel`, `detectQLModel`, `detectTDModel`,
  /// `detectPJModel`, `detectRJModel`, and `Analyzer::detectModel` when the
  /// series or model byte is out of bounds or unassigned (`43`, `44`).
  static const int fallbackModelId = 85;

  /// Fallback `bf::element::ModelName::Number` (`102` = `0x66` = `"__Null"`).
  static const int nullModelNameNumber = 102;

  /// PT Series Lookup Table (`0x003577c0`, 23 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte + 0x9A) & 0xFF` for `modelByte` in `0x66..0x7C`.
  static const List<int> ptModelTable = <int>[
    23, 85, 24, 85, 85, 85, 85, 37, 38, 39, 40, 85,
    36, 85, 42, 85, 57, 69, 68, 85, 72, 73, 74,
  ];

  /// MW Series Lookup Table (`0x00357790`, 7 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte - 0x33) & 0xFF` for `modelByte` in `0x33..0x39`.
  static const List<int> mwModelTable = <int>[
    0, 2, 1, 34, 35, 66, 67,
  ];

  /// QL Series Lookup Table (`0x00357740`, 19 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte - 0x33) & 0xFF` for `modelByte` in `0x33..0x45`.
  static const List<int> qlModelTable = <int>[
    17, 85, 85, 18, 19, 51, 52, 85, 85, 85,
    85, 85, 85, 85, 53, 85, 85, 55, 56,
  ];

  /// TD Series Lookup Table (`0x003576c0`, 24 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte - 0x31) & 0xFF` for `modelByte` in `0x31..0x48`.
  static const List<int> tdModelTable = <int>[
    26, 25, 20, 85, 21, 22, 61, 62, 63, 85, 85, 85,
    85, 85, 85, 85, 64, 65, 85, 80, 81, 82, 83, 84,
  ];

  /// PJ Series Lookup Table (`0x00357640`, 19 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte - 0x35) & 0xFF` for `modelByte` in `0x35..0x47`.
  static const List<int> pjModelTable = <int>[
    33, 30, 31, 27, 28, 85, 85, 85, 85, 85,
    85, 85, 32, 29, 75, 76, 77, 78, 79,
  ];

  /// RJ Series Lookup Table (`0x003575c0`, 22 elements, C++ `enum Model` IDs).
  /// Indexed by `(modelByte - 0x31) & 0xFF` for `modelByte` in `0x31..0x46`.
  static const List<int> rjModelTable = <int>[
    13, 14, 16, 15, 41, 45, 46, 47, 48, 85, 85,
    85, 85, 85, 85, 85, 49, 50, 59, 60, 70, 71,
  ];

  /// Exact 86-element C++ `enum Model` table (`0..85`) matching
  /// `PrinterSpecBuilder::getPrinterSpec` (`0x001e13c0`) and `Analyzer::detectModel` (`0x002650c0`).
  ///
  /// Note on C++ vs Java precedence:
  /// - `33` (`0x21`) is `'PJ-673'` in C++ `getPrinterSpec` and `detectPJModel` (omitted in Java `PrinterInfo$Model`).
  /// - `43` (`0x2b`) and `44` (`0x2c`) are unassigned slots in C++ `enum Model`.
  /// - `85` (`0x55`) is `'UNSUPPORTED'` in C++ `enum Model` (whereas Java uses `255`).
  static const List<PrinterModelInfo> models = <PrinterModelInfo>[
    PrinterModelInfo(id: 0, name: 'MW-140BT', series: PrinterSeries.mw, specModelId: 0, modelNameNumber: 0),
    PrinterModelInfo(id: 1, name: 'MW-145BT', series: PrinterSeries.mw, specModelId: 1, modelNameNumber: 1),
    PrinterModelInfo(id: 2, name: 'MW-260', series: PrinterSeries.mw, specModelId: 2, modelNameNumber: 2),
    PrinterModelInfo(id: 3, name: 'PJ-522', series: PrinterSeries.pj, specModelId: 3, modelNameNumber: 3),
    PrinterModelInfo(id: 4, name: 'PJ-523', series: PrinterSeries.pj, specModelId: 4, modelNameNumber: 4),
    PrinterModelInfo(id: 5, name: 'PJ-520', series: PrinterSeries.pj, specModelId: 5, modelNameNumber: 5),
    PrinterModelInfo(id: 6, name: 'PJ-560', series: PrinterSeries.pj, specModelId: 6, modelNameNumber: 6),
    PrinterModelInfo(id: 7, name: 'PJ-562', series: PrinterSeries.pj, specModelId: 7, modelNameNumber: 7),
    PrinterModelInfo(id: 8, name: 'PJ-563', series: PrinterSeries.pj, specModelId: 8, modelNameNumber: 8),
    PrinterModelInfo(id: 9, name: 'PJ-622', series: PrinterSeries.pj, specModelId: 9, modelNameNumber: 9),
    PrinterModelInfo(id: 10, name: 'PJ-623', series: PrinterSeries.pj, specModelId: 10, modelNameNumber: 10),
    PrinterModelInfo(id: 11, name: 'PJ-662', series: PrinterSeries.pj, specModelId: 11, modelNameNumber: 11),
    PrinterModelInfo(id: 12, name: 'PJ-663', series: PrinterSeries.pj, specModelId: 12, modelNameNumber: 12),
    PrinterModelInfo(id: 13, name: 'RJ-4030', series: PrinterSeries.rj, specModelId: 13, modelNameNumber: 13),
    PrinterModelInfo(id: 14, name: 'RJ-4040', series: PrinterSeries.rj, specModelId: 14, modelNameNumber: 14),
    PrinterModelInfo(id: 15, name: 'RJ-3150', series: PrinterSeries.rj, specModelId: 15, modelNameNumber: 15),
    PrinterModelInfo(id: 16, name: 'RJ-3050', series: PrinterSeries.rj, specModelId: 16, modelNameNumber: 16),
    PrinterModelInfo(id: 17, name: 'QL-580N', series: PrinterSeries.ql, specModelId: 17, modelNameNumber: 17),
    PrinterModelInfo(id: 18, name: 'QL-710W', series: PrinterSeries.ql, specModelId: 18, modelNameNumber: 19),
    PrinterModelInfo(id: 19, name: 'QL-720NW', series: PrinterSeries.ql, specModelId: 19, modelNameNumber: 20),
    PrinterModelInfo(id: 20, name: 'TD-2020', series: PrinterSeries.td, specModelId: 20, modelNameNumber: 21),
    PrinterModelInfo(id: 21, name: 'TD-2120N', series: PrinterSeries.td, specModelId: 21, modelNameNumber: 22),
    PrinterModelInfo(id: 22, name: 'TD-2130N', series: PrinterSeries.td, specModelId: 22, modelNameNumber: 23),
    PrinterModelInfo(id: 23, name: 'PT-E550W', series: PrinterSeries.pt, specModelId: 23, modelNameNumber: 24),
    PrinterModelInfo(id: 24, name: 'PT-P750W', series: PrinterSeries.pt, specModelId: 24, modelNameNumber: 25),
    PrinterModelInfo(id: 25, name: 'TD-4100N', series: PrinterSeries.td, specModelId: 25, modelNameNumber: 26),
    PrinterModelInfo(id: 26, name: 'TD-4000', series: PrinterSeries.td, specModelId: 26, modelNameNumber: 27),
    PrinterModelInfo(id: 27, name: 'PJ-762', series: PrinterSeries.pj, specModelId: 27, modelNameNumber: 28),
    PrinterModelInfo(id: 28, name: 'PJ-763', series: PrinterSeries.pj, specModelId: 28, modelNameNumber: 29),
    PrinterModelInfo(id: 29, name: 'PJ-773', series: PrinterSeries.pj, specModelId: 29, modelNameNumber: 30),
    PrinterModelInfo(id: 30, name: 'PJ-722', series: PrinterSeries.pj, specModelId: 30, modelNameNumber: 31),
    PrinterModelInfo(id: 31, name: 'PJ-723', series: PrinterSeries.pj, specModelId: 31, modelNameNumber: 32),
    PrinterModelInfo(id: 32, name: 'PJ-763MFi', series: PrinterSeries.pj, specModelId: 32, modelNameNumber: 33),
    PrinterModelInfo(id: 33, name: 'PJ-673', series: PrinterSeries.pj, specModelId: 33, modelNameNumber: 34),
    PrinterModelInfo(id: 34, name: 'MW-145MFi', series: PrinterSeries.mw, specModelId: 34, modelNameNumber: 35),
    PrinterModelInfo(id: 35, name: 'MW-260MFi', series: PrinterSeries.mw, specModelId: 35, modelNameNumber: 36),
    PrinterModelInfo(id: 36, name: 'PT-P300BT', series: PrinterSeries.pt, specModelId: 36, modelNameNumber: 37),
    PrinterModelInfo(id: 37, name: 'PT-E850TKW', series: PrinterSeries.pt, specModelId: 37, modelNameNumber: 38),
    PrinterModelInfo(id: 38, name: 'PT-D800W', series: PrinterSeries.pt, specModelId: 38, modelNameNumber: 39),
    PrinterModelInfo(id: 39, name: 'PT-P900W', series: PrinterSeries.pt, specModelId: 39, modelNameNumber: 40),
    PrinterModelInfo(id: 40, name: 'PT-P950NW', series: PrinterSeries.pt, specModelId: 40, modelNameNumber: 41),
    PrinterModelInfo(id: 41, name: 'RJ-4030Ai', series: PrinterSeries.rj, specModelId: 41, modelNameNumber: 42),
    PrinterModelInfo(id: 42, name: 'PT-E800W', series: PrinterSeries.pt, specModelId: 42, modelNameNumber: 43),
    PrinterModelInfo(id: 43, name: 'UNSUPPORTED', series: PrinterSeries.unknown),
    PrinterModelInfo(id: 44, name: 'UNSUPPORTED', series: PrinterSeries.unknown),
    PrinterModelInfo(id: 45, name: 'RJ-2030', series: PrinterSeries.rj, specModelId: 45, modelNameNumber: 44),
    PrinterModelInfo(id: 46, name: 'RJ-2050', series: PrinterSeries.rj, specModelId: 46, modelNameNumber: 45),
    PrinterModelInfo(id: 47, name: 'RJ-2140', series: PrinterSeries.rj, specModelId: 47, modelNameNumber: 46),
    PrinterModelInfo(id: 48, name: 'RJ-2150', series: PrinterSeries.rj, specModelId: 48, modelNameNumber: 47),
    PrinterModelInfo(id: 49, name: 'RJ-3050Ai', series: PrinterSeries.rj, specModelId: 49, modelNameNumber: 48),
    PrinterModelInfo(id: 50, name: 'RJ-3150Ai', series: PrinterSeries.rj, specModelId: 50, modelNameNumber: 49),
    PrinterModelInfo(id: 51, name: 'QL-800', series: PrinterSeries.ql, specModelId: 51, modelNameNumber: 50),
    PrinterModelInfo(id: 52, name: 'QL-810W', series: PrinterSeries.ql, specModelId: 52, modelNameNumber: 51),
    PrinterModelInfo(id: 53, name: 'QL-820NWB', series: PrinterSeries.ql, specModelId: 53, modelNameNumber: 52),
    PrinterModelInfo(id: 54, name: 'QL-1100', series: PrinterSeries.ql, specModelId: 54, modelNameNumber: 53),
    PrinterModelInfo(id: 55, name: 'QL-1110NWB', series: PrinterSeries.ql, specModelId: 55, modelNameNumber: 54),
    PrinterModelInfo(id: 56, name: 'QL-1115NWB', series: PrinterSeries.ql, specModelId: 56, modelNameNumber: 55),
    PrinterModelInfo(id: 57, name: 'PT-P710BT', series: PrinterSeries.pt, specModelId: 57, modelNameNumber: 56),
    PrinterModelInfo(id: 58, name: 'PT-E500', series: PrinterSeries.pt, specModelId: 58, modelNameNumber: 57),
    PrinterModelInfo(id: 59, name: 'RJ-4230B', series: PrinterSeries.rj, specModelId: 59, modelNameNumber: 58),
    PrinterModelInfo(id: 60, name: 'RJ-4250WB', series: PrinterSeries.rj, specModelId: 60, modelNameNumber: 59),
    PrinterModelInfo(id: 61, name: 'TD-4410D', series: PrinterSeries.td, specModelId: 61, modelNameNumber: 60),
    PrinterModelInfo(id: 62, name: 'TD-4420DN', series: PrinterSeries.td, specModelId: 62, modelNameNumber: 61),
    PrinterModelInfo(id: 63, name: 'TD-4510D', series: PrinterSeries.td, specModelId: 63, modelNameNumber: 62),
    PrinterModelInfo(id: 64, name: 'TD-4520DN', series: PrinterSeries.td, specModelId: 64, modelNameNumber: 63),
    PrinterModelInfo(id: 65, name: 'TD-4550DNWB', series: PrinterSeries.td, specModelId: 65, modelNameNumber: 64),
    PrinterModelInfo(id: 66, name: 'MW-170', series: PrinterSeries.mw, specModelId: 66, modelNameNumber: 66),
    PrinterModelInfo(id: 67, name: 'MW-270', series: PrinterSeries.mw, specModelId: 67, modelNameNumber: 67),
    PrinterModelInfo(id: 68, name: 'PT-P910BT', series: PrinterSeries.pt, specModelId: 68, modelNameNumber: 68),
    PrinterModelInfo(id: 69, name: 'PT-P715eBT', series: PrinterSeries.pt, specModelId: 69, modelNameNumber: 73),
    PrinterModelInfo(id: 70, name: 'RJ-3230B', series: PrinterSeries.rj, specModelId: 70, modelNameNumber: 92),
    PrinterModelInfo(id: 71, name: 'RJ-3250WB', series: PrinterSeries.rj, specModelId: 71, modelNameNumber: 93),
    PrinterModelInfo(id: 72, name: 'PT-D410', series: PrinterSeries.pt, specModelId: 72, modelNameNumber: 94),
    PrinterModelInfo(id: 73, name: 'PT-D460BT', series: PrinterSeries.pt, specModelId: 73, modelNameNumber: 95),
    PrinterModelInfo(id: 74, name: 'PT-D610BT', series: PrinterSeries.pt, specModelId: 74, modelNameNumber: 96),
    PrinterModelInfo(id: 75, name: 'PJ-822', series: PrinterSeries.pj, specModelId: 75, modelNameNumber: 97),
    PrinterModelInfo(id: 76, name: 'PJ-823', series: PrinterSeries.pj, specModelId: 76, modelNameNumber: 98),
    PrinterModelInfo(id: 77, name: 'PJ-862', series: PrinterSeries.pj, specModelId: 77, modelNameNumber: 99),
    PrinterModelInfo(id: 78, name: 'PJ-863', series: PrinterSeries.pj, specModelId: 78, modelNameNumber: 100),
    PrinterModelInfo(id: 79, name: 'PJ-883', series: PrinterSeries.pj, specModelId: 79, modelNameNumber: 101),
    PrinterModelInfo(id: 80, name: 'TD-2030A', series: PrinterSeries.td, specModelId: 80),
    PrinterModelInfo(id: 81, name: 'TD-2125N', series: PrinterSeries.td, specModelId: 81),
    PrinterModelInfo(id: 82, name: 'TD-2125NWB', series: PrinterSeries.td, specModelId: 82),
    PrinterModelInfo(id: 83, name: 'TD-2135N', series: PrinterSeries.td, specModelId: 83),
    PrinterModelInfo(id: 84, name: 'TD-2135NWB', series: PrinterSeries.td, specModelId: 84),
    PrinterModelInfo(id: 85, name: 'UNSUPPORTED', series: PrinterSeries.unknown),
  ];

  /// Exact 102-element C++ `bf::element::ModelName::Number` table (`0..101`)
  /// from `bf::element::ModelName::convertToString` (`0x0026d0f0`) and
  /// `bf::element::ModelName::convertToNumber` (`0x0026d450`).
  static const List<String> modelNameTable = <String>[
    'MW-140BT', // 0
    'MW-145BT', // 1
    'MW-260', // 2
    'PJ-522', // 3
    'PJ-523', // 4
    'PJ-520', // 5
    'PJ-560', // 6
    'PJ-562', // 7
    'PJ-563', // 8
    'PJ-622', // 9
    'PJ-623', // 10
    'PJ-662', // 11
    'PJ-663', // 12
    'RJ-4030', // 13
    'RJ-4040', // 14
    'RJ-3150', // 15
    'RJ-3050', // 16
    'QL-580N', // 17
    'QL-700', // 18
    'QL-710W', // 19
    'QL-720NW', // 20
    'TD-2020', // 21
    'TD-2120N', // 22
    'TD-2130N', // 23
    'PT-E550W', // 24
    'PT-P750W', // 25
    'TD-4100N', // 26
    'TD-4000', // 27
    'PJ-762', // 28
    'PJ-763', // 29
    'PJ-773', // 30
    'PJ-722', // 31
    'PJ-723', // 32
    'PJ-763MFi', // 33
    'PJ-673', // 34
    'MW-145MFi', // 35
    'MW-260MFi', // 36
    'PT-P300BT', // 37
    'PT-E850TKW', // 38
    'PT-D800W', // 39
    'PT-P900W', // 40
    'PT-P950NW', // 41
    'RJ-4030Ai', // 42
    'PT-E800W', // 43
    'RJ-2030', // 44
    'RJ-2050', // 45
    'RJ-2140', // 46
    'RJ-2150', // 47
    'RJ-3050Ai', // 48
    'RJ-3150Ai', // 49
    'QL-800', // 50
    'QL-810W', // 51
    'QL-820NWB', // 52
    'QL-1100', // 53
    'QL-1110NWB', // 54
    'QL-1115NWB', // 55
    'PT-P710BT', // 56
    'PT-E500', // 57
    'RJ-4230B', // 58
    'RJ-4250WB', // 59
    'TD-4410D', // 60
    'TD-4420DN', // 61
    'TD-4510D', // 62
    'TD-4520DN', // 63
    'TD-4550DNWB', // 64
    'QL-600', // 65
    'MW-170', // 66
    'MW-270', // 67
    'PT-P910BT', // 68
    'PT-D450', // 69
    'PT-D600', // 70
    'PT-P700', // 71
    'PT-H500', // 72
    'PT-P715eBT', // 73
    'QL-500', // 74
    'QL-550', // 75
    'QL-560', // 76
    'QL-570', // 77
    'QL-650TD', // 78
    'QL-1050', // 79
    'QL-1060N', // 80
    'PT-9700PC', // 81
    'PT-9800PCN', // 82
    'PT-3600', // 83
    'PT-9600', // 84
    'PT-9500PC', // 85
    'PT-18NR', // 86
    'PT-18R', // 87
    'PT-24', // 88
    'PT-2700', // 89
    'PT-2430PC', // 90
    'PT-2730', // 91
    'RJ-3230B', // 92
    'RJ-3250WB', // 93
    'PT-D410', // 94
    'PT-D460BT', // 95
    'PT-D610BT', // 96
    'PJ-822', // 97
    'PJ-823', // 98
    'PJ-862', // 99
    'PJ-863', // 100
    'PJ-883', // 101
  ];

  /// The 24 legacy/desktop models that exist in `bf::element::ModelName::Number` (`0..101`)
  /// (`0x0026d0f0`) but do not have an entry in C++ `enum Model` (`0..84`).
  static const List<PrinterModelInfo> legacyModelNameOnlyModels = <PrinterModelInfo>[
    PrinterModelInfo(id: 1000 + 18, name: 'QL-700', series: PrinterSeries.ql, modelNameNumber: 18),
    PrinterModelInfo(id: 1000 + 65, name: 'QL-600', series: PrinterSeries.ql, modelNameNumber: 65),
    PrinterModelInfo(id: 1000 + 69, name: 'PT-D450', series: PrinterSeries.pt, modelNameNumber: 69),
    PrinterModelInfo(id: 1000 + 70, name: 'PT-D600', series: PrinterSeries.pt, modelNameNumber: 70),
    PrinterModelInfo(id: 1000 + 71, name: 'PT-P700', series: PrinterSeries.pt, modelNameNumber: 71),
    PrinterModelInfo(id: 1000 + 72, name: 'PT-H500', series: PrinterSeries.pt, modelNameNumber: 72),
    PrinterModelInfo(id: 1000 + 74, name: 'QL-500', series: PrinterSeries.ql, modelNameNumber: 74),
    PrinterModelInfo(id: 1000 + 75, name: 'QL-550', series: PrinterSeries.ql, modelNameNumber: 75),
    PrinterModelInfo(id: 1000 + 76, name: 'QL-560', series: PrinterSeries.ql, modelNameNumber: 76),
    PrinterModelInfo(id: 1000 + 77, name: 'QL-570', series: PrinterSeries.ql, modelNameNumber: 77),
    PrinterModelInfo(id: 1000 + 78, name: 'QL-650TD', series: PrinterSeries.ql, modelNameNumber: 78),
    PrinterModelInfo(id: 1000 + 79, name: 'QL-1050', series: PrinterSeries.ql, modelNameNumber: 79),
    PrinterModelInfo(id: 1000 + 80, name: 'QL-1060N', series: PrinterSeries.ql, modelNameNumber: 80),
    PrinterModelInfo(id: 1000 + 81, name: 'PT-9700PC', series: PrinterSeries.pt, modelNameNumber: 81),
    PrinterModelInfo(id: 1000 + 82, name: 'PT-9800PCN', series: PrinterSeries.pt, modelNameNumber: 82),
    PrinterModelInfo(id: 1000 + 83, name: 'PT-3600', series: PrinterSeries.pt, modelNameNumber: 83),
    PrinterModelInfo(id: 1000 + 84, name: 'PT-9600', series: PrinterSeries.pt, modelNameNumber: 84),
    PrinterModelInfo(id: 1000 + 85, name: 'PT-9500PC', series: PrinterSeries.pt, modelNameNumber: 85),
    PrinterModelInfo(id: 1000 + 86, name: 'PT-18NR', series: PrinterSeries.pt, modelNameNumber: 86),
    PrinterModelInfo(id: 1000 + 87, name: 'PT-18R', series: PrinterSeries.pt, modelNameNumber: 87),
    PrinterModelInfo(id: 1000 + 88, name: 'PT-24', series: PrinterSeries.pt, modelNameNumber: 88),
    PrinterModelInfo(id: 1000 + 89, name: 'PT-2700', series: PrinterSeries.pt, modelNameNumber: 89),
    PrinterModelInfo(id: 1000 + 90, name: 'PT-2430PC', series: PrinterSeries.pt, modelNameNumber: 90),
    PrinterModelInfo(id: 1000 + 91, name: 'PT-2730', series: PrinterSeries.pt, modelNameNumber: 91),
  ];

  /// Detects P-Touch model ID from status packet Byte 4 (`detectPTModel`, `0x00265000`).
  ///
  /// Preserves the exact 8-bit unsigned addition wrap `(code + 0x9A) & 0xFF < 23`.
  static int detectPTModel(int modelByte) {
    final idx = ((modelByte & 0xFF) + 0x9A) & 0xFF;
    if (idx < 0x17) {
      return ptModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Detects MW model ID from status packet Byte 4 (`detectMWModel`, `0x00265020`).
  static int detectMWModel(int modelByte) {
    final idx = ((modelByte & 0xFF) - 0x33) & 0xFF;
    if (idx < 7) {
      return mwModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Detects QL model ID from status packet Byte 4 (`detectQLModel`, `0x00265040`).
  static int detectQLModel(int modelByte) {
    final idx = ((modelByte & 0xFF) - 0x33) & 0xFF;
    if (idx < 19) {
      return qlModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Detects TD model ID from status packet Byte 4 (`detectTDModel`, `0x00265060`).
  static int detectTDModel(int modelByte) {
    final idx = ((modelByte & 0xFF) - 0x31) & 0xFF;
    if (idx < 24) {
      return tdModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Detects PJ model ID from status packet Byte 4 (`detectPJModel`, `0x00265080`).
  static int detectPJModel(int modelByte) {
    final idx = ((modelByte & 0xFF) - 0x35) & 0xFF;
    if (idx < 19) {
      return pjModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Detects RJ model ID from status packet Byte 4 (`detectRJModel`, `0x002650a0`).
  static int detectRJModel(int modelByte) {
    final idx = ((modelByte & 0xFF) - 0x31) & 0xFF;
    if (idx < 22) {
      return rjModelTable[idx];
    }
    return fallbackModelId;
  }

  /// Dispatches series Byte 3 and model Byte 4 to resolve the C++ `enum Model` ID (`0..85`).
  ///
  /// Replaces `bpes::PrinterStatus::Analyzer::detectModel` (`0x002650c0`).
  static int detectModel(int seriesByte, int modelByte) {
    switch (seriesByte & 0xFF) {
      case 0x30: // '0' -> PT
        return detectPTModel(modelByte);
      case 0x32: // '2' -> MW
        return detectMWModel(modelByte);
      case 0x34: // '4' -> QL
        return detectQLModel(modelByte);
      case 0x35: // '5' -> TD
        return detectTDModel(modelByte);
      case 0x36: // '6' -> PJ
        return detectPJModel(modelByte);
      case 0x37: // '7' -> RJ
        return detectRJModel(modelByte);
      default:
        return fallbackModelId;
    }
  }

  /// Detects model ID directly from a 32-byte raw status packet.
  static int detectModelFromPacket(List<int> packet) {
    if (packet.length < 5) return fallbackModelId;
    return detectModel(packet[3], packet[4]);
  }

  /// Resolves a [PrinterModelInfo] by C++ `enum Model` [modelId] (`0..85`, or `1000+` for legacy desktop models).
  static PrinterModelInfo byId(int modelId) {
    if (modelId >= 0 && modelId < models.length) {
      return models[modelId];
    }
    for (final m in legacyModelNameOnlyModels) {
      if (m.id == modelId) {
        return m;
      }
    }
    return models[fallbackModelId];
  }

  /// Resolves a [PrinterModelInfo] by its `PrinterSpecBuilder::getPrinterSpec`
  /// C++ `enum Model` ID (`param_3 = 0..84` in `0x001e13c0`).
  static PrinterModelInfo bySpecModelId(int specModelId) => byId(specModelId);

  /// Resolves a [PrinterModelInfo] by its `bf::element::ModelName::Number` (`0..101`).
  static PrinterModelInfo byModelNameNumber(int modelNameNumber) {
    for (final m in models) {
      if (m.modelNameNumber == modelNameNumber) {
        return m;
      }
    }
    for (final m in legacyModelNameOnlyModels) {
      if (m.modelNameNumber == modelNameNumber) {
        return m;
      }
    }
    return models[fallbackModelId];
  }

  /// Converts a C++ `enum Model` [modelId] (`0..85`) to its official Brother model name string.
  static String convertToString(int modelId) => byId(modelId).name;

  /// Exact implementation of `bf::element::ModelName::convertToString(ModelName::Number)` (`0x0026d0f0`).
  ///
  /// Maps `0..101` (`0..0x65`) to the 102 `ModelName` strings, and returns `'__Null'` for `>= 102`.
  static String convertModelNameToString(int modelNameNumber) {
    if (modelNameNumber >= 0 && modelNameNumber < modelNameTable.length) {
      return modelNameTable[modelNameNumber];
    }
    return '__Null';
  }

  /// Exact implementation of `bf::element::ModelName::convertToNumber(char const*)` (`0x0026d450`).
  ///
  /// Loops through the 102 `ModelName` strings (`0..101`) using `convertToString` and returns
  /// the matching index, or `102` (`0x66`, `'__Null'`) if not found.
  static int convertModelNameToNumber(String name) {
    final normalized = name.trim().toUpperCase().replaceAll('_', '-');
    if (normalized == 'QL-820NWBC') {
      return 52; // QL-820NWB
    }
    for (int i = 0; i < modelNameTable.length; i++) {
      if (modelNameTable[i].toUpperCase() == normalized) {
        return i;
      }
    }
    return nullModelNameNumber;
  }

  /// Finds a [PrinterModelInfo] by commercial name (case-insensitive, ignores underscores vs hyphens).
  ///
  /// Also supports the `'QL-820NWBc'` / `'QL_820NWBc'` alias for `'QL-820NWB'` (ID `53`).
  static PrinterModelInfo? findByName(String name) {
    final normalized = name.trim().toUpperCase().replaceAll('_', '-');
    if (normalized == 'UNSUPPORTED') {
      return models[fallbackModelId];
    }
    if (normalized == 'QL-820NWBC') {
      return models[53]; // QL-820NWB
    }
    for (final m in models) {
      if (m.specModelId != null && m.name.toUpperCase() == normalized) {
        return m;
      }
    }
    for (final m in legacyModelNameOnlyModels) {
      if (m.name.toUpperCase() == normalized) {
        return m;
      }
    }
    return null;
  }
}
