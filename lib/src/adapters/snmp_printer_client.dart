import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/io.dart';

/// Network printer metadata returned by `getNetPrinterInfo`
/// (`com.brother.ptouch.sdk.NetPrinter` / `CWSConnect::getValueFromMIB` at `0x0021dbb0`).
class NetPrinterInfo {
  final String ipAddress;
  final String modelName;
  final String serNo;
  final String macAddress;
  final String nodeName;
  final String location;

  const NetPrinterInfo({
    required this.ipAddress,
    this.modelName = '',
    this.serNo = '',
    this.macAddress = '',
    this.nodeName = '',
    this.location = '',
  });

  /// Alias for [serNo] (`NetPrinter.serNo` in the legacy Brother Android SDK).
  String get serialNumber => serNo;

  @override
  String toString() =>
      'NetPrinterInfo(ipAddress: $ipAddress, modelName: $modelName, serNo: $serNo, macAddress: $macAddress, nodeName: $nodeName, location: $location)';
}

/// Optional UDP transport delegate for testing SNMPv1 packets deterministically in memory.
typedef SnmpUdpExchangeDelegate = Future<Uint8List> Function(
  String host,
  int port,
  Uint8List requestPacket,
  Duration timeout,
);

/// Pure-Dart ASN.1 BER SNMPv1 `GET` Client for Brother Network Printers
/// (`getNetPrinterInfo`, `CWSConnect::getValueFromMIB` at `0x0021dbb0`,
/// `BasePrinter::getSerialNumberFromMIB` at `0x001adb00`, and
/// `PrinterSetting::getInnerMapReady` at `0x00236d70`).
class SnmpPrinterClient {
  /// Standard RFC 1213 `sysDescr.0` OID (`1.3.6.1.2.1.1.1.0`).
  static const String oidSysDescr = '1.3.6.1.2.1.1.1.0';

  /// Brother Enterprise Model Name OID (`1.3.6.1.4.1.2435.2.3.9.1.1.7.0`).
  static const String oidBrotherModel = '1.3.6.1.4.1.2435.2.3.9.1.1.7.0';

  /// Brother Enterprise Serial Number OID (`1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0`).
  static const String oidBrotherSerialNumber =
      '1.3.6.1.4.1.2435.2.3.9.4.2.1.5.5.1.0';

  /// Standard RFC 1213 `ifPhysAddress.1` MAC Address OID (`1.3.6.1.2.1.2.2.1.6.1`).
  static const String oidMacAddress = '1.3.6.1.2.1.2.2.1.6.1';

  /// Standard RFC 1213 `sysName.0` Node Name OID (`1.3.6.1.2.1.1.5.0`).
  static const String oidNodeName = '1.3.6.1.2.1.1.5.0';

  /// Standard RFC 1213 `sysLocation.0` Location OID (`1.3.6.1.2.1.1.6.0`).
  static const String oidLocation = '1.3.6.1.2.1.1.6.0';

  /// Default set of OIDs queried by [getNetPrinterInfo].
  static const List<String> defaultPrinterInfoOids = <String>[
    oidBrotherModel,
    oidBrotherSerialNumber,
    oidMacAddress,
    oidNodeName,
    oidLocation,
  ];

  final SnmpUdpExchangeDelegate? udpDelegate;

  const SnmpPrinterClient({this.udpDelegate});

  /// Queries a Brother network printer at [ipAddress] over SNMPv1 (UDP port `161`)
  /// and returns its [NetPrinterInfo] (`getNetPrinterInfo`).
  Future<NetPrinterInfo> getNetPrinterInfo(
    String ipAddress, {
    int port = 161,
    String community = 'public',
    int requestId = 1,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final requestPacket = buildSnmpGetRequest(
      defaultPrinterInfoOids,
      community: community,
      requestId: requestId,
    );

    final Uint8List responsePacket;
    if (udpDelegate != null) {
      responsePacket =
          await udpDelegate!(ipAddress, port, requestPacket, timeout);
    } else {
      responsePacket = await _sendUdpSnmpRequest(
        ipAddress,
        port,
        requestPacket,
        timeout,
      );
    }

    final varbinds = parseSnmpGetResponse(responsePacket);
    final rawModel = varbinds[oidBrotherModel] ?? varbinds[oidSysDescr] ?? '';
    return NetPrinterInfo(
      ipAddress: ipAddress,
      modelName: _extractCleanModelName(rawModel),
      serNo: (varbinds[oidBrotherSerialNumber] ?? '').trim(),
      macAddress: (varbinds[oidMacAddress] ?? '').trim(),
      nodeName: (varbinds[oidNodeName] ?? '').trim(),
      location: (varbinds[oidLocation] ?? '').trim(),
    );
  }

  static String _extractCleanModelName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    // Brother sysDescr / model strings often contain "MDL:QL-820NWB;" or "Brother QL-820NWB"
    final mdlMatch = RegExp(r'MDL:([^;]+)').firstMatch(trimmed);
    if (mdlMatch != null) {
      return mdlMatch.group(1)!.trim();
    }
    final brMatch = RegExp(
      r'\b((?:QL|PT|PJ|RJ|TD|MW)-[A-Z0-9]+)\b',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (brMatch != null) {
      return brMatch.group(1)!;
    }
    return trimmed;
  }

  static Future<Uint8List> _sendUdpSnmpRequest(
    String host,
    int port,
    Uint8List packet,
    Duration timeout,
  ) async {
    final targetAddress = InternetAddress.tryParse(host) ??
        (await InternetAddress.lookup(host).timeout(timeout)).first;
    final bindAddress = targetAddress.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4;
    final socket = await RawDatagramSocket.bind(bindAddress, 0);
    final completer = Completer<Uint8List>();

    late StreamSubscription<RawSocketEvent> sub;
    sub = socket.listen(
      (RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg != null && !completer.isCompleted) {
            completer.complete(Uint8List.fromList(dg.data));
          }
        }
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      },
    );

    try {
      socket.send(packet, targetAddress, port);
      return await completer.future.timeout(timeout);
    } finally {
      await sub.cancel();
      socket.close();
    }
  }

  // ===========================================================================
  // Pure-Dart ASN.1 BER SNMPv1 Encoder & Decoder
  // ===========================================================================

  /// Builds an ASN.1 BER SNMPv1 `GetRequest-PDU` (`0xA0`) packet for [oids].
  static Uint8List buildSnmpGetRequest(
    List<String> oids, {
    String community = 'public',
    int requestId = 1,
  }) {
    final varbindsBuilder = BytesBuilder(copy: false);
    for (final oid in oids) {
      final oidTlv = _encodeOidTlv(oid);
      const nullTlv = <int>[0x05, 0x00]; // ASN.1 NULL
      final varbindBody = BytesBuilder(copy: false)
        ..add(oidTlv)
        ..add(nullTlv);
      varbindsBuilder.add(_wrapBerTlv(0x30, varbindBody.takeBytes()));
    }
    final varbindListTlv = _wrapBerTlv(0x30, varbindsBuilder.takeBytes());

    final pduBody = BytesBuilder(copy: false)
      ..add(_encodeIntTlv(requestId)) // request-id
      ..add(_encodeIntTlv(0)) // error-status = 0
      ..add(_encodeIntTlv(0)) // error-index = 0
      ..add(varbindListTlv);
    final pduTlv = _wrapBerTlv(0xA0, pduBody.takeBytes()); // GetRequest-PDU

    final communityBytes = Uint8List.fromList(ascii.encode(community));
    final messageBody = BytesBuilder(copy: false)
      ..add(_encodeIntTlv(0)) // SNMP version 0 (SNMPv1)
      ..add(_wrapBerTlv(0x04, communityBytes)) // community OCTET STRING
      ..add(pduTlv);

    return _wrapBerTlv(0x30, messageBody.takeBytes());
  }

  /// Builds an ASN.1 BER SNMPv1 `GetResponse-PDU` (`0xA2`) packet from [oidValues]
  /// (useful for deterministic unit tests and mock SNMP agents).
  static Uint8List buildSnmpGetResponse(
    Map<String, Object> oidValues, {
    String community = 'public',
    int requestId = 1,
  }) {
    final varbindsBuilder = BytesBuilder(copy: false);
    for (final entry in oidValues.entries) {
      final oidTlv = _encodeOidTlv(entry.key);
      final Uint8List valTlv;
      final val = entry.value;
      if (val is int) {
        valTlv = _encodeIntTlv(val);
      } else if (val is Uint8List) {
        valTlv = _wrapBerTlv(0x04, val);
      } else {
        valTlv = _wrapBerTlv(
          0x04,
          Uint8List.fromList(latin1.encode(val.toString())),
        );
      }
      final varbindBody = BytesBuilder(copy: false)
        ..add(oidTlv)
        ..add(valTlv);
      varbindsBuilder.add(_wrapBerTlv(0x30, varbindBody.takeBytes()));
    }
    final varbindListTlv = _wrapBerTlv(0x30, varbindsBuilder.takeBytes());

    final pduBody = BytesBuilder(copy: false)
      ..add(_encodeIntTlv(requestId))
      ..add(_encodeIntTlv(0))
      ..add(_encodeIntTlv(0))
      ..add(varbindListTlv);
    final pduTlv = _wrapBerTlv(0xA2, pduBody.takeBytes()); // GetResponse-PDU

    final communityBytes = Uint8List.fromList(ascii.encode(community));
    final messageBody = BytesBuilder(copy: false)
      ..add(_encodeIntTlv(0))
      ..add(_wrapBerTlv(0x04, communityBytes))
      ..add(pduTlv);

    return _wrapBerTlv(0x30, messageBody.takeBytes());
  }

  /// Parses an ASN.1 BER SNMPv1 `GetResponse-PDU` (`0xA2`) into a map of `OID -> String`.
  static Map<String, String> parseSnmpGetResponse(Uint8List packet) {
    final results = <String, String>{};
    if (packet.isEmpty || packet[0] != 0x30) return results;

    final topSeq = _readBerTlv(packet, 0);
    if (topSeq == null) return results;

    int offset = topSeq.valueOffset;
    final end = topSeq.valueOffset + topSeq.length;

    // 1. Version (INTEGER)
    final verTlv = _readBerTlv(packet, offset);
    if (verTlv == null) return results;
    offset = verTlv.nextOffset;

    // 2. Community (OCTET STRING)
    final commTlv = _readBerTlv(packet, offset);
    if (commTlv == null) return results;
    offset = commTlv.nextOffset;

    // 3. GetResponse-PDU (0xA2)
    if (offset >= end) return results;
    final pduTlv = _readBerTlv(packet, offset);
    if (pduTlv == null || (pduTlv.tag != 0xA2 && pduTlv.tag != 0xA0)) {
      return results;
    }

    int pduOff = pduTlv.valueOffset;
    // Skip request-id, error-status, error-index
    for (int i = 0; i < 3; i++) {
      final intTlv = _readBerTlv(packet, pduOff);
      if (intTlv == null) return results;
      pduOff = intTlv.nextOffset;
    }

    // 4. VarBindList (SEQUENCE 0x30)
    final vbListTlv = _readBerTlv(packet, pduOff);
    if (vbListTlv == null || vbListTlv.tag != 0x30) return results;

    int vbOff = vbListTlv.valueOffset;
    final vbEnd = vbListTlv.valueOffset + vbListTlv.length;
    while (vbOff < vbEnd) {
      final vbTlv = _readBerTlv(packet, vbOff);
      if (vbTlv == null || vbTlv.tag != 0x30) break;

      final oidTlv = _readBerTlv(packet, vbTlv.valueOffset);
      if (oidTlv != null && oidTlv.tag == 0x06) {
        final oidStr = _decodeOid(
          Uint8List.sublistView(
            packet,
            oidTlv.valueOffset,
            oidTlv.valueOffset + oidTlv.length,
          ),
        );
        final valTlv = _readBerTlv(packet, oidTlv.nextOffset);
        if (valTlv != null) {
          final valSlice = Uint8List.sublistView(
            packet,
            valTlv.valueOffset,
            valTlv.valueOffset + valTlv.length,
          );
          results[oidStr] = _decodeVarbindValue(
            oidStr,
            valTlv.tag,
            valSlice,
          );
        }
      }
      vbOff = vbTlv.nextOffset;
    }

    return results;
  }

  static String _decodeVarbindValue(
    String oid,
    int tag,
    Uint8List valueBytes,
  ) {
    if (tag == 0x05 || valueBytes.isEmpty) {
      return '';
    }
    if (tag == 0x02 || tag == 0x41 || tag == 0x42 || tag == 0x43) {
      // INTEGER / Counter / Gauge / TimeTicks
      int acc = 0;
      for (final b in valueBytes) {
        acc = (acc << 8) | b;
      }
      return acc.toString();
    }
    if (tag == 0x40 && valueBytes.length == 4) {
      // IpAddress
      return '${valueBytes[0]}.${valueBytes[1]}.${valueBytes[2]}.${valueBytes[3]}';
    }
    // Check if this is a 6-byte binary MAC address (`ifPhysAddress` or non-printable 6-byte OCTET STRING)
    final isPrintable =
        valueBytes.every((b) => (b >= 0x20 && b <= 0x7E) || b == 0x00);
    if ((oid == oidMacAddress && valueBytes.length == 6 && !isPrintable) ||
        (valueBytes.length == 6 && !isPrintable)) {
      return valueBytes
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(':');
    }
    final nullIdx = valueBytes.indexOf(0);
    final clean =
        nullIdx >= 0 ? valueBytes.sublist(0, nullIdx) : valueBytes;
    return latin1.decode(clean, allowInvalid: true);
  }

  static Uint8List _wrapBerTlv(int tag, Uint8List value) {
    final b = BytesBuilder(copy: false)..addByte(tag & 0xFF);
    final len = value.length;
    if (len < 0x80) {
      b.addByte(len);
    } else if (len <= 0xFF) {
      b
        ..addByte(0x81)
        ..addByte(len);
    } else {
      b
        ..addByte(0x82)
        ..addByte((len >> 8) & 0xFF)
        ..addByte(len & 0xFF);
    }
    b.add(value);
    return b.takeBytes();
  }

  static Uint8List _encodeIntTlv(int value) {
    if (value == 0) {
      return Uint8List.fromList(const [0x02, 0x01, 0x00]);
    }
    final bytes = <int>[];
    int v = value;
    while (v > 0) {
      bytes.insert(0, v & 0xFF);
      v >>= 8;
    }
    if ((bytes.first & 0x80) != 0) {
      bytes.insert(0, 0x00);
    }
    return _wrapBerTlv(0x02, Uint8List.fromList(bytes));
  }

  static Uint8List _encodeOidTlv(String oid) {
    final parts = oid
        .split('.')
        .where((s) => s.isNotEmpty)
        .map(int.parse)
        .toList();
    if (parts.length < 2) {
      throw ArgumentError.value(oid, 'oid', 'OID must have at least 2 arcs');
    }
    final b = BytesBuilder(copy: false)..addByte(parts[0] * 40 + parts[1]);
    for (int i = 2; i < parts.length; i++) {
      int arc = parts[i];
      if (arc == 0) {
        b.addByte(0);
      } else {
        final sub = <int>[];
        while (arc > 0) {
          sub.insert(0, arc & 0x7F);
          arc >>= 7;
        }
        for (int j = 0; j < sub.length - 1; j++) {
          b.addByte(sub[j] | 0x80);
        }
        b.addByte(sub.last);
      }
    }
    return _wrapBerTlv(0x06, b.takeBytes());
  }

  static String _decodeOid(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    final first = bytes[0];
    final arcs = <int>[first ~/ 40, first % 40];
    int acc = 0;
    for (int i = 1; i < bytes.length; i++) {
      final b = bytes[i];
      acc = (acc << 7) | (b & 0x7F);
      if ((b & 0x80) == 0) {
        arcs.add(acc);
        acc = 0;
      }
    }
    return arcs.join('.');
  }

  static ({int tag, int length, int valueOffset, int nextOffset})? _readBerTlv(
    Uint8List data,
    int offset,
  ) {
    if (offset + 2 > data.length) return null;
    final tag = data[offset];
    final lenByte = data[offset + 1];
    int length;
    int valueOffset;
    if ((lenByte & 0x80) == 0) {
      length = lenByte;
      valueOffset = offset + 2;
    } else {
      final numOctets = lenByte & 0x7F;
      if (numOctets == 0 ||
          numOctets > 4 ||
          offset + 2 + numOctets > data.length) {
        return null;
      }
      length = 0;
      for (int i = 0; i < numOctets; i++) {
        length = (length << 8) | data[offset + 2 + i];
      }
      valueOffset = offset + 2 + numOctets;
    }
    if (valueOffset + length > data.length) return null;
    return (
      tag: tag,
      length: length,
      valueOffset: valueOffset,
      nextOffset: valueOffset + length,
    );
  }
}

