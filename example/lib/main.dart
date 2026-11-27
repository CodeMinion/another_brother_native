import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:another_brother_native/brother_printer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const BrotherLinuxExampleApp());
}

class BrotherLinuxExampleApp extends StatelessWidget {
  const BrotherLinuxExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Brother QL-1110NWB Linux Bluetooth & USB Sample',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D47A1)),
        useMaterial3: true,
      ),
      home: const BluetoothPrinterPage(),
    );
  }
}

/// Linux BlueZ Discovery Service (`bluetoothctl devices`).
class LinuxBluetoothDiscoveryService implements PrinterDiscoveryService {
  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 4),
  }) async* {
    try {
      await Process.run(
        'bluetoothctl',
        <String>['--timeout', '${timeout.inSeconds}', 'scan', 'on'],
      );
    } catch (_) {
      // Ignore if bluetoothctl is unavailable or scan is already active.
    }

    try {
      final result = await Process.run('bluetoothctl', <String>['devices']);
      if (result.exitCode != 0) return;

      final lines = const LineSplitter().convert(result.stdout.toString());
      final regex = RegExp(r'^Device\s+([0-9A-Fa-f:]{17})\s+(.+)$');

      for (final line in lines) {
        final match = regex.firstMatch(line.trim());
        if (match != null) {
          final mac = match.group(1)!;
          final name = match.group(2)!.trim();
          yield DiscoveredPrinter(
            modelName: name,
            identifier: mac,
            portType: PrinterPortType.bluetoothClassic,
          );
        }
      }
    } catch (_) {
      // Ignore if bluetoothctl binary is not installed.
    }
  }
}

/// Linux BLE Discovery Service (`bluetoothctl --timeout <N> scan le` + `bluetoothctl devices`).
///
/// Automatically deduplicates BLE Resolvable Private Addresses (RPAs) and public MACs
/// sharing the same `localName` (e.g. `RJ-4250WB_5113`), preferring the paired/connected
/// address while retaining all candidate MAC addresses in `metadata['candidateMacs']`.
class LinuxBleDiscoveryService implements PrinterDiscoveryService {
  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(milliseconds: 3000),
  }) async* {
    final scanSec = (timeout.inMilliseconds / 1000).ceil().clamp(1, 10);
    try {
      await Process.run(
        'bluetoothctl',
        <String>['--timeout', '$scanSec', 'scan', 'le'],
      );
    } catch (_) {
      // Ignore if bluetoothctl is unavailable or scan is already active.
    }

    try {
      final result = await Process.run('bluetoothctl', <String>['devices']);
      if (result.exitCode != 0) return;

      final lines = const LineSplitter().convert(result.stdout.toString());
      final regex = RegExp(r'^Device\s+([0-9A-Fa-f:]{17})\s+(.+)$');

      final rawEntries = <({String mac, String name, int score})>[];
      for (final line in lines) {
        final match = regex.firstMatch(line.trim());
        if (match != null) {
          final mac = match.group(1)!.toUpperCase();
          final name = match.group(2)!.trim();
          final score = await _scoreBleDevice(mac);
          rawEntries.add((mac: mac, name: name, score: score));
        }
      }

      // Group entries that share the same non-MAC localName (e.g. RJ-4250WB_5113)
      // so the user does not see duplicate RPA + public MAC entries for one physical printer.
      final groupedByName = <String, List<({String mac, String name, int score})>>{};
      for (final entry in rawEntries) {
        final isDefaultMacName = RegExp(r'^[0-9A-Fa-f:-]{17}$').hasMatch(entry.name);
        final key = isDefaultMacName ? entry.mac : entry.name;
        groupedByName.putIfAbsent(
          key,
          () => <({String mac, String name, int score})>[],
        ).add(entry);
      }

      for (final group in groupedByName.values) {
        group.sort((a, b) => b.score.compareTo(a.score));
        final best = group.first;
        final candidateMacs = group.map((e) => e.mac).toList();
        yield DiscoveredPrinter(
          modelName: best.name,
          identifier: best.mac,
          portType: PrinterPortType.ble,
          metadata: <String, dynamic>{
            'localName': best.name,
            'macAddress': best.mac,
            'candidateMacs': candidateMacs,
          },
        );
      }
    } catch (_) {
      // Ignore if bluetoothctl binary is not installed.
    }
  }

  /// Scores a BlueZ device entry so paired/connected devices with resolved GATT services
  /// take precedence over temporary unbonded BLE Resolvable Private Addresses (RPAs).
  static Future<int> _scoreBleDevice(String mac) async {
    int score = 0;
    try {
      final infoRes = await Process.run('bluetoothctl', <String>['info', mac]);
      if (infoRes.exitCode == 0) {
        final out = infoRes.stdout.toString();
        if (out.contains('Connected: yes')) score += 4;
        if (out.contains('Paired: yes')) score += 2;
        if (out.contains('ServicesResolved: yes')) score += 2;
        if (out.toLowerCase().contains(
          BleGattDeviceDelegate.brotherServiceUuid,
        )) {
          score += 8;
        }
      }
    } catch (_) {}
    return score;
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
      throw StateError('Simulated RJ-4250WB BLE GATT delegate is not connected');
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

/// Linux BlueZ D-Bus BLE GATT Device Delegate (`org.bluez.GattCharacteristic1`).
///
/// Implements the exact Brother BLE GATT protocol from `com.brother.ptouch.sdk.connection.BLEConnection`
/// (`extracted/classes.jar`):
/// - Service UUID: `a76eb9e0-f3ac-4990-84cf-3a94d2426b2b`
/// - Read Characteristic UUID (`char001e`): `a76eb9e1-f3ac-4990-84cf-3a94d2426b2b`
///   (polled via BlueZ D-Bus `ReadValue` method call)
/// - Write Characteristic UUID (`char0020`): `a76eb9e2-f3ac-4990-84cf-3a94d2426b2b`
///   (written via BlueZ D-Bus `WriteValue` method call in up to 500-byte MTU chunks)
/// - Automatically runs a background `bluetoothctl` `DisplayYesNo` pairing agent to accept
///   LE Secure Connections numeric comparison prompts and resolves BLE Resolvable Private
///   Addresses (RPAs) to the paired public device path in BlueZ.
class LinuxBleGattDeviceDelegate extends BleGattDeviceDelegate {
  final String macAddress;
  final String? localName;
  final List<String> candidateMacs;

  Process? _agentProcess;
  StreamSubscription<String>? _agentOutSub;
  final StreamController<Uint8List> _notifyController =
      StreamController<Uint8List>.broadcast();
  bool _isConnected = false;
  String? _resolvedDevicePath;
  String? _readCharPath;
  String? _writeCharPath;

  LinuxBleGattDeviceDelegate({
    required this.macAddress,
    this.localName,
    List<String>? candidateMacs,
  }) : candidateMacs = candidateMacs ?? <String>[macAddress];

  factory LinuxBleGattDeviceDelegate.fromDiscovered(DiscoveredPrinter printer) {
    final rawCandidates = printer.metadata['candidateMacs'];
    final candidates = rawCandidates is List
        ? rawCandidates.map((e) => e.toString()).toList()
        : <String>[printer.identifier];
    if (!candidates.contains(printer.identifier)) {
      candidates.insert(0, printer.identifier);
    }
    return LinuxBleGattDeviceDelegate(
      macAddress: printer.identifier,
      localName: printer.metadata['localName'] as String? ?? printer.modelName,
      candidateMacs: candidates,
    );
  }

  @override
  bool get isConnected =>
      _isConnected && _readCharPath != null && _writeCharPath != null;

  @override
  Future<void> connect() async {
    await _startPairingAgent();

    // 1. Check if Brother GATT characteristics are already resolved on an active BlueZ device
    await _discoverBrotherGattPaths();
    if (_resolvedDevicePath != null &&
        _readCharPath != null &&
        _writeCharPath != null) {
      await _ensureDevicePathConnected(_resolvedDevicePath!);
      _isConnected = true;
      return;
    }

    // 2. If not yet resolved in BlueZ D-Bus tree, connect each candidate MAC address
    //    and wait for BlueZ to populate the GATT characteristic nodes.
    for (final mac in candidateMacs) {
      await Process.run('bluetoothctl', <String>['connect', mac]);
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(deadline)) {
        await _discoverBrotherGattPaths();
        if (_readCharPath != null && _writeCharPath != null) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (_readCharPath != null && _writeCharPath != null) {
        break;
      }
    }

    if (_readCharPath == null || _writeCharPath == null) {
      await _stopPairingAgent();
      throw StateError(
        'Could not resolve Brother BLE GATT characteristics '
        '(${BleGattDeviceDelegate.brotherReadCharacteristicUuid} / '
        '${BleGattDeviceDelegate.brotherWriteCharacteristicUuid}) for $macAddress',
      );
    }

    _isConnected = true;
  }

  /// Starts a background `bluetoothctl` agent (`DisplayYesNo`) that automatically
  /// confirms LE Secure Connections numeric comparison prompts (`(yes/no):`).
  Future<void> _startPairingAgent() async {
    if (_agentProcess != null) return;
    try {
      _agentProcess = await Process.start('bluetoothctl', const <String>[]);
      _agentOutSub = _agentProcess!.stdout
          .transform(utf8.decoder)
          .listen((String chunk) {
        if (chunk.contains('(yes/no):') ||
            chunk.contains('Request confirmation') ||
            chunk.contains('Authorize service')) {
          _agentProcess?.stdin.writeln('yes');
        }
      });
      _agentProcess!.stdin.writeln('agent DisplayYesNo');
      _agentProcess!.stdin.writeln('default-agent');
    } catch (_) {
      // Ignore if bluetoothctl cannot be spawned.
    }
  }

  Future<void> _stopPairingAgent() async {
    await _agentOutSub?.cancel();
    _agentOutSub = null;
    if (_agentProcess != null) {
      try {
        _agentProcess!.stdin.writeln('quit');
      } catch (_) {}
      _agentProcess!.kill();
      _agentProcess = null;
    }
  }

  static String _macToDbusDevSuffix(String mac) =>
      'dev_${mac.toUpperCase().replaceAll(':', '_')}';

  Future<bool> _isDevicePathConnected(String? devPath) async {
    if (devPath == null) return false;
    try {
      final res = await Process.run(
        'busctl',
        <String>[
          'get-property',
          'org.bluez',
          devPath,
          'org.bluez.Device1',
          'Connected',
        ],
      );
      return res.exitCode == 0 && res.stdout.toString().trim() == 'b true';
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureDevicePathConnected(String devPath) async {
    if (await _isDevicePathConnected(devPath)) return;
    final match = RegExp(r'dev_([0-9A-Fa-f_]{17})$').firstMatch(devPath);
    if (match != null) {
      final resolvedMac = match.group(1)!.replaceAll('_', ':');
      await Process.run('bluetoothctl', <String>['connect', resolvedMac]);
    }
  }

  /// Inspects `busctl tree --list org.bluez` to find the BlueZ D-Bus object paths
  /// for Brother's Read (`a76eb9e1-...`) and Write (`a76eb9e2-...`) GATT characteristics.
  Future<void> _discoverBrotherGattPaths() async {
    try {
      final treeRes = await Process.run(
        'busctl',
        <String>['tree', '--list', 'org.bluez'],
      );
      if (treeRes.exitCode != 0) return;

      final lines = const LineSplitter().convert(treeRes.stdout.toString());
      final charRegex = RegExp(
        r'^(/org/bluez/hci\d+/dev_[0-9A-Fa-f_]{17})/service[0-9a-fA-F]+/char[0-9a-fA-F]+$',
      );

      final charPathsByDev = <String, List<String>>{};
      for (final line in lines) {
        final trimmed = line.trim();
        final match = charRegex.firstMatch(trimmed);
        if (match != null) {
          final devPath = match.group(1)!;
          charPathsByDev.putIfAbsent(devPath, () => <String>[]).add(trimmed);
        }
      }

      // Order candidate device paths: prefer explicit candidate MACs first, then any other BlueZ device
      final preferredSuffixes =
          candidateMacs.map(_macToDbusDevSuffix).toSet();
      final orderedDevs = charPathsByDev.keys.toList()
        ..sort((a, b) {
          final aPref = preferredSuffixes.any((s) => a.endsWith(s)) ? 0 : 1;
          final bPref = preferredSuffixes.any((s) => b.endsWith(s)) ? 0 : 1;
          return aPref.compareTo(bPref);
        });

      for (final devPath in orderedDevs) {
        String? foundRead;
        String? foundWrite;
        for (final charPath in charPathsByDev[devPath]!) {
          final uuidRes = await Process.run(
            'busctl',
            <String>[
              'get-property',
              'org.bluez',
              charPath,
              'org.bluez.GattCharacteristic1',
              'UUID',
            ],
          );
          if (uuidRes.exitCode != 0) continue;
          final out = uuidRes.stdout.toString().toLowerCase();
          if (out.contains(
            BleGattDeviceDelegate.brotherReadCharacteristicUuid,
          )) {
            foundRead = charPath;
          } else if (out.contains(
            BleGattDeviceDelegate.brotherWriteCharacteristicUuid,
          )) {
            foundWrite = charPath;
          }
        }
        if (foundRead != null && foundWrite != null) {
          _resolvedDevicePath = devPath;
          _readCharPath = foundRead;
          _writeCharPath = foundWrite;
          return;
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> writeCharacteristic(
    Uint8List chunk, {
    bool withoutResponse = true,
  }) async {
    if (!isConnected || _writeCharPath == null) {
      throw StateError('BLE GATT connection to $macAddress is not open');
    }
    if (chunk.isEmpty) return;

    final args = <String>[
      'call',
      'org.bluez',
      _writeCharPath!,
      'org.bluez.GattCharacteristic1',
      'WriteValue',
      'aya{sv}',
      '${chunk.length}',
      ...chunk.map((int b) => '$b'),
      '0',
    ];

    ProcessResult? lastRes;
    for (int attempt = 0; attempt < 3; attempt++) {
      lastRes = await Process.run('busctl', args);
      if (lastRes.exitCode == 0) {
        return;
      }
      if (_resolvedDevicePath != null) {
        await _ensureDevicePathConnected(_resolvedDevicePath!);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    throw StateError(
      'BLE GATT WriteValue failed on $_writeCharPath: '
      '${lastRes?.stderr.toString().trim()}',
    );
  }

  @override
  Future<Uint8List> readCharacteristic({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!isConnected || _readCharPath == null) {
      throw StateError('BLE GATT connection to $macAddress is not open');
    }

    final res = await Process.run(
      'busctl',
      <String>[
        'call',
        'org.bluez',
        _readCharPath!,
        'org.bluez.GattCharacteristic1',
        'ReadValue',
        'a{sv}',
        '0',
      ],
    );
    if (res.exitCode != 0) {
      return Uint8List(0);
    }

    // Output format from busctl: "ay 32 128 32 66 55 68 48 51 0 0 0 102 74 ..."
    final out = res.stdout.toString().trim();
    if (!out.startsWith('ay ')) {
      return Uint8List(0);
    }
    final tokens = out.split(RegExp(r'\s+'));
    if (tokens.length < 2) {
      return Uint8List(0);
    }
    final count = int.tryParse(tokens[1]) ?? 0;
    if (count <= 0 || tokens.length < 2 + count) {
      return Uint8List(0);
    }

    final bytes = Uint8List(count);
    for (int i = 0; i < count; i++) {
      bytes[i] = int.parse(tokens[2 + i]);
    }
    return bytes;
  }

  @override
  Stream<Uint8List> get characteristicValueStream => _notifyController.stream;

  @override
  Future<void> disconnect() async {
    _isConnected = false;
    await _stopPairingAgent();
  }
}

/// Pure-Dart SNMPv1 UDP (port 161) client implementing Brother's `WifiConnection.sendReceive`
/// and `DeviceFinder` OID queries from `extracted/classes.jar`:
/// - `1.3.6.1.4.1.2435.3.3.9.1.6.1.0`: 32-byte Brother printer status (`brStatus`)
/// - `1.3.6.1.2.1.25.3.2.1.3.1`: `hrDeviceDescr` (Model Name, e.g. `"Brother RJ-4250WB"`)
/// - `1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0`: Brother Serial Number
/// - `1.3.6.1.4.1.1240.2.3.4.1.1.0`: Brother Node Name (e.g. `"BRW..."`)
/// - `1.3.6.1.2.1.2.2.1.6.1`: Interface MAC Address
class BrotherSnmpClient {
  static const int snmpPort = 161;
  static const String statusOid = '1.3.6.1.4.1.2435.3.3.9.1.6.1.0';
  static const String modelOid = '1.3.6.1.2.1.25.3.2.1.3.1';
  static const String sysDescrOid = '1.3.6.1.2.1.1.1.0';
  static const String serialOid = '1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0';
  static const String nodeNameOid = '1.3.6.1.4.1.1240.2.3.4.1.1.0';
  static const String macOid = '1.3.6.1.2.1.2.2.1.6.1';

  /// Encodes an ASN.1 BER SNMPv1 `GetRequest` PDU (community `"public"`).
  static Uint8List encodeGetRequest(
    List<String> oids, {
    int requestId = 1,
    String community = 'public',
  }) {
    final varbinds = <int>[];
    for (final oid in oids) {
      final oidBytes = _encodeOid(oid);
      final nullValue = <int>[0x05, 0x00];
      final vbBody = <int>[
        ..._encodeTlv(0x06, oidBytes),
        ...nullValue,
      ];
      varbinds.addAll(_encodeTlv(0x30, vbBody));
    }

    final varbindList = _encodeTlv(0x30, varbinds);
    final pduBody = <int>[
      ..._encodeInt(requestId),
      ..._encodeInt(0), // error-status: noError (0)
      ..._encodeInt(0), // error-index: 0
      ...varbindList,
    ];
    // 0xA0 = GetRequest-PDU
    final getRequestPdu = _encodeTlv(0xA0, pduBody);

    final messageBody = <int>[
      ..._encodeInt(0), // version: SNMPv1 (0)
      ..._encodeTlv(0x04, ascii.encode(community)),
      ...getRequestPdu,
    ];
    return Uint8List.fromList(_encodeTlv(0x30, messageBody));
  }

  /// Decodes an ASN.1 BER SNMPv1 `GetResponse` packet into `{oidString: rawValueBytes}`.
  static Map<String, Uint8List> decodeGetResponse(Uint8List packet) {
    final results = <String, Uint8List>{};
    try {
      int offset = 0;
      final msgSeq = _readTlv(packet, offset);
      if (msgSeq == null || msgSeq.tag != 0x30) return results;
      offset = msgSeq.valueOffset;

      // 1. Version (INTEGER)
      final ver = _readTlv(packet, offset);
      if (ver == null) return results;
      offset = ver.nextOffset;

      // 2. Community (OCTET STRING)
      final comm = _readTlv(packet, offset);
      if (comm == null) return results;
      offset = comm.nextOffset;

      // 3. GetResponse-PDU (0xA2)
      final pdu = _readTlv(packet, offset);
      if (pdu == null || pdu.tag != 0xA2) return results;
      offset = pdu.valueOffset;

      // request-id, error-status, error-index
      for (int i = 0; i < 3; i++) {
        final field = _readTlv(packet, offset);
        if (field == null) return results;
        offset = field.nextOffset;
      }

      // VarBindList (SEQUENCE 0x30)
      final vbList = _readTlv(packet, offset);
      if (vbList == null || vbList.tag != 0x30) return results;
      int vbOffset = vbList.valueOffset;
      final vbEnd = vbList.nextOffset;

      while (vbOffset < vbEnd) {
        final vb = _readTlv(packet, vbOffset);
        if (vb == null || vb.tag != 0x30) break;
        vbOffset = vb.nextOffset;

        final oidTlv = _readTlv(packet, vb.valueOffset);
        if (oidTlv == null || oidTlv.tag != 0x06) continue;
        final valTlv = _readTlv(packet, oidTlv.nextOffset);
        if (valTlv == null) continue;

        final oidStr = _decodeOid(
          Uint8List.sublistView(
            packet,
            oidTlv.valueOffset,
            oidTlv.nextOffset,
          ),
        );
        final valBytes = Uint8List.fromList(
          packet.sublist(valTlv.valueOffset, valTlv.nextOffset),
        );
        results[oidStr] = valBytes;
      }
    } catch (_) {}
    return results;
  }

  /// Queries the 32-byte Brother status packet over SNMPv1 UDP port 161
  /// (`OID 1.3.6.1.4.1.2435.3.3.9.1.6.1.0`), matching `WifiConnection.sendReceive`.
  static Future<Uint8List?> queryPrinterStatus(
    String ipAddress, {
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    RawDatagramSocket? socket;
    try {
      final targetAddr = InternetAddress.tryParse(ipAddress);
      if (targetAddr == null) return null;

      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final completer = Completer<Uint8List?>();
      final reqPacket = encodeGetRequest(
        const <String>[statusOid],
        requestId: DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF,
      );

      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = socket?.receive();
          if (dg == null) return;
          final map = decodeGetResponse(dg.data);
          final statusBytes = map[statusOid];
          if (statusBytes != null &&
              statusBytes.length >= 32 &&
              !completer.isCompleted) {
            completer.complete(Uint8List.fromList(statusBytes.sublist(0, 32)));
          }
        }
      });

      socket.send(reqPacket, targetAddr, snmpPort);
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  static List<int> _encodeInt(int value) {
    if (value == 0) return <int>[0x02, 0x01, 0x00];
    final bytes = <int>[];
    int v = value;
    while (v > 0) {
      bytes.insert(0, v & 0xFF);
      v >>= 8;
    }
    if ((bytes.first & 0x80) != 0) {
      bytes.insert(0, 0x00);
    }
    return _encodeTlv(0x02, bytes);
  }

  static List<int> _encodeOid(String oid) {
    final parts = oid.split('.').map(int.parse).toList();
    if (parts.length < 2) return <int>[0x2B];
    final out = <int>[parts[0] * 40 + parts[1]];
    for (int i = 2; i < parts.length; i++) {
      int val = parts[i];
      if (val == 0) {
        out.add(0);
        continue;
      }
      final sub = <int>[];
      while (val > 0) {
        sub.insert(0, val & 0x7F);
        val >>= 7;
      }
      for (int j = 0; j < sub.length - 1; j++) {
        out.add(sub[j] | 0x80);
      }
      out.add(sub.last);
    }
    return out;
  }

  static String _decodeOid(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    final first = bytes[0];
    final parts = <int>[first ~/ 40, first % 40];
    int current = 0;
    for (int i = 1; i < bytes.length; i++) {
      final b = bytes[i];
      current = (current << 7) | (b & 0x7F);
      if ((b & 0x80) == 0) {
        parts.add(current);
        current = 0;
      }
    }
    return parts.join('.');
  }

  static List<int> _encodeTlv(int tag, List<int> value) {
    final len = value.length;
    if (len < 128) {
      return <int>[tag, len, ...value];
    }
    final lenBytes = <int>[];
    int n = len;
    while (n > 0) {
      lenBytes.insert(0, n & 0xFF);
      n >>= 8;
    }
    return <int>[tag, 0x80 | lenBytes.length, ...lenBytes, ...value];
  }

  static ({int tag, int valueOffset, int nextOffset})? _readTlv(
    Uint8List buf,
    int offset,
  ) {
    if (offset + 2 > buf.length) return null;
    final tag = buf[offset];
    final firstLen = buf[offset + 1];
    int len = 0;
    int valueOffset = offset + 2;
    if ((firstLen & 0x80) == 0) {
      len = firstLen;
    } else {
      final numBytes = firstLen & 0x7F;
      if (numBytes == 0 || offset + 2 + numBytes > buf.length) return null;
      for (int i = 0; i < numBytes; i++) {
        len = (len << 8) | buf[offset + 2 + i];
      }
      valueOffset = offset + 2 + numBytes;
    }
    final nextOffset = valueOffset + len;
    if (nextOffset > buf.length) return null;
    return (tag: tag, valueOffset: valueOffset, nextOffset: nextOffset);
  }
}

/// Linux Wi-Fi / Network Printer Discovery Service for Brother printers
/// (e.g. QL-820NWB, QL-1110NWB, RJ-4250WB).
///
/// Discovers Brother Wi-Fi printers on the LAN via:
/// 1. SNMPv1 UDP port 161 single-OID broadcast, ARP neighbor, and `/24` LAN unicast probes
///    (matching `jp.co.brother.adev.devicefinder.lib.DeviceFinder` in `extracted/classes.jar`),
///    querying `hrDeviceDescr` (`1.3.6.1.2.1.25.3.2.1.3.1`), `brStatus` (`1.3.6.1.4.1.2435.3.3.9.1.6.1.0`),
///    `sysDescr` (`1.3.6.1.2.1.1.1.0`), Brother Serial Number (`1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0`),
///    and Node Name (`1.3.6.1.4.1.1240.2.3.4.1.1.0`).
/// 2. Linux Avahi / mDNS discovery (`avahi-browse -rt -p _pdl-datastream._tcp`) for JetDirect port 9100 printers.
class LinuxWifiDiscoveryService implements PrinterDiscoveryService {
  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 2),
  }) async* {
    final seenIps = <String>{};

    // 1. SNMPv1 UDP port 161 broadcast + subnet + ARP neighbor discovery.
    //    Send single-varbind GetRequests so an unsupported OID on one model
    //    never causes an SNMPv1 noSuchName response that blanks other OIDs.
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final fieldsByIp = <String, Map<String, String>>{};
      socket.listen((RawSocketEvent event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket?.receive();
        if (dg == null) return;
        final ip = dg.address.address;
        final map = BrotherSnmpClient.decodeGetResponse(dg.data);
        if (map.isEmpty) return;

        final info = fieldsByIp.putIfAbsent(ip, () => <String, String>{});

        final rawModel = _decodeAscii(map[BrotherSnmpClient.modelOid]);
        if (rawModel.isNotEmpty) {
          info['model'] = rawModel;
        }

        final sysDescr = _decodeAscii(map[BrotherSnmpClient.sysDescrOid]);
        if (sysDescr.toUpperCase().contains('BROTHER') ||
            sysDescr.toUpperCase().contains('QL-') ||
            sysDescr.toUpperCase().contains('RJ-') ||
            sysDescr.toUpperCase().contains('PJ-') ||
            sysDescr.toUpperCase().contains('PT-')) {
          info.putIfAbsent('model', () => sysDescr);
        }

        final statusBytes = map[BrotherSnmpClient.statusOid];
        if (statusBytes != null &&
            statusBytes.length >= 32 &&
            statusBytes[0] == 0x80 &&
            statusBytes[1] == 0x20 &&
            statusBytes[2] == 0x42) {
          final detectedId = ModelRegistry.detectModelFromPacket(statusBytes);
          if (detectedId != ModelRegistry.fallbackModelId) {
            final detectedModel = ModelRegistry.byId(detectedId);
            info.putIfAbsent('model', () => detectedModel.name);
          }
        }

        final serial = _decodeAscii(map[BrotherSnmpClient.serialOid]);
        if (serial.isNotEmpty) {
          info['serial'] = serial;
        }

        final nodeName = _decodeAscii(map[BrotherSnmpClient.nodeNameOid]);
        if (nodeName.isNotEmpty) {
          info['nodeName'] = nodeName;
        }

        final macBytes = map[BrotherSnmpClient.macOid];
        if (macBytes != null && macBytes.length == 6) {
          info['mac'] = macBytes
              .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
              .join(':');
        }
      });

      final modelPkt = BrotherSnmpClient.encodeGetRequest(
        const <String>[BrotherSnmpClient.modelOid],
        requestId: 1,
      );
      final statusPkt = BrotherSnmpClient.encodeGetRequest(
        const <String>[BrotherSnmpClient.statusOid],
        requestId: 2,
      );
      final serialPkt = BrotherSnmpClient.encodeGetRequest(
        const <String>[BrotherSnmpClient.serialOid],
        requestId: 3,
      );
      final nodePkt = BrotherSnmpClient.encodeGetRequest(
        const <String>[BrotherSnmpClient.nodeNameOid],
        requestId: 4,
      );

      final targets = await _collectSnmpTargets();
      for (final target in targets.primaryTargets) {
        for (final pkt in <Uint8List>[modelPkt, statusPkt, serialPkt, nodePkt]) {
          try {
            socket.send(pkt, target, BrotherSnmpClient.snmpPort);
          } catch (_) {}
        }
      }
      // Also sweep unicast IPs on active physical /24 LAN interfaces in case
      // the Wi-Fi router filters UDP broadcast packets.
      for (final target in targets.subnetSweepTargets) {
        try {
          socket.send(modelPkt, target, BrotherSnmpClient.snmpPort);
          socket.send(statusPkt, target, BrotherSnmpClient.snmpPort);
        } catch (_) {}
      }

      final waitMs = timeout.inMilliseconds.clamp(500, 3000);
      await Future<void>.delayed(Duration(milliseconds: waitMs));

      for (final entry in fieldsByIp.entries) {
        final ip = entry.key;
        final info = entry.value;
        final rawModel = info['model'] ?? '';
        final serial = info['serial'] ?? '';
        final nodeName = info['nodeName'] ?? '';
        final macStr = info['mac'];
        if (rawModel.isEmpty && serial.isEmpty && nodeName.isEmpty) continue;

        final cleanModel = rawModel
            .replaceFirst(RegExp(r'^Brother\s+', caseSensitive: false), '')
            .split(',')
            .first
            .trim();
        final displayModel = cleanModel.isNotEmpty
            ? cleanModel
            : (nodeName.isNotEmpty ? nodeName : 'Brother Wi-Fi Printer ($ip)');

        if (seenIps.add(ip)) {
          yield DiscoveredPrinter(
            modelName: displayModel,
            identifier: ip,
            portType: PrinterPortType.tcp,
            metadata: <String, dynamic>{
              'ipAddress': ip,
              'port': 9100,
              if (serial.isNotEmpty) 'serialNumber': serial,
              if (nodeName.isNotEmpty) 'nodeName': nodeName,
              if (macStr != null) 'macAddress': macStr,
            },
          );
        }
      }
    } catch (_) {
      // Ignore if UDP socket bind/broadcast is restricted.
    } finally {
      socket?.close();
    }

    // 2. Fallback / supplement with Avahi mDNS (_pdl-datastream._tcp port 9100)
    try {
      final res = await Process.run(
        'avahi-browse',
        const <String>['-rt', '-p', '_pdl-datastream._tcp'],
      ).timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        final lines = const LineSplitter().convert(res.stdout.toString());
        for (final line in lines) {
          // Resolved format: =;iface;IPv4;Brother\032QL-820NWB;_pdl-datastream._tcp;local;BRW....local;192.168.1.82;9100;...
          if (!line.startsWith('=')) continue;
          final parts = line.split(';');
          if (parts.length < 9) continue;
          final name = _unescapeAvahi(parts[3].trim());
          final host = parts[6].trim();
          final ip = parts[7].trim();
          final port = int.tryParse(parts[8].trim()) ?? 9100;
          if (InternetAddress.tryParse(ip)?.type != InternetAddressType.IPv4) {
            continue;
          }
          if (!seenIps.add(ip)) continue;
          yield DiscoveredPrinter(
            modelName: name.isNotEmpty ? name : 'Brother Wi-Fi Printer ($ip)',
            identifier: ip,
            portType: PrinterPortType.tcp,
            metadata: <String, dynamic>{
              'ipAddress': ip,
              'port': port,
              'nodeName': host,
              'discovery': 'mdns',
            },
          );
        }
      }
    } catch (_) {
      // Ignore if avahi-browse is not installed.
    }
  }

  static String _unescapeAvahi(String input) {
    return input.replaceAllMapped(
      RegExp(r'\\(\d{3})'),
      (Match m) {
        final code = int.tryParse(m.group(1)!) ?? 32;
        return String.fromCharCode(code);
      },
    );
  }

  static String _decodeAscii(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return '';
    return ascii
        .decode(bytes.where((b) => b >= 0x20 && b < 0x7F).toList(),
            allowInvalid: true)
        .trim();
  }

  static Future<
      ({
        List<InternetAddress> primaryTargets,
        List<InternetAddress> subnetSweepTargets,
      })> _collectSnmpTargets() async {
    final primary = <String, InternetAddress>{
      '255.255.255.255': InternetAddress('255.255.255.255'),
      // Default Brother Wireless Direct printer IP
      '192.168.118.1': InternetAddress('192.168.118.1'),
    };
    final sweep = <String, InternetAddress>{};

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        final ifName = iface.name.toLowerCase();
        final isVirtualBridge = ifName.startsWith('docker') ||
            ifName.startsWith('br-') ||
            ifName.startsWith('veth') ||
            ifName.startsWith('virbr');
        for (final addr in iface.addresses) {
          final octets = addr.address.split('.');
          if (octets.length == 4) {
            final prefix = '${octets[0]}.${octets[1]}.${octets[2]}';
            final bcast = '$prefix.255';
            final parsed = InternetAddress.tryParse(bcast);
            if (parsed != null) primary[bcast] = parsed;

            if (!isVirtualBridge) {
              for (int host = 1; host < 255; host++) {
                final hostIp = '$prefix.$host';
                if (hostIp == addr.address) continue;
                final parsedHost = InternetAddress.tryParse(hostIp);
                if (parsedHost != null) {
                  sweep[hostIp] = parsedHost;
                }
              }
            }
          }
        }
      }
    } catch (_) {}

    // Include active IPv4 neighbors from /proc/net/arp
    try {
      final arpFile = File('/proc/net/arp');
      if (await arpFile.exists()) {
        final lines = await arpFile.readAsLines();
        for (int i = 1; i < lines.length; i++) {
          final cols = lines[i].trim().split(RegExp(r'\s+'));
          if (cols.isNotEmpty) {
            final ip = cols.first;
            final parsed = InternetAddress.tryParse(ip);
            if (parsed != null && parsed.type == InternetAddressType.IPv4) {
              primary[ip] = parsed;
              sweep.remove(ip);
            }
          }
        }
      }
    } catch (_) {}

    return (
      primaryTargets: primary.values.toList(),
      subnetSweepTargets: sweep.values.toList(),
    );
  }
}

/// Wi-Fi Printer Transport combining raw TCP port 9100 (`TcpPrinterTransport`) for raster data
/// with SNMPv1 UDP port 161 status queries (`OID 1.3.6.1.4.1.2435.3.3.9.1.6.1.0`),
/// matching `com.brother.ptouch.sdk.connection.WifiConnection` and `PrintStatusManager::getStatus`
/// (`0x001ebff0` in `libcreatedata.so`).
class LinuxWifiPrinterTransport implements PrinterTransport {
  final String host;
  final int port;
  final Uint8List fallbackReadyStatus;
  final TcpPrinterTransport _tcpTransport;
  final StreamController<Uint8List> _readController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];
  StreamSubscription<Uint8List>? _tcpSub;

  LinuxWifiPrinterTransport({
    required this.host,
    this.port = 9100,
    required this.fallbackReadyStatus,
    Duration connectTimeout = const Duration(seconds: 5),
  }) : _tcpTransport = TcpPrinterTransport(
          host: host,
          port: port,
          timeout: connectTimeout,
        );

  @override
  bool get isConnected => _tcpTransport.isConnected;

  @override
  Stream<Uint8List> get readStream => _readController.stream;

  void _enqueueInbound(Uint8List chunk) {
    final copy = Uint8List.fromList(chunk);
    _pendingBuffer.addAll(copy);
    if (!_readController.isClosed) {
      _readController.add(copy);
    }
  }

  @override
  Future<void> connect() async {
    await _tcpTransport.connect();
    await _tcpSub?.cancel();
    _tcpSub = _tcpTransport.readStream.listen(_enqueueInbound);
  }

  @override
  Future<void> disconnect() async {
    await _tcpSub?.cancel();
    _tcpSub = null;
    await _tcpTransport.disconnect();
  }

  @override
  Future<void> write(Uint8List data) async {
    // In Brother's native SDK, WifiConnection.receive() never reads from TCP port 9100;
    // instead, PrintStatusManager::getStatus queries SNMP OID 1.3.6.1.4.1.2435.3.3.9.1.6.1.0
    // on UDP port 161 for the 32-byte printer status packet.
    final isStatusInquiry = data.length == 3 &&
        data[0] == 0x1B &&
        data[1] == 0x69 &&
        data[2] == 0x53;

    if (isStatusInquiry) {
      final snmpStatus = await BrotherSnmpClient.queryPrinterStatus(host);
      _enqueueInbound(snmpStatus ?? fallbackReadyStatus);
      return;
    }

    await _tcpTransport.write(data);
  }

  @override
  Future<Uint8List> readExact(
    int count, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (count <= 0) return Uint8List(0);
    if (_pendingBuffer.length >= count) {
      final result = Uint8List.fromList(_pendingBuffer.sublist(0, count));
      _pendingBuffer.removeRange(0, count);
      return result;
    }

    final completer = Completer<Uint8List>();
    late StreamSubscription<Uint8List> sub;

    sub = readStream.listen(
      (_) {
        if (_pendingBuffer.length >= count && !completer.isCompleted) {
          sub.cancel();
          final result = Uint8List.fromList(_pendingBuffer.sublist(0, count));
          _pendingBuffer.removeRange(0, count);
          completer.complete(result);
        }
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) {
          sub.cancel();
          completer.completeError(e, st);
        }
      },
    );

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        sub.cancel();
        throw TimeoutException(
          'Timed out waiting for $count bytes from Wi-Fi printer $host:$port',
          timeout,
        );
      },
    );
  }
}

/// Linux USB Printer Discovery Service.
///
/// Discovers connected USB printers via:
/// 1. Linux kernel `usblp` character devices (`/dev/usb/lp*` or `/dev/usblp*`), resolving
///    product/vendor metadata from `/sys/class/usbmisc/lp*/device/` or `/sys/class/usb/lp*/device/`.
/// 2. Direct Linux `sysfs` enumeration (`/sys/bus/usb/devices/*`) for Brother Industries
///    (`idVendor == 04f9`) devices, resolving their exact `/dev/bus/usb/<BBB>/<DDD>`
///    `usbfs` node and parsing the raw USB configuration descriptor (`descriptors`) to
///    extract the exact Bulk OUT and Bulk IN endpoint addresses (e.g. `0x02` OUT / `0x81` IN
///    on AltSetting 0, or `0x01` OUT / `0x82` IN on AltSetting 1).
/// 3. `lsusb` fallback matching Brother Industries (`04f9:xxxx`) USB devices and mapping
///    `Bus <BBB> Device <DDD>` to `/dev/bus/usb/<BBB>/<DDD>`.
class LinuxUsbDiscoveryService implements PrinterDiscoveryService {
  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 2),
  }) async* {
    final seenPaths = <String>{};

    // 1. Scan /dev/usb/lp* character device nodes (when bound to kernel usblp)
    for (final dirPath in <String>['/dev/usb', '/dev']) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list()) {
          final name = entity.uri.pathSegments
              .lastWhere((s) => s.isNotEmpty, orElse: () => '');
          final isLp = (dirPath == '/dev/usb' && name.startsWith('lp')) ||
              (dirPath == '/dev' && name.startsWith('usblp'));
          if (!isLp) continue;

          final devPath = entity.path;
          if (!seenPaths.add(devPath)) continue;

          final sysInfo = await _readSysfsLpMetadata(name);
          final modelName = sysInfo['product'] ?? 'USB Printer ($name)';
          yield DiscoveredPrinter(
            modelName: modelName,
            identifier: devPath,
            portType: PrinterPortType.usb,
            metadata: <String, dynamic>{
              'devicePath': devPath,
              'mode': 'usblp',
              ...sysInfo,
            },
          );
        }
      } catch (_) {
        // Ignore directory permission errors.
      }
    }

    // 2. Scan /sys/bus/usb/devices/* for Brother USB devices (idVendor == 04f9)
    //    and resolve their exact /dev/bus/usb/BBB/DDD device node & Bulk endpoints
    final sysUsbDir = Directory('/sys/bus/usb/devices');
    if (await sysUsbDir.exists()) {
      try {
        await for (final entity in sysUsbDir.list()) {
          final vidFile = File('${entity.path}/idVendor');
          if (!await vidFile.exists()) continue;
          final vid = (await vidFile.readAsString()).trim().toLowerCase();
          if (vid != '04f9') continue;

          final pid = await _readSysfsField('${entity.path}/idProduct') ?? '';
          final busStr = await _readSysfsField('${entity.path}/busnum');
          final devStr = await _readSysfsField('${entity.path}/devnum');
          if (busStr == null || devStr == null) continue;

          final busNum = int.tryParse(busStr);
          final devNum = int.tryParse(devStr);
          if (busNum == null || devNum == null) continue;

          final busPadded = busNum.toString().padLeft(3, '0');
          final devPadded = devNum.toString().padLeft(3, '0');
          final usbfsPath = '/dev/bus/usb/$busPadded/$devPadded';
          if (!seenPaths.add(usbfsPath)) continue;

          final product = await _readSysfsField('${entity.path}/product') ??
              'Brother USB ($vid:$pid)';
          final serial = await _readSysfsField('${entity.path}/serial') ?? '';
          final epMeta =
              await _parseUsbDescriptors('${entity.path}/descriptors');

          yield DiscoveredPrinter(
            modelName: product,
            identifier: usbfsPath,
            portType: PrinterPortType.usb,
            metadata: <String, dynamic>{
              'devicePath': usbfsPath,
              'mode': 'usbfs',
              'vendorId': '0x$vid',
              'productId': '0x$pid',
              'bus': busPadded,
              'device': devPadded,
              'serial': serial,
              'sysfsPath': entity.path,
              ...epMeta,
            },
          );
        }
      } catch (_) {
        // Ignore sysfs read errors.
      }
    }

    // 3. Fallback to lsusb if neither /dev/usb/lp* nor /sys/bus/usb/devices yielded a device
    if (seenPaths.isEmpty) {
      try {
        final result = await Process.run('lsusb', const <String>[]);
        if (result.exitCode == 0) {
          final lines = const LineSplitter().convert(result.stdout.toString());
          // Example: Bus 001 Device 009: ID 04f9:20a8 Brother Industries, Ltd QL-1110NWB Label Printer
          final regex = RegExp(
            r'Bus\s+(\d+)\s+Device\s+(\d+):\s+ID\s+([0-9a-fA-F]{4}):([0-9a-fA-F]{4})\s+(.+)$',
          );
          for (final line in lines) {
            final match = regex.firstMatch(line.trim());
            if (match != null) {
              final bus = match.group(1)!.padLeft(3, '0');
              final dev = match.group(2)!.padLeft(3, '0');
              final vid = match.group(3)!.toLowerCase();
              final pid = match.group(4)!.toLowerCase();
              final desc = match.group(5)!.trim();
              if (vid == '04f9') {
                final cleanName = desc
                    .replaceFirst(
                      RegExp(
                        r'^Brother Industries,\s*Ltd\.?\s*',
                        caseSensitive: false,
                      ),
                      '',
                    )
                    .trim();
                final devNode = '/dev/bus/usb/$bus/$dev';
                if (!seenPaths.add(devNode)) continue;
                yield DiscoveredPrinter(
                  modelName:
                      cleanName.isEmpty ? 'Brother USB ($vid:$pid)' : cleanName,
                  identifier: devNode,
                  portType: PrinterPortType.usb,
                  metadata: <String, dynamic>{
                    'devicePath': devNode,
                    'mode': 'usbfs',
                    'vendorId': '0x$vid',
                    'productId': '0x$pid',
                    'bus': bus,
                    'device': dev,
                    'lsusbDescription': desc,
                  },
                );
              }
            }
          }
        }
      } catch (_) {
        // Ignore if lsusb is not installed.
      }
    }
  }

  static Future<String?> _readSysfsField(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) {
        final val = (await f.readAsString()).trim();
        if (val.isNotEmpty) return val;
      }
    } catch (_) {}
    return null;
  }

  /// Parses the binary USB descriptors file (`/sys/bus/usb/devices/<id>/descriptors`)
  /// to locate Interface 0's bidirectional printer alternate setting (`bInterfaceClass == 0x07`,
  /// `bInterfaceProtocol == 0x02` preferred, or `0x04` fallback) and its Bulk OUT / IN endpoints.
  static Future<Map<String, dynamic>> _parseUsbDescriptors(String path) async {
    final result = <String, dynamic>{
      'interfaceNumber': 0,
      'altSetting': 0,
      'epOut': 0x02,
      'epIn': 0x81,
    };
    try {
      final f = File(path);
      if (!await f.exists()) return result;
      final data = await f.readAsBytes();

      int curIfNum = -1;
      int curAlt = 0;
      int curClass = 0;
      int curProto = 0;
      int? bestAlt;
      int? bestEpOut;
      int? bestEpIn;
      int bestPriority =
          -1; // 2 = proto 0x02 (raw bidirectional), 1 = proto 0x04

      int curEpOut = -1;
      int curEpIn = -1;

      void commitAlt() {
        if (curIfNum == 0 && curClass == 0x07 && curEpOut > 0 && curEpIn > 0) {
          final priority = (curProto == 0x02) ? 2 : 1;
          if (priority > bestPriority) {
            bestPriority = priority;
            bestAlt = curAlt;
            bestEpOut = curEpOut;
            bestEpIn = curEpIn;
          }
        }
      }

      int i = 0;
      while (i + 1 < data.length) {
        final length = data[i];
        if (length <= 0 || i + length > data.length) break;
        final dtype = data[i + 1];
        if (dtype == 4 && length >= 9) {
          // USB_DT_INTERFACE
          commitAlt();
          curIfNum = data[i + 2];
          curAlt = data[i + 3];
          curClass = data[i + 5];
          curProto = data[i + 7];
          curEpOut = -1;
          curEpIn = -1;
        } else if (dtype == 5 && length >= 7) {
          // USB_DT_ENDPOINT
          final epAddr = data[i + 2];
          final bmAttr = data[i + 3];
          final isBulk = (bmAttr & 0x03) == 0x02;
          if (isBulk) {
            if ((epAddr & 0x80) == 0) {
              curEpOut = epAddr;
            } else {
              curEpIn = epAddr;
            }
          }
        }
        i += length;
      }
      commitAlt();

      if (bestAlt != null && bestEpOut != null && bestEpIn != null) {
        result['altSetting'] = bestAlt;
        result['epOut'] = bestEpOut;
        result['epIn'] = bestEpIn;
      }
    } catch (_) {}
    return result;
  }

  static Future<Map<String, String>> _readSysfsLpMetadata(String lpName) async {
    final info = <String, String>{};
    for (final base in <String>[
      '/sys/class/usbmisc/$lpName/device',
      '/sys/class/usb/$lpName/device',
    ]) {
      final dir = Directory(base);
      if (!await dir.exists()) continue;

      // USB interface sysfs directory points to parent USB device (../)
      for (final prefix in <String>[base, '$base/..']) {
        for (final field in <String>[
          'product',
          'manufacturer',
          'idVendor',
          'idProduct',
          'serial',
        ]) {
          if (info.containsKey(field)) continue;
          final f = File('$prefix/$field');
          try {
            if (await f.exists()) {
              final val = (await f.readAsString()).trim();
              if (val.isNotEmpty) {
                info[field] = val;
              }
            }
          } catch (_) {}
        }
      }
    }
    return info;
  }
}

/// Linux `sockaddr_rc` structure (`<bluetooth/rfcomm.h>`, 10 bytes):
/// ```c
/// struct sockaddr_rc {
///     sa_family_t rc_family; // uint16_t (AF_BLUETOOTH = 31)
///     bdaddr_t    rc_bdaddr; // uint8_t[6] (reversed MAC bytes)
///     uint8_t     rc_channel;// uint8_t (RFCOMM channel, typically 1)
/// };
/// ```
final class _SockAddrRc extends ffi.Struct {
  @ffi.Uint16()
  external int rcFamily;

  @ffi.Uint8()
  external int b0;
  @ffi.Uint8()
  external int b1;
  @ffi.Uint8()
  external int b2;
  @ffi.Uint8()
  external int b3;
  @ffi.Uint8()
  external int b4;
  @ffi.Uint8()
  external int b5;

  @ffi.Uint8()
  external int rcChannel;

  @ffi.Uint8()
  external int pad;
}

/// Linux `struct pollfd` (`<poll.h>`, 8 bytes).
final class _PollFd extends ffi.Struct {
  @ffi.Int32()
  external int fd;

  @ffi.Int16()
  external int events;

  @ffi.Int16()
  external int revents;
}

/// Linux `struct usbdevfs_bulktransfer` (`<linux/usbdevice_fs.h>`, 24 bytes on x86_64).
final class _UsbDevFsBulkTransfer extends ffi.Struct {
  @ffi.Uint32()
  external int ep;

  @ffi.Uint32()
  external int len;

  @ffi.Uint32()
  external int timeout;

  @ffi.Uint32()
  external int pad;

  external ffi.Pointer<ffi.Uint8> data;
}

/// Linux `struct usbdevfs_setinterface` (`<linux/usbdevice_fs.h>`, 8 bytes).
final class _UsbDevFsSetInterface extends ffi.Struct {
  @ffi.Uint32()
  external int interfaceNum;

  @ffi.Uint32()
  external int altsetting;
}

/// Linux `struct usbdevfs_ioctl` (`<linux/usbdevice_fs.h>`, 16 bytes on x86_64).
final class _UsbDevFsIoctl extends ffi.Struct {
  @ffi.Int32()
  external int ifno;

  @ffi.Int32()
  external int ioctlCode;

  external ffi.Pointer<ffi.Void> data;
}

typedef _SocketC = ffi.Int32 Function(
    ffi.Int32 domain, ffi.Int32 type, ffi.Int32 protocol);
typedef _SocketDart = int Function(int domain, int type, int protocol);

typedef _ConnectC = ffi.Int32 Function(
    ffi.Int32 fd, ffi.Pointer<_SockAddrRc> addr, ffi.Uint32 len);
typedef _ConnectDart = int Function(
    int fd, ffi.Pointer<_SockAddrRc> addr, int len);

typedef _OpenC = ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8> pathname, ffi.Int32 flags);
typedef _OpenDart = int Function(ffi.Pointer<ffi.Uint8> pathname, int flags);

typedef _IoctlC = ffi.Int32 Function(
    ffi.Int32 fd, ffi.Uint64 request, ffi.Pointer<ffi.Void> arg);
typedef _IoctlDart = int Function(
    int fd, int request, ffi.Pointer<ffi.Void> arg);

typedef _PollC = ffi.Int32 Function(
    ffi.Pointer<_PollFd> fds, ffi.Uint64 nfds, ffi.Int32 timeout);
typedef _PollDart = int Function(
    ffi.Pointer<_PollFd> fds, int nfds, int timeout);

typedef _GetSockOptC = ffi.Int32 Function(
    ffi.Int32 fd,
    ffi.Int32 level,
    ffi.Int32 optname,
    ffi.Pointer<ffi.Int32> optval,
    ffi.Pointer<ffi.Uint32> optlen);
typedef _GetSockOptDart = int Function(int fd, int level, int optname,
    ffi.Pointer<ffi.Int32> optval, ffi.Pointer<ffi.Uint32> optlen);

typedef _WriteC = ffi.IntPtr Function(
    ffi.Int32 fd, ffi.Pointer<ffi.Uint8> buf, ffi.IntPtr count);
typedef _WriteDart = int Function(
    int fd, ffi.Pointer<ffi.Uint8> buf, int count);

typedef _ReadC = ffi.IntPtr Function(
    ffi.Int32 fd, ffi.Pointer<ffi.Uint8> buf, ffi.IntPtr count);
typedef _ReadDart = int Function(int fd, ffi.Pointer<ffi.Uint8> buf, int count);

typedef _FcntlC = ffi.Int32 Function(
    ffi.Int32 fd, ffi.Int32 cmd, ffi.Int32 arg);
typedef _FcntlDart = int Function(int fd, int cmd, int arg);

typedef _CloseC = ffi.Int32 Function(ffi.Int32 fd);
typedef _CloseDart = int Function(int fd);

typedef _ErrnoLocationC = ffi.Pointer<ffi.Int32> Function();
typedef _ErrnoLocationDart = ffi.Pointer<ffi.Int32> Function();

typedef _StrerrorC = ffi.Pointer<ffi.Char> Function(ffi.Int32 errnum);
typedef _StrerrorDart = ffi.Pointer<ffi.Char> Function(int errnum);

typedef _MallocC = ffi.Pointer<ffi.Void> Function(ffi.IntPtr size);
typedef _MallocDart = ffi.Pointer<ffi.Void> Function(int size);

typedef _FreeC = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

/// Linux RFCOMM Serial Stream Delegate via Direct Linux `AF_BLUETOOTH` (`BTPROTO_RFCOMM`)
/// Kernel Socket (`libc.so.6` `socket` / `connect` / `read` / `write`).
///
/// Connects directly to the Bluetooth MAC address and RFCOMM channel from Dart
/// without `/dev/rfcomm0` permissions and without spawning external Python/Conda interpreters.
class LinuxRfcommEndpointDelegate implements StreamEndpointDelegate {
  static const int _afBluetooth = 31;
  static const int _sockStream = 1;
  static const int _btprotoRfcomm = 3;
  static const int _fGetFl = 3;
  static const int _fSetFl = 4;
  static const int _oNonblock = 0x800; // 2048 on Linux x86_64
  static const int _eIntr =
      4; // EINTR (Interrupted system call by Dart profiler signal)
  static const int _eAgain = 11; // EAGAIN / EWOULDBLOCK
  static const int _eInProgress = 115; // EINPROGRESS
  static const int _eAlready = 114; // EALREADY
  static const int _solSocket = 1; // SOL_SOCKET
  static const int _soError = 4; // SO_ERROR
  static const int _pollOut = 0x0004; // POLLOUT
  static const int _pollErr = 0x0008; // POLLERR
  static const int _pollHup = 0x0010; // POLLHUP

  final String macAddress;
  final int? channel;
  int _activeChannel = 1;

  int get activeChannel => _activeChannel;

  static final ffi.DynamicLibrary _libc = ffi.DynamicLibrary.process();
  static final _SocketDart _socket =
      _libc.lookupFunction<_SocketC, _SocketDart>('socket');
  static final _ConnectDart _connect =
      _libc.lookupFunction<_ConnectC, _ConnectDart>('connect');
  static final _PollDart _poll =
      _libc.lookupFunction<_PollC, _PollDart>('poll');
  static final _GetSockOptDart _getsockopt =
      _libc.lookupFunction<_GetSockOptC, _GetSockOptDart>('getsockopt');
  static final _WriteDart _write =
      _libc.lookupFunction<_WriteC, _WriteDart>('write');
  static final _ReadDart _read =
      _libc.lookupFunction<_ReadC, _ReadDart>('read');
  static final _FcntlDart _fcntl =
      _libc.lookupFunction<_FcntlC, _FcntlDart>('fcntl');
  static final _CloseDart _close =
      _libc.lookupFunction<_CloseC, _CloseDart>('close');
  static final _ErrnoLocationDart _errnoLocation = _libc
      .lookupFunction<_ErrnoLocationC, _ErrnoLocationDart>('__errno_location');
  static final _StrerrorDart _strerror =
      _libc.lookupFunction<_StrerrorC, _StrerrorDart>('strerror');
  static final _MallocDart _malloc =
      _libc.lookupFunction<_MallocC, _MallocDart>('malloc');
  static final _FreeDart _free =
      _libc.lookupFunction<_FreeC, _FreeDart>('free');

  int _fd = -1;
  Timer? _pollTimer;
  final StreamController<Uint8List> _inputController =
      StreamController<Uint8List>.broadcast();
  bool _isOpen = false;

  LinuxRfcommEndpointDelegate({
    required this.macAddress,
    this.channel,
  });

  static int get _errno => _errnoLocation().value;

  static String _errnoMessage(int err) {
    final ptr = _strerror(err).cast<ffi.Uint8>();
    if (ptr == ffi.nullptr) return 'errno $err';
    final bytes = <int>[];
    for (int i = 0; i < 256; i++) {
      final b = (ptr + i).value;
      if (b == 0) break;
      bytes.add(b);
    }
    return '${utf8.decode(bytes, allowMalformed: true)} (errno = $err)';
  }

  /// Parses `"58:93:D8:BD:69:95"` into the 6-byte little-endian `bdaddr_t`
  /// expected by Linux BlueZ (`[0x95, 0x69, 0xBD, 0xD8, 0x93, 0x58]`).
  static List<int> _parseBdAddrLittleEndian(String mac) {
    final parts = mac.split(':');
    if (parts.length != 6) {
      throw ArgumentError.value(mac, 'mac', 'Invalid Bluetooth MAC address');
    }
    return parts.reversed
        .map((String hex) => int.parse(hex, radix: 16))
        .toList();
  }

  /// Discovers the SPP (`0x1101` / `"Serial Port"`) RFCOMM channel advertised
  /// by [mac] via `sdptool browse <mac>`.
  ///
  /// For example, `QL-1110NWB` advertises SPP on RFCOMM Channel 1, whereas
  /// `PT-P910BT` advertises `"SPP SERVER"` (`0x1101`) on RFCOMM Channel 2.
  static Future<List<int>> _resolveCandidateChannels(
    String mac, {
    int? explicitChannel,
  }) async {
    if (explicitChannel != null) {
      return <int>[explicitChannel];
    }
    final candidates = <int>[];
    try {
      final res = await Process.run('sdptool', <String>['browse', mac])
          .timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        final out = res.stdout.toString();
        final blocks = out.split(RegExp(r'\n\s*\n'));
        final channelRegex = RegExp(r'Channel:\s*(\d+)');
        for (final block in blocks) {
          if (block.contains('0x1101') ||
              block.contains('Serial Port') ||
              block.contains('SPP')) {
            final m = channelRegex.firstMatch(block);
            if (m != null) {
              final ch = int.tryParse(m.group(1)!);
              if (ch != null && ch >= 1 && ch <= 30 && !candidates.contains(ch)) {
                candidates.add(ch);
              }
            }
          }
        }
        if (candidates.isEmpty) {
          for (final m in channelRegex.allMatches(out)) {
            final ch = int.tryParse(m.group(1)!);
            if (ch != null && ch >= 1 && ch <= 30 && !candidates.contains(ch)) {
              candidates.add(ch);
            }
          }
        }
      }
    } catch (_) {
      // Ignore if sdptool is not installed or times out; fall back to channels 1, 2, 3.
    }
    for (final fallback in const <int>[1, 2, 3]) {
      if (!candidates.contains(fallback)) {
        candidates.add(fallback);
      }
    }
    return candidates;
  }

  Future<int> _connectChannel(
    List<int> bd,
    int targetChannel, {
    required Duration timeout,
  }) async {
    final fd = _socket(_afBluetooth, _sockStream, _btprotoRfcomm);
    if (fd < 0) {
      final err = _errno;
      throw StateError(
        'Failed to create AF_BLUETOOTH RFCOMM socket: ${_errnoMessage(err)}',
      );
    }

    // Put socket into non-blocking mode BEFORE connect() so Dart VM SIGPROF
    // profiler signals never interrupt a blocking connect() with EINTR (errno = 4)
    // and the Flutter UI never freezes while the Bluetooth radio negotiates RFCOMM.
    final flags = _fcntl(fd, _fGetFl, 0);
    if (flags >= 0) {
      _fcntl(fd, _fSetFl, flags | _oNonblock);
    }

    final addrPtr = _malloc(10).cast<_SockAddrRc>();
    final pollPtr = _malloc(8).cast<_PollFd>();
    final errValPtr = _malloc(4).cast<ffi.Int32>();
    final errLenPtr = _malloc(4).cast<ffi.Uint32>();
    try {
      addrPtr.ref
        ..rcFamily = _afBluetooth
        ..b0 = bd[0]
        ..b1 = bd[1]
        ..b2 = bd[2]
        ..b3 = bd[3]
        ..b4 = bd[4]
        ..b5 = bd[5]
        ..rcChannel = targetChannel
        ..pad = 0;

      int res;
      do {
        res = _connect(fd, addrPtr, 10);
      } while (res < 0 && _errno == _eIntr);

      if (res < 0) {
        final err = _errno;
        if (err != _eInProgress && err != _eAlready && err != _eAgain) {
          _close(fd);
          throw StateError(
            'Failed to initiate RFCOMM connect to $macAddress (channel $targetChannel): '
            '${_errnoMessage(err)}',
          );
        }

        final deadline = DateTime.now().add(timeout);
        bool connected = false;
        while (DateTime.now().isBefore(deadline)) {
          pollPtr.ref
            ..fd = fd
            ..events = _pollOut
            ..revents = 0;

          final pollRes = _poll(pollPtr, 1, 50);
          if (pollRes < 0) {
            final pErr = _errno;
            if (pErr == _eIntr) continue;
            _close(fd);
            throw StateError(
              'RFCOMM poll failed for $macAddress (channel $targetChannel): ${_errnoMessage(pErr)}',
            );
          }

          if (pollRes > 0) {
            errValPtr.value = 0;
            errLenPtr.value = 4;
            _getsockopt(fd, _solSocket, _soError, errValPtr, errLenPtr);
            final soErr = errValPtr.value;
            if (soErr == 0 &&
                (pollPtr.ref.revents & (_pollErr | _pollHup)) == 0) {
              connected = true;
              break;
            }
            if (soErr != 0 &&
                soErr != _eInProgress &&
                soErr != _eAlready &&
                soErr != _eAgain) {
              _close(fd);
              throw StateError(
                'Failed to connect RFCOMM socket to $macAddress (channel $targetChannel): '
                '${_errnoMessage(soErr)}',
              );
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        if (!connected) {
          _close(fd);
          throw TimeoutException(
            'Timed out connecting Bluetooth RFCOMM socket to $macAddress (channel $targetChannel)',
          );
        }
      }
      return fd;
    } finally {
      _free(addrPtr.cast<ffi.Void>());
      _free(pollPtr.cast<ffi.Void>());
      _free(errValPtr.cast<ffi.Void>());
      _free(errLenPtr.cast<ffi.Void>());
    }
  }

  @override
  bool get isOpen => _isOpen && _fd >= 0;

  @override
  Future<void> open() async {
    final bd = _parseBdAddrLittleEndian(macAddress);
    final candidates = await _resolveCandidateChannels(
      macAddress,
      explicitChannel: channel,
    );

    Object? lastError;
    int connectedFd = -1;
    for (int i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      // Give the primary SDP-resolved channel up to 10s, and fallback channels 4s each.
      final perChannelTimeout =
          i == 0 ? const Duration(seconds: 10) : const Duration(seconds: 4);
      try {
        connectedFd = await _connectChannel(
          bd,
          candidate,
          timeout: perChannelTimeout,
        );
        _activeChannel = candidate;
        break;
      } catch (e) {
        lastError = e;
      }
    }

    if (connectedFd < 0) {
      if (lastError is Exception) throw lastError;
      if (lastError is Error) throw lastError;
      throw StateError(
        'Failed to connect Bluetooth RFCOMM socket to $macAddress on channels $candidates',
      );
    }

    _fd = connectedFd;
    _isOpen = true;

    _pollTimer = Timer.periodic(const Duration(milliseconds: 15), (_) {
      if (!isOpen) return;
      final bufPtr = _malloc(512).cast<ffi.Uint8>();
      try {
        while (isOpen) {
          final n = _read(_fd, bufPtr, 512);
          if (n > 0) {
            final copy = Uint8List(n);
            for (int i = 0; i < n; i++) {
              copy[i] = (bufPtr + i).value;
            }
            _inputController.add(copy);
          } else {
            break;
          }
        }
      } finally {
        _free(bufPtr.cast<ffi.Void>());
      }
    });
  }

  @override
  Future<void> writeBytes(Uint8List bytes) async {
    if (!isOpen) {
      throw StateError('Bluetooth RFCOMM socket to $macAddress is not open');
    }
    if (bytes.isEmpty) return;

    final bufPtr = _malloc(bytes.length).cast<ffi.Uint8>();
    try {
      for (int i = 0; i < bytes.length; i++) {
        (bufPtr + i).value = bytes[i];
      }
      int written = 0;
      while (written < bytes.length) {
        final n = _write(_fd, bufPtr + written, bytes.length - written);
        if (n > 0) {
          written += n;
        } else {
          final err = _errno;
          if (err == _eIntr) {
            continue;
          }
          if (err == _eAgain) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            continue;
          }
          throw StateError(
            'RFCOMM write failed to $macAddress: ${_errnoMessage(err)}',
          );
        }
      }
    } finally {
      _free(bufPtr.cast<ffi.Void>());
    }
  }

  @override
  Stream<Uint8List> get inputStream => _inputController.stream;

  @override
  Future<void> close() async {
    _isOpen = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_fd >= 0) {
      _close(_fd);
      _fd = -1;
    }
  }
}

/// Linux USB Printer Device Delegate supporting both:
/// 1. Direct Linux `usbfs` nodes (`/dev/bus/usb/<BBB>/<DDD>`) via `USBDEVFS_*` ioctls
///    (`USBDEVFS_DISCONNECT`, `USBDEVFS_CLAIMINTERFACE`, `USBDEVFS_SETINTERFACE`, `USBDEVFS_BULK`),
///    matching `com.brother.ptouch.sdk.connection.UsbConnection` without requiring `/dev/usb/lp0`.
/// 2. Legacy Linux `usblp` character devices (`/dev/usb/lp*`) via `read` / `write`.
/// Note: If permissions denind on 001/009 execute:
/// - sudo systemctl stop ipp-usb
/// - sudo chmod a+rw /dev/bus/usb/001/009

class LinuxUsbDeviceDelegate implements UsbBulkDeviceDelegate {
  static const int _oRdwr = 0x0002; // O_RDWR
  static const int _oNonblock = 0x0800; // O_NONBLOCK
  static const int _eIntr = 4; // EINTR
  static const int _eAgain = 11; // EAGAIN / EWOULDBLOCK
  static const int _eAcces = 13; // EACCES (Permission denied)
  static const int _eBusy = 16; // EBUSY (Device or resource busy)
  static const int _eTimedOut = 110; // ETIMEDOUT

  // Linux x86_64 <linux/usbdevice_fs.h> ioctl numbers:
  static const int _usbdevfsBulk = 0xC0185502;
  static const int _usbdevfsSetInterface = 0x80085504;
  static const int _usbdevfsClaimInterface = 0x8004550F;
  static const int _usbdevfsReleaseInterface = 0x80045510;
  static const int _usbdevfsIoctl = 0xC0105512;
  static const int _usbdevfsDisconnect = 0x00005516;

  final String devicePath;
  final int interfaceNumber;
  final int altSetting;
  final int endpointOut;
  final int endpointIn;

  static final ffi.DynamicLibrary _libc = ffi.DynamicLibrary.process();
  static final _OpenDart _open =
      _libc.lookupFunction<_OpenC, _OpenDart>('open');
  static final _IoctlDart _ioctl =
      _libc.lookupFunction<_IoctlC, _IoctlDart>('ioctl');
  static final _WriteDart _write =
      _libc.lookupFunction<_WriteC, _WriteDart>('write');
  static final _ReadDart _read =
      _libc.lookupFunction<_ReadC, _ReadDart>('read');
  static final _CloseDart _close =
      _libc.lookupFunction<_CloseC, _CloseDart>('close');
  static final _ErrnoLocationDart _errnoLocation = _libc
      .lookupFunction<_ErrnoLocationC, _ErrnoLocationDart>('__errno_location');
  static final _MallocDart _malloc =
      _libc.lookupFunction<_MallocC, _MallocDart>('malloc');
  static final _FreeDart _free =
      _libc.lookupFunction<_FreeC, _FreeDart>('free');

  int _fd = -1;
  bool _isOpen = false;
  bool _claimedInterface = false;

  bool get _isUsbfs => devicePath.startsWith('/dev/bus/usb/');

  LinuxUsbDeviceDelegate({
    required this.devicePath,
    this.interfaceNumber = 0,
    this.altSetting = 0,
    this.endpointOut = 0x02,
    this.endpointIn = 0x81,
  });

  factory LinuxUsbDeviceDelegate.fromDiscovered(DiscoveredPrinter printer) {
    final meta = printer.metadata;
    return LinuxUsbDeviceDelegate(
      devicePath: printer.identifier,
      interfaceNumber: (meta['interfaceNumber'] as int?) ?? 0,
      altSetting: (meta['altSetting'] as int?) ?? 0,
      endpointOut: (meta['epOut'] as int?) ?? 0x02,
      endpointIn: (meta['epIn'] as int?) ?? 0x81,
    );
  }

  static int get _errno => _errnoLocation().value;

  static String _errnoMessage(int err) =>
      LinuxRfcommEndpointDelegate._errnoMessage(err);

  @override
  bool get isOpen => _isOpen && _fd >= 0;

  @override
  Future<void> open() async {
    final pathBytes = utf8.encode(devicePath);
    final pathPtr = _malloc(pathBytes.length + 1).cast<ffi.Uint8>();
    try {
      for (int i = 0; i < pathBytes.length; i++) {
        (pathPtr + i).value = pathBytes[i];
      }
      (pathPtr + pathBytes.length).value = 0;

      final flags = _isUsbfs ? _oRdwr : (_oRdwr | _oNonblock);
      int fd;
      do {
        fd = _open(pathPtr, flags);
      } while (fd < 0 && _errno == _eIntr);

      if (fd < 0) {
        final err = _errno;
        if (err == _eAcces) {
          throw StateError(
            'Permission denied opening $devicePath (${_errnoMessage(err)}). '
            'Grant write access with: sudo chmod a+rw $devicePath '
            '(or add your user to the "lp" group: sudo usermod -aG lp \$USER).',
          );
        }
        throw StateError(
          'Failed to open USB printer device $devicePath: ${_errnoMessage(err)}',
        );
      }

      if (_isUsbfs) {
        final ifPtr = _malloc(4).cast<ffi.Int32>();
        final cmdPtr = _malloc(16).cast<_UsbDevFsIoctl>();
        final setIfPtr = _malloc(8).cast<_UsbDevFsSetInterface>();
        try {
          // 1. Detach any kernel driver (e.g. usblp) currently bound to Interface 0
          cmdPtr.ref
            ..ifno = interfaceNumber
            ..ioctlCode = _usbdevfsDisconnect
            ..data = ffi.nullptr;
          _ioctl(fd, _usbdevfsIoctl, cmdPtr.cast<ffi.Void>());

          // 2. Claim Interface 0
          ifPtr.value = interfaceNumber;
          final claimRes =
              _ioctl(fd, _usbdevfsClaimInterface, ifPtr.cast<ffi.Void>());
          if (claimRes < 0) {
            final err = _errno;
            _close(fd);
            if (err == _eBusy) {
              throw StateError(
                'USB Interface $interfaceNumber on $devicePath is currently claimed by another process '
                '(likely "ipp-usb"). Release it with: sudo systemctl stop ipp-usb',
              );
            }
            throw StateError(
              'Failed to claim USB interface $interfaceNumber on $devicePath: ${_errnoMessage(err)}',
            );
          }
          _claimedInterface = true;

          // 3. Select the bidirectional raw printer alternate setting (AltSetting 0 -> Protocol 0x02)
          setIfPtr.ref
            ..interfaceNum = interfaceNumber
            ..altsetting = altSetting;
          _ioctl(fd, _usbdevfsSetInterface, setIfPtr.cast<ffi.Void>());
        } finally {
          _free(ifPtr.cast<ffi.Void>());
          _free(cmdPtr.cast<ffi.Void>());
          _free(setIfPtr.cast<ffi.Void>());
        }
      }

      _fd = fd;
      _isOpen = true;
    } finally {
      _free(pathPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<void> bulkTransferOut(
    Uint8List data, {
    Duration timeout = UsbBulkDeviceDelegate.defaultWriteTimeout,
  }) async {
    if (!isOpen) {
      throw StateError('USB printer device $devicePath is not open');
    }
    if (data.isEmpty) return;

    final bufPtr = _malloc(data.length).cast<ffi.Uint8>();
    try {
      for (int i = 0; i < data.length; i++) {
        (bufPtr + i).value = data[i];
      }

      if (_isUsbfs) {
        final bulkPtr = _malloc(24).cast<_UsbDevFsBulkTransfer>();
        try {
          bulkPtr.ref
            ..ep = endpointOut
            ..len = data.length
            ..timeout = timeout.inMilliseconds
            ..pad = 0
            ..data = bufPtr;

          int res;
          do {
            res = _ioctl(_fd, _usbdevfsBulk, bulkPtr.cast<ffi.Void>());
          } while (res < 0 && _errno == _eIntr);

          if (res < 0) {
            final err = _errno;
            throw StateError(
              'USB bulk write (EP 0x${endpointOut.toRadixString(16)}) failed on $devicePath: '
              '${_errnoMessage(err)}',
            );
          }
        } finally {
          _free(bulkPtr.cast<ffi.Void>());
        }
        return;
      }

      // Character device (/dev/usb/lp*) write loop
      final deadline = DateTime.now().add(timeout);
      int written = 0;
      while (written < data.length) {
        final n = _write(_fd, bufPtr + written, data.length - written);
        if (n > 0) {
          written += n;
        } else {
          final err = _errno;
          if (err == _eIntr) continue;
          if (err == _eAgain) {
            if (DateTime.now().isAfter(deadline)) {
              throw TimeoutException(
                'Timed out writing to USB printer $devicePath',
                timeout,
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
            continue;
          }
          throw StateError(
            'USB write failed to $devicePath: ${_errnoMessage(err)}',
          );
        }
      }
    } finally {
      _free(bufPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<Uint8List> bulkTransferIn(
    int maxLength, {
    Duration timeout = UsbBulkDeviceDelegate.defaultReadTimeout,
  }) async {
    if (!isOpen) {
      throw StateError('USB printer device $devicePath is not open');
    }
    if (maxLength <= 0) return Uint8List(0);

    final bufPtr = _malloc(maxLength).cast<ffi.Uint8>();
    try {
      if (_isUsbfs) {
        final bulkPtr = _malloc(24).cast<_UsbDevFsBulkTransfer>();
        try {
          final sliceTimeoutMs = timeout.inMilliseconds.clamp(50, 1000);
          bulkPtr.ref
            ..ep = endpointIn
            ..len = maxLength
            ..timeout = sliceTimeoutMs
            ..pad = 0
            ..data = bufPtr;

          int n;
          do {
            n = _ioctl(_fd, _usbdevfsBulk, bulkPtr.cast<ffi.Void>());
          } while (n < 0 && _errno == _eIntr);

          if (n > 0) {
            final copy = Uint8List(n);
            for (int i = 0; i < n; i++) {
              copy[i] = (bufPtr + i).value;
            }
            return copy;
          }
          if (n < 0) {
            final err = _errno;
            if (err != _eTimedOut && err != _eAgain) {
              throw StateError(
                'USB bulk read (EP 0x${endpointIn.toRadixString(16)}) failed from $devicePath: '
                '${_errnoMessage(err)}',
              );
            }
          }
          return Uint8List(0);
        } finally {
          _free(bulkPtr.cast<ffi.Void>());
        }
      }

      // Character device (/dev/usb/lp*) read
      final n = _read(_fd, bufPtr, maxLength);
      if (n > 0) {
        final copy = Uint8List(n);
        for (int i = 0; i < n; i++) {
          copy[i] = (bufPtr + i).value;
        }
        return copy;
      }
      if (n < 0) {
        final err = _errno;
        if (err != _eIntr && err != _eAgain) {
          throw StateError(
            'USB bulk read failed from $devicePath: ${_errnoMessage(err)}',
          );
        }
      }
      return Uint8List(0);
    } finally {
      _free(bufPtr.cast<ffi.Void>());
    }
  }

  @override
  Future<void> close() async {
    _isOpen = false;
    if (_fd >= 0) {
      if (_isUsbfs && _claimedInterface) {
        final ifPtr = _malloc(4).cast<ffi.Int32>();
        try {
          ifPtr.value = interfaceNumber;
          _ioctl(_fd, _usbdevfsReleaseInterface, ifPtr.cast<ffi.Void>());
        } finally {
          _free(ifPtr.cast<ffi.Void>());
        }
        _claimedInterface = false;
      }
      _close(_fd);
      _fd = -1;
    }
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
      PrinterPortType.ble,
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
  const BluetoothPrinterPage({super.key});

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
    PaperDatabase.ql62mmRedBlackContinuous, // W62RB (62mm Red/Black / 696 dots @ 300 DPI)
    PaperDatabase.ql700W62Continuous, // W62 (62mm Mono / 696 dots @ 300 DPI)
  ];

  static const List<PaperProfile> _pt36PaperOptions = <PaperProfile>[
    PaperDatabase.pt36W36mmTape, // PT.W36 (36mm TZe tape / 454 dots @ 360 DPI)
    PaperDatabase.pt36W24mmTape, // PT.W24 (24mm TZe tape / 320 dots @ 360 DPI)
    PaperDatabase.pt36W18mmTape, // PT.W18 (18mm TZe tape / 234 dots @ 360 DPI)
  ];

  static const List<PaperProfile> _pj773PaperOptions = <PaperProfile>[
    PaperDatabase.pjA4Sheet, // PaperSize.A4 (210x297mm / 2480x3508 dots @ 300 DPI)
    PaperDatabase.pjLetterSheet, // PaperSize.LETTER (216x279mm / 2464x3200 dots @ 300 DPI)
    PaperDatabase.pjA5Sheet, // PaperSize.A5 (148x210mm / 1668x2289 dots @ 300 DPI)
  ];

  final PrinterModelInfo _ql1110Model = ModelRegistry.findByName('QL-1110NWB')!;
  final PrinterModelInfo _ql820Model = ModelRegistry.findByName('QL-820NWB')!;
  final PrinterModelInfo _rj4250Model = ModelRegistry.findByName('RJ_4250WB')!;
  final PrinterModelInfo _ptP910Model = ModelRegistry.findByName('PT_P910BT')!;
  final PrinterModelInfo _pj773Model = ModelRegistry.findByName('PJ_773')!;
  final LinuxBluetoothDiscoveryService _btDiscoveryService =
      LinuxBluetoothDiscoveryService();
  final LinuxUsbDiscoveryService _usbDiscoveryService =
      LinuxUsbDiscoveryService();
  final LinuxBleDiscoveryService _bleDiscoveryService =
      LinuxBleDiscoveryService();
  final LinuxWifiDiscoveryService _wifiDiscoveryService =
      LinuxWifiDiscoveryService();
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
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _scanDevices();
    }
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
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _scanDevices();
    }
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
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _scanDevices();
    }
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
      final colorDesc = _isTwoColorRedBlack ? '2-Color Red/Black' : 'Monochrome';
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
          fontSize: _isPtP910Mode
              ? 22
              : ((_isRj4250Mode || _isQl820Mode) ? 24 : 32),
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
                        ? 'Linux USB Bulk (/dev/usb/lp*)'
                        : (_isPtP910Mode
                            ? 'Bluetooth RFCOMM • 360 DPI TZe'
                            : (_isQl820Mode
                                ? 'Bluetooth RFCOMM • ${isTwoColor ? "2-Color Red/Black (DK-22251)" : "300 DPI Roll"}'
                                : 'Linux Bluetooth RFCOMM'))))));
    final subPainter = TextPainter(
      text: TextSpan(
        text:
            'Pure-Dart Brother SDK • ${width}x$_labelHeight dots • $transportDesc',
        style: TextStyle(
          color: Colors.black87,
          fontSize: _isPtP910Mode
              ? 15
              : ((_isRj4250Mode || _isQl820Mode) ? 17 : 22),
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
          ? 'Scanning Linux USB printer devices (/dev/usb/lp* & lsusb)...'
          : (isBle
              ? 'Scanning BLE printers (3000ms timeout) for RJ-4250WB...'
              : (isWifi
                  ? 'Scanning LAN for ${_targetModel.name} Wi-Fi printers (SNMP UDP 161 & mDNS port 9100)...'
                  : (isPt
                      ? 'Scanning paired Bluetooth Classic printers for PT-P910BT...'
                      : 'Scanning Linux BlueZ devices via bluetoothctl...')));
    });

    final PrinterDiscoveryService service = isUsb
        ? _usbDiscoveryService
        : (isBle
            ? _bleDiscoveryService
            : (isWifi ? _wifiDiscoveryService : _btDiscoveryService));
    final found = await service
        .discover(
          timeout: isBle
              ? const Duration(milliseconds: 3000)
              : const Duration(seconds: 2),
        )
        .toList();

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
            ? 'No USB printers found at /dev/usb/lp*. You can add a simulated QL-1110NWB to test the full USB print flow.'
            : (isBle
                ? 'No BLE printers found. Click "Add Simulated RJ-4250WB" to test the BLE + RJ4250WB-RD4inch.bin print flow.'
                : (isWifi
                    ? 'No Wi-Fi printers discovered via broadcast. Enter a printer IP below or click "Add Simulated ${_targetModel.name}" to test the Wi-Fi TCP 9100 print flow.'
                    : (isPt
                        ? 'No paired PT-P910BT Bluetooth printers found. Click "Add Simulated PT-P910BT" to test the PT.W36 Bluetooth print flow.'
                        : 'No Bluetooth devices found via bluetoothctl. You can add a simulated QL-1110NWB to test the full print flow.')));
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
    final DiscoveredPrinter simulated;
    if (_isUsbMode) {
      simulated = DiscoveredPrinter(
        modelName: '$modelName (Simulated Linux USB)',
        identifier: '/dev/usb/lp0',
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
      simulated = const DiscoveredPrinter(
        modelName: 'PT-P910BT (Simulated Linux BT)',
        identifier: '00:80:77:91:0B:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: <String, dynamic>{
          'simulated': true,
          'labelName': 'PT.W36',
        },
      );
    } else if (_isQl820Mode) {
      simulated = const DiscoveredPrinter(
        modelName: 'QL-820NWB (Simulated Linux BT)',
        identifier: '00:80:77:82:0B:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: <String, dynamic>{
          'simulated': true,
          'labelName': 'W62RB',
        },
      );
    } else if (_isRj4250Mode) {
      simulated = const DiscoveredPrinter(
        modelName: 'RJ-4250WB (Simulated Linux BT)',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.bluetoothClassic,
        metadata: <String, dynamic>{
          'simulated': true,
          'customPaperBin': 'RJ4250WB-RD4inch.bin',
        },
      );
    } else {
      simulated = const DiscoveredPrinter(
        modelName: 'QL-1110NWB (Simulated Linux BT)',
        identifier: '00:80:77:11:10:AA',
        portType: PrinterPortType.bluetoothClassic,
        metadata: <String, dynamic>{'simulated': true},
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
      ..[11] = _isTwoColorRedBlack ? 0x81 : 0x0A // 0x81 = Two-color continuous roll (DK-22251)
      ..[18] = 0x00 // Status Type 0x00 = Ready
      ..[25] = _isTwoColorRedBlack ? 0x81 : 0x01; // Ink color byte (0x81 = Red/Black, 0x01 = Black)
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
    LinuxRfcommEndpointDelegate? rfcommDelegate;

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
                    ..[4] = 0x78 // PT-P910BT (index 18 in ptModelTable -> modelId 68)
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
      transport = LinuxWifiPrinterTransport(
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
        device: LinuxUsbDeviceDelegate.fromDiscovered(selected),
      );
    } else {
      rfcommDelegate = LinuxRfcommEndpointDelegate(
        macAddress: selected.identifier,
      );
      transport = SerialStreamPrinterTransport(
        endpoint: rfcommDelegate,
      );
    }

    final session = PrinterSession(
      transport: transport,
      modelId: _targetModel.id, // 59 (RJ-4250WB), 68 (PT-P910BT), or 54 (QL-1110NWB)
    );

    final settings = _isRj4250Mode
        ? PrintSettings(
            modelId: _rj4250Model.id, // 59 (RJ-4250WB)
            paperId: PaperDatabase.rj102mmRoll.paperId,
            customPaperCommandBytes: _rj4250BinBytes, // RJ4250WB-RD4inch.bin (156B)
            autoCut: true,
            halftoneMode: HalftoneMode.patternDither,
            compressPackBits: true,
          )
        : (_isPtP910Mode
            // Legacy equivalent:
            //   printInfo.printerModel = Model.PT_P910BT;
            //   printInfo.port = Port.BLUETOOTH;
            //   printInfo.labelNameIndex = PT.ordinalFromID(PT.W36.getId());
            //   printInfo.isAutoCut = false;
            //   printInfo.isCutAtEnd = true;
            //   printInfo.isHalfCut = true;
            ? PrintSettings(
                modelId: _ptP910Model.id, // 68 (PT-P910BT)
                paperId: paper.paperId, // PaperDatabase.pt36W36mmTape (28 / PT.W36)
                autoCut: false,
                halfCut: true,
                cutAtEnd: true,
                halftoneMode: HalftoneMode.patternDither,
                compressPackBits: true,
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
                    paperId: paper.paperId, // 1 (PaperSize.A4 / 2480x3507 dots @ 300 DPI)
                    autoCut: true, // Safely masked by PrinterSpec (PJ-773 has no cutter)
                    halftoneMode: HalftoneMode.errorDiffusion,
                    compressPackBits: true,
                  )
                : (_isQl820Mode
                    // Legacy equivalent:
                    //   printInfo.printerModel = Model.QL_820NWB;
                    //   printInfo.port = Port.BLUETOOTH;
                    //   printInfo.labelNameIndex = LabelInfo.QL700.W62RB.ordinal;
                    ? PrintSettings(
                        modelId: _ql820Model.id, // 53 (QL-820NWB)
                        paperId: paper.paperId, // 38 (W62RB 62mm Red/Black) or 16 (W62)
                        twoColorRedBlack: _isTwoColorRedBlack,
                        autoCut: true,
                        cutAtEnd: true,
                        halftoneMode: HalftoneMode.patternDither,
                        compressPackBits: true,
                      )
                    : PrintSettings(
                        modelId: _ql1110Model.id, // 54 (QL-1110NWB)
                        paperId: paper.paperId,
                        autoCut: true,
                        halftoneMode: HalftoneMode.patternDither,
                        compressPackBits: true,
                      ))));

    try {
      final result = await session.printImage(
        rgba,
        _labelWidth,
        _labelHeight,
        settings,
      );

      if (!mounted) return;
      setState(() {
        if (result.isSuccess) {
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
                              : (rfcommDelegate != null
                                  ? ' on RFCOMM channel ${rfcommDelegate.activeChannel}'
                                  : '')))));
          _statusMessage =
              'Print succeeded on ${selected.modelName} ($_modeLabel)! Transmitted ${result.bytesTransmitted} bytes$transportExtra '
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

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Brother ${_targetModel.name} (ID ${_targetModel.id}) — $_modeLabel',
        ),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: <Widget>[
          TextButton.icon(
            onPressed: _isScanning ? null : _addSimulatedPrinter,
            icon: const Icon(Icons.bug_report_outlined, size: 18),
            label: Text('Add Simulated ${_targetModel.name}'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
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
                    size: 18,
                  ),
            label: Text(
              _isScanning ? 'Scanning...' : 'Scan $_modeLabel',
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Padding(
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
                        SegmentedButton<ExamplePrinter>(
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
                        SegmentedButton<PrinterPortType>(
                          key: const ValueKey<String>('connection_selector'),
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

            // Main content: Left = Discovered Printers, Right = Label Preview & Print
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Left Column: Discovered Bluetooth / USB / BLE / Wi-Fi Devices
                  Expanded(
                    flex: 5,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    'Discovered $_modeLabel Devices (${visibleDevices.length})',
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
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
                                        prefixIcon:
                                            const Icon(Icons.lan_outlined),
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
                            Expanded(
                              child: visibleDevices.isEmpty
                                  ? Center(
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
                                    )
                                  : ListView.builder(
                                      itemCount: visibleDevices.length,
                                      itemBuilder:
                                          (BuildContext context, int index) {
                                        final device = visibleDevices[index];
                                        final isSelected =
                                            _selectedDevice?.identifier ==
                                                device.identifier;
                                        final idPrefix = device.portType ==
                                                PrinterPortType.usb
                                            ? 'Device'
                                            : (device.portType ==
                                                    PrinterPortType.tcp
                                                ? 'IP'
                                                : 'MAC');
                                        final localName =
                                            device.metadata['localName']
                                                as String?;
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
                                                ? Theme.of(context)
                                                    .colorScheme
                                                    .primary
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
                                            device.portType ==
                                                    PrinterPortType.usb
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
                    ),
                  ),
                  const SizedBox(width: 16),

                  // Right Column: Label Image Preview, Roll / Custom Paper Bin Selector & Print Action
                  Expanded(
                    flex: 5,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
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
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                                if (!_isRj4250Mode)
                                  SegmentedButton<int>(
                                    segments: _paperOptions
                                        .map(
                                          (PaperProfile p) =>
                                              ButtonSegment<int>(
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
                            Expanded(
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
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                  _isPrinting
                                      ? 'Printing to ${_selectedDevice?.modelName} over $_modeLabel...'
                                      : 'Print ${paper.paperName} (${paper.physicalWidthMm}mm) Label over $_modeLabel',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
