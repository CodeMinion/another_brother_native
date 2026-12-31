import 'dart:async';
import 'dart:typed_data';

import 'package:universal_io/io.dart';

import '../adapters/snmp_printer_client.dart';
import '../core/custom_paper.dart';
import '../core/model_registry.dart';
import '../core/status_parser.dart';
import '../imaging/color_lut.dart';
import '../imaging/halftone.dart';
import '../imaging/image_file_decoder.dart';
import '../ports/printer_logger.dart';
import '../ports/printer_transport.dart';
import '../protocol/command_creator.dart';
import '../protocol/raster_compressor.dart';
import 'device_managers.dart';
import 'printer_spec.dart';

/// Deterministic protocol state machine transitions for a [PrinterSession]
/// (Section 4.7 of `dart-port-plan.md`).
enum PrinterSessionState {
  disconnected,
  connecting,
  connected,
  inquiringStatus,
  statusValid,
  initializing,
  configuringMedia,
  streamingRaster,
  finalizingPage,
  pollingJobEnd,
  jobComplete,
  errorAborted,
  timeoutAborted,
}

/// Configuration settings for a raster print job (`RasterPrintOption`, 408-byte struct).
class PrintSettings {
  final int modelId;
  final int? paperId;
  final CustomPaperInfo? customPaperInfo;
  final Uint8List? customPaperCommandBytes;
  final HalftoneMode halftoneMode;
  final int binaryThreshold;
  final bool compressPackBits;
  final bool useMode9;
  final bool twoColorRedBlack;
  final bool autoCut;
  final bool halfCut;
  final bool cutAtEnd;
  final bool specialTape;
  final bool highResolution;
  final bool mirrorPrint;
  final bool rotate180;
  final int cutPageInterval;
  final int feedMarginDots;
  final int copies;
  final bool verifyStatusBeforePrint;
  final bool pollCompletionAfterPrint;
  final StatusParseMode statusParseMode;
  final Duration statusTimeout;
  final int pjDensity;
  final int pjSpeed;
  final bool pjCarbon2Ply;
  final bool pjDashLine;
  final int pjRollPrinterCase;
  final int? pjFeedModeByte;

  const PrintSettings({
    this.modelId = 53, // Default QL-820NWB (C++ enum Model ID 53)
    this.paperId,
    this.customPaperInfo,
    this.customPaperCommandBytes,
    this.halftoneMode = HalftoneMode.patternDither,
    this.binaryThreshold = 0x80,
    this.compressPackBits = true,
    this.useMode9 = false,
    this.twoColorRedBlack = false,
    this.autoCut = true,
    this.halfCut = false,
    this.cutAtEnd = true,
    this.specialTape = false,
    this.highResolution = false,
    this.mirrorPrint = false,
    this.rotate180 = false,
    this.cutPageInterval = 1,
    this.feedMarginDots = 35,
    this.copies = 1,
    this.verifyStatusBeforePrint = true,
    this.pollCompletionAfterPrint = false,
    this.statusParseMode = StatusParseMode.sdkBugCompatible,
    this.statusTimeout = const Duration(seconds: 5),
    this.pjDensity = 5,
    this.pjSpeed = 2,
    this.pjCarbon2Ply = false,
    this.pjDashLine = false,
    this.pjRollPrinterCase = 1,
    this.pjFeedModeByte,
  });
}

/// Result of a single-page or multi-page print job.
class PrintJobResult {
  final bool isSuccess;
  final int errorCode;
  final String? errorMessage;
  final PrinterStatus? status;
  final int bytesTransmitted;
  final List<PrinterSessionState> stateHistory;

  const PrintJobResult({
    required this.isSuccess,
    required this.errorCode,
    this.errorMessage,
    this.status,
    required this.bytesTransmitted,
    required this.stateHistory,
  });

  /// Human-readable status or error description, preferring a context-specific
  /// [errorMessage] (such as a detailed paper or model mismatch) before falling
  /// back to [BrotherErrorCodes.messageForCode].
  String get message =>
      errorMessage ?? BrotherErrorCodes.messageForCode(errorCode);
}

/// Instance-bound Printer Session & Domain Orchestrator.
///
/// Replaces global `.bss` state (`PrinterStatus::status_byte_`, `PrinterStatus::error_code_`,
/// `DAT_003bc1c0`) with an isolated, concurrency-safe state machine.
class PrinterSession {
  final PrinterTransport transport;
  final int modelId;
  final PrinterLogger logger;

  PrinterStatus? _lastStatus;
  PrinterSessionState _state = PrinterSessionState.disconnected;
  final List<PrinterSessionState> _stateHistory = <PrinterSessionState>[
    PrinterSessionState.disconnected,
  ];
  bool _cancelRequested = false;

  PrinterSession({
    required this.transport,
    this.modelId = 53,
    PrinterLogger? logger,
  }) : logger = logger ?? PrinterLogger() {
    if (transport.isConnected) {
      _transitionTo(PrinterSessionState.connected);
    }
  }

  /// Most recent 32-byte hardware status parsed during this session (`getLastStatusJNI`).
  PrinterStatus? get lastStatus => _lastStatus;

  /// Current state machine phase.
  PrinterSessionState get state => _state;

  /// Recorded state transitions for the active/last operation.
  List<PrinterSessionState> get stateHistory =>
      List<PrinterSessionState>.unmodifiable(_stateHistory);

  ///Hardware capability specifications for this session's [modelId].
  PrinterSpec get spec => PrinterSpec.forModel(modelId);

  static Uint8List? _resolveCustomPaperBytes(PrintSettings cfg) {
    if (cfg.customPaperCommandBytes != null &&
        cfg.customPaperCommandBytes!.isNotEmpty) {
      return cfg.customPaperCommandBytes;
    }
    if (cfg.customPaperInfo != null) {
      final cpResult = CustomPaperCommandBuilder.create(
        cfg.customPaperInfo!,
        modelId: cfg.modelId,
      );
      if (cpResult.isSuccess && cpResult.commandBytes.isNotEmpty) {
        return cpResult.commandBytes;
      }
    }
    return null;
  }

  static PaperProfile _resolvePaperProfile(
    PrintSettings cfg,
    PrinterSpec printerSpec,
  ) {
    final customBytes = _resolveCustomPaperBytes(cfg);
    if (customBytes != null) {
      final binDef = CustomPaperBinParser.tryParse(
        customBytes,
        dpi: printerSpec.resolutionX,
      );
      if (binDef != null) {
        return PaperProfile(
          paperId: binDef.paperId,
          enumId: binDef.paperId,
          nativeLabelId: binDef.paperId,
          paperName: binDef.metricDisplayName.isNotEmpty
              ? 'Custom (${binDef.metricDisplayName})'
              : 'CUSTOM_BIN',
          widthDots: binDef.widthDots,
          lengthDots: binDef.lengthDots,
          paperWidthDots: binDef.paperWidthDots,
          paperLengthDots: binDef.paperLengthDots,
          physicalWidthMm: binDef.tapeWidthMm,
          physicalLengthMm: binDef.tapeLengthMm,
          escIzWidthMm: binDef.escIzWidthMm,
          escIzLengthMm: binDef.tapeLengthMm,
          rightPinOffsetDots: binDef.rightPinOffsetDots,
          marginLeftDots: binDef.marginLeftDots,
          marginTopDots: binDef.feedMarginDots,
          feedMarginDots: binDef.feedMarginDots,
          resolutionX: printerSpec.resolutionX,
          resolutionY: printerSpec.resolutionY,
          isDieCut: !binDef.isContinuousRoll,
          isRoll: binDef.isContinuousRoll,
        );
      }
    }
    return PaperDatabase.getLabelParam(cfg.modelId, paperId: cfg.paperId);
  }

  void _transitionTo(PrinterSessionState nextState) {
    _state = nextState;
    _stateHistory.add(nextState);
    logger.debug('Session state -> ${nextState.name}');
  }

  /// Connects the underlying transport if not already connected.
  Future<void> connect() async {
    _transitionTo(PrinterSessionState.connecting);
    await transport.connect();
    _transitionTo(PrinterSessionState.connected);
  }

  /// Disconnects the underlying transport.
  Future<void> disconnect() async {
    await transport.disconnect();
    _transitionTo(PrinterSessionState.disconnected);
  }

  /// Queries and parses the 32-byte hardware status packet (`ESC i S`, `getStatusJNI`).
  ///
  /// Automatically drains any leftover asynchronous status notification packets
  /// (`statusType == 0x01`, `0x05`, `0x06`) from a previous job and, if the initial
  /// `ESC i S` inquiry times out because the printer is halted in a software-recoverable
  /// command error state, sends a hardware reset preamble (`N` zero bytes + `ESC @`)
  /// followed by `ESC i S` before giving up.
  Future<PrinterStatus> checkStatus({
    StatusParseMode mode = StatusParseMode.sdkBugCompatible,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!transport.isConnected) {
      await connect();
    }
    _transitionTo(PrinterSessionState.inquiringStatus);
    await transport.write(CommandCreator.requestStatusCommand);
    try {
      Uint8List raw32;
      try {
        raw32 = await transport.readExact(32, timeout: timeout);
      } on TimeoutException {
        // Attempt a single hardware reset preamble + ESC @ + ESC i S recovery
        // in case the printer's command parser was stalled by a previous job error.
        final resetBuilder = BytesBuilder(copy: false)
          ..add(
            CommandCreator.createInvalidatePreamble(length: spec.initZeroBytes),
          )
          ..add(CommandCreator.initCommand)
          ..add(CommandCreator.requestStatusCommand);
        await transport.write(resetBuilder.takeBytes());
        final retryTimeout = timeout < const Duration(seconds: 2)
            ? timeout
            : const Duration(seconds: 2);
        raw32 = await transport.readExact(32, timeout: retryTimeout);
      }

      var parsed = StatusParser.parse(raw32, mode: mode);

      // If we read a stale asynchronous notification packet (Print completed 0x01
      // or Phase change 0x05/0x06) left in the transport buffer from an earlier job,
      // check whether the fresh `statusType == 0x00` reply to `ESC i S` is right behind it.
      for (
        int drainIdx = 0;
        drainIdx < 3 &&
            parsed.isReady &&
            (parsed.statusType == 0x01 ||
                parsed.statusType == 0x05 ||
                parsed.statusType == 0x06);
        drainIdx++
      ) {
        try {
          final nextRaw = await transport.readExact(
            32,
            timeout: const Duration(milliseconds: 120),
          );
          parsed = StatusParser.parse(nextRaw, mode: mode);
        } on TimeoutException {
          break;
        }
      }

      _lastStatus = parsed;
      if (parsed.isReady) {
        _transitionTo(PrinterSessionState.statusValid);
      } else {
        _transitionTo(PrinterSessionState.errorAborted);
      }
      return parsed;
    } on TimeoutException {
      _transitionTo(PrinterSessionState.timeoutAborted);
      rethrow;
    }
  }

  static bool _isSameHardwareModel(int detectedModelId, int targetModelId) {
    if (detectedModelId == targetModelId) return true;
    // MFi variants share the same hardware (seriesCode, modelCode) status signature
    // in ModelRegistry.detectModel:
    // - MW-140BT (0) & MW-145MFi (34)
    // - MW-260 (2) & MW-260MFi (35)
    // - PJ-763 (28) & PJ-763MFi (32)
    if ((detectedModelId == 0 && targetModelId == 34) ||
        (detectedModelId == 34 && targetModelId == 0)) {
      return true;
    }
    if ((detectedModelId == 2 && targetModelId == 35) ||
        (detectedModelId == 35 && targetModelId == 2)) {
      return true;
    }
    if ((detectedModelId == 28 && targetModelId == 32) ||
        (detectedModelId == 32 && targetModelId == 28)) {
      return true;
    }
    return false;
  }

  static String _describeMedia({
    required int widthMm,
    required int lengthMm,
    required int mediaType,
    int inkColorByte = 0,
    PaperProfile? matchedProfile,
  }) {
    final isTwoColor = mediaType == 0x81 || inkColorByte == 0x81;
    final kindStr = (mediaType == 0x11)
        ? '2:1 heat-shrink tube'
        : ((mediaType == 0x17)
              ? '3:1 heat-shrink tube'
              : ((mediaType == 0x13 || mediaType == 0x16)
                    ? 'FLe flexible ID label'
                    : (lengthMm > 0
                          ? '${widthMm}x${lengthMm}mm die-cut label'
                          : '${widthMm}mm${isTwoColor ? " 2-color Red/Black" : ""} continuous roll')));
    if (matchedProfile != null) {
      return '${matchedProfile.paperName} ($kindStr)';
    }
    return kindStr;
  }

  /// Validates a parsed 32-byte [PrinterStatus] against the target [PrintSettings]
  /// (`PrintStatusManager::updateStatus` at `0x001f19b0`, `checkStatus` at `0x001efeb0`,
  /// `checkPrinter` at `0x001e9d10`, `checkPaper` at `0x001f0c80`, and `getLabelInfo` at `0x001eca00`).
  static ({int errorCode, String? errorMessage}) validateStatusForPrint(
    PrinterStatus status,
    PrintSettings cfg,
  ) {
    final printerSpec = PrinterSpec.forModel(cfg.modelId);
    final paper = _resolvePaperProfile(cfg, printerSpec);

    // 1. In C++ `PrintStatusManager::checkStatus` (`0x001efeb0` lines 62-68),
    //    if any hardware error flag is set in Bytes 7..9 (or notification/phase),
    //    `getErrorInfo` takes precedence.
    if (!status.isReady) {
      return (errorCode: status.errorCode, errorMessage: status.errorMessage);
    }

    // 2. `PrintStatusManager::checkPrinter` (`0x001e9d10`):
    //    Verify 32-byte Brother status header (`80 20 42`) and model match.
    if (status.rawBytes.length < 32 ||
        status.rawBytes[0] != 0x80 ||
        status.rawBytes[1] != 0x20 ||
        status.rawBytes[2] != 0x42) {
      return (
        errorCode: BrotherErrorCodes.errorNotBrotherPrinter,
        errorMessage: 'Connected printer is not a Brother printer.',
      );
    }

    if (!_isSameHardwareModel(status.modelId, cfg.modelId)) {
      return (
        errorCode: BrotherErrorCodes.errorNotSameModel,
        errorMessage:
            'Connected printer (${status.modelName}) is not the target printer (${printerSpec.modelName}).',
      );
    }

    // 3. `PrintStatusManager::checkPaper` (`0x001f0c80`):
    //    - On PJ series (`this[0x5d] != 0` and `this[0x5c] == 0`):
    //      Check whether paper is inserted (`status.mediaType == 0` -> errorCode 4).
    if (printerSpec.series == PrinterSeries.pj) {
      if (status.mediaType == 0 &&
          status.mediaWidthMm == 0 &&
          status.errorByte2 == 0) {
        return (
          errorCode: BrotherErrorCodes.errorOutOfPaper,
          errorMessage: 'No paper is loaded in the printer.',
        );
      }
      return (errorCode: BrotherErrorCodes.errorNone, errorMessage: null);
    }

    //    - On MW, RJ, and TD series (`this[0x5c] == 0` in `PrinterSpecBuilder::getPrinterSpec`),
    //      `checkPaper` returns immediately because media is custom or sheet-fed without cassette ID.
    if (printerSpec.series != PrinterSeries.ql &&
        printerSpec.series != PrinterSeries.pt) {
      return (errorCode: BrotherErrorCodes.errorNone, errorMessage: null);
    }

    //    - On QL and PT series (`this[0x5c] != 0`):
    //      3a. PVC Tube media (`paper.paperId` in `29..36`, `Paper[0x5c] != 0` in `checkPaper` lines 155-345):
    final isPvcTube =
        printerSpec.series == PrinterSeries.pt &&
        paper.paperId >= 29 &&
        paper.paperId <= 36;
    if (isPvcTube) {
      if (status.rawBytes[27] == 0) {
        return (
          errorCode: BrotherErrorCodes.errorTubeInsertion,
          errorMessage: 'No tube is in the printer.',
        );
      }
      final ribbonState = (status.rawBytes[29] - 3) & 0xFF;
      if (status.rawBytes[28] == 0 || ribbonState < 2) {
        return (
          errorCode: BrotherErrorCodes.errorTubeRibbonEmpty,
          errorMessage: 'No tube ribbon is in the printer.',
        );
      }
      return (errorCode: BrotherErrorCodes.errorNone, errorMessage: null);
    }

    //      3b. Unsupported media (`status.mediaType == 0xFF`, `getLabelInfo` line 107):
    if (status.mediaType == 0xFF) {
      return (
        errorCode: BrotherErrorCodes.errorUnsupportedMedia,
        errorMessage: 'Unsupported media is loaded in the printer.',
      );
    }

    //      3c. No media in printer (`checkPaper` line 347):
    if ((status.mediaWidthMm == 0 && status.mediaLengthMm == 0) ||
        status.mediaType == 0) {
      return (
        errorCode: BrotherErrorCodes.errorPaperEmpty,
        errorMessage: 'No media is in the printer.',
      );
    }

    //      3d. Compare loaded media width, length, type, and 2-color flag against selected `PaperProfile`
    //          (`checkPaper` lines 440-450):
    final widthMatches =
        status.mediaWidthMm == paper.escIzWidthMm ||
        status.mediaWidthMm == paper.physicalWidthMm;
    final lengthMatches =
        status.mediaLengthMm == paper.physicalLengthMm ||
        status.mediaLengthMm == paper.escIzLengthMm;

    bool typeMatches = true;
    if (status.mediaType == 0x11) {
      // 2:1 Heat-Shrink Tube
      typeMatches = paper.mediaTypeByte == 0x11;
    } else if (status.mediaType == 0x17) {
      // 3:1 Heat-Shrink Tube
      typeMatches = paper.mediaTypeByte == 0x17;
    } else if (paper.mediaTypeByte == 0x11 || paper.mediaTypeByte == 0x17) {
      typeMatches = false;
    } else if (status.mediaType == 0x13 || status.mediaType == 0x16) {
      // FLe Flexible ID
      typeMatches = paper.paperId == 37;
    } else if (paper.paperId == 37) {
      typeMatches = false;
    } else if (printerSpec.series == PrinterSeries.ql) {
      if (status.mediaType == 0x8A || status.mediaType == 0x8B) {
        typeMatches = paper.mediaTypeByte == status.mediaType;
      } else if (paper.mediaTypeByte == 0x8A || paper.mediaTypeByte == 0x8B) {
        typeMatches = false;
      } else if (paper.isDieCut) {
        typeMatches =
            status.mediaType == 0x0B ||
            status.mediaType == 0x4B ||
            status.mediaType == 0x8B;
      } else if (paper.isRoll) {
        typeMatches =
            status.mediaType == 0x0A ||
            status.mediaType == 0x4A ||
            status.mediaType == 0x81 ||
            status.mediaType == 0x8A ||
            status.mediaType == 0x01;
      }
    }

    // Two-color Red/Black (W62RB, paperId 38) vs Monochrome (W62, paperId 16) check
    // on QL-800 / QL-810W / QL-820NWB (`*(this + 0x100) == 2` in `checkPaper` line 447):
    bool colorMatches = true;
    if (printerSpec.twoColorSupported) {
      final inkByte = status.rawBytes[25];
      final selectedIsTwoColor = paper.paperId == 38 || cfg.twoColorRedBlack;
      if (status.mediaType == 0x81 || inkByte == 0x81) {
        colorMatches = selectedIsTwoColor;
      } else if (inkByte == 0x01) {
        colorMatches = !selectedIsTwoColor;
      }
    }

    if (!widthMatches || !lengthMatches || !typeMatches || !colorMatches) {
      final loadedProfile = PaperDatabase.detectLoadedPaper(
        cfg.modelId,
        mediaWidthMm: status.mediaWidthMm,
        mediaLengthMm: status.mediaLengthMm,
        mediaType: status.mediaType,
        inkColorByte: status.rawBytes[25],
      );
      final loadedDesc = _describeMedia(
        widthMm: status.mediaWidthMm,
        lengthMm: status.mediaLengthMm,
        mediaType: status.mediaType,
        inkColorByte: status.rawBytes[25],
        matchedProfile: loadedProfile,
      );
      final selectedDesc = _describeMedia(
        widthMm: paper.physicalWidthMm,
        lengthMm: paper.physicalLengthMm,
        mediaType: (paper.paperId == 38 || cfg.twoColorRedBlack)
            ? 0x81
            : paper.mediaTypeByte,
        matchedProfile: paper,
      );
      return (
        errorCode: BrotherErrorCodes.errorWrongLabel,
        errorMessage:
            'The media in the printer ($loadedDesc) is different from print setting ($selectedDesc).',
      );
    }

    return (errorCode: BrotherErrorCodes.errorNone, errorMessage: null);
  }

  /// Executes the full raster print workflow:
  /// `connect -> checkStatus -> initialize -> configureMedia -> streamRaster -> finalizePage -> pollEnd`.
  ///
  /// Replaces `printBitmapJNI` (`0x001a6ff0`).
  Future<PrintJobResult> printImage(
    Uint8List rgbaPixels,
    int width,
    int height, [
    PrintSettings? settings,
  ]) async {
    final cfg = settings ?? PrintSettings(modelId: modelId);
    return printMultiPage(<Uint8List>[rgbaPixels], width, height, cfg);
  }

  /// Multi-page bitmap print pipeline (`printBitmapsJNI`, `0x001a71e0`).
  Future<PrintJobResult> printMultiPage(
    List<Uint8List> pagesRgba,
    int width,
    int height, [
    PrintSettings? settings,
  ]) async {
    return printDecodedPages(
      pagesRgba
          .map(
            (rgba) => DecodedRgbaImage(
              rgbaPixels: rgba,
              width: width,
              height: height,
            ),
          )
          .toList(),
      settings,
    );
  }

  /// Multi-page raster print pipeline supporting heterogeneous page dimensions
  /// (`printFileList` / `printBitmapsJNI`, `0x001a71e0`).
  Future<PrintJobResult> printDecodedPages(
    List<DecodedRgbaImage> pages, [
    PrintSettings? settings,
  ]) async {
    final cfg = settings ?? PrintSettings(modelId: modelId);
    _cancelRequested = false;
    _stateHistory.clear();
    _transitionTo(
      transport.isConnected
          ? PrinterSessionState.connected
          : PrinterSessionState.disconnected,
    );

    if (pages.isEmpty ||
        pages.any(
          (p) => p.width <= 0 || p.height <= 0 || p.rgbaPixels.isEmpty,
        )) {
      _transitionTo(PrinterSessionState.errorAborted);
      return PrintJobResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorBadFile,
        status: _lastStatus,
        bytesTransmitted: 0,
        stateHistory: stateHistory,
      );
    }

    if (cfg.copies < 1) {
      _transitionTo(PrinterSessionState.errorAborted);
      return PrintJobResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorInvalidParameter,
        errorMessage:
            'PrintSettings.copies must be at least 1 (got ${cfg.copies}).',
        status: _lastStatus,
        bytesTransmitted: 0,
        stateHistory: stateHistory,
      );
    }

    int totalSent = 0;

    try {
      if (!transport.isConnected) {
        await connect();
      }

      // 1. Pre-print status, model & media check (`RasterPrint::checkStatusBeforePrint` at `0x002033b0`
      //    -> `PrintStatusManager::updateStatus` at `0x001f19b0` -> `checkStatus` + `checkPaper`)
      if (cfg.verifyStatusBeforePrint) {
        final status = await checkStatus(
          mode: cfg.statusParseMode,
          timeout: cfg.statusTimeout,
        );
        final validation = validateStatusForPrint(status, cfg);
        if (validation.errorCode != BrotherErrorCodes.errorNone) {
          _transitionTo(PrinterSessionState.errorAborted);
          return PrintJobResult(
            isSuccess: false,
            errorCode: validation.errorCode,
            errorMessage: validation.errorMessage,
            status: status,
            bytesTransmitted: totalSent,
            stateHistory: stateHistory,
          );
        }
      }

      final modelInfo = ModelRegistry.byId(cfg.modelId);
      final printerSpec = PrinterSpec.forModel(cfg.modelId);
      Uint8List? effectiveCustomPaperBytes = cfg.customPaperCommandBytes;
      if ((effectiveCustomPaperBytes == null ||
              effectiveCustomPaperBytes.isEmpty) &&
          cfg.customPaperInfo != null) {
        final cpResult = CustomPaperCommandBuilder.create(
          cfg.customPaperInfo!,
          modelId: cfg.modelId,
        );
        if (!cpResult.isSuccess) {
          _transitionTo(PrinterSessionState.errorAborted);
          return PrintJobResult(
            isSuccess: false,
            errorCode: cpResult.errorCode,
            errorMessage: cpResult.parameterErrors.isNotEmpty
                ? cpResult.parameterErrors.join('; ')
                : null,
            status: _lastStatus,
            bytesTransmitted: totalSent,
            stateHistory: stateHistory,
          );
        }
        effectiveCustomPaperBytes = cpResult.commandBytes;
      }
      final hasCustomPaper =
          effectiveCustomPaperBytes != null &&
          effectiveCustomPaperBytes.isNotEmpty;
      final paper = _resolvePaperProfile(cfg, printerSpec);
      final isPjSeries = modelInfo.series == PrinterSeries.pj;

      // 2. Initialize printer engine (`RasterPrint::print` at `0x00205a10`):
      //    - For non-PJ series (`commandType != 1`): N zero bytes (350 on QL-1110NWB / RJ-4250WB)
      //      + [customPaperBinBytes] + ESC i a 0x01 + ESC @ [+ ESC ^ @ if Mode 9]
      //    - For PJ series (`commandType == 1`): ESC i a 0x00 + ESC @ [+ ESC ^ @ if Mode 9]
      //      (the 700 zero bytes on PJ non-Mode 9 are emitted inside `PJRasterData::makeRasterDataTiff`
      //      after the page control commands).
      //    Note: All job bytes (init + pages + finalize) are batched into `jobBuffer` before calling
      //    `transport.write()` once so MTU-chunked transports (like BLE GATT Write-With-Response)
      //    pack the stream into minimal maximum-sized MTU packets instead of incurring separate BLE
      //    round-trips for init, media config, raster, and 1-byte page finalize (`0x1A`).
      _transitionTo(PrinterSessionState.initializing);
      final jobBuffer = BytesBuilder(copy: false);
      if (!isPjSeries) {
        jobBuffer.add(
          CommandCreator.createInvalidatePreamble(
            length: printerSpec.initZeroBytes,
          ),
        );
      }
      if (hasCustomPaper) {
        jobBuffer.add(effectiveCustomPaperBytes);
      }
      jobBuffer
        ..add(
          isPjSeries
              ? CommandCreator.setRasterModePJCommand
              : CommandCreator.setRasterModeCommand,
        )
        ..add(CommandCreator.initCommand);
      if (cfg.useMode9 && printerSpec.mode9Supported) {
        jobBuffer.add(CommandCreator.initMode9Command);
      }

      final totalOutputPages = pages.length * cfg.copies;

      for (int pageIdx = 0; pageIdx < pages.length; pageIdx++) {
        if (_cancelRequested) {
          await cancel();
          return PrintJobResult(
            isSuccess: false,
            errorCode: BrotherErrorCodes.errorCommunicationError,
            status: _lastStatus,
            bytesTransmitted: totalSent,
            stateHistory: stateHistory,
          );
        }

        final page = pages[pageIdx];
        final pageWidth = page.width;
        final pageHeight = page.height;

        // Rasterize once per unique page (matches native `RasterPrint::print`, `0x00205a10`),
        // then emit `cfg.copies` uncollated copies (`[P0, P0, ..., P1, P1, ...]`).
        final pageBytes = buildRasterLinesPayload(
          page.rgbaPixels,
          pageWidth,
          pageHeight,
          cfg,
        );

        for (int copyIdx = 0; copyIdx < cfg.copies; copyIdx++) {
          if (_cancelRequested) {
            await cancel();
            return PrintJobResult(
              isSuccess: false,
              errorCode: BrotherErrorCodes.errorCommunicationError,
              status: _lastStatus,
              bytesTransmitted: totalSent,
              stateHistory: stateHistory,
            );
          }

          final globalPageIdx = pageIdx * cfg.copies + copyIdx;
          final isFirstPage = globalPageIdx == 0;
          final isLastPage = globalPageIdx == totalOutputPages - 1;

          // 3. Configure Media:
          //    - For PJ series (`PJRasterData::createStartPageCommand` at `0x001deb00` on page 0,
          //      `PJRasterData::createCommonPageCommand` at `0x001ded20` on subsequent pages):
          //      ESC ~ d -> ESC ~ p -> ESC ~ f -> ESC ~ - -> [ESC ~ e V] -> [ESC ~ e R]
          //      -> ESC ~ h / ESC ~ w -> ESC ~ l
          //    - For QL/PT/RJ/TD (`RasterData::createStartPageCommand` at `0x001fc950` +
          //      `RasterData::setControlCodeBeforePageCommand` at `0x001fbea0`):
          //      ESC i ! 0x00 -> ESC i z -> [ESC i K] -> ESC i M -> [ESC i A] -> ESC i d -> M
          _transitionTo(PrinterSessionState.configuringMedia);
          if (isPjSeries) {
            final isPj700Or800 =
                modelInfo.name.contains('7') || modelInfo.name.contains('8');
            final effectiveFeedByte =
                cfg.pjFeedModeByte ?? (paper.isRoll ? 0x01 : 0x02);
            final effectivePaperLengthDots = effectiveFeedByte == 0x00
                ? (paper.marginTopDots + pageHeight + cfg.feedMarginDots)
                : paper.paperLengthDots;
            if (isFirstPage) {
              jobBuffer.add(
                CommandCreator.createPjStartPageCommand(
                  enumId: paper.enumId,
                  resolutionDpi: printerSpec.resolutionX,
                  printableWidthDots: paper.widthDots,
                  marginRightDots: paper.marginRightDots,
                  paperLengthDots: effectivePaperLengthDots,
                  isRoll: paper.isRoll,
                  density: cfg.pjDensity,
                  twoPly: cfg.pjCarbon2Ply,
                  feedModeByte: effectiveFeedByte,
                  dashLine: cfg.pjDashLine,
                  supportsSpeed: isPj700Or800,
                  speed: cfg.pjSpeed,
                  supportsRollCase: isPj700Or800,
                  rollPrinterCase: cfg.pjRollPrinterCase,
                ),
              );
            } else {
              jobBuffer.add(
                CommandCreator.createPjPaperLengthCommand(
                  effectivePaperLengthDots,
                ),
              );
            }
          } else {
            if (isFirstPage) {
              if (printerSpec.changeStatusModeSupported) {
                jobBuffer.add(
                  CommandCreator.createChangeStatusModeCommand(notify: true),
                );
              }
            }
            jobBuffer.add(
              CommandCreator.createPrintInfoCommand(
                mediaType: paper.mediaTypeByte,
                mediaWidthMm: paper.escIzWidthMm,
                mediaLengthMm: paper.physicalLengthMm,
                rasterLineCount: pageHeight,
                pageType: isFirstPage ? 0 : 1,
                qualityPriority: !cfg.twoColorRedBlack,
              ),
            );
            if (printerSpec.advancedCutSupported) {
              jobBuffer.add(
                CommandCreator.createAdvancedCutCommand(
                  twoColor: cfg.twoColorRedBlack,
                  halfCut: cfg.halfCut,
                  cutAtEnd: cfg.cutAtEnd,
                  specialTape: cfg.specialTape,
                  highResolution: cfg.highResolution,
                ),
              );
            }
            jobBuffer.add(
              CommandCreator.createAutoCutCommand(
                autoCut: cfg.autoCut && printerSpec.autoCutSupported,
              ),
            );
            if (cfg.autoCut && printerSpec.autoCutSupported) {
              jobBuffer.add(
                CommandCreator.createCutIntervalCommand(cfg.cutPageInterval),
              );
            }
            final effectiveFeedMarginDots = hasCustomPaper
                ? (paper.isDieCut ? 0 : paper.feedMarginDots)
                : cfg.feedMarginDots;
            jobBuffer
              ..add(
                CommandCreator.createMarginFeedCommand(effectiveFeedMarginDots),
              )
              ..add(
                CommandCreator.createCompressionModeCommand(
                  packBits:
                      cfg.compressPackBits && printerSpec.tiffPackBitsSupported,
                ),
              );
          }

          // 4. Stream Pre-Rasterized Page Lines
          _transitionTo(PrinterSessionState.streamingRaster);
          jobBuffer.add(pageBytes);

          // 5. Finalize Page:
          //    - For PJ non-Mode 9: `ESC ~ \f` (`[0x1B, 0x7E, 0x0C]`) is already at the end of `pageBytes`.
          //    - For PJ Mode 9: `ESC ^ \f` (`[0x1B, 0x5E, 0x0C]`) is appended (`RasterPrint::createRasterData` at `0x00205690`).
          //    - For QL/PT/RJ/TD: `0x0C` FormFeed (intermediate page) or `0x1A` Final Print (last page).
          _transitionTo(PrinterSessionState.finalizingPage);
          if (isPjSeries) {
            if (cfg.useMode9 && printerSpec.mode9Supported) {
              jobBuffer.add(CommandCreator.mode9FormFeedCommand);
            }
            if (isLastPage) {
              // `RasterPrint::print` (`0x00205a10` lines 212-239) restores default mode `ESC i a 0xFF`
              jobBuffer.add(CommandCreator.setDefaultModeCommand);
            }
          } else {
            final pageEndCmd = isLastPage
                ? CommandCreator.finalPrintCommand
                : CommandCreator.formFeedCommand;
            jobBuffer.add(pageEndCmd);
          }
        }
      }

      final fullJobBytes = jobBuffer.takeBytes();
      await transport.write(fullJobBytes);
      totalSent += fullJobBytes.length;

      // 6. Optional Post-Print Status Poll (`BasePrinter::checkPrintStatus` at `0x001b6c40`)
      if (cfg.pollCompletionAfterPrint) {
        _transitionTo(PrinterSessionState.pollingJobEnd);
        final isPj = modelInfo.series == PrinterSeries.pj;
        if (isPj || !printerSpec.changeStatusModeSupported) {
          await transport.write(CommandCreator.requestStatusCommand);
        }
        int completedPages = 0;
        var deadline = DateTime.now().add(cfg.statusTimeout);
        while (true) {
          final remaining = deadline.difference(DateTime.now());
          final sliceTimeout = remaining.isNegative
              ? const Duration(milliseconds: 200)
              : remaining;
          Uint8List endRaw;
          try {
            endRaw = await transport.readExact(32, timeout: sliceTimeout);
          } on TimeoutException {
            // If no automatic notification arrived within statusTimeout, job bytes
            // have already flushed over the radio/bus; break out cleanly.
            break;
          }
          final endStatus = StatusParser.parse(
            endRaw,
            mode: cfg.statusParseMode,
          );
          _lastStatus = endStatus;

          if (!endStatus.isReady) {
            _transitionTo(PrinterSessionState.errorAborted);
            await cancel();
            return PrintJobResult(
              isSuccess: false,
              errorCode: endStatus.errorCode,
              errorMessage: endStatus.errorMessage,
              status: endStatus,
              bytesTransmitted: totalSent,
              stateHistory: stateHistory,
            );
          }

          // `statusType == 0x01` (Print completed): wait for all output pages (pages * copies).
          if (endStatus.statusType == 0x01) {
            completedPages++;
            if (completedPages >= totalOutputPages) {
              break;
            }
            deadline = DateTime.now().add(cfg.statusTimeout);
            continue;
          }

          // `statusType == 0x05` / `0x06` (Phase change: 0x01 = Printing, 0x00 = Waiting to receive / Idle)
          final isPrintingPhase =
              (endStatus.statusType == 0x05 || endStatus.statusType == 0x06) &&
              endStatus.phaseType == 0x01;
          if (isPrintingPhase) {
            deadline = DateTime.now().add(cfg.statusTimeout);
            continue;
          }
          if (!isPrintingPhase &&
              endStatus.statusType == 0x00 &&
              endStatus.phaseType == 0x00) {
            break;
          }
          if (DateTime.now().isAfter(deadline)) {
            break;
          }
        }
      }

      _transitionTo(PrinterSessionState.jobComplete);
      return PrintJobResult(
        isSuccess: true,
        errorCode: BrotherErrorCodes.errorNone,
        status: _lastStatus,
        bytesTransmitted: totalSent,
        stateHistory: stateHistory,
      );
    } on TimeoutException {
      return PrintJobResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorTimeout,
        errorMessage: 'Communication timeout waiting for printer status. If the printer Status LED is flashing red/orange, press the Feed or Power button on the printer to clear the hardware error, then try again.',
        status: _lastStatus,
        bytesTransmitted: totalSent,
        stateHistory: stateHistory,
      );
    }
  }

  /// Synthesizes the complete encoded raster lines payload for a single page without
  /// sending it over the wire (useful for offline PRN generation and golden parity tests).
  ///
  /// Matches `RasterData::convertBitmapToRasterPrnData` (`0x001f66f0`),
  /// `RasterData::createRawData` (`0x001f5280`), and `RasterData::createTiffData` (`0x001f5e00`):
  /// - Positions each 1-bit row of [width] dots into the full printhead width
  ///   (`printerSpec.printHeadPins ~/ 8` bytes, e.g. `162` bytes = `1296` pins on QL-1110NWB)
  ///   at pin offset `leftMargin + paper.rightPinOffsetDots` via `Util::setLeftMargin`,
  ///   and reverses bits and bytes across the full printhead line.
  /// - For QL series (`graphicCommandType == 1`), emits `'g'` (`0x67 0x00 [len] [data...]`).
  static Uint8List buildRasterLinesPayload(
    Uint8List rgbaPixels,
    int width,
    int height,
    PrintSettings cfg,
  ) {
    final out = BytesBuilder(copy: false);
    final bytesPerLine = (width + 7) >> 3;
    final printerSpec = PrinterSpec.forModel(cfg.modelId);
    final paper = _resolvePaperProfile(cfg, printerSpec);
    final printHeadBytes = (printerSpec.printHeadPins + 7) >> 3;

    // Calculate bit offset (`*(int *)(this + 0x760)` in `preCreateRasterDataFromOneBitmap`):
    // leftMargin + paper.rightPinOffsetDots
    final printableWidth = paper.widthDots;
    final leftMarginDots = printableWidth > width
        ? ((printableWidth - width) ~/ 2)
        : 0;
    final totalBitOffset = leftMarginDots + paper.rightPinOffsetDots;

    if (cfg.twoColorRedBlack) {
      final planes = BiColorSeparator.separateRgba(rgbaPixels, width, height);
      for (int y = 0; y < height; y++) {
        final rowStart = y * bytesPerLine;
        final rowEnd = rowStart + bytesPerLine;
        final rawBlack = Uint8List.sublistView(
          planes.blackPlane,
          rowStart,
          rowEnd,
        );
        final rawRed = Uint8List.sublistView(planes.redPlane, rowStart, rowEnd);
        final blackLine = RasterCompressor.positionAndReversePrintHeadLine(
          rawBlack,
          printHeadBytes: printHeadBytes,
          bitOffset: totalBitOffset,
        );
        final redLine = RasterCompressor.positionAndReversePrintHeadLine(
          rawRed,
          printHeadBytes: printHeadBytes,
          bitOffset: totalBitOffset,
        );
        out.add(
          RasterCompressor.encodeTwoColorRasterLine(
            blackLine,
            redLine,
            compress: cfg.compressPackBits && printerSpec.tiffPackBitsSupported,
          ),
        );
      }
      return out.takeBytes();
    }

    final binarized = HalftoneEngine.processRgbaImage(
      rgbaPixels,
      width,
      height,
      modelId: cfg.modelId,
      mode: cfg.halftoneMode,
      threshold: cfg.binaryThreshold,
    );
    final packed1Bit = HalftoneEngine.packTo1BitRaster(
      binarized,
      width,
      height,
      mirrorHorizontal: cfg.mirrorPrint,
      rotate180: cfg.rotate180,
    );

    // PocketJet (PJ-600/700/800 series) protocol (`PJRasterData::convertBitmapToRaster` at `0x001df6d0`)
    if (printerSpec.series == PrinterSeries.pj) {
      // `preCreateRasterDataFromOneBitmap` (`0x001f6c50` line 210):
      // `*(uint *)(this + 0x760) = getLeftMargin(widthDots, width) + *(ushort *)(this + 0xac)`
      // where `this + 0xac` (`Paper` offset `+0x44`) is `rightPinOffsetDots` = `0` on PJ.
      // Furthermore, `checkMargin` (`0x001f5570` line 58) enforces:
      // `param_3 >= param_1 + *(int *)(this + 0x760)` where `param_3` = `widthDots` + `this[0xac]`
      // (`2464` on Letter, `2400` on A4).
      // Because the PJ-773 printhead is exactly 2464 dots (308 bytes) wide and the firmware
      // already positions the 2464-dot (Letter) or 2400-dot (A4) printable window after
      // `ESC ~ h`, `ESC ~ $` (`stripNullData`) is 0-based relative to the printable area!
      final pjLeftMarginDots = leftMarginDots + paper.rightPinOffsetDots;
      final pjTopMarginDots = paper.marginTopDots;
      final pjPrintableLengthDots = paper.lengthDots > 0
          ? paper.lengthDots
          : (height + pjTopMarginDots);

      if (cfg.useMode9 && printerSpec.mode9Supported) {
        final is300 = printerSpec.resolutionX >= 300;
        final commandWidthBytes = is300
            ? 0x0148
            : 0x00DC; // 328 bytes (300 DPI) or 220 bytes (200 DPI)
        final mode9BitOffset = is300
            ? ((paper.paperWidthDots - width) - pjLeftMarginDots).clamp(
                0,
                paper.paperWidthDots,
              )
            : pjLeftMarginDots;
        return RasterCompressor.encodeMode9Page(
          packed1Bit,
          width: width,
          height: height,
          commandWidthBytes: commandWidthBytes,
          leftMarginDots: mode9BitOffset,
          topMarginDots: pjTopMarginDots,
          printableLengthDots: pjPrintableLengthDots,
          flipAndAlignRight: is300,
        );
      }

      return RasterCompressor.encodePjRasterPage(
        packed1Bit,
        width: width,
        height: height,
        leftMarginDots: pjLeftMarginDots,
        topMarginDots: pjTopMarginDots,
        printableLengthDots: pjPrintableLengthDots,
        initZeroBytes: printerSpec.initZeroBytes,
        includeFormFeed: true,
      );
    }

    final usePackBits =
        cfg.compressPackBits && printerSpec.tiffPackBitsSupported;
    final legacyG67 = printerSpec.graphicCommandType == 1;

    Uint8List? prevLine;
    for (int y = 0; y < height; y++) {
      final rowStart = y * bytesPerLine;
      final rowEnd = rowStart + bytesPerLine;
      final rawLine = Uint8List.sublistView(packed1Bit, rowStart, rowEnd);
      final line = RasterCompressor.positionAndReversePrintHeadLine(
        rawLine,
        printHeadBytes: printHeadBytes,
        bitOffset: totalBitOffset,
      );

      if (cfg.useMode9) {
        out.add(
          RasterCompressor.encodeMode9Line(
            line,
            previousLine: prevLine,
            isFirstLine: y == 0,
          ),
        );
        prevLine = line;
      } else if (usePackBits) {
        out.add(
          RasterCompressor.encodeRasterLineG(
            line,
            graphicCommandType: printerSpec.graphicCommandType,
          ),
        );
      } else {
        out.add(
          RasterCompressor.encodeUncompressedRasterLine(
            line,
            legacyG67Format: legacyG67,
          ),
        );
      }
    }

    return out.takeBytes();
  }

  /// Streams pre-rendered binary PRN data directly to the transport (`sendPrnJNI`, `0x001a6e20`).
  Future<PrintJobResult> sendPrn(Stream<List<int>> prnStream) async {
    int totalSent = 0;
    if (!transport.isConnected) {
      await connect();
    }
    _transitionTo(PrinterSessionState.streamingRaster);
    await for (final chunk in prnStream) {
      final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      await transport.write(bytes);
      totalSent += bytes.length;
    }
    _transitionTo(PrinterSessionState.jobComplete);
    return PrintJobResult(
      isSuccess: true,
      errorCode: BrotherErrorCodes.errorNone,
      status: _lastStatus,
      bytesTransmitted: totalSent,
      stateHistory: stateHistory,
    );
  }

  /// Cancels an active print job by transmitting the hardware reset/cancel sequence
  /// (`cancelJNI`, `0x001a8550`).
  Future<void> cancel() async {
    _cancelRequested = true;
    if (transport.isConnected) {
      await transport.write(CommandCreator.initCommand);
    }
  }

  // ===========================================================================
  // File Printing & Full Legacy SDK Convenience Facade (`com.brother.ptouch.sdk.Printer`)
  // ===========================================================================

  /// Prints a single file from disk (`printFile` in `com.brother.ptouch.sdk.Printer`):
  /// - `.prn` / `.bin`: streamed directly via [sendPrn].
  /// - `.pd3` / `.blf`: transferred via [transfer].
  /// - Image files (`.bmp`, `.png`, `.pbm`, `.pgm`, `.ppm`, or custom [imageDecoder]):
  ///   decoded into RGBA pixels and printed via [printImage].
  Future<PrintJobResult> printFile(
    String filePath, {
    PrintSettings? settings,
    ImageFileDecoder? imageDecoder,
  }) async {
    return printFileList(
      <String>[filePath],
      settings: settings,
      imageDecoder: imageDecoder,
    );
  }

  /// Prints a list of files in a single multi-page session (`printFileList` in
  /// `com.brother.ptouch.sdk.Printer`).
  Future<PrintJobResult> printFileList(
    List<String> filePaths, {
    PrintSettings? settings,
    ImageFileDecoder? imageDecoder,
  }) async {
    if (filePaths.isEmpty) {
      _transitionTo(PrinterSessionState.errorAborted);
      return PrintJobResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorBadFile,
        status: _lastStatus,
        bytesTransmitted: 0,
        stateHistory: stateHistory,
      );
    }

    // Check if all files are raw `.prn` / `.bin` streams
    final allPrn = filePaths.every((p) {
      final lower = p.toLowerCase();
      return lower.endsWith('.prn') || lower.endsWith('.bin');
    });

    if (allPrn) {
      for (final p in filePaths) {
        if (!await File(p).exists()) {
          _transitionTo(PrinterSessionState.errorAborted);
          return PrintJobResult(
            isSuccess: false,
            errorCode: BrotherErrorCodes.errorBadFile,
            status: _lastStatus,
            bytesTransmitted: 0,
            stateHistory: stateHistory,
          );
        }
      }
      Stream<List<int>> combinedPrnStream() async* {
        for (final p in filePaths) {
          yield* File(p).openRead();
        }
      }

      return sendPrn(combinedPrnStream());
    }

    // Check if single `.pd3` / `.blf` package
    if (filePaths.length == 1) {
      final lower = filePaths.first.toLowerCase();
      if (lower.endsWith('.pd3') || lower.endsWith('.blf')) {
        final txRes = await transfer(filePaths.first);
        return PrintJobResult(
          isSuccess: txRes.isSuccess,
          errorCode: txRes.errorCode,
          status: _lastStatus,
          bytesTransmitted: txRes.bytesTransferred,
          stateHistory: stateHistory,
        );
      }
    }

    final decodedPages = <DecodedRgbaImage>[];
    for (final path in filePaths) {
      final file = File(path);
      if (!await file.exists()) {
        _transitionTo(PrinterSessionState.errorAborted);
        return PrintJobResult(
          isSuccess: false,
          errorCode: BrotherErrorCodes.errorBadFile,
          status: _lastStatus,
          bytesTransmitted: 0,
          stateHistory: stateHistory,
        );
      }
      final bytes = await file.readAsBytes();
      final decoded = imageDecoder != null
          ? await imageDecoder(bytes, path)
          : PureDartImageDecoder.tryDecode(bytes, filePath: path);
      if (decoded == null) {
        _transitionTo(PrinterSessionState.errorAborted);
        return PrintJobResult(
          isSuccess: false,
          errorCode: BrotherErrorCodes.errorBadFile,
          status: _lastStatus,
          bytesTransmitted: 0,
          stateHistory: stateHistory,
        );
      }
      decodedPages.add(decoded);
    }

    return printDecodedPages(decodedPages, settings);
  }

  /// Sends a raw binary file directly to the printer (`sendBinaryFile`).
  Future<PrintJobResult> sendBinaryFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return PrintJobResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorBadFile,
        status: _lastStatus,
        bytesTransmitted: 0,
        stateHistory: stateHistory,
      );
    }
    return sendPrn(file.openRead());
  }

  /// Sends raw binary bytes directly to the printer (`sendBinary`).
  Future<PrintJobResult> sendBinary(Uint8List data) =>
      sendPrn(Stream<List<int>>.value(data));

  /// Transfers a `.pd3` or `.blf` template/package file to the printer (`transfer`).
  Future<FileTransferResult> transfer(
    String filePath, {
    bool isPtE500 = false,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const FileTransferResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorFileEmpty,
      );
    }
    final bytes = await file.readAsBytes();
    return TemplateManager(
      transport,
    ).transfer(bytes, fileName: filePath, isPtE500: isPtE500 || modelId == 58);
  }

  /// Updates printer firmware from a `.pd3` or `.blf` file path (`updateFirm`).
  Future<FileTransferResult> updateFirm(
    String filePath, {
    bool changeTransferMode = false,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const FileTransferResult(
        isSuccess: false,
        errorCode: BrotherErrorCodes.errorFileEmpty,
      );
    }
    final bytes = await file.readAsBytes();
    return FirmwareAndDeviceManager(transport).updateFirm(
      bytes,
      fileName: filePath,
      changeTransferMode: changeTransferMode,
    );
  }

  /// Queries the printer's installed firmware version (`getFirmVersion`).
  Future<String> getFirmVersion({
    FirmVerFactoryCommandType commandType = FirmVerFactoryCommandType.dc1Raster,
    Duration timeout = const Duration(seconds: 5),
  }) =>
      FirmwareAndDeviceManager(transport)
          .getFirmVersion(commandType: commandType, timeout: timeout);

  /// Queries the printer's installed media version (`getMediaVersion`).
  Future<String> getMediaVersion({
    Duration timeout = const Duration(seconds: 5),
  }) => FirmwareAndDeviceManager(transport).getMediaVersion(timeout: timeout);

  /// Queries the printer's hardware serial number (`getSerialNumber`).
  Future<String> getSerialNumber({
    bool useEscpCommand = false,
    Duration timeout = const Duration(seconds: 5),
  }) =>
      FirmwareAndDeviceManager(transport)
          .getSerialNumber(useEscpCommand: useEscpCommand, timeout: timeout);

  /// Queries the printer's current boot mode (`getBootMode`).
  Future<int> getBootMode({Duration timeout = const Duration(seconds: 5)}) =>
      FirmwareAndDeviceManager(transport).getBootMode(timeout: timeout);

  /// Queries the printer's self-test system report (`getSystemReport`).
  Future<String> getSystemReport({
    Duration timeout = const Duration(seconds: 5),
  }) => FirmwareAndDeviceManager(transport).getSystemReport(timeout: timeout);

  /// Queries the printer's stored template list (`getTemplateList`).
  Future<({int errorCode, List<TemplateInfo> templates})> getTemplateList({
    Duration timeout = const Duration(seconds: 5),
  }) => TemplateManager(transport).getTemplateList(timeout: timeout);

  /// Removes stored templates by ID (`removeTemplate`).
  Future<Uint8List> removeTemplate(List<int> keyList) =>
      TemplateManager(transport).removeTemplates(keyList);

  /// Queries NVRAM/EEPROM printer settings (`getPrinterSettings`).
  Future<({int errorCode, Map<PrinterSettingItem, String> settings})>
  getPrinterSettings(
    List<PrinterSettingItem> keys, {
    Duration timeout = const Duration(seconds: 5),
  }) => PrinterSettingManager(transport).getPrinterSettings(
    keys,
    isPjSeries: spec.series == PrinterSeries.pj,
    timeout: timeout,
  );

  /// Updates NVRAM/EEPROM printer settings (`updatePrinterSettings`).
  Future<({int errorCode, Uint8List bytesSent})> updatePrinterSettings(
    Map<PrinterSettingItem, String> settings, {
    bool includeWirelessHeader = false,
    bool saveSettings = true,
    bool applyReset = false,
  }) => PrinterSettingManager(transport).updatePrinterSettings(
    settings,
    isPjSeries: spec.series == PrinterSeries.pj,
    includeWirelessHeader: includeWirelessHeader,
    saveSettings: saveSettings,
    applyReset: applyReset,
  );

  /// Queries Bluetooth configuration preferences (`getBluetoothPreference`).
  Future<({int errorCode, BluetoothPreference preference})>
  getBluetoothPreference({
    bool? queryBluetooth21,
    Duration timeout = const Duration(seconds: 5),
  }) => PrinterSettingManager(transport).getBluetoothPreference(
    modelId: modelId,
    queryBluetooth21: queryBluetooth21,
    timeout: timeout,
  );

  /// Updates Bluetooth configuration preferences (`updateBluetoothPreference`).
  Future<({int errorCode, Uint8List bytesSent})> updateBluetoothPreference(
    BluetoothPreference preference, {
    bool saveSettings = true,
    bool queryCurrentBeforeUpdate = false,
    Duration timeout = const Duration(seconds: 5),
  }) => PrinterSettingManager(transport).updateBluetoothPreference(
    preference,
    modelId: modelId,
    saveSettings: saveSettings,
    queryCurrentBeforeUpdate: queryCurrentBeforeUpdate,
    timeout: timeout,
  );

  /// Queries a Brother network printer's SNMP MIB metadata (`getNetPrinterInfo`).
  static Future<NetPrinterInfo> getNetPrinterInfo(
    String ipAddress, {
    int port = 161,
    String community = 'public',
    SnmpUdpExchangeDelegate? udpDelegate,
    Duration timeout = const Duration(seconds: 3),
  }) => SnmpPrinterClient(udpDelegate: udpDelegate).getNetPrinterInfo(
    ipAddress,
    port: port,
    community: community,
    timeout: timeout,
  );
}
