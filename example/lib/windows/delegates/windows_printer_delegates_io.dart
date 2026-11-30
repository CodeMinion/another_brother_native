import 'dart:async';
import 'dart:ffi' as ffi;

import 'package:another_brother_native/brother_printer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:universal_io/io.dart';

import '../adapters/windows_printer_adapters_io.dart'
    show requestWindowsBluetoothPermissions;

/// Windows BLE GATT Device Delegate powered by `package:flutter_blue_plus`
/// (`flutter_blue_plus_winrt` on Windows).
///
/// Mirrors `com.brother.ptouch.sdk.connection.BLEConnection` (`extracted/classes.jar`):
/// - Target Service UUID: `a76eb9e0-f3ac-4990-84cf-3a94d2426b2b`
/// - Read Characteristic UUID: `a76eb9e1-f3ac-4990-84cf-3a94d2426b2b`
/// - Write Characteristic UUID: `a76eb9e2-f3ac-4990-84cf-3a94d2426b2b`
/// - Requests `mtu: 512` on connect (`mMTU - 3`, up to 509-byte payload chunks)
/// - Retries up to 3 times on initial connection (`CONNECT_RETRY_MAXCOUNT = 3`).
class WindowsBleGattDeviceDelegate extends BleGattDeviceDelegate {
  static const int maxMtu = 512;
  static const int writeRequestHeaderSize = 3;

  final String macAddress;
  final String? localName;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _readChar;
  BluetoothCharacteristic? _writeChar;
  StreamSubscription<List<int>>? _valueSub;
  bool _isConnected = false;
  int _negotiatedMtu = 183;
  final StreamController<Uint8List> _notifyController =
      StreamController<Uint8List>.broadcast();

  WindowsBleGattDeviceDelegate({
    required this.macAddress,
    this.localName,
  });

  factory WindowsBleGattDeviceDelegate.fromDiscovered(
    DiscoveredPrinter printer,
  ) {
    final mac = (printer.metadata['macAddress'] as String?)?.trim() ?? '';
    return WindowsBleGattDeviceDelegate(
      macAddress: mac.isNotEmpty ? mac : printer.identifier,
      localName: printer.metadata['localName'] as String? ?? printer.modelName,
    );
  }

  /// Maximum payload size per GATT write (`mMTU - 3`), matching `BLEConnection.send`.
  int get negotiatedPayloadMtu =>
      (_negotiatedMtu - writeRequestHeaderSize).clamp(20, 509);

  @override
  bool get isConnected =>
      _isConnected && _readChar != null && _writeChar != null;

  @override
  Future<void> connect() async {
    await requestWindowsBluetoothPermissions();

    final targetServiceGuid = Guid(BleGattDeviceDelegate.brotherServiceUuid);
    final readGuid = Guid(BleGattDeviceDelegate.brotherReadCharacteristicUuid);
    final writeGuid =
        Guid(BleGattDeviceDelegate.brotherWriteCharacteristicUuid);

    final dev = BluetoothDevice.fromId(macAddress);
    _device = dev;

    Object? lastError;
    // Match BLEConnection.open(): retry up to 3 times (CONNECT_RETRY_MAXCOUNT = 3)
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        await dev.connect(
          license: License.nonprofit,
          mtu: maxMtu,
          autoConnect: false,
          timeout: const Duration(seconds: 10),
        );
        _negotiatedMtu = dev.mtuNow;

        final services = await dev.discoverServices();
        BluetoothCharacteristic? foundRead;
        BluetoothCharacteristic? foundWrite;

        for (final service in services) {
          if (service.uuid == targetServiceGuid) {
            for (final c in service.characteristics) {
              if (c.uuid == readGuid) {
                foundRead = c;
              } else if (c.uuid == writeGuid) {
                foundWrite = c;
              }
            }
          }
        }

        if (foundRead != null && foundWrite != null) {
          _readChar = foundRead;
          _writeChar = foundWrite;
          if (foundRead.properties.notify || foundRead.properties.indicate) {
            try {
              await foundRead.setNotifyValue(true);
              await _valueSub?.cancel();
              _valueSub = foundRead.onValueReceived.listen((List<int> data) {
                if (data.isNotEmpty) {
                  _notifyController.add(Uint8List.fromList(data));
                }
              });
            } catch (_) {}
          }
          _isConnected = true;
          return;
        }
      } catch (e) {
        lastError = e;
        try {
          await dev.disconnect();
        } catch (_) {}
      }
    }

    throw StateError(
      'Could not resolve Brother BLE GATT characteristics '
      '(${BleGattDeviceDelegate.brotherReadCharacteristicUuid} / '
      '${BleGattDeviceDelegate.brotherWriteCharacteristicUuid}) for $macAddress'
      '${lastError != null ? ": $lastError" : ""}',
    );
  }

  @override
  Future<void> writeCharacteristic(
    Uint8List chunk, {
    bool withoutResponse = true,
  }) async {
    final wc = _writeChar;
    if (!isConnected || wc == null) {
      throw StateError(
        'Windows BLE GATT connection to $macAddress is not open',
      );
    }
    if (chunk.isEmpty) return;

    // Inspect characteristic properties: some Brother BLE printers (e.g. RJ-4250WB)
    // only expose the `write` property (`writeWithoutResponse == false`).
    final useWithoutResponse =
        withoutResponse && wc.properties.writeWithoutResponse;

    final currentMtu = _device?.mtuNow ?? _negotiatedMtu;
    if (currentMtu > 0) {
      _negotiatedMtu = currentMtu;
    }
    final maxSlice = negotiatedPayloadMtu;
    for (int offset = 0; offset < chunk.length; offset += maxSlice) {
      final end =
          (offset + maxSlice < chunk.length) ? offset + maxSlice : chunk.length;
      await wc.write(
        Uint8List.sublistView(chunk, offset, end),
        withoutResponse: useWithoutResponse,
      );
    }
  }

  @override
  Future<Uint8List> readCharacteristic({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final rc = _readChar;
    if (!isConnected || rc == null) {
      throw StateError(
        'Windows BLE GATT connection to $macAddress is not open',
      );
    }

    final timeoutSec = timeout.inSeconds.clamp(1, 15);
    final value = await rc.read(timeout: timeoutSec);
    if (value.isEmpty) {
      return Uint8List(0);
    }
    return Uint8List.fromList(value);
  }

  @override
  Stream<Uint8List> get characteristicValueStream => _notifyController.stream;

  @override
  Future<void> disconnect() async {
    _isConnected = false;
    await _valueSub?.cancel();
    _valueSub = null;
    _readChar = null;
    _writeChar = null;
    try {
      await _device?.disconnect();
    } catch (_) {}
  }
}

/// Windows Bluetooth Classic RFCOMM Stream Endpoint Delegate powered by
/// `package:flutter_classic_bluetooth` (`AF_BTH` / `BTHPROTO_RFCOMM` on Windows)
/// and `package:permission_handler`.
///
/// Mirrors `com.brother.ptouch.sdk.connection.BluetoothConnection` (`extracted/classes.jar`):
/// - Connects to Brother's Serial Port Profile (SPP) UUID
///   `00001101-0000-1000-8000-00805f9b34fb` (`BtcUuid.spp`) via `FlutterClassicBluetooth.connect`
/// - Writes outgoing command and raster data via `BtcConnection.output.add` + `allSent`
/// - Streams incoming 32-byte Brother status packets via `BtcConnection.input`.
class WindowsRfcommEndpointDelegate implements StreamEndpointDelegate {
  static const String sppUuid = '00001101-0000-1000-8000-00805f9b34fb';

  final String macAddress;
  final String? deviceName;
  final String? comPortName;
  final FlutterClassicBluetooth _classicBluetooth;
  final int activeChannel = 1;

  BtcConnection? _connection;
  StreamSubscription<Uint8List>? _dataSub;
  bool _isOpen = false;
  final StreamController<Uint8List> _inputController =
      StreamController<Uint8List>.broadcast();

  WindowsRfcommEndpointDelegate({
    required this.macAddress,
    this.deviceName,
    this.comPortName,
    FlutterClassicBluetooth? classicBluetooth,
  }) : _classicBluetooth = classicBluetooth ?? FlutterClassicBluetooth();

  factory WindowsRfcommEndpointDelegate.fromDiscovered(
    DiscoveredPrinter printer, {
    FlutterClassicBluetooth? classicBluetooth,
  }) {
    return WindowsRfcommEndpointDelegate(
      macAddress: printer.identifier.replaceAll('-', ':').toUpperCase(),
      deviceName: printer.modelName,
      comPortName: printer.metadata['comPort'] as String?,
      classicBluetooth: classicBluetooth,
    );
  }

  @override
  bool get isOpen => _isOpen;

  @override
  Future<void> open() async {
    await requestWindowsBluetoothPermissions();

    // Stop any active discovery inquiry before opening an RFCOMM channel
    try {
      await _classicBluetooth.stopDiscovery();
    } catch (_) {}

    // Retry up to 3 times with short backoff so back-to-back print jobs
    // succeed even while Windows Winsock AF_BTH is finishing socket teardown.
    BtcConnection? conn;
    Object? lastError;
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        conn = await _classicBluetooth.connect(
          address: macAddress,
          uuid: sppUuid,
        );
        break;
      } catch (e) {
        lastError = e;
        if (attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 350 * (attempt + 1)),
          );
        }
      }
    }
    if (conn == null) {
      throw StateError(
        'Failed to connect Windows Bluetooth Classic RFCOMM ($sppUuid) to $macAddress'
        '${lastError != null ? ": $lastError" : ""}',
      );
    }
    _connection = conn;

    await _dataSub?.cancel();
    _dataSub = conn.input.listen(
      (Uint8List data) {
        if (data.isNotEmpty) {
          _inputController.add(Uint8List.fromList(data));
        }
      },
      onError: (_) {},
    );

    _isOpen = true;
  }

  @override
  Future<void> writeBytes(Uint8List bytes) async {
    final conn = _connection;
    if (!_isOpen || conn == null) {
      throw StateError(
        'Windows Bluetooth RFCOMM connection to $macAddress is not open',
      );
    }
    if (bytes.isEmpty) return;

    await conn.output.add(bytes);
    await conn.output.allSent;
  }

  @override
  Stream<Uint8List> get inputStream => _inputController.stream;

  @override
  Future<void> close() async {
    final wasOpen = _isOpen;
    _isOpen = false;
    await _dataSub?.cancel();
    _dataSub = null;
    final conn = _connection;
    _connection = null;
    if (wasOpen && conn != null) {
      try {
        await conn.finish();
      } catch (_) {
        try {
          await conn.close();
        } catch (_) {}
      }
      try {
        conn.dispose();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }
}

// ---------------------------------------------------------------------------
// Direct Windows kernel32.dll (usbprint.sys CreateFileW / WriteFile / ReadFile)
// FFI bindings for bidirectional USB Printer Class (0x07) communication.
// (Zero custom C++ code in example/windows/runner/ and zero external DLLs).
// ---------------------------------------------------------------------------

final class _CommtTimeouts extends ffi.Struct {
  @ffi.Uint32()
  external int readIntervalTimeout;

  @ffi.Uint32()
  external int readTotalTimeoutMultiplier;

  @ffi.Uint32()
  external int readTotalTimeoutConstant;

  @ffi.Uint32()
  external int writeTotalTimeoutMultiplier;

  @ffi.Uint32()
  external int writeTotalTimeoutConstant;
}

typedef _CreateFileWC = ffi.IntPtr Function(
  ffi.Pointer<ffi.Uint16> lpFileName,
  ffi.Uint32 dwDesiredAccess,
  ffi.Uint32 dwShareMode,
  ffi.Pointer<ffi.Void> lpSecurityAttributes,
  ffi.Uint32 dwCreationDisposition,
  ffi.Uint32 dwFlagsAndAttributes,
  ffi.IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  ffi.Pointer<ffi.Uint16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  ffi.Pointer<ffi.Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _WriteFileC = ffi.Int32 Function(
  ffi.IntPtr hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  ffi.Uint32 nNumberOfBytesToWrite,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesWritten,
  ffi.Pointer<ffi.Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  int nNumberOfBytesToWrite,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesWritten,
  ffi.Pointer<ffi.Void> lpOverlapped,
);

typedef _ReadFileC = ffi.Int32 Function(
  ffi.IntPtr hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  ffi.Uint32 nNumberOfBytesToRead,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesRead,
  ffi.Pointer<ffi.Void> lpOverlapped,
);
typedef _ReadFileDart = int Function(
  int hFile,
  ffi.Pointer<ffi.Uint8> lpBuffer,
  int nNumberOfBytesToRead,
  ffi.Pointer<ffi.Uint32> lpNumberOfBytesRead,
  ffi.Pointer<ffi.Void> lpOverlapped,
);

typedef _SetCommTimeoutsC = ffi.Int32 Function(
  ffi.IntPtr hFile,
  ffi.Pointer<_CommtTimeouts> lpCommTimeouts,
);
typedef _SetCommTimeoutsDart = int Function(
  int hFile,
  ffi.Pointer<_CommtTimeouts> lpCommTimeouts,
);

typedef _CloseHandleC = ffi.Int32 Function(ffi.IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _GetLastErrorC = ffi.Uint32 Function();
typedef _GetLastErrorDart = int Function();

typedef _WinMallocC = ffi.Pointer<ffi.Void> Function(ffi.IntPtr size);
typedef _WinMallocDart = ffi.Pointer<ffi.Void> Function(int size);

typedef _WinFreeC = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _WinFreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

/// Windows USB Bulk Device Delegate for Brother USB printers (`VID_04F9`).
///
/// Opens the Windows `usbprint.sys` device interface symbolic link
/// (`\\?\usb#vid_04f9&pid_xxxx#...#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}`) via
/// `kernel32.dll` (`CreateFileW`, `WriteFile`, `ReadFile`) — or uses an optional
/// injected [MethodChannel] for cross-platform unit tests.
class WindowsUsbDeviceDelegate implements UsbBulkDeviceDelegate {
  static const int _genericRead = 0x80000000;
  static const int _genericWrite = 0x40000000;
  static const int _fileShareRead = 0x00000001;
  static const int _fileShareWrite = 0x00000002;
  static const int _openExisting = 3;
  static const int _fileAttributeNormal = 0x00000080;
  static const int _invalidHandleValue = -1;

  static ffi.DynamicLibrary? _kernel32Lib;
  static ffi.DynamicLibrary? _ucrtLib;

  static ffi.DynamicLibrary get _kernel32 =>
      _kernel32Lib ??= ffi.DynamicLibrary.open('kernel32.dll');
  static ffi.DynamicLibrary get _ucrt =>
      _ucrtLib ??= ffi.DynamicLibrary.open('ucrtbase.dll');

  static _CreateFileWDart get _createFileW =>
      _kernel32.lookupFunction<_CreateFileWC, _CreateFileWDart>('CreateFileW');
  static _WriteFileDart get _writeFile =>
      _kernel32.lookupFunction<_WriteFileC, _WriteFileDart>('WriteFile');
  static _ReadFileDart get _readFile =>
      _kernel32.lookupFunction<_ReadFileC, _ReadFileDart>('ReadFile');
  static _SetCommTimeoutsDart get _setCommTimeouts => _kernel32
      .lookupFunction<_SetCommTimeoutsC, _SetCommTimeoutsDart>('SetCommTimeouts');
  static _CloseHandleDart get _closeHandle =>
      _kernel32.lookupFunction<_CloseHandleC, _CloseHandleDart>('CloseHandle');
  static _GetLastErrorDart get _getLastError =>
      _kernel32.lookupFunction<_GetLastErrorC, _GetLastErrorDart>('GetLastError');
  static _WinMallocDart get _malloc =>
      _ucrt.lookupFunction<_WinMallocC, _WinMallocDart>('malloc');
  static _WinFreeDart get _free =>
      _ucrt.lookupFunction<_WinFreeC, _WinFreeDart>('free');

  final String devicePath;
  final int vendorId;
  final int? productId;
  final MethodChannel? _mockChannel;

  int _handle = _invalidHandleValue;
  bool _isOpen = false;
  bool _usingMockChannel = false;

  WindowsUsbDeviceDelegate({
    required this.devicePath,
    this.vendorId = UsbBulkDeviceDelegate.brotherVendorId,
    this.productId,
    MethodChannel? channel,
  }) : _mockChannel = channel;

  factory WindowsUsbDeviceDelegate.fromDiscovered(
    DiscoveredPrinter printer, {
    MethodChannel? channel,
  }) {
    final meta = printer.metadata;
    int? parsedPid = (meta['productIdInt'] as num?)?.toInt();
    if (parsedPid == null) {
      final pidStr = (meta['productId'] as String? ?? '').trim();
      if (pidStr.startsWith('0x') || pidStr.startsWith('0X')) {
        parsedPid = int.tryParse(pidStr.substring(2), radix: 16);
      } else {
        parsedPid = int.tryParse(pidStr);
      }
    }
    return WindowsUsbDeviceDelegate(
      devicePath: printer.identifier,
      vendorId: (meta['vendorIdInt'] as num?)?.toInt() ??
          UsbBulkDeviceDelegate.brotherVendorId,
      productId: parsedPid,
      channel: channel,
    );
  }

  @override
  bool get isOpen => _isOpen;

  static ffi.Pointer<ffi.Uint16> _allocUtf16String(String str) {
    final units = str.codeUnits;
    final ptr = _malloc((units.length + 1) * 2).cast<ffi.Uint16>();
    for (int i = 0; i < units.length; i++) {
      (ptr + i).value = units[i];
    }
    (ptr + units.length).value = 0;
    return ptr;
  }

  @override
  Future<void> open() async {
    if (_mockChannel != null) {
      final ok = await _mockChannel!.invokeMethod<bool>(
        'connectUsb',
        <String, Object?>{
          'vendorId': vendorId,
          if (productId != null) 'productId': productId,
          'devicePath': devicePath,
        },
      );
      if (ok != true) {
        throw StateError('Failed to open mocked Windows USB device $devicePath');
      }
      _usingMockChannel = true;
      _isOpen = true;
      return;
    }

    if (!Platform.isWindows) {
      throw UnsupportedError(
        'WindowsUsbDeviceDelegate requires Windows OS or a mock MethodChannel',
      );
    }

    await close();

    final pathPtr = _allocUtf16String(devicePath);
    final timeoutsPtr =
        _malloc(ffi.sizeOf<_CommtTimeouts>()).cast<_CommtTimeouts>();
    try {
      final h = _createFileW(
        pathPtr,
        _genericRead | _genericWrite,
        _fileShareRead | _fileShareWrite,
        ffi.nullptr,
        _openExisting,
        _fileAttributeNormal,
        0,
      );
      if (h == _invalidHandleValue || h == 0) {
        final err = _getLastError();
        throw StateError(
          'Failed to open Windows USB printer device $devicePath '
          '(Win32 error $err)',
        );
      }

      // Configure non-blocking/bounded read & write timeouts if supported by the driver
      timeoutsPtr.ref
        ..readIntervalTimeout = 50
        ..readTotalTimeoutMultiplier = 0
        ..readTotalTimeoutConstant = 250
        ..writeTotalTimeoutMultiplier = 0
        ..writeTotalTimeoutConstant = 15000;
      _setCommTimeouts(h, timeoutsPtr);

      _handle = h;
      _isOpen = true;
    } finally {
      _free(pathPtr.cast<ffi.Void>());
      _free(timeoutsPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<void> bulkTransferOut(
    Uint8List data, {
    Duration timeout = UsbBulkDeviceDelegate.defaultWriteTimeout,
  }) async {
    if (!isOpen) {
      throw StateError('Windows USB printer device $devicePath is not open');
    }
    if (data.isEmpty) return;

    if (_usingMockChannel && _mockChannel != null) {
      await _mockChannel!
          .invokeMethod<void>(
            'writeUsb',
            <String, Object?>{
              'data': data,
              'timeoutMs': timeout.inMilliseconds,
            },
          )
          .timeout(timeout);
      return;
    }

    if (_handle == _invalidHandleValue || _handle == 0) {
      throw StateError('Windows USB handle for $devicePath is not open');
    }

    final bufPtr = _malloc(data.length).cast<ffi.Uint8>();
    final writtenPtr = _malloc(4).cast<ffi.Uint32>();
    try {
      for (int i = 0; i < data.length; i++) {
        (bufPtr + i).value = data[i];
      }
      writtenPtr.value = 0;
      final ok = _writeFile(_handle, bufPtr, data.length, writtenPtr, ffi.nullptr);
      if (ok == 0) {
        final err = _getLastError();
        throw StateError(
          'Windows USB WriteFile failed on $devicePath (Win32 error $err)',
        );
      }
    } finally {
      _free(bufPtr.cast<ffi.Void>());
      _free(writtenPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<Uint8List> bulkTransferIn(
    int maxLength, {
    Duration timeout = UsbBulkDeviceDelegate.defaultReadTimeout,
  }) async {
    if (!isOpen) {
      throw StateError('Windows USB printer device $devicePath is not open');
    }
    if (maxLength <= 0) return Uint8List(0);

    if (_usingMockChannel && _mockChannel != null) {
      final received = await _mockChannel!
          .invokeMethod<Uint8List>(
            'readUsb',
            <String, Object?>{
              'maxLength': maxLength,
              'timeoutMs': timeout.inMilliseconds.clamp(50, 2000),
            },
          )
          .timeout(timeout);
      return received ?? Uint8List(0);
    }

    if (_handle == _invalidHandleValue || _handle == 0) {
      return Uint8List(0);
    }

    final bufPtr = _malloc(maxLength).cast<ffi.Uint8>();
    final readPtr = _malloc(4).cast<ffi.Uint32>();
    try {
      readPtr.value = 0;
      final ok = _readFile(_handle, bufPtr, maxLength, readPtr, ffi.nullptr);
      if (ok == 0) {
        return Uint8List(0);
      }
      final count = readPtr.value;
      if (count <= 0) {
        return Uint8List(0);
      }
      final out = Uint8List(count);
      for (int i = 0; i < count; i++) {
        out[i] = (bufPtr + i).value;
      }
      return out;
    } finally {
      _free(bufPtr.cast<ffi.Void>());
      _free(readPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<void> close() async {
    _isOpen = false;
    if (_usingMockChannel && _mockChannel != null) {
      _usingMockChannel = false;
      try {
        await _mockChannel!.invokeMethod<void>('disconnectUsb');
      } catch (_) {}
      return;
    }

    final h = _handle;
    _handle = _invalidHandleValue;
    if (h != _invalidHandleValue && h != 0) {
      try {
        _closeHandle(h);
      } catch (_) {}
    }
  }
}
