import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/io.dart';

import '../core/model_registry.dart';
import '../ports/printer_discovery.dart';
import '../ports/printer_transport.dart';
import 'tcp_printer_transport.dart';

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

/// Cross-Platform Pure-Dart Wi-Fi / Network Printer Discovery Service for Brother printers
/// (e.g. QL-820NWB, QL-1110NWB, RJ-4250WB, PJ-773).
///
/// Discovers Brother Wi-Fi printers on the LAN via SNMPv1 UDP port 161 single-OID broadcast
/// and `/24` LAN unicast probes (matching `jp.co.brother.adev.devicefinder.lib.DeviceFinder`
/// in `extracted/classes.jar`), querying:
/// - `hrDeviceDescr` (`1.3.6.1.2.1.25.3.2.1.3.1`)
/// - `brStatus` (`1.3.6.1.4.1.2435.3.3.9.1.6.1.0`)
/// - `sysDescr` (`1.3.6.1.2.1.1.1.0`)
/// - Brother Serial Number (`1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0`)
/// - Node Name (`1.3.6.1.4.1.1240.2.3.4.1.1.0`)
class WifiDiscoveryService implements PrinterDiscoveryService {
  @override
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 2),
  }) async* {
    final seenIps = <String>{};

    // Send single-varbind GetRequests so an unsupported OID on one model
    // never causes an SNMPv1 noSuchName response that blanks other OIDs.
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

      final targets = await collectSnmpTargets();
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
              'macAddress': ?macStr,
            },
          );
        }
      }
    } catch (_) {
      // Ignore if UDP socket bind/broadcast is restricted.
    } finally {
      socket?.close();
    }
  }

  /// Collects primary broadcast/direct SNMP targets and `/24` subnet unicast targets
  /// from active IPv4 network interfaces (`NetworkInterface.list`).
  Future<
      ({
        List<InternetAddress> primaryTargets,
        List<InternetAddress> subnetSweepTargets,
      })> collectSnmpTargets() async {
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

    return (
      primaryTargets: primary.values.toList(),
      subnetSweepTargets: sweep.values.toList(),
    );
  }

  static String _decodeAscii(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return '';
    return ascii
        .decode(
          bytes.where((b) => b >= 0x20 && b < 0x7F).toList(),
          allowInvalid: true,
        )
        .trim();
  }
}

/// Cross-Platform Wi-Fi Printer Transport combining raw TCP port 9100 ([TcpPrinterTransport])
/// for raster data with SNMPv1 UDP port 161 status queries (`OID 1.3.6.1.4.1.2435.3.3.9.1.6.1.0`),
/// matching `com.brother.ptouch.sdk.connection.WifiConnection` and `PrintStatusManager::getStatus`
/// (`0x001ebff0` in `libcreatedata.so`).
class WifiPrinterTransport implements PrinterTransport {
  final String host;
  final int port;
  final Uint8List fallbackReadyStatus;
  final TcpPrinterTransport _tcpTransport;
  final StreamController<Uint8List> _readController =
      StreamController<Uint8List>.broadcast();
  final List<int> _pendingBuffer = <int>[];
  StreamSubscription<Uint8List>? _tcpSub;

  WifiPrinterTransport({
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

