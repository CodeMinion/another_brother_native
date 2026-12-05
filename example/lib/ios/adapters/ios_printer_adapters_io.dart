import 'dart:async';

import 'package:another_brother_native/brother_printer.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:permission_handler/permission_handler.dart';

/// Requests iOS runtime Bluetooth permissions via `package:permission_handler`.
///
/// Safely ignored in widget/unit test environments or when the platform
/// channel is not mocked.
Future<void> requestIosBluetoothPermissions() async {
  try {
    await <Permission>[
      Permission.bluetooth,
    ].request();
  } catch (_) {
    // Ignore if running in a unit test environment without permission_handler mock.
  }
}

/// iOS Bluetooth Classic (MFi `ExternalAccessory` / `EASession`) Discovery Service
/// powered by `package:flutter_classic_bluetooth` and `package:permission_handler`.
///
/// On iOS, Bluetooth Classic printers use Apple's MFi `ExternalAccessory` framework
/// (`EAAccessoryManager.shared().connectedAccessories`), advertising Brother's MFi
/// protocol strings (`com.brother.ptouch.escp`, `com.brother.ptouch.ptcbp`) declared
/// under `UISupportedExternalAccessoryProtocols` in `ios/Runner/Info.plist`.
class IosBluetoothDiscoveryService implements PrinterDiscoveryService {
  /// Brother's primary MFi ExternalAccessory protocol string (`com.brother.ptcbp`).
  static const String brotherMfiPtcbpProtocol = 'com.brother.ptcbp';

  /// Brother's secondary MFi ExternalAccessory protocol string (`com.brother.ptouch.escp`).
  static const String brotherMfiEscpProtocol = 'com.brother.ptouch.escp';

  final FlutterClassicBluetooth _classicBluetooth;

  IosBluetoothDiscoveryService({FlutterClassicBluetooth? classicBluetooth})
      : _classicBluetooth = classicBluetooth ?? FlutterClassicBluetooth();

  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 4),
  }) async* {
    final seenAddresses = <String>{};

    await requestIosBluetoothPermissions();

    // Query connected MFi Bluetooth Classic accessories via flutter_classic_bluetooth
    try {
      final paired = await _classicBluetooth.getPairedDevices();
      for (final BtcDevice device in paired) {
        final addr = device.address.trim();
        if (addr.isEmpty || !seenAddresses.add(addr)) continue;
        final name = (device.name ?? device.alias ?? '').trim();
        final protocols = device.uuids;
        final preferredProtocol = protocols.contains(brotherMfiPtcbpProtocol)
            ? brotherMfiPtcbpProtocol
            : (protocols.contains(brotherMfiEscpProtocol)
                ? brotherMfiEscpProtocol
                : (protocols.isNotEmpty
                    ? protocols.first
                    : brotherMfiPtcbpProtocol));

        yield DiscoveredPrinter(
          modelName: name.isNotEmpty ? name : 'Brother MFi Printer ($addr)',
          identifier: addr,
          portType: PrinterPortType.bluetoothClassic,
          metadata: <String, dynamic>{
            'macAddress': addr,
            'bonded': true,
            'protocolStrings': protocols,
            'mfiProtocol': preferredProtocol,
            'platform': 'ios',
          },
        );
      }
    } on MissingPluginException {
      // Ignore in headless widget/unit tests without a flutter_classic_bluetooth mock.
    }
  }
}

/// iOS BLE Discovery Service powered by `package:flutter_blue_plus` (CoreBluetooth on iOS).
///
/// Mirrors `com.brother.ptouch.sdk.BLEDeviceSearcher` (`extracted/classes.jar`):
/// - Requests iOS Bluetooth permission
/// - Scans using iOS CoreBluetooth via `FlutterBluePlus`
/// - Matches Brother's BLE Service UUID (`a76eb9e0-f3ac-4990-84cf-3a94d2426b2b`)
///   or Brother printer advertising local names (`RJ-`, `QL-`, `PT-`, `TD-`, `PJ-`, `MW-`)
/// - Extracts `advertisementData.advName` / `device.platformName` (`localName`) and
///   CoreBluetooth peripheral identifier (`device.remoteId.str`).
class IosBleDiscoveryService implements PrinterDiscoveryService {
  static const List<String> _brotherPrefixes = <String>[
    'RJ-',
    'RJ_',
    'QL-',
    'QL_',
    'PT-',
    'PT_',
    'TD-',
    'PJ-',
    'MW-',
    'BROTHER',
  ];

  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(milliseconds: 3000),
  }) async* {
    await requestIosBluetoothPermissions();

    final targetGuid = Guid(BleGattDeviceDelegate.brotherServiceUuid);
    final foundByKey = <String, DiscoveredPrinter>{};

    void recordDevice({
      required String remoteId,
      required String localName,
      int? rssi,
    }) {
      final cleanId = remoteId.trim().toUpperCase();
      final cleanName = localName.trim();
      if (cleanId.isEmpty && cleanName.isEmpty) return;

      final id = cleanId.isNotEmpty ? cleanId : cleanName;
      final dedupKey = cleanName.isNotEmpty ? cleanName : id;
      final displayName =
          cleanName.isNotEmpty ? cleanName : 'Brother BLE Printer ($id)';

      foundByKey[dedupKey] = DiscoveredPrinter(
        modelName: displayName,
        identifier: id,
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'localName': displayName,
          'macAddress': cleanId,
          if (rssi != null) 'rssi': rssi,
          'platform': 'ios',
        },
      );
    }

    // 1. Check already-connected iOS CoreBluetooth peripherals advertising Brother's service
    try {
      final sysDevs = await FlutterBluePlus.systemDevices(<Guid>[targetGuid]);
      for (final dev in sysDevs) {
        final name = dev.advName.isNotEmpty ? dev.advName : dev.platformName;
        if (_isBrotherBleName(name)) {
          recordDevice(remoteId: dev.remoteId.str, localName: name);
        }
      }
    } catch (_) {}

    // 2. Run a CoreBluetooth BLE scan via FlutterBluePlus
    StreamSubscription<List<ScanResult>>? scanSub;
    try {
      scanSub = FlutterBluePlus.scanResults.listen((List<ScanResult> results) {
        for (final result in results) {
          final adv = result.advertisementData;
          final hasBrotherService = adv.serviceUuids.contains(targetGuid);
          final localName = adv.advName.isNotEmpty
              ? adv.advName
              : result.device.platformName;
          final hasBrotherName = _isBrotherBleName(localName);

          if (hasBrotherService || hasBrotherName) {
            recordDevice(
              remoteId: result.device.remoteId.str,
              localName: localName,
              rssi: result.rssi,
            );
          }
        }
      });

      await FlutterBluePlus.startScan(timeout: timeout);
      await Future<void>.delayed(timeout);
    } catch (_) {
      // Ignore if CoreBluetooth is powered off or unauthorized.
    } finally {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
      await scanSub?.cancel();
    }

    for (final printer in foundByKey.values) {
      yield printer;
    }
  }

  static bool _isBrotherBleName(String name) {
    if (name.isEmpty) return false;
    final upper = name.toUpperCase();
    return _brotherPrefixes.any(upper.startsWith);
  }
}

/// iOS Wi-Fi / Network Printer Discovery Service extending cross-platform
/// [WifiDiscoveryService] (pure-Dart SNMPv1 UDP port 161 broadcast & `/24` LAN
/// unicast sweep across active `en0` Wi-Fi interfaces).
class IosWifiDiscoveryService extends WifiDiscoveryService {}

/// Callback signature for overriding iOS USB/ExternalAccessory device discovery in unit tests.
typedef IosUsbDeviceLister = Future<List<Map<String, dynamic>>> Function();

/// iOS USB / ExternalAccessory Printer Discovery Service.
///
/// Note: iOS does not expose raw USB Host / USB Printer Class (`IOUSBHostDevice`)
/// APIs to regular apps, even with a Lightning or USB-C OTG adapter. Brother's
/// MFi-certified printers (such as QL-1110NWB and PT-P910BT) only implement MFi
/// over Bluetooth Classic—not over their wired USB ports—so wired USB printing
/// is unsupported on iOS. Only accessories that expose an MFi `ExternalAccessory`
/// session (`flutter_classic_bluetooth.getPairedDevices()`) or an injected
/// [deviceLister] in tests will be returned here.
class IosUsbDiscoveryService implements PrinterDiscoveryService {
  final IosUsbDeviceLister? _deviceLister;
  final FlutterClassicBluetooth _classicBluetooth;

  IosUsbDiscoveryService({
    IosUsbDeviceLister? deviceLister,
    FlutterClassicBluetooth? classicBluetooth,
  })  : _deviceLister = deviceLister,
        _classicBluetooth = classicBluetooth ?? FlutterClassicBluetooth();

  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 2),
  }) async* {
    final seenPaths = <String>{};

    if (_deviceLister != null) {
      final devices = await _deviceLister!();
      for (final device in devices) {
        final vid = (device['vendorId'] as num?)?.toInt() ??
            UsbBulkDeviceDelegate.brotherVendorId;
        if (vid != UsbBulkDeviceDelegate.brotherVendorId) continue;

        final pid = (device['productId'] as num?)?.toInt() ?? 0;
        final vidHex = vid.toRadixString(16).padLeft(4, '0');
        final pidHex = pid.toRadixString(16).padLeft(4, '0');
        final rawName = (device['deviceName']?.toString() ?? '').trim();
        final id = rawName.isNotEmpty ? rawName : 'ea://0x$vidHex:0x$pidHex';
        if (!seenPaths.add(id)) continue;

        final productName = (device['productName']?.toString() ?? '').trim();
        yield DiscoveredPrinter(
          modelName: productName.isNotEmpty
              ? productName
              : 'Brother iOS USB/EA Printer ($vidHex:$pidHex)',
          identifier: id,
          portType: PrinterPortType.usb,
          metadata: <String, dynamic>{
            'devicePath': id,
            'mode': 'ios_external_accessory',
            'vendorId': '0x$vidHex',
            'productId': '0x$pidHex',
            'vendorIdInt': vid,
            'productIdInt': pid,
            'platform': 'ios',
          },
        );
      }
      return;
    }

    // Check connected MFi ExternalAccessory devices (note: Brother printers such as
    // QL-1110NWB and PT-P910BT only expose MFi over Bluetooth, not wired USB/OTG).
    try {
      final accessories = await _classicBluetooth.getPairedDevices();
      for (final BtcDevice acc in accessories) {
        final addr = acc.address.trim();
        if (addr.isEmpty || !seenPaths.add(addr)) continue;
        final name = (acc.name ?? acc.alias ?? '').trim();
        final protocols = acc.uuids;
        final preferredProtocol = protocols
                .contains(IosBluetoothDiscoveryService.brotherMfiPtcbpProtocol)
            ? IosBluetoothDiscoveryService.brotherMfiPtcbpProtocol
            : (protocols.contains(
                    IosBluetoothDiscoveryService.brotherMfiEscpProtocol)
                ? IosBluetoothDiscoveryService.brotherMfiEscpProtocol
                : (protocols.isNotEmpty
                    ? protocols.first
                    : IosBluetoothDiscoveryService.brotherMfiPtcbpProtocol));

        yield DiscoveredPrinter(
          modelName: name.isNotEmpty ? name : 'Brother MFi USB Printer ($addr)',
          identifier: addr,
          portType: PrinterPortType.usb,
          metadata: <String, dynamic>{
            'devicePath': addr,
            'mode': 'ios_external_accessory',
            'mfiProtocol': preferredProtocol,
            'protocolStrings': protocols,
            'platform': 'ios',
          },
        );
      }
    } on MissingPluginException {
      // Ignore in headless widget/unit tests without a flutter_classic_bluetooth mock.
    }
  }
}
