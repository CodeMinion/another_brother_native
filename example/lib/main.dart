import 'dart:async';
import 'dart:ui' as ui;

import 'package:another_brother_native/brother_printer.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:universal_io/io.dart';

import 'android/adapters/android_printer_adapters.dart';
import 'android/delegates/android_printer_delegates.dart';
import 'ios/adapters/ios_printer_adapters.dart';
import 'ios/delegates/ios_printer_delegates.dart';
import 'linux/adapters/linux_printer_adapters.dart';
import 'linux/delegates/linux_printer_delegates.dart';
import 'macos/adapters/macos_printer_adapters.dart';
import 'macos/delegates/macos_printer_delegates.dart';
import 'windows/adapters/windows_printer_adapters.dart';
import 'windows/delegates/windows_printer_delegates.dart';

void main() {
  runApp(const BrotherLinuxExampleApp());
}

class BrotherLinuxExampleApp extends StatelessWidget {
  final bool? isAndroidOverride;
  final bool? isMacOSOverride;
  final bool? isIOSOverride;
  final bool? isWindowsOverride;

  const BrotherLinuxExampleApp({
    super.key,
    this.isAndroidOverride,
    this.isMacOSOverride,
    this.isIOSOverride,
    this.isWindowsOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    final isIOS = isIOSOverride ??
        (!isAndroid && isAndroidOverride == null && !kIsWeb && Platform.isIOS);
    final isMacOS = isMacOSOverride ??
        (!isAndroid &&
            !isIOS &&
            isAndroidOverride == null &&
            isIOSOverride == null &&
            isWindowsOverride != true &&
            !kIsWeb &&
            Platform.isMacOS);
    final isWindows = isWindowsOverride ??
        (!isAndroid &&
            !isIOS &&
            !isMacOS &&
            isAndroidOverride == null &&
            isIOSOverride == null &&
            isMacOSOverride == null &&
            !kIsWeb &&
            Platform.isWindows);
    return MaterialApp(
      title: isAndroid
          ? 'Brother Printer Android Bluetooth, BLE, Wi-Fi & USB Sample'
          : (isIOS
              ? 'Brother Printer iOS Bluetooth, BLE, Wi-Fi & USB Sample'
              : (isMacOS
                  ? 'Brother Printer macOS Bluetooth, BLE, Wi-Fi & USB Sample'
                  : (isWindows
                      ? 'Brother Printer Windows Bluetooth, BLE, Wi-Fi & USB Sample'
                      : 'Brother QL-1110NWB Linux Bluetooth & USB Sample'))),
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D47A1)),
        useMaterial3: true,
      ),
      home: BluetoothPrinterPage(
        isAndroidOverride: isAndroidOverride,
        isMacOSOverride: isMacOSOverride,
        isIOSOverride: isIOSOverride,
        isWindowsOverride: isWindowsOverride,
      ),
    );
  }
}

/// Step 1: Target Brother printer model selected by the user.
enum ExamplePrinter {
  ql1110nwb(
    displayName: 'QL-1110NWB',
    registryQuery: 'QL-1110NWB',
    defaultPort: PrinterPortType.bluetoothClassic,
    supportedPorts: <PrinterPortType>[
      PrinterPortType.bluetoothClassic,
      PrinterPortType.tcp,
      PrinterPortType.usb,
    ],
  ),
  ql820nwb(
    displayName: 'QL-820NWB',
    registryQuery: 'QL-820NWB',
    defaultPort: PrinterPortType.bluetoothClassic,
    supportedPorts: <PrinterPortType>[
      PrinterPortType.bluetoothClassic,
      PrinterPortType.tcp,
      PrinterPortType.usb,
    ],
  ),
  rj4250wb(
    displayName: 'RJ-4250WB',
    registryQuery: 'RJ_4250WB',
    defaultPort: PrinterPortType.ble,
    supportedPorts: <PrinterPortType>[
      PrinterPortType.ble,
      PrinterPortType.tcp,
      PrinterPortType.bluetoothClassic,
      PrinterPortType.usb,
    ],
  ),
  ptP910bt(
    displayName: 'PT-P910BT',
    registryQuery: 'PT_P910BT',
    defaultPort: PrinterPortType.bluetoothClassic,
    supportedPorts: <PrinterPortType>[
      PrinterPortType.bluetoothClassic,
      PrinterPortType.usb,
    ],
  ),
  pj773(
    displayName: 'PJ-773',
    registryQuery: 'PJ_773',
    defaultPort: PrinterPortType.tcp,
    supportedPorts: <PrinterPortType>[
      PrinterPortType.tcp,
      PrinterPortType.usb,
    ],
  );

  final String displayName;
  final String registryQuery;
  final PrinterPortType defaultPort;
  final List<PrinterPortType> supportedPorts;

  const ExamplePrinter({
    required this.displayName,
    required this.registryQuery,
    required this.defaultPort,
    required this.supportedPorts,
  });
}

class BluetoothPrinterPage extends StatefulWidget {
  final bool? isAndroidOverride;
  final bool? isMacOSOverride;
  final bool? isIOSOverride;
  final bool? isWindowsOverride;

  const BluetoothPrinterPage({
    super.key,
    this.isAndroidOverride,
    this.isMacOSOverride,
    this.isIOSOverride,
    this.isWindowsOverride,
  });

  @override
  State<BluetoothPrinterPage> createState() => _BluetoothPrinterPageState();
}

class _BluetoothPrinterPageState extends State<BluetoothPrinterPage> {
  static const int _labelHeight = 400;
  static const String _rj4250BinAssetPath =
      'assets/custom_paper/RJ4250WB-RD4inch.bin';
  static const String _rj4250BinPaperName = 'RJ4250WB-RD4in';

  static const List<PaperProfile> _qlPaperOptions = <PaperProfile>[
    PaperDatabase.ql103mmContinuous, // W103 (103mm / 1200 dots)
    PaperDatabase.ql62mmContinuous, // W62  (62mm / 696 dots)
  ];

  static const List<PaperProfile> _ql820PaperOptions = <PaperProfile>[
    PaperDatabase
        .ql62mmRedBlackContinuous, // W62RB (62mm Red/Black / 696 dots @ 300 DPI)
    PaperDatabase.ql700W62Continuous, // W62 (62mm Mono / 696 dots @ 300 DPI)
  ];

  static const List<PaperProfile> _pt36PaperOptions = <PaperProfile>[
    PaperDatabase.pt36W36mmTape, // PT.W36 (36mm TZe tape / 454 dots @ 360 DPI)
    PaperDatabase.pt36W24mmTape, // PT.W24 (24mm TZe tape / 320 dots @ 360 DPI)
    PaperDatabase.pt36W18mmTape, // PT.W18 (18mm TZe tape / 234 dots @ 360 DPI)
  ];

  static const List<PaperProfile> _pj773PaperOptions = <PaperProfile>[
    PaperDatabase
        .pjA4Sheet, // PaperSize.A4 (210x297mm / 2480x3508 dots @ 300 DPI)
    PaperDatabase
        .pjLetterSheet, // PaperSize.LETTER (216x279mm / 2464x3200 dots @ 300 DPI)
    PaperDatabase
        .pjA5Sheet, // PaperSize.A5 (148x210mm / 1668x2289 dots @ 300 DPI)
  ];

  final PrinterModelInfo _ql1110Model = ModelRegistry.findByName('QL-1110NWB')!;
  final PrinterModelInfo _ql820Model = ModelRegistry.findByName('QL-820NWB')!;
  final PrinterModelInfo _rj4250Model = ModelRegistry.findByName('RJ_4250WB')!;
  final PrinterModelInfo _ptP910Model = ModelRegistry.findByName('PT_P910BT')!;
  final PrinterModelInfo _pj773Model = ModelRegistry.findByName('PJ_773')!;

  final LinuxBluetoothDiscoveryService _linuxBtDiscoveryService =
      LinuxBluetoothDiscoveryService();
  final LinuxUsbDiscoveryService _linuxUsbDiscoveryService =
      LinuxUsbDiscoveryService();
  final LinuxBleDiscoveryService _linuxBleDiscoveryService =
      LinuxBleDiscoveryService();
  final LinuxWifiDiscoveryService _linuxWifiDiscoveryService =
      LinuxWifiDiscoveryService();

  final AndroidBluetoothDiscoveryService _androidBtDiscoveryService =
      AndroidBluetoothDiscoveryService();
  final AndroidUsbDiscoveryService _androidUsbDiscoveryService =
      AndroidUsbDiscoveryService();
  final AndroidBleDiscoveryService _androidBleDiscoveryService =
      AndroidBleDiscoveryService();
  final AndroidWifiDiscoveryService _androidWifiDiscoveryService =
      AndroidWifiDiscoveryService();

  final MacosBluetoothDiscoveryService _macosBtDiscoveryService =
      MacosBluetoothDiscoveryService();
  final MacosUsbDiscoveryService _macosUsbDiscoveryService =
      MacosUsbDiscoveryService();
  final MacosBleDiscoveryService _macosBleDiscoveryService =
      MacosBleDiscoveryService();
  final MacosWifiDiscoveryService _macosWifiDiscoveryService =
      MacosWifiDiscoveryService();

  final IosBluetoothDiscoveryService _iosBtDiscoveryService =
      IosBluetoothDiscoveryService();
  final IosUsbDiscoveryService _iosUsbDiscoveryService =
      IosUsbDiscoveryService();
  final IosBleDiscoveryService _iosBleDiscoveryService =
      IosBleDiscoveryService();
  final IosWifiDiscoveryService _iosWifiDiscoveryService =
      IosWifiDiscoveryService();

  final WindowsBluetoothDiscoveryService _windowsBtDiscoveryService =
      WindowsBluetoothDiscoveryService();
  final WindowsUsbDiscoveryService _windowsUsbDiscoveryService =
      WindowsUsbDiscoveryService();
  final WindowsBleDiscoveryService _windowsBleDiscoveryService =
      WindowsBleDiscoveryService();
  final WindowsWifiDiscoveryService _windowsWifiDiscoveryService =
      WindowsWifiDiscoveryService();

  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _isIOS =>
      widget.isIOSOverride ??
      (!_isAndroid &&
          widget.isAndroidOverride == null &&
          !kIsWeb &&
          Platform.isIOS);
  bool get _isMacOS =>
      widget.isMacOSOverride ??
      (!_isAndroid &&
          !_isIOS &&
          widget.isAndroidOverride == null &&
          widget.isIOSOverride == null &&
          widget.isWindowsOverride != true &&
          !kIsWeb &&
          Platform.isMacOS);
  bool get _isWindows =>
      widget.isWindowsOverride ??
      (!_isAndroid &&
          !_isIOS &&
          !_isMacOS &&
          widget.isAndroidOverride == null &&
          widget.isIOSOverride == null &&
          widget.isMacOSOverride == null &&
          !kIsWeb &&
          Platform.isWindows);
  String get _platformLabel => _isAndroid
      ? 'Android'
      : (_isIOS
          ? 'iOS'
          : (_isMacOS ? 'macOS' : (_isWindows ? 'Windows' : 'Linux')));

  PrinterDiscoveryService get _btDiscoveryService => _isAndroid
      ? _androidBtDiscoveryService
      : (_isIOS
          ? _iosBtDiscoveryService
          : (_isMacOS
              ? _macosBtDiscoveryService
              : (_isWindows
                  ? _windowsBtDiscoveryService
                  : _linuxBtDiscoveryService)));
  PrinterDiscoveryService get _usbDiscoveryService => _isAndroid
      ? _androidUsbDiscoveryService
      : (_isIOS
          ? _iosUsbDiscoveryService
          : (_isMacOS
              ? _macosUsbDiscoveryService
              : (_isWindows
                  ? _windowsUsbDiscoveryService
                  : _linuxUsbDiscoveryService)));
  PrinterDiscoveryService get _bleDiscoveryService => _isAndroid
      ? _androidBleDiscoveryService
      : (_isIOS
          ? _iosBleDiscoveryService
          : (_isMacOS
              ? _macosBleDiscoveryService
              : (_isWindows
                  ? _windowsBleDiscoveryService
                  : _linuxBleDiscoveryService)));
  PrinterDiscoveryService get _wifiDiscoveryService => _isAndroid
      ? _androidWifiDiscoveryService
      : (_isIOS
          ? _iosWifiDiscoveryService
          : (_isMacOS
              ? _macosWifiDiscoveryService
              : (_isWindows
                  ? _windowsWifiDiscoveryService
                  : _linuxWifiDiscoveryService)));

  final TextEditingController _manualIpController =
      TextEditingController(text: '192.168.1.42');

  ExamplePrinter _selectedPrinter = ExamplePrinter.ql1110nwb;
  PrinterPortType _connectionMode = PrinterPortType.bluetoothClassic;
  PaperProfile _selectedQlPaper = PaperDatabase.ql103mmContinuous;
  PaperProfile _selectedQl820Paper = PaperDatabase.ql62mmRedBlackContinuous;
  PaperProfile _selectedPtPaper = PaperDatabase.pt36W36mmTape;
  PaperProfile _selectedPjPaper = PaperDatabase.pjA4Sheet;
  Uint8List _rj4250BinBytes = Uint8List(0);
  CustomPaperBinDefinition? _rj4250BinDef;
  List<DiscoveredPrinter> _devices = <DiscoveredPrinter>[];
  DiscoveredPrinter? _selectedDevice;
  bool _onlyShowTargetModel = false;
  bool _isScanning = false;
  bool _isPrinting = false;
  bool _ptMultiPrintEnabled = false;
  int _ptMultiPrintCount = 3;
  String _statusMessage =
      'Step 1: Pick a printer model. Step 2: Pick a connection type. Step 3: Click "Scan Bluetooth" to discover nearby printers.';

  ui.Image? _previewImage;
  Uint8List? _rgbaPixels;

  bool get _isUsbMode => _connectionMode == PrinterPortType.usb;
  bool get _isBleMode => _connectionMode == PrinterPortType.ble;
  bool get _isWifiMode => _connectionMode == PrinterPortType.tcp;
  bool get _isQl820Mode => _selectedPrinter == ExamplePrinter.ql820nwb;
  bool get _isPj773Mode => _selectedPrinter == ExamplePrinter.pj773;
  bool get _isPjWifiMode => _isPj773Mode && _isWifiMode;
  bool get _isQlWifiMode =>
      (_selectedPrinter == ExamplePrinter.ql1110nwb || _isQl820Mode) &&
      _isWifiMode;
  bool get _isRjWifiMode =>
      _selectedPrinter == ExamplePrinter.rj4250wb && _isWifiMode;
  bool get _isRj4250Mode => _selectedPrinter == ExamplePrinter.rj4250wb;
  bool get _isPtP910Mode => _selectedPrinter == ExamplePrinter.ptP910bt;
  bool get _isTwoColorRedBlack =>
      _isQl820Mode &&
      _activePaper.paperId == PaperDatabase.ql62mmRedBlackContinuous.paperId;

  List<PrinterPortType> get _availablePorts => _selectedPrinter.supportedPorts;

  PrinterModelInfo get _targetModel {
    switch (_selectedPrinter) {
      case ExamplePrinter.ql1110nwb:
        return _ql1110Model;
      case ExamplePrinter.ql820nwb:
        return _ql820Model;
      case ExamplePrinter.rj4250wb:
        return _rj4250Model;
      case ExamplePrinter.ptP910bt:
        return _ptP910Model;
      case ExamplePrinter.pj773:
        return _pj773Model;
    }
  }

  static String _portLabel(PrinterPortType port) {
    switch (port) {
      case PrinterPortType.usb:
        return 'USB';
      case PrinterPortType.ble:
        return 'BLE';
      case PrinterPortType.tcp:
        return 'Wi-Fi';
      case PrinterPortType.bluetoothClassic:
        return 'Bluetooth';
    }
  }

  static IconData _portIcon(PrinterPortType port) {
    switch (port) {
      case PrinterPortType.usb:
        return Icons.usb;
      case PrinterPortType.ble:
        return Icons.bluetooth_connected;
      case PrinterPortType.tcp:
        return Icons.wifi;
      case PrinterPortType.bluetoothClassic:
        return Icons.bluetooth;
    }
  }

  String get _modeLabel => _portLabel(_connectionMode);

  List<PaperProfile> get _paperOptions {
    if (_isPj773Mode) return _pj773PaperOptions;
    if (_isPtP910Mode) return _pt36PaperOptions;
    if (_isQl820Mode) return _ql820PaperOptions;
    return _qlPaperOptions;
  }

  PaperProfile get _selectedPaper {
    if (_isPj773Mode) return _selectedPjPaper;
    if (_isPtP910Mode) return _selectedPtPaper;
    if (_isQl820Mode) return _selectedQl820Paper;
    return _selectedQlPaper;
  }

  PaperProfile get _activePaper {
    if (_isRj4250Mode) {
      final def = _rj4250BinDef;
      if (def != null) {
        return PaperProfile(
          paperId: def.paperId,
          enumId: def.paperId,
          nativeLabelId: def.paperId,
          paperName: _rj4250BinPaperName,
          widthDots: def.widthDots,
          lengthDots: def.lengthDots,
          paperWidthDots: def.paperWidthDots,
          paperLengthDots: def.paperLengthDots,
          physicalWidthMm: def.tapeWidthMm,
          physicalLengthMm: def.tapeLengthMm,
          escIzWidthMm: def.escIzWidthMm,
          escIzLengthMm: def.tapeLengthMm,
          rightPinOffsetDots: def.rightPinOffsetDots,
          marginLeftDots: def.marginLeftDots,
          marginTopDots: def.feedMarginDots,
          feedMarginDots: def.feedMarginDots,
          resolutionX: 203,
          resolutionY: 203,
          isDieCut: !def.isContinuousRoll,
          isRoll: def.isContinuousRoll,
        );
      }
      return PaperDatabase.rj102mmRoll;
    }
    return _selectedPaper;
  }

  int get _labelWidth => _activePaper.widthDots;

  @override
  void reassemble() {
    super.reassemble();
    // Refresh cached paper profile & regenerate sample label bitmap on Hot Reload
    if (_isPj773Mode) {
      _selectedPjPaper = PaperDatabase.pj300SheetPaperList.firstWhere(
        (p) => p.paperId == _selectedPjPaper.paperId,
        orElse: () => PaperDatabase.pjA4Sheet,
      );
    }
    _generateSampleLabelImage();
  }

  @override
  void dispose() {
    _manualIpController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _initRj4250CustomPaperBinSync();
    _loadRj4250CustomPaperBinAsset();
    _generateSampleLabelImage();
  }

  void _initRj4250CustomPaperBinSync() {
    try {
      final f = File(_rj4250BinAssetPath);
      if (f.existsSync()) {
        final bytes = f.readAsBytesSync();
        _rj4250BinBytes = bytes;
        _rj4250BinDef = CustomPaperBinParser.tryParse(bytes, dpi: 203);
      }
    } catch (_) {}
  }

  /// Loads `assets/custom_paper/RJ4250WB-RD4inch.bin` from the example app's asset bundle
  /// and decodes its `ESC i U O` / `ESC i U w` geometry via `CustomPaperBinParser`.
  Future<void> _loadRj4250CustomPaperBinAsset() async {
    try {
      final byteData = await rootBundle.load(_rj4250BinAssetPath);
      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final parsed = CustomPaperBinParser.tryParse(bytes, dpi: 203);
      if (!mounted) return;
      setState(() {
        _rj4250BinBytes = bytes;
        if (parsed != null) {
          _rj4250BinDef = parsed;
        }
      });
      if (_isRj4250Mode) {
        await _generateSampleLabelImage();
      }
    } catch (_) {
      // Ignore if asset load fails.
    }
  }

  void _selectPrinter(ExamplePrinter printer) {
    if (_selectedPrinter == printer) return;
    setState(() {
      _selectedPrinter = printer;
      // Default to the newly selected printer's primary connection mode
      // if the previous connection mode is not applicable, or use defaultPort.
      _connectionMode = printer.defaultPort;
      _devices = <DiscoveredPrinter>[];
      _selectedDevice = null;
      _statusMessage = _buildSelectionStatusMessage();
    });
    _generateSampleLabelImage();
  }

  void _selectConnectionMode(PrinterPortType port) {
    if (_connectionMode == port || !_availablePorts.contains(port)) return;
    setState(() {
      _connectionMode = port;
      _devices = <DiscoveredPrinter>[];
      _selectedDevice = null;
      _statusMessage = _buildSelectionStatusMessage();
    });
    _generateSampleLabelImage();
  }

  String _buildSelectionStatusMessage() {
    final modelName = _targetModel.name;
    final mode = _modeLabel;
    if (_isRj4250Mode) {
      final def = _rj4250BinDef;
      return 'Selected $modelName over $mode ($_rj4250BinPaperName custom paper .bin: '
          '${_rj4250BinBytes.length}B, ${def?.tapeWidthMm ?? 102}mm/${def?.inchDisplayName ?? "4\""} roll, '
          '${def?.widthDots ?? 788} printable dots). Click "Scan $mode"${_isWifiMode ? ", enter an IP," : ""} or "Add Simulated $modelName".';
    }
    if (_isPtP910Mode) {
      final ptPaper = _selectedPtPaper;
      return 'Selected $modelName over $mode (PT.${ptPaper.paperName} • ${ptPaper.physicalWidthMm}mm TZe tape, '
          '${ptPaper.widthDots} printable dots @ 360 DPI). Click "Scan $mode" or "Add Simulated $modelName".';
    }
    if (_isPj773Mode) {
      final pjPaper = _selectedPjPaper;
      return 'Selected $modelName over $mode (PaperSize.${pjPaper.paperName} • '
          '${pjPaper.physicalWidthMm}x${pjPaper.physicalLengthMm}mm full-page sheet, '
          '${pjPaper.widthDots} printable dots @ 300 DPI). Click "Scan $mode"${_isWifiMode ? ", enter an IP," : ""} or "Add Simulated $modelName".';
    }
    if (_isQl820Mode) {
      final ql820Paper = _selectedQl820Paper;
      final colorDesc =
          _isTwoColorRedBlack ? '2-Color Red/Black' : 'Monochrome';
      return 'Selected $modelName over $mode (${ql820Paper.paperName} • ${ql820Paper.physicalWidthMm}mm $colorDesc roll, '
          '${ql820Paper.widthDots} printable dots @ 300 DPI). Click "Scan $mode"${_isWifiMode ? ", enter an IP," : ""} or "Add Simulated $modelName".';
    }
    final qlPaper = _selectedQlPaper;
    return 'Selected $modelName over $mode (${qlPaper.paperName} • ${qlPaper.physicalWidthMm}mm roll, '
        '${qlPaper.widthDots} printable dots @ 300 DPI). Click "Scan $mode"${_isWifiMode ? ", enter an IP," : ""} or "Add Simulated $modelName".';
  }

  /// Renders a crisp sample shipping/barcode label using `dart:ui` PictureRecorder
  /// and extracts its raw RGBA pixel buffer for `PrinterSession.printImage`.
  Future<void> _generateSampleLabelImage() async {
    final paper = _activePaper;
    final width = paper.widthDots;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, width.toDouble(), _labelHeight.toDouble()),
    );

    // White background
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), _labelHeight.toDouble()),
      Paint()..color = Colors.white,
    );

    // Thick black border
    canvas.drawRect(
      Rect.fromLTWH(6, 6, width - 12.0, _labelHeight - 12.0),
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );

    // Header text: BROTHER QL-1110NWB, BROTHER QL-820NWB (W62RB Red/Black), BROTHER RJ-4250WB, BROTHER PT-P910BT, or BROTHER PJ-773 (A4)
    final isTwoColor = _isTwoColorRedBlack;
    final titleText = _isRj4250Mode
        ? 'BROTHER RJ-4250WB (${paper.paperName} • ${paper.physicalWidthMm}mm / 4")'
        : (_isPtP910Mode
            ? 'BROTHER PT-P910BT (PT.${paper.paperName} • ${paper.physicalWidthMm}mm TZe)'
            : (_isPj773Mode
                ? 'BROTHER PJ-773 (PaperSize.${paper.paperName} • ${paper.physicalWidthMm}x${paper.physicalLengthMm}mm)'
                : (_isQl820Mode
                    ? 'BROTHER QL-820NWB (${paper.paperName} • ${paper.physicalWidthMm}mm${isTwoColor ? " RED/BLACK" : ""})'
                    : 'BROTHER QL-1110NWB (${paper.paperName} - ${paper.physicalWidthMm}mm)')));
    final titlePainter = TextPainter(
      text: TextSpan(
        text: titleText,
        style: TextStyle(
          color: isTwoColor ? const Color(0xFFD32F2F) : Colors.black,
          fontSize:
              _isPtP910Mode ? 22 : ((_isRj4250Mode || _isQl820Mode) ? 24 : 32),
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width - 48.0);
    titlePainter.paint(canvas, const Offset(24, 24));

    final transportDesc = _isBleMode
        ? (_isRj4250Mode
            ? 'BLE GATT (180B MTU) • RJ4250WB-RD4inch.bin (${_rj4250BinBytes.length}B)'
            : 'BLE GATT (180B MTU)')
        : (_isRjWifiMode
            ? 'Wi-Fi TCP (Port 9100) • RJ4250WB-RD4inch.bin (${_rj4250BinBytes.length}B)'
            : (_isPjWifiMode
                ? 'Wi-Fi TCP (Port 9100) • 300 DPI PocketJet ${paper.paperName} Sheet'
                : (_isQlWifiMode
                    ? 'Wi-Fi TCP (Port 9100) • 300 DPI${isTwoColor ? " 2-Color Red/Black" : " Continuous Roll"}'
                    : (_isUsbMode
                        ? '$_platformLabel USB Bulk (${_isAndroid ? "UsbManager" : (_isIOS ? "ExternalAccessory" : (_isMacOS ? "IOKit USB" : (_isWindows ? "usbprint.sys" : "/dev/usb/lp*")))})'
                        : (_isPtP910Mode
                            ? 'Bluetooth RFCOMM • 360 DPI TZe'
                            : (_isQl820Mode
                                ? 'Bluetooth RFCOMM • ${isTwoColor ? "2-Color Red/Black (DK-22251)" : "300 DPI Roll"}'
                                : '$_platformLabel Bluetooth RFCOMM'))))));
    final subPainter = TextPainter(
      text: TextSpan(
        text:
            'Pure-Dart Brother SDK • ${width}x$_labelHeight dots • $transportDesc',
        style: TextStyle(
          color: Colors.black87,
          fontSize:
              _isPtP910Mode ? 15 : ((_isRj4250Mode || _isQl820Mode) ? 17 : 22),
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width - 48.0);
    subPainter.paint(canvas, Offset(24, _isPtP910Mode ? 80 : 76));

    // For 2-Color Red/Black (W62RB on QL-820NWB), draw a vibrant Red banner and alternate Red/Black barcode groups
    if (isTwoColor) {
      final redPaint = Paint()..color = const Color(0xFFD32F2F);
      canvas.drawRect(
        Rect.fromLTWH(24, 112, width - 48.0, 36),
        redPaint,
      );
      final redBannerPainter = TextPainter(
        text: const TextSpan(
          text: 'TWO-COLOR RED / BLACK THERMAL TAPE (W62RB • DK-22251)',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width - 64.0);
      redBannerPainter.paint(canvas, const Offset(32, 120));
    }

    // Simulated barcode stripes
    final barPaint = Paint()..color = Colors.black;
    final redBarPaint = Paint()..color = const Color(0xFFD32F2F);
    final barTop = isTwoColor ? 162.0 : 130.0;
    final barHeight = isTwoColor ? 198.0 : 230.0;
    for (int x = 24; x < width - 24; x += 14) {
      final idx = x ~/ 14;
      final barWidth = (idx % 3 == 0) ? 8.0 : 4.0;
      final useRed = isTwoColor && (idx % 5 == 0);
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), barTop, barWidth, barHeight),
        useRed ? redBarPaint : barPaint,
      );
    }

    final picture = recorder.endRecording();
    final img = await picture.toImage(width, _labelHeight);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);

    if (!mounted) return;
    setState(() {
      _previewImage = img;
      _rgbaPixels = byteData!.buffer.asUint8List();
    });
  }

  Future<void> _scanDevices() async {
    final isUsb = _isUsbMode;
    final isBle = _isBleMode;
    final isWifi = _isWifiMode;
    final isPt = _isPtP910Mode;
    setState(() {
      _isScanning = true;
      _statusMessage = isUsb
          ? (_isAndroid
              ? 'Scanning Android USB OTG printer devices (UsbManager 0x04f9)...'
              : (_isIOS
                  ? 'Checking iOS MFi ExternalAccessory devices (wired USB/OTG is unsupported for Brother printers on iOS)...'
                  : (_isMacOS
                      ? 'Scanning macOS IOKit USB printer devices (0x04f9)...'
                      : (_isWindows
                          ? 'Scanning Windows USB printer devices (usbprint.sys VID_04F9)...'
                          : 'Scanning Linux USB printer devices (/dev/usb/lp* & lsusb)...'))))
          : (isBle
              ? 'Scanning BLE printers (3000ms timeout) for RJ-4250WB...'
              : (isWifi
                  ? 'Scanning LAN for ${_targetModel.name} Wi-Fi printers (SNMP UDP 161 & mDNS port 9100)...'
                  : (isPt
                      ? 'Scanning paired Bluetooth Classic printers for PT-P910BT...'
                      : (_isAndroid
                          ? 'Scanning paired Android Bluetooth Classic devices...'
                          : (_isIOS
                              ? 'Scanning connected iOS MFi Bluetooth Classic accessories...'
                              : (_isMacOS
                                  ? 'Scanning paired macOS IOBluetooth & /dev/cu.* devices...'
                                  : (_isWindows
                                      ? 'Scanning paired Windows Bluetooth Classic (RFCOMM) devices...'
                                      : 'Scanning Linux BlueZ devices via bluetoothctl...')))))));
    });

    final PrinterDiscoveryService service = isUsb
        ? _usbDiscoveryService
        : (isBle
            ? _bleDiscoveryService
            : (isWifi ? _wifiDiscoveryService : _btDiscoveryService));
    List<DiscoveredPrinter> found;
    try {
      found = await service
          .discover(
            timeout: isBle
                ? const Duration(milliseconds: 3000)
                : const Duration(seconds: 2),
          )
          .toList();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _devices = <DiscoveredPrinter>[];
        _selectedDevice = null;
        _isScanning = false;
        _statusMessage = '$_modeLabel discovery failed: $e';
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _devices = found;
      _isScanning = false;
      final visible = _filteredDevices;
      if (visible.isNotEmpty) {
        _selectedDevice = visible.first;
        _statusMessage =
            'Found ${visible.length} $_modeLabel device(s). Select a printer below.';
      } else {
        _selectedDevice = null;
        _statusMessage = isUsb
            ? (_isAndroid
                ? 'No USB OTG Brother printers found. You can add a simulated ${_targetModel.name} to test the full USB print flow.'
                : (_isIOS
                    ? 'Wired USB/OTG printing is not supported on iOS for Brother printers (MFi on models like QL-1110NWB and PT-P910BT is Bluetooth-only; iOS does not expose USB Printer Class APIs). Use Bluetooth Classic (MFi) or Wi-Fi instead, or add a simulated ${_targetModel.name} to test the USB print flow.'
                    : (_isMacOS
                        ? 'No macOS IOKit Brother USB printers found. You can add a simulated ${_targetModel.name} to test the full USB print flow.'
                        : (_isWindows
                            ? 'No Windows Brother USB printers found. You can add a simulated ${_targetModel.name} to test the full USB print flow.'
                            : 'No USB printers found at /dev/usb/lp*. You can add a simulated QL-1110NWB to test the full USB print flow.'))))
            : (isBle
                ? 'No BLE printers found. Click "Add Simulated RJ-4250WB" to test the BLE + RJ4250WB-RD4inch.bin print flow.'
                : (isWifi
                    ? 'No Wi-Fi printers discovered via broadcast. Enter a printer IP below or click "Add Simulated ${_targetModel.name}" to test the Wi-Fi TCP 9100 print flow.'
                    : (isPt
                        ? 'No paired PT-P910BT Bluetooth printers found. Click "Add Simulated PT-P910BT" to test the PT.W36 Bluetooth print flow.'
                        : (_isAndroid || _isIOS || _isMacOS || _isWindows
                            ? 'No paired Bluetooth Classic printers found. You can add a simulated ${_targetModel.name} to test the full print flow.'
                            : 'No Bluetooth devices found via bluetoothctl. You can add a simulated QL-1110NWB to test the full print flow.'))));
      }
    });
  }

  List<DiscoveredPrinter> get _filteredDevices {
    if (!_onlyShowTargetModel) return _devices;
    if (_isRj4250Mode) {
      return _devices
          .where(
            (d) =>
                d.modelName.toUpperCase().contains('RJ-4250') ||
                d.modelName.toUpperCase().contains('RJ_4250') ||
                d.modelName.toUpperCase().contains('RJ4250') ||
                d.modelName.toUpperCase().contains('RJ-420'),
          )
          .toList();
    }
    if (_isPtP910Mode) {
      return _devices
          .where(
            (d) =>
                d.modelName.toUpperCase().contains('PT-P910') ||
                d.modelName.toUpperCase().contains('PT_P910') ||
                d.modelName.toUpperCase().contains('P910BT'),
          )
          .toList();
    }
    if (_isPj773Mode) {
      return _devices
          .where(
            (d) =>
                d.modelName.toUpperCase().contains('PJ-773') ||
                d.modelName.toUpperCase().contains('PJ_773') ||
                d.modelName.toUpperCase().contains('PJ773'),
          )
          .toList();
    }
    if (_isQl820Mode) {
      return _devices
          .where(
            (d) =>
                d.modelName.toUpperCase().contains('QL-820') ||
                d.modelName.toUpperCase().contains('QL_820') ||
                d.modelName.toUpperCase().contains('QL820'),
          )
          .toList();
    }
    return _devices
        .where(
          (d) =>
              d.modelName.toUpperCase().contains('QL-1110') ||
              d.modelName.toUpperCase().contains('QL_1110'),
        )
        .toList();
  }

  void _addManualWifiIp([String? rawIp]) {
    final ip = (rawIp ?? _manualIpController.text).trim();
    if (ip.isEmpty) return;
    final modelName = _targetModel.name;
    final printer = DiscoveredPrinter(
      modelName: '$modelName ($ip)',
      identifier: ip,
      portType: PrinterPortType.tcp,
      metadata: <String, dynamic>{
        'ipAddress': ip,
        'port': 9100,
        if (_isRj4250Mode) 'customPaperBin': 'RJ4250WB-RD4inch.bin',
      },
    );
    setState(() {
      _devices = <DiscoveredPrinter>[
        printer,
        ..._devices.where((d) => d.identifier != ip),
      ];
      _selectedDevice = printer;
      _statusMessage =
          'Added $modelName Wi-Fi target at $ip:9100. Ready to print.';
    });
  }

  void _addSimulatedPrinter() {
    final modelName = _targetModel.name;
    final platform = _platformLabel;
    final DiscoveredPrinter simulated;
    if (_isUsbMode) {
      simulated = DiscoveredPrinter(
        modelName: '$modelName (Simulated $platform USB)',
        identifier: _isAndroid
            ? '/dev/bus/usb/001/002'
            : (_isIOS
                ? 'ea://0x04f9:0x20a8'
                : (_isMacOS
                    ? 'iokit://0x04f9:0x20a8'
                    : (_isWindows
                        ? WindowsUsbDiscoveryService.buildUsbPrintSymbolicLink(
                            vidHex: '04f9',
                            pidHex: '20a8',
                            serial: '0000',
                          )
                        : '/dev/usb/lp0'))),
        portType: PrinterPortType.usb,
        metadata: <String, dynamic>{
          'simulated': true,
          'vendorId': '0x04f9',
          'productId': '0x209d',
          if (_isRj4250Mode) 'customPaperBin': 'RJ4250WB-RD4inch.bin',
        },
      );
    } else if (_isBleMode) {
      simulated = DiscoveredPrinter(
        modelName: '$modelName (Simulated BLE)',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'simulated': true,
          'localName': 'RJ-4250WB_50EC',
          'customPaperBin': 'RJ4250WB-RD4inch.bin',
        },
      );
    } else if (_isWifiMode) {
      final simIp = _isRj4250Mode
          ? '192.168.1.42'
          : (_isPj773Mode
              ? '192.168.1.77'
              : (_isQl820Mode ? '192.168.1.82' : '192.168.1.110'));
      simulated = DiscoveredPrinter(
        modelName: '$modelName (Simulated Wi-Fi)',
        identifier: simIp,
        portType: PrinterPortType.tcp,
        metadata: <String, dynamic>{
          'simulated': true,
          'ipAddress': simIp,
          'port': 9100,
          if (_isRj4250Mode) 'customPaperBin': 'RJ4250WB-RD4inch.bin',
          if (_isPj773Mode) 'paperSize': _selectedPjPaper.paperName,
        },
      );
    } else if (_isPtP910Mode) {
      simulated = DiscoveredPrinter(
        modelName: 'PT-P910BT (Simulated $platform BT)',
        identifier: '00:80:77:91:0B:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: const <String, dynamic>{
          'simulated': true,
          'labelName': 'PT.W36',
        },
      );
    } else if (_isQl820Mode) {
      simulated = DiscoveredPrinter(
        modelName: 'QL-820NWB (Simulated $platform BT)',
        identifier: '00:80:77:82:0B:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: const <String, dynamic>{
          'simulated': true,
          'labelName': 'W62RB',
        },
      );
    } else if (_isRj4250Mode) {
      simulated = DiscoveredPrinter(
        modelName: 'RJ-4250WB (Simulated $platform BT)',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.bluetoothClassic,
        metadata: const <String, dynamic>{
          'simulated': true,
          'customPaperBin': 'RJ4250WB-RD4inch.bin',
        },
      );
    } else {
      simulated = DiscoveredPrinter(
        modelName: 'QL-1110NWB (Simulated $platform BT)',
        identifier: '00:80:77:11:10:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: const <String, dynamic>{'simulated': true},
      );
    }
    setState(() {
      _devices = <DiscoveredPrinter>[simulated, ..._devices];
      _selectedDevice = simulated;
      _statusMessage =
          'Added simulated ${_targetModel.name} (${simulated.identifier}) over $_modeLabel. Ready to print.';
    });
  }

  Uint8List _buildRj4250ReadyStatusPacket(int mediaWidthMm) {
    return Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42 // 'B' (Brother)
      ..[3] = 0x37 // '7' (RJ-4000 Series, matches ESC i U O offset +5)
      ..[4] = 0x44 // 'D' (RJ-4250WB, matches ESC i U O offset +6)
      ..[10] = mediaWidthMm // 102mm (4-inch roll)
      ..[11] = 0x0A // Continuous roll
      ..[18] = 0x00; // Status Type 0x00 = Ready
  }

  Uint8List _buildQl820ReadyStatusPacket(int mediaWidthMm) {
    return Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42 // 'B' (Brother)
      ..[3] = 0x34 // '4' (QL Series)
      ..[4] = 0x41 // 'A' (QL-820NWB, index 14 in qlModelTable -> modelId 53)
      ..[9] = 0x04 // Ready
      ..[10] = mediaWidthMm // 62mm (W62RB / W62)
      ..[11] = _isTwoColorRedBlack
          ? 0x81
          : 0x0A // 0x81 = Two-color continuous roll (DK-22251)
      ..[18] = 0x00 // Status Type 0x00 = Ready
      ..[25] = _isTwoColorRedBlack
          ? 0x81
          : 0x01; // Ink color byte (0x81 = Red/Black, 0x01 = Black)
  }

  Uint8List _buildQl1110ReadyStatusPacket(int mediaWidthMm) {
    return Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42 // 'B' (Brother)
      ..[3] = 0x34 // '4' (QL Series)
      ..[4] = 0x44 // 'D' (QL-1110NWB, index 17 in qlModelTable -> modelId 55)
      ..[9] = 0x04 // Ready
      ..[10] = mediaWidthMm // 103mm (W103) or 62mm (W62)
      ..[11] = 0x0A // Continuous roll
      ..[18] = 0x00; // Status Type 0x00 = Ready
  }

  Uint8List _buildPj773ReadyStatusPacket(int mediaWidthMm) {
    return Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42 // 'B' (Brother)
      ..[3] = 0x36 // '6' (PJ Series)
      ..[4] = 0x42 // 'B' (PJ-773, index 13 in pjModelTable -> modelId 29)
      ..[9] = 0x04 // Ready
      ..[10] = mediaWidthMm // 210mm (A4)
      ..[11] = 0x02 // Cut-Sheet / Roll present in PJ paper sensor
      ..[18] = 0x00; // Status Type 0x00 = Ready
  }

  Future<void> _printSelected() async {
    final selected = _selectedDevice;
    if (selected == null) return;

    // Ensure the preview bitmap reflects the latest paper geometry (e.g. after hot reload)
    if (_rgbaPixels == null || _previewImage?.width != _labelWidth) {
      await _generateSampleLabelImage();
    }
    final rgba = _rgbaPixels;
    if (rgba == null) return;

    final paper = _activePaper;
    setState(() {
      _isPrinting = true;
      _statusMessage =
          'Connecting to ${selected.modelName} (${selected.identifier}) over $_modeLabel...';
    });

    final isSimulated = selected.metadata['simulated'] == true;
    late final PrinterTransport transport;
    SimulatedRj4250BleGattDelegate? simBleDelegate;
    LinuxRfcommEndpointDelegate? linuxRfcommDelegate;
    AndroidRfcommEndpointDelegate? androidRfcommDelegate;
    MacosRfcommEndpointDelegate? macosRfcommDelegate;
    IosRfcommEndpointDelegate? iosRfcommDelegate;
    WindowsRfcommEndpointDelegate? windowsRfcommDelegate;

    if (selected.portType == PrinterPortType.ble) {
      // Legacy equivalent:
      //   printInfo.printerModel = Model.RJ_4250WB;
      //   printInfo.port = Port.BLE;
      //   printInfo.binCustomPaper = BinPaper_RJ4250.RD_W4in;
      //   printInfo.setLocalName(printers.single.localName);
      final BleGattDeviceDelegate bleDelegate;
      if (isSimulated) {
        simBleDelegate = SimulatedRj4250BleGattDelegate(
          mediaWidthMm: paper.physicalWidthMm,
        );
        bleDelegate = simBleDelegate;
      } else if (_isAndroid) {
        bleDelegate = AndroidBleGattDeviceDelegate.fromDiscovered(selected);
      } else if (_isIOS) {
        bleDelegate = IosBleGattDeviceDelegate.fromDiscovered(selected);
      } else if (_isMacOS) {
        bleDelegate = MacosBleGattDeviceDelegate.fromDiscovered(selected);
      } else if (_isWindows) {
        bleDelegate = WindowsBleGattDeviceDelegate.fromDiscovered(selected);
      } else {
        bleDelegate = LinuxBleGattDeviceDelegate.fromDiscovered(selected);
      }
      transport = BlePrinterTransport(
        device: bleDelegate,
        mtuChunkSize: isSimulated ? 180 : 500,
      );
    } else if (isSimulated) {
      final readyPacket = _isRj4250Mode
          ? _buildRj4250ReadyStatusPacket(paper.physicalWidthMm)
          : (_isPj773Mode
              ? _buildPj773ReadyStatusPacket(paper.physicalWidthMm)
              : (_isPtP910Mode
                  ? (Uint8List(32)
                    ..[0] = 0x80
                    ..[1] = 0x20
                    ..[2] = 0x42 // 'B' (Brother)
                    ..[3] = 0x30 // '0' (PT Series)
                    ..[4] =
                        0x78 // PT-P910BT (index 18 in ptModelTable -> modelId 68)
                    ..[10] = paper.physicalWidthMm // 36mm (PT.W36)
                    ..[11] = 0x01 // Laminated TZe tape
                    ..[18] = 0x00) // Status Type 0x00 = Ready
                  : (_isQl820Mode
                      ? _buildQl820ReadyStatusPacket(paper.physicalWidthMm)
                      : _buildQl1110ReadyStatusPacket(paper.physicalWidthMm))));

      transport = MockPrinterTransport(
        onWrite: (written, mock) {
          if (written.length == 3 &&
              written[0] == 0x1B &&
              written[1] == 0x69 &&
              written[2] == 0x53) {
            mock.simulateIncoming(readyPacket);
          }
        },
      );
    } else if (selected.portType == PrinterPortType.tcp) {
      // Legacy equivalent:
      //   printInfo.printerModel = Model.QL_1110NWB, Model.QL_820NWB, Model.RJ_4250WB, or Model.PJ_773;
      //   printInfo.port = Port.NET;
      //   printInfo.ipAddress = selected.identifier;
      final port = selected.metadata['port'] as int? ?? 9100;
      transport = WifiPrinterTransport(
        host: selected.identifier,
        port: port,
        fallbackReadyStatus: _isRj4250Mode
            ? _buildRj4250ReadyStatusPacket(paper.physicalWidthMm)
            : (_isPj773Mode
                ? _buildPj773ReadyStatusPacket(paper.physicalWidthMm)
                : (_isQl820Mode
                    ? _buildQl820ReadyStatusPacket(paper.physicalWidthMm)
                    : _buildQl1110ReadyStatusPacket(paper.physicalWidthMm))),
      );
    } else if (selected.portType == PrinterPortType.usb) {
      transport = UsbPrinterTransport(
        device: _isAndroid
            ? AndroidUsbDeviceDelegate.fromDiscovered(selected)
            : (_isIOS
                ? IosUsbDeviceDelegate.fromDiscovered(selected)
                : (_isMacOS
                    ? MacosUsbDeviceDelegate.fromDiscovered(selected)
                    : (_isWindows
                        ? WindowsUsbDeviceDelegate.fromDiscovered(
                            selected,
                            fallbackReadyStatus: _isRj4250Mode
                                ? _buildRj4250ReadyStatusPacket(
                                    paper.physicalWidthMm,
                                  )
                                : (_isPj773Mode
                                    ? _buildPj773ReadyStatusPacket(
                                        paper.physicalWidthMm,
                                      )
                                    : (_isQl820Mode
                                        ? _buildQl820ReadyStatusPacket(
                                            paper.physicalWidthMm,
                                          )
                                        : _buildQl1110ReadyStatusPacket(
                                            paper.physicalWidthMm,
                                          ))),
                          )
                        : LinuxUsbDeviceDelegate.fromDiscovered(selected)))),
      );
    } else if (_isAndroid) {
      androidRfcommDelegate =
          AndroidRfcommEndpointDelegate.fromDiscovered(selected);
      transport = SerialStreamPrinterTransport(
        endpoint: androidRfcommDelegate,
      );
    } else if (_isIOS) {
      iosRfcommDelegate = IosRfcommEndpointDelegate.fromDiscovered(selected);
      transport = SerialStreamPrinterTransport(
        endpoint: iosRfcommDelegate,
      );
    } else if (_isMacOS) {
      macosRfcommDelegate =
          MacosRfcommEndpointDelegate.fromDiscovered(selected);
      transport = SerialStreamPrinterTransport(
        endpoint: macosRfcommDelegate,
      );
    } else if (_isWindows) {
      windowsRfcommDelegate =
          WindowsRfcommEndpointDelegate.fromDiscovered(selected);
      transport = SerialStreamPrinterTransport(
        endpoint: windowsRfcommDelegate,
      );
    } else {
      linuxRfcommDelegate = LinuxRfcommEndpointDelegate(
        macAddress: selected.identifier,
      );
      transport = SerialStreamPrinterTransport(
        endpoint: linuxRfcommDelegate,
      );
    }

    final session = PrinterSession(
      transport: transport,
      modelId:
          _targetModel.id, // 59 (RJ-4250WB), 68 (PT-P910BT), or 54 (QL-1110NWB)
    );

    final settings = _isRj4250Mode
        ? PrintSettings(
            modelId: _rj4250Model.id, // 59 (RJ-4250WB)
            paperId: PaperDatabase.rj102mmRoll.paperId,
            customPaperCommandBytes:
                _rj4250BinBytes, // RJ4250WB-RD4inch.bin (156B)
            autoCut: true,
            halftoneMode: HalftoneMode.patternDither,
            compressPackBits: true,
            pollCompletionAfterPrint: !isSimulated,
          )
        : (_isPtP910Mode
            // Legacy equivalent:
            //   printInfo.printerModel = Model.PT_P910BT;
            //   printInfo.port = Port.BLUETOOTH;
            //   printInfo.labelNameIndex = PT.ordinalFromID(PT.W36.getId());
            //   Single label: isAutoCut = true, isHalfCut = false, isCutAtEnd = true
            //   Multiprint:   isAutoCut = false, isHalfCut = true, isCutAtEnd = true
            ? PrintSettings(
                modelId: _ptP910Model.id, // 68 (PT-P910BT)
                paperId:
                    paper.paperId, // PaperDatabase.pt36W36mmTape (28 / PT.W36)
                autoCut: !_ptMultiPrintEnabled,
                halfCut: _ptMultiPrintEnabled,
                cutAtEnd: true,
                halftoneMode: HalftoneMode.patternDither,
                compressPackBits: true,
                pollCompletionAfterPrint: !isSimulated,
              )
            : (_isPj773Mode
                // Legacy equivalent:
                //   printInfo.printerModel = Model.PJ_773;
                //   printInfo.printMode = PrintMode.FIT_TO_PAGE;
                //   printInfo.isAutoCut = true;
                //   printInfo.port = Port.NET;
                //   printInfo.paperSize = PaperSize.A4;
                ? PrintSettings(
                    modelId: _pj773Model.id, // 29 (PJ-773)
                    paperId: paper
                        .paperId, // 1 (PaperSize.A4 / 2480x3507 dots @ 300 DPI)
                    autoCut:
                        true, // Safely masked by PrinterSpec (PJ-773 has no cutter)
                    halftoneMode: HalftoneMode.errorDiffusion,
                    compressPackBits: true,
                    pollCompletionAfterPrint: !isSimulated,
                  )
                : (_isQl820Mode
                    // Legacy equivalent:
                    //   printInfo.printerModel = Model.QL_820NWB;
                    //   printInfo.port = Port.BLUETOOTH;
                    //   printInfo.labelNameIndex = LabelInfo.QL700.W62RB.ordinal;
                    ? PrintSettings(
                        modelId: _ql820Model.id, // 53 (QL-820NWB)
                        paperId: paper
                            .paperId, // 38 (W62RB 62mm Red/Black) or 16 (W62)
                        twoColorRedBlack: _isTwoColorRedBlack,
                        autoCut: true,
                        cutAtEnd: true,
                        halftoneMode: HalftoneMode.patternDither,
                        compressPackBits: true,
                        pollCompletionAfterPrint: !isSimulated,
                      )
                    : PrintSettings(
                        modelId: _ql1110Model.id, // 54 (QL-1110NWB)
                        paperId: paper.paperId,
                        autoCut: true,
                        halftoneMode: HalftoneMode.patternDither,
                        compressPackBits: true,
                        pollCompletionAfterPrint: !isSimulated,
                      ))));

    try {
      final isPtMultiPrint = _isPtP910Mode && _ptMultiPrintEnabled;
      final result = isPtMultiPrint
          ? await session.printMultiPage(
              List<Uint8List>.filled(_ptMultiPrintCount, rgba),
              _labelWidth,
              _labelHeight,
              settings,
            )
          : await session.printImage(
              rgba,
              _labelWidth,
              _labelHeight,
              settings,
            );

      if (!mounted) return;
      setState(() {
        if (result.isSuccess) {
          final multiPrintExtra = isPtMultiPrint
              ? ' ($_ptMultiPrintCount labels via printMultiPage with halfCut & cutAtEnd)'
              : '';
          final transportExtra = simBleDelegate != null
              ? ' across ${simBleDelegate.chunksWritten} BLE GATT MTU chunks (180B MTU, '
                  'including ${_rj4250BinBytes.length}B $_rj4250BinPaperName custom paper .bin)'
              : (_isRjWifiMode
                  ? ' over TCP port ${selected.metadata['port'] ?? 9100} '
                      '(with ${_rj4250BinBytes.length}B $_rj4250BinPaperName custom paper .bin)'
                  : (_isPjWifiMode
                      ? ' over TCP port ${selected.metadata['port'] ?? 9100} '
                          '(PaperSize.${paper.paperName} ${paper.physicalWidthMm}x${paper.physicalLengthMm}mm sheet)'
                      : (_isQlWifiMode
                          ? ' over TCP port ${selected.metadata['port'] ?? 9100} '
                              '(${paper.paperName} ${paper.physicalWidthMm}mm${_isTwoColorRedBlack ? " 2-Color Red/Black" : ""} roll)'
                          : (_isBleMode
                              ? ' (with ${_rj4250BinBytes.length}B $_rj4250BinPaperName custom paper .bin)'
                              : (linuxRfcommDelegate != null
                                  ? ' on RFCOMM channel ${linuxRfcommDelegate.activeChannel}'
                                  : (androidRfcommDelegate != null
                                      ? ' on Android RFCOMM channel ${androidRfcommDelegate.activeChannel}'
                                      : (iosRfcommDelegate != null
                                          ? ' on iOS MFi (${iosRfcommDelegate.mfiProtocol})'
                                          : (macosRfcommDelegate != null
                                              ? ' on macOS RFCOMM channel ${macosRfcommDelegate.activeChannel}'
                                              : (windowsRfcommDelegate != null
                                                  ? ' on Windows RFCOMM channel ${windowsRfcommDelegate.activeChannel}'
                                                  : '')))))))));
          _statusMessage =
              'Print succeeded on ${selected.modelName} ($_modeLabel)$multiPrintExtra! Transmitted ${result.bytesTransmitted} bytes$transportExtra '
              '(States: ${result.stateHistory.map((s) => s.name).join(" -> ")}).';
        } else {
          final errMsg = result.message;
          _statusMessage = 'Print failed (code ${result.errorCode}): $errMsg';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Print error: $e';
      });
    } finally {
      await session.disconnect();
      if (mounted) {
        setState(() {
          _isPrinting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleDevices = _filteredDevices;
    final paper = _activePaper;
    final binDef = _rj4250BinDef;

    final isCompactScreen = MediaQuery.sizeOf(context).width < 760;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Brother ${_targetModel.name} (ID ${_targetModel.id}) — $_modeLabel',
          style: isCompactScreen ? const TextStyle(fontSize: 13) : null,
        ),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: <Widget>[
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextButton.icon(
                    style: isCompactScreen
                        ? TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          )
                        : null,
                    onPressed: _isScanning ? null : _addSimulatedPrinter,
                    icon: Icon(
                      Icons.bug_report_outlined,
                      size: isCompactScreen ? 15 : 18,
                    ),
                    label: Text(
                      'Add Simulated ${_targetModel.name}',
                      style:
                          isCompactScreen ? const TextStyle(fontSize: 11) : null,
                    ),
                  ),
                  SizedBox(width: isCompactScreen ? 4 : 8),
                  FilledButton.icon(
                    style: isCompactScreen
                        ? FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          )
                        : null,
                    onPressed: _isScanning ? null : _scanDevices,
                    icon: _isScanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _isUsbMode
                                ? Icons.usb
                                : (_isWifiMode
                                    ? Icons.wifi_find
                                    : Icons.bluetooth_searching),
                            size: isCompactScreen ? 15 : 18,
                          ),
                    label: Text(
                      _isScanning ? 'Scanning...' : 'Scan $_modeLabel',
                      style:
                          isCompactScreen ? const TextStyle(fontSize: 11) : null,
                    ),
                  ),
                  SizedBox(width: isCompactScreen ? 6 : 16),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Step 1 (Pick Printer) & Step 2 (Pick Connection Type) Flow Bar
            Card(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.print_outlined,
                          size: 20,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '1. Printer:',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SegmentedButton<ExamplePrinter>(
                              key: const ValueKey<String>('printer_selector'),
                              showSelectedIcon: false,
                              style: SegmentedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              segments: ExamplePrinter.values
                                  .map(
                                    (ExamplePrinter p) =>
                                        ButtonSegment<ExamplePrinter>(
                                      value: p,
                                      label: Text(p.displayName),
                                    ),
                                  )
                                  .toList(),
                              selected: <ExamplePrinter>{_selectedPrinter},
                              onSelectionChanged: (_isScanning || _isPrinting)
                                  ? null
                                  : (Set<ExamplePrinter> selection) {
                                      _selectPrinter(selection.first);
                                    },
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.settings_input_component_outlined,
                          size: 20,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '2. Connection:',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SegmentedButton<PrinterPortType>(
                              key:
                                  const ValueKey<String>('connection_selector'),
                              showSelectedIcon: false,
                              style: SegmentedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              segments: _availablePorts
                                  .map(
                                    (PrinterPortType port) =>
                                        ButtonSegment<PrinterPortType>(
                                      value: port,
                                      icon: Icon(_portIcon(port), size: 18),
                                      label: Text(_portLabel(port)),
                                    ),
                                  )
                                  .toList(),
                              selected: <PrinterPortType>{_connectionMode},
                              onSelectionChanged: (_isScanning || _isPrinting)
                                  ? null
                                  : (Set<PrinterPortType> selection) {
                                      _selectConnectionMode(selection.first);
                                    },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Status Banner with SelectableText and Copy Icon
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.info_outline),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SelectableText(
                        _statusMessage,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Copy status / error message',
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: _statusMessage),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied status message to clipboard'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Main content: Left/Top = Discovered Printers, Right/Bottom = Label Preview & Print
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final isCompact = constraints.maxWidth < 760;

                final devicesCard = Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Discovered $_modeLabel Devices (${visibleDevices.length})',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              label: Text('Only ${_targetModel.name}'),
                              selected: _onlyShowTargetModel,
                              onSelected: (bool val) {
                                setState(() {
                                  _onlyShowTargetModel = val;
                                });
                              },
                            ),
                          ],
                        ),
                        if (_isWifiMode) ...<Widget>[
                          const SizedBox(height: 8),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: TextField(
                                  controller: _manualIpController,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    prefixIcon: const Icon(Icons.lan_outlined),
                                    labelText:
                                        '${_targetModel.name} IPv4 Address (TCP Port 9100)',
                                    hintText:
                                        'e.g. 192.168.1.42 or 192.168.118.1',
                                    border: const OutlineInputBorder(),
                                  ),
                                  onSubmitted: _addManualWifiIp,
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () => _addManualWifiIp(),
                                icon: const Icon(Icons.add_link),
                                label: const Text('Add IP'),
                              ),
                            ],
                          ),
                        ],
                        const Divider(),
                        if (visibleDevices.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    _isUsbMode
                                        ? Icons.usb_off
                                        : (_isWifiMode
                                            ? Icons.wifi_off
                                            : Icons.bluetooth_disabled),
                                    size: 48,
                                    color: Colors.grey,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    'No $_modeLabel printers discovered.',
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    onPressed: _addSimulatedPrinter,
                                    icon: const Icon(Icons.add),
                                    label: Text(
                                      'Add Simulated ${_targetModel.name} ($_modeLabel)',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 280),
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: visibleDevices.length,
                              itemBuilder: (BuildContext context, int index) {
                                final device = visibleDevices[index];
                                final isSelected =
                                    _selectedDevice?.identifier ==
                                        device.identifier;
                                final idPrefix = device.portType ==
                                        PrinterPortType.usb
                                    ? 'Device'
                                    : (device.portType == PrinterPortType.tcp
                                        ? 'IP'
                                        : 'MAC');
                                final localName =
                                    device.metadata['localName'] as String?;
                                final tcpPort =
                                    device.metadata['port'] as int?;
                                return ListTile(
                                  selected: isSelected,
                                  onTap: () {
                                    setState(() {
                                      _selectedDevice = device;
                                    });
                                  },
                                  leading: Icon(
                                    isSelected
                                        ? Icons.radio_button_checked
                                        : Icons.radio_button_unchecked,
                                    color: isSelected
                                        ? Theme.of(context).colorScheme.primary
                                        : null,
                                  ),
                                  title: Text(
                                    device.modelName,
                                    style: TextStyle(
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '$idPrefix: ${device.identifier}'
                                    '${tcpPort != null ? ":$tcpPort" : ""}'
                                    '${localName != null ? " • LocalName: $localName" : ""}'
                                    ' • ${device.portType.name}',
                                  ),
                                  trailing: Icon(
                                    device.portType == PrinterPortType.usb
                                        ? Icons.usb
                                        : (device.portType ==
                                                PrinterPortType.ble
                                            ? Icons.bluetooth_connected
                                            : (device.portType ==
                                                    PrinterPortType.tcp
                                                ? Icons.wifi
                                                : Icons.print)),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                );

                final previewCard = Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            Text(
                              _isPj773Mode
                                  ? 'Page Preview (PaperSize.${paper.paperName} • ${paper.physicalWidthMm}x${paper.physicalLengthMm}mm Sheet)'
                                  : 'Label Preview (${paper.paperName} • ${paper.physicalWidthMm}mm Roll)',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (!_isRj4250Mode)
                              SegmentedButton<int>(
                                segments: _paperOptions
                                    .map(
                                      (PaperProfile p) => ButtonSegment<int>(
                                        value: p.paperId,
                                        label: Text(
                                          _isPtP910Mode
                                              ? 'PT.${p.paperName} (${p.physicalWidthMm}mm)'
                                              : (_isPj773Mode
                                                  ? '${p.paperName} (${p.physicalWidthMm}x${p.physicalLengthMm}mm)'
                                                  : (p.paperId ==
                                                          PaperDatabase
                                                              .ql62mmRedBlackContinuous
                                                              .paperId
                                                      ? '${p.paperName} (${p.physicalWidthMm}mm Red/Black)'
                                                      : '${p.paperName} (${p.physicalWidthMm}mm)')),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                selected: <int>{_selectedPaper.paperId},
                                onSelectionChanged: (Set<int> selectedIds) {
                                  final chosen = _paperOptions.firstWhere(
                                    (PaperProfile p) =>
                                        p.paperId == selectedIds.first,
                                  );
                                  setState(() {
                                    if (_isPj773Mode) {
                                      _selectedPjPaper = chosen;
                                    } else if (_isPtP910Mode) {
                                      _selectedPtPaper = chosen;
                                    } else if (_isQl820Mode) {
                                      _selectedQl820Paper = chosen;
                                    } else {
                                      _selectedQlPaper = chosen;
                                    }
                                    _statusMessage = _isPj773Mode
                                        ? 'Selected PaperSize.${chosen.paperName} (${chosen.physicalWidthMm}x${chosen.physicalLengthMm}mm full-page sheet, ${chosen.widthDots} dots wide @ 300 DPI).'
                                        : 'Selected ${_isPtP910Mode ? "PT." : ""}${chosen.paperName} (${chosen.physicalWidthMm}mm continuous roll, ${chosen.widthDots} dots wide).';
                                  });
                                  _generateSampleLabelImage();
                                },
                              )
                            else
                              Chip(
                                avatar: const Icon(
                                  Icons.description_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  '$_rj4250BinPaperName (${_rj4250BinBytes.length}B .bin)',
                                ),
                              ),
                            IconButton(
                              tooltip: 'Regenerate preview image',
                              icon: const Icon(Icons.refresh, size: 20),
                              onPressed: _isPrinting
                                  ? null
                                  : _generateSampleLabelImage,
                            ),
                          ],
                        ),
                        if (_isRj4250Mode && binDef != null) ...<Widget>[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Custom Paper Bin: $_rj4250BinAssetPath (${_rj4250BinBytes.length} bytes) • '
                              'ESC i U O Target: Series \'${String.fromCharCode(binDef.seriesCode)}\' / Model \'${String.fromCharCode(binDef.modelCode)}\' (RJ-4250WB) • '
                              'Width: ${binDef.metricDisplayName} (${binDef.inchDisplayName}) • '
                              'Printable: ${binDef.widthDots} dots (${binDef.paperWidthDots} total dots @ 203 DPI, '
                              'Right Offset: ${binDef.rightPinOffsetDots} dots, Feed Margin: ${binDef.feedMarginDots} dots)',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                        const Divider(),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: 140,
                            maxHeight: isCompact ? 220 : 280,
                          ),
                          child: Center(
                            child: _previewImage == null
                                ? const CircularProgressIndicator()
                                : Container(
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: Colors.grey.shade400,
                                      ),
                                      boxShadow: const <BoxShadow>[
                                        BoxShadow(
                                          color: Colors.black12,
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                    child: RawImage(
                                      image: _previewImage,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _selectedDevice == null
                              ? 'Select a $_modeLabel printer from the list to enable printing.'
                              : 'Target: ${_selectedDevice!.modelName} (${_selectedDevice!.identifier}) • Mode: $_modeLabel • Paper: ${paper.paperName} (${paper.physicalWidthMm}mm)',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (_isPtP910Mode) ...<Widget>[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer
                                  .withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            'Multiprint Sample (printMultiPage)',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall,
                                          ),
                                          Text(
                                            'Half-cuts between labels and cuts at end in a single job',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: _ptMultiPrintEnabled,
                                      onChanged: _isPrinting
                                          ? null
                                          : (val) => setState(
                                                () =>
                                                    _ptMultiPrintEnabled = val,
                                              ),
                                    ),
                                  ],
                                ),
                                if (_ptMultiPrintEnabled) ...<Widget>[
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 8,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: <Widget>[
                                      Text(
                                        'Labels:',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                      for (final count in <int>[2, 3, 5])
                                        ChoiceChip(
                                          label: Text('$count'),
                                          selected:
                                              _ptMultiPrintCount == count,
                                          onSelected: _isPrinting
                                              ? null
                                              : (_) => setState(
                                                    () => _ptMultiPrintCount =
                                                        count,
                                                  ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: (_selectedDevice == null ||
                                  _isPrinting ||
                                  _rgbaPixels == null)
                              ? null
                              : _printSelected,
                          icon: _isPrinting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send),
                          label: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              _isPrinting
                                  ? 'Printing to ${_selectedDevice?.modelName} over $_modeLabel...'
                                  : (_isPtP910Mode && _ptMultiPrintEnabled
                                      ? 'Print $_ptMultiPrintCount × ${paper.paperName} (${paper.physicalWidthMm}mm) Labels over $_modeLabel'
                                      : 'Print ${paper.paperName} (${paper.physicalWidthMm}mm) Label over $_modeLabel'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );

                return isCompact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          devicesCard,
                          const SizedBox(height: 12),
                          previewCard,
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(flex: 5, child: devicesCard),
                          const SizedBox(width: 16),
                          Expanded(flex: 5, child: previewCard),
                        ],
                      );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Simulated BLE GATT Device Delegate for testing `BlePrinterTransport` (180-byte MTU chunking)
/// with an **RJ-4250WB** printer and `RJ4250WB-RD4inch.bin` offline.
class SimulatedRj4250BleGattDelegate extends BleGattDeviceDelegate {
  final int mediaWidthMm;
  bool _isConnected = false;
  int chunksWritten = 0;
  int totalBytesWritten = 0;
  final List<int> _txHistory = <int>[];
  final StreamController<Uint8List> _notifyController =
      StreamController<Uint8List>.broadcast();

  SimulatedRj4250BleGattDelegate({this.mediaWidthMm = 102});

  /// Snapshot of all bytes written across all BLE GATT MTU chunks.
  Uint8List get transmittedBytes => Uint8List.fromList(_txHistory);

  @override
  bool get isConnected => _isConnected;

  @override
  Future<void> connect() async {
    _isConnected = true;
  }

  @override
  Future<void> disconnect() async {
    _isConnected = false;
  }

  @override
  Future<void> writeCharacteristic(
    Uint8List chunk, {
    bool withoutResponse = true,
  }) async {
    if (!_isConnected) {
      throw StateError(
          'Simulated RJ-4250WB BLE GATT delegate is not connected');
    }
    chunksWritten++;
    totalBytesWritten += chunk.length;
    _txHistory.addAll(chunk);

    // Respond to ESC i S (0x1B 0x69 0x53) status inquiry with a 32-byte RJ-4250WB Ready status packet
    if (chunk.length == 3 &&
        chunk[0] == 0x1B &&
        chunk[1] == 0x69 &&
        chunk[2] == 0x53) {
      final readyPacket = Uint8List(32)
        ..[0] = 0x80
        ..[1] = 0x20
        ..[2] = 0x42 // 'B' (Brother)
        ..[3] = 0x37 // '7' (RJ-4000 Series, matches ESC i U O offset +5)
        ..[4] = 0x44 // 'D' (RJ-4250WB, matches ESC i U O offset +6)
        ..[10] = mediaWidthMm // 102mm (4-inch roll)
        ..[11] = 0x0A // Continuous roll
        ..[18] = 0x00; // Status Type 0x00 = Ready
      _notifyController.add(readyPacket);
    }
  }

  @override
  Stream<Uint8List> get characteristicValueStream => _notifyController.stream;
}
