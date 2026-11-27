import 'dart:async';
import 'dart:typed_data';
import '../ports/printer_transport.dart';

/// Plugin-agnostic delegate interface for Bluetooth Low Energy (BLE) GATT operations
/// (compatible with `flutter_blue_plus`, `universal_ble`, or BlueZ D-Bus GATT).
///
/// Mirrors the reverse-engineered `com.brother.ptouch.sdk.connection.BLEConnection`
/// (`extracted/classes.jar`):
/// - `TARGET_SERVICE_UUID = "a76eb9e0-f3ac-4990-84cf-3a94d2426b2b"`
/// - `READ_CHARACTERISTIC_UUID = "a76eb9e1-f3ac-4990-84cf-3a94d2426b2b"`
/// - `WRITE_CHARACTERISTIC_UUID = "a76eb9e2-f3ac-4990-84cf-3a94d2426b2b"`
/// - `NO_DATA_STATUS = 128` (`0x80`)
/// - `MAX_MTU = 512` (payload chunks of `mMTU - 3`, up to `509` bytes)
abstract class BleGattDeviceDelegate {
  /// Brother BLE Printer Service UUID (`BLEConnection.TARGET_SERVICE_UUID`).
  static const String brotherServiceUuid =
      'a76eb9e0-f3ac-4990-84cf-3a94d2426b2b';

  /// Brother BLE Printer Read Characteristic UUID (`BLEConnection.READ_CHARACTERISTIC_UUID`).
  static const String brotherReadCharacteristicUuid =
      'a76eb9e1-f3ac-4990-84cf-3a94d2426b2b';

  /// Brother BLE Printer Write Characteristic UUID (`BLEConnection.WRITE_CHARACTERISTIC_UUID`).
  static const String brotherWriteCharacteristicUuid =
      'a76eb9e2-f3ac-4990-84cf-3a94d2426b2b';

  /// Status code (`128` / `0x80`) indicating no status response is buffered yet (`BLEConnection.NO_DATA_STATUS`).
  static const int noDataStatusByte = 0x80;

  Future<void> connect();
  Future<void> disconnect();
  bool get isConnected;

  /// Writes a single MTU-sized chunk to the printer's write characteristic ([brotherWriteCharacteristicUuid]).
  Future<void> writeCharacteristic(Uint8List chunk, {bool withoutResponse = true});

  /// Actively reads available response bytes from the printer's read characteristic
  /// ([brotherReadCharacteristicUuid], matching `BLEConnection.receive` in `classes.jar`).
  ///
  /// Delegates that deliver incoming data via [characteristicValueStream] may leave
  /// the default empty return value.
  Future<Uint8List> readCharacteristic({
    Duration timeout = const Duration(seconds: 5),
  }) async =>
      Uint8List(0);

  /// Stream of notification bytes from the printer's read/notify characteristic.
  Stream<Uint8List> get characteristicValueStream;
}

/// Bluetooth Low Energy (BLE) Transport Adapter.
///
/// Automatically chunks outgoing command and raster buffers according to the negotiated
/// [mtuChunkSize] (default 180 bytes, or up to 509 bytes for `MAX_MTU = 512`) and supports
/// both GATT notifications ([BleGattDeviceDelegate.characteristicValueStream]) and active
/// GATT read polling ([BleGattDeviceDelegate.readCharacteristic]) matching `BLEConnection`.
class BlePrinterTransport implements PrinterTransport {
  final BleGattDeviceDelegate device;
  final int mtuChunkSize;

  final StreamController<Uint8List> _streamController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];
  StreamSubscription<Uint8List>? _notifySub;

  BlePrinterTransport({
    required this.device,
    this.mtuChunkSize = 180,
  });

  @override
  Future<void> connect() async {
    await device.connect();
    _notifySub = device.characteristicValueStream.listen((Uint8List data) {
      if (data.isNotEmpty) {
        final copy = Uint8List.fromList(data);
        _pendingBuffer.addAll(copy);
        _streamController.add(copy);
      }
    });
  }

  @override
  Future<void> write(Uint8List data) async {
    if (!device.isConnected) {
      throw StateError('BLE transport not connected');
    }
    for (int i = 0; i < data.length; i += mtuChunkSize) {
      final end = (i + mtuChunkSize < data.length) ? i + mtuChunkSize : data.length;
      await device.writeCharacteristic(
        Uint8List.sublistView(data, i, end),
        withoutResponse: true,
      );
    }
  }

  @override
  Stream<Uint8List> get readStream => _streamController.stream;

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (!device.isConnected) {
      throw StateError('BLE transport not connected');
    }

    final deadline = DateTime.now().add(timeout);
    while (_pendingBuffer.length < count) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining.isNegative) {
        throw TimeoutException(
          'Timed out waiting for $count bytes over BLE',
          timeout,
        );
      }

      // Actively poll the GATT read characteristic (`BLEConnection.receive`)
      final polled = await device.readCharacteristic(timeout: remaining);
      if (polled.isNotEmpty &&
          !(polled.length == 1 &&
              polled[0] == BleGattDeviceDelegate.noDataStatusByte)) {
        final copy = Uint8List.fromList(polled);
        _pendingBuffer.addAll(copy);
        _streamController.add(copy);
        if (_pendingBuffer.length >= count) {
          break;
        }
      }

      final waitSlice = deadline.difference(DateTime.now());
      if (waitSlice.isNegative) {
        break;
      }
      final delayDuration = waitSlice < const Duration(milliseconds: 25)
          ? waitSlice
          : const Duration(milliseconds: 25);
      await Future.any<void>(<Future<void>>[
        readStream.first.then((_) {}),
        Future<void>.delayed(delayDuration),
      ]);
    }

    if (_pendingBuffer.length < count) {
      throw TimeoutException(
        'Timed out waiting for $count bytes over BLE',
        timeout,
      );
    }

    final res = Uint8List.fromList(_pendingBuffer.sublist(0, count));
    _pendingBuffer.removeRange(0, count);
    return res;
  }

  @override
  Future<void> disconnect() async {
    await _notifySub?.cancel();
    _notifySub = null;
    await device.disconnect();
  }

  @override
  bool get isConnected => device.isConnected;
}

/// Plugin-agnostic delegate interface for Bluetooth Classic (RFCOMM/SPP) or
/// USB Bulk endpoint streams (compatible with `flutter_bluetooth_serial`, `quick_usb`, etc.).
abstract class StreamEndpointDelegate {
  Future<void> open();
  Future<void> close();
  bool get isOpen;
  Future<void> writeBytes(Uint8List bytes);
  Stream<Uint8List> get inputStream;
}

/// Bluetooth Classic (RFCOMM/SPP) & USB Bulk Stream Transport Adapter.
class SerialStreamPrinterTransport implements PrinterTransport {
  final StreamEndpointDelegate endpoint;
  final StreamController<Uint8List> _streamController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];
  StreamSubscription<Uint8List>? _sub;

  SerialStreamPrinterTransport({required this.endpoint});

  @override
  Future<void> connect() async {
    await endpoint.open();
    _sub = endpoint.inputStream.listen((Uint8List chunk) {
      if (chunk.isNotEmpty) {
        final copy = Uint8List.fromList(chunk);
        _pendingBuffer.addAll(copy);
        _streamController.add(copy);
      }
    });
  }

  @override
  Future<void> write(Uint8List data) async {
    if (!endpoint.isOpen) {
      throw StateError('Serial/USB endpoint not connected');
    }
    await endpoint.writeBytes(data);
  }

  @override
  Stream<Uint8List> get readStream => _streamController.stream;

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (_pendingBuffer.length >= count) {
      final res = Uint8List.fromList(_pendingBuffer.sublist(0, count));
      _pendingBuffer.removeRange(0, count);
      return res;
    }

    final completer = Completer<Uint8List>();
    late StreamSubscription<Uint8List> sub;
    sub = readStream.listen((_) {
      if (_pendingBuffer.length >= count && !completer.isCompleted) {
        sub.cancel();
        final res = Uint8List.fromList(_pendingBuffer.sublist(0, count));
        _pendingBuffer.removeRange(0, count);
        completer.complete(res);
      }
    });

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        sub.cancel();
        throw TimeoutException('Timed out waiting for $count bytes', timeout);
      },
    );
  }

  @override
  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    await endpoint.close();
  }

  @override
  bool get isConnected => endpoint.isOpen;
}

/// Plugin-agnostic delegate interface for USB OTG / Direct USB Bulk endpoints
/// (compatible with `quick_usb`, `flutter_usb_serial`, `usb_serial`, etc.).
///
/// Mirrors the reverse-engineered `com.brother.ptouch.sdk.connection.UsbConnection`
/// (`extracted/classes.jar`):
/// - `VENDORID_BROTHER = 1273` (`0x04F9`)
/// - Interface 0 (`device.getInterface(0)`), `claimInterface(intf, true)`
/// - Endpoints with `getType() == 2` (`USB_ENDPOINT_XFER_BULK`):
///   - `getDirection() == 0` (`USB_DIR_OUT`): `mEndPointOut`
///   - `getDirection() != 0` (`USB_DIR_IN`): `mEndPointIn`
/// - `UsbConnection$SendThread`: chunks outgoing writes into `10000`-byte (`0x2710`)
///   blocks with a `60000` ms (`60` s) bulk transfer timeout.
/// - `UsbConnection$ReceiveThread`: reads in `mEndPointIn.getMaxPacketSize()` blocks
///   with a `10000` ms (`10` s) bulk transfer timeout.
abstract class UsbBulkDeviceDelegate {
  /// Brother Industries, Ltd. official USB Vendor ID (`1273` decimal / `0x04F9` hex)
  /// from `UsbConnection.VENDORID_BROTHER`.
  static const int brotherVendorId = 0x04F9;

  /// Default outgoing chunk size (`10000` bytes) from `UsbConnection$SendThread`.
  static const int defaultWriteChunkSize = 10000;

  /// Default outgoing bulk transfer timeout (`60000` ms) from `UsbConnection$SendThread`.
  static const Duration defaultWriteTimeout = Duration(milliseconds: 60000);

  /// Default incoming bulk transfer timeout (`10000` ms) from `UsbConnection$ReceiveThread`.
  static const Duration defaultReadTimeout = Duration(milliseconds: 10000);

  /// Claims USB Interface 0 (`claimInterface(intf, true)`) and resolves the Bulk IN/OUT endpoints.
  Future<void> open();

  /// Releases the claimed USB interface and closes the device connection.
  Future<void> close();

  /// True if the USB device connection and bulk endpoints are currently open.
  bool get isOpen;

  /// Transfers [data] over the USB Bulk OUT endpoint (`mEndPointOut`).
  Future<void> bulkTransferOut(
    Uint8List data, {
    Duration timeout = defaultWriteTimeout,
  });

  /// Reads up to [maxLength] bytes from the USB Bulk IN endpoint (`mEndPointIn`).
  Future<Uint8List> bulkTransferIn(
    int maxLength, {
    Duration timeout = defaultReadTimeout,
  });
}

/// USB OTG / Direct USB Bulk Transport Adapter (`Port.USB`).
///
/// Replicates `com.brother.ptouch.sdk.connection.UsbConnection` from `extracted/classes.jar`,
/// chunking writes into `10,000`-byte blocks (`defaultWriteChunkSize`) with a 60-second
/// timeout and reading status packets over the USB Bulk IN pipe.
class UsbPrinterTransport implements PrinterTransport {
  final UsbBulkDeviceDelegate device;
  final int maxPacketSize;
  final StreamController<Uint8List> _streamController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];

  UsbPrinterTransport({
    required this.device,
    this.maxPacketSize = UsbBulkDeviceDelegate.defaultWriteChunkSize,
  });

  @override
  Future<void> connect() async {
    await device.open();
  }

  @override
  Future<void> write(Uint8List data) async {
    if (!device.isOpen) {
      throw StateError('USB transport not connected');
    }
    for (int i = 0; i < data.length; i += maxPacketSize) {
      final end = (i + maxPacketSize < data.length) ? i + maxPacketSize : data.length;
      await device.bulkTransferOut(Uint8List.sublistView(data, i, end));
    }
  }

  @override
  Stream<Uint8List> get readStream => _streamController.stream;

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (!device.isOpen) {
      throw StateError('USB transport not connected');
    }

    final deadline = DateTime.now().add(timeout);
    while (_pendingBuffer.length < count) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining.isNegative) {
        throw TimeoutException(
          'Timed out waiting for $count bytes over USB Bulk IN',
          timeout,
        );
      }
      final needed = count - _pendingBuffer.length;
      final chunk = await device.bulkTransferIn(
        needed < 64 ? 64 : needed,
        timeout: remaining,
      );
      if (chunk.isNotEmpty) {
        _pendingBuffer.addAll(chunk);
        _streamController.add(chunk);
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    final result = Uint8List.fromList(_pendingBuffer.sublist(0, count));
    _pendingBuffer.removeRange(0, count);
    return result;
  }

  @override
  Future<void> disconnect() async {
    await device.close();
  }

  @override
  bool get isConnected => device.isOpen;
}

