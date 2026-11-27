import 'dart:typed_data';

import 'package:another_brother_native/brother_printer.dart';
import 'package:brother_printer_example/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BrotherSnmpClient encodes SNMPv1 GetRequest and decodes GetResponse', () {
    final req = BrotherSnmpClient.encodeGetRequest(
      const <String>[
        BrotherSnmpClient.statusOid,
        BrotherSnmpClient.modelOid,
      ],
      requestId: 42,
    );
    expect(req.first, 0x30); // ASN.1 SEQUENCE

    // Build a synthetic SNMPv1 GetResponse (0xA2) returning 32-byte Brother RJ-4250WB status
    final fakeStatus = Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42 // 'B'
      ..[3] = 0x37 // '7' (RJ-4000 series)
      ..[4] = 0x44 // 'D' (RJ-4250WB)
      ..[10] = 102 // 102mm (4" roll)
      ..[11] = 0x0A;
    // Transform GetRequest (0xA0) into a single-varbind GetResponse (0xA2) for statusOid
    final singleReq = BrotherSnmpClient.encodeGetRequest(
      const <String>[BrotherSnmpClient.statusOid],
      requestId: 1,
    );
    // Replace NULL value (05 00) at the end with OCTET STRING (04 20 <32 bytes>)
    final prefix = singleReq.sublist(0, singleReq.length - 2);
    final respPayload = <int>[
      ...prefix,
      0x04,
      0x20,
      ...fakeStatus,
    ];
    // Fix outer SEQUENCE, GetResponse PDU (0xA0 -> 0xA2), VarBindList, and VarBind lengths (+32 bytes)
    respPayload[1] += 32;
    final pduIndex = respPayload.indexOf(0xA0);
    respPayload[pduIndex] = 0xA2;
    respPayload[pduIndex + 1] += 32;
    // VarBindList and VarBind sequence lengths
    final vbListIndex = pduIndex + 2 + 3 + 3 + 3; // after requestId, errStatus, errIndex
    respPayload[vbListIndex + 1] += 32;
    respPayload[vbListIndex + 3] += 32;

    final decoded =
        BrotherSnmpClient.decodeGetResponse(Uint8List.fromList(respPayload));
    expect(decoded.containsKey(BrotherSnmpClient.statusOid), isTrue);
    expect(decoded[BrotherSnmpClient.statusOid]!.length, 32);
    expect(decoded[BrotherSnmpClient.statusOid]![3], 0x37);
    expect(decoded[BrotherSnmpClient.statusOid]![4], 0x44);
  });

  testWidgets(
      'Follows Printer -> Connection Type -> Search & Print flow across QL-1110NWB, RJ-4250WB, and PT-P910BT',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const BrotherLinuxExampleApp());

    // 1. Default printer is QL-1110NWB with Bluetooth, Wi-Fi, and USB connection options (no BLE)
    expect(find.text('1. Printer:'), findsOneWidget);
    expect(find.text('2. Connection:'), findsOneWidget);
    expect(find.textContaining('Brother QL-1110NWB (ID 55) — Bluetooth'), findsOneWidget);
    expect(find.textContaining('Discovered Bluetooth Devices'), findsOneWidget);
    expect(find.text('Scan Bluetooth'), findsOneWidget);
    expect(find.text('BLE'), findsNothing);

    // Pick Wi-Fi connection type for QL-1110NWB
    await tester.tap(find.text('Wi-Fi'));
    await tester.pump();

    expect(find.textContaining('Brother QL-1110NWB (ID 55) — Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Discovered Wi-Fi Devices'), findsOneWidget);
    expect(find.text('Scan Wi-Fi'), findsOneWidget);
    expect(find.text('W103 (103mm)'), findsOneWidget);
    expect(find.text('W62 (62mm)'), findsOneWidget);

    // Add a simulated QL-1110NWB Wi-Fi printer and verify selection
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();

    expect(find.text('QL-1110NWB (Simulated Wi-Fi)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.110:9100'), findsOneWidget);

    // Add a manual QL-1110NWB Wi-Fi IP target
    await tester.enterText(find.byType(TextField), '192.168.1.200');
    await tester.tap(find.text('Add IP'));
    await tester.pump();

    expect(find.text('QL-1110NWB (192.168.1.200)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.200:9100'), findsOneWidget);

    // Pick USB connection type for QL-1110NWB
    await tester.tap(find.text('USB'));
    await tester.pump();

    expect(find.textContaining('Discovered USB Devices'), findsOneWidget);
    expect(find.text('Scan USB'), findsOneWidget);

    // Add a simulated USB printer and verify selection
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();

    expect(find.text('QL-1110NWB (Simulated Linux USB)'), findsOneWidget);
    expect(find.textContaining('Device: /dev/usb/lp0'), findsOneWidget);

    // 2. Pick RJ-4250WB printer -> defaults to BLE connection type
    await tester.tap(find.text('RJ-4250WB'));
    await tester.pump();

    expect(find.textContaining('Brother RJ-4250WB (ID 60) — BLE'), findsOneWidget);
    expect(find.textContaining('Discovered BLE Devices'), findsOneWidget);
    expect(find.text('Scan BLE'), findsOneWidget);
    expect(find.textContaining('RJ4250WB-RD4in (156B .bin)'), findsOneWidget);
    expect(find.textContaining('Printable: 788 dots'), findsOneWidget);

    // Add a simulated RJ-4250WB BLE printer and verify selection
    await tester.tap(find.text('Add Simulated RJ-4250WB'));
    await tester.pump();

    expect(find.text('RJ-4250WB (Simulated BLE)'), findsOneWidget);
    expect(find.textContaining('MAC: DC:0D:30:42:50:EC'), findsOneWidget);

    // Pick Wi-Fi connection type for RJ-4250WB
    await tester.tap(find.text('Wi-Fi'));
    await tester.pump();

    expect(find.textContaining('Brother RJ-4250WB (ID 60) — Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Discovered Wi-Fi Devices'), findsOneWidget);
    expect(find.text('Scan Wi-Fi'), findsOneWidget);
    expect(find.textContaining('RJ4250WB-RD4in (156B .bin)'), findsOneWidget);

    // Add a simulated RJ-4250WB Wi-Fi printer and verify selection
    await tester.tap(find.text('Add Simulated RJ-4250WB'));
    await tester.pump();

    expect(find.text('RJ-4250WB (Simulated Wi-Fi)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.42:9100'), findsOneWidget);

    // Add a manual RJ-4250WB Wi-Fi IP target (e.g. Wireless Direct 192.168.118.1)
    await tester.enterText(find.byType(TextField), '192.168.118.1');
    await tester.tap(find.text('Add IP'));
    await tester.pump();

    expect(find.text('RJ-4250WB (192.168.118.1)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.118.1:9100'), findsOneWidget);

    // 3. Pick PT-P910BT printer -> defaults to Bluetooth connection type (Bluetooth & USB applicable; no Wi-Fi or BLE)
    await tester.tap(find.text('PT-P910BT'));
    await tester.pump();

    expect(find.textContaining('Brother PT-P910BT (ID 68) — Bluetooth'), findsOneWidget);
    expect(find.textContaining('Discovered Bluetooth Devices'), findsOneWidget);
    expect(find.text('PT.W36 (36mm)'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsNothing);
    expect(find.text('BLE'), findsNothing);

    // Add a simulated PT-P910BT Bluetooth printer and verify selection
    await tester.tap(find.text('Add Simulated PT-P910BT'));
    await tester.pump();

    expect(find.text('PT-P910BT (Simulated Linux BT)'), findsOneWidget);
    expect(find.textContaining('MAC: 00:80:77:91:0B:AA'), findsOneWidget);

    // 4. Pick QL-820NWB printer -> defaults to Bluetooth + W62RB (62mm Red/Black) tape
    await tester.tap(find.text('QL-820NWB'));
    await tester.pump();

    expect(find.textContaining('Brother QL-820NWB (ID 53) — Bluetooth'), findsOneWidget);
    expect(find.textContaining('Discovered Bluetooth Devices'), findsOneWidget);
    expect(find.text('W62RB (62mm Red/Black)'), findsOneWidget);

    // Add a simulated QL-820NWB Bluetooth printer and verify selection
    await tester.tap(find.text('Add Simulated QL-820NWB'));
    await tester.pump();

    expect(find.text('QL-820NWB (Simulated Linux BT)'), findsOneWidget);
    expect(find.textContaining('MAC: 00:80:77:82:0B:AA'), findsOneWidget);

    // Switch QL-820NWB connection type to Wi-Fi (TCP port 9100)
    await tester.tap(find.text('Wi-Fi'));
    await tester.pump();

    expect(find.textContaining('Brother QL-820NWB (ID 53) — Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Discovered Wi-Fi Devices'), findsOneWidget);
    expect(find.text('Scan Wi-Fi'), findsOneWidget);
    expect(find.text('W62RB (62mm Red/Black)'), findsOneWidget);

    // Add a simulated QL-820NWB Wi-Fi printer and verify selection
    await tester.tap(find.text('Add Simulated QL-820NWB'));
    await tester.pump();

    expect(find.text('QL-820NWB (Simulated Wi-Fi)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.82:9100'), findsOneWidget);

    // Add a manual QL-820NWB Wi-Fi IP target
    await tester.enterText(find.byType(TextField), '192.168.0.82');
    await tester.tap(find.text('Add IP'));
    await tester.pump();

    expect(find.text('QL-820NWB (192.168.0.82)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.0.82:9100'), findsOneWidget);

    // 5. Pick PJ-773 printer -> defaults to Wi-Fi + PaperSize.A4 (210x297mm) sheet
    await tester.tap(find.text('PJ-773'));
    await tester.pump();

    expect(find.textContaining('Brother PJ-773 (ID 29) — Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Discovered Wi-Fi Devices'), findsOneWidget);
    expect(find.text('Scan Wi-Fi'), findsOneWidget);
    expect(find.text('A4 (210x297mm)'), findsOneWidget);
    expect(find.text('LETTER (216x279mm)'), findsOneWidget);
    expect(find.text('A5 (148x210mm)'), findsOneWidget);

    // Add a simulated PJ-773 Wi-Fi printer and verify selection
    await tester.tap(find.text('Add Simulated PJ-773'));
    await tester.pump();

    expect(find.text('PJ-773 (Simulated Wi-Fi)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.77:9100'), findsOneWidget);

    // Add a manual PJ-773 Wi-Fi IP target
    await tester.enterText(find.byType(TextField), '192.168.1.177');
    await tester.tap(find.text('Add IP'));
    await tester.pump();

    expect(find.text('PJ-773 (192.168.1.177)'), findsOneWidget);
    expect(find.textContaining('IP: 192.168.1.177:9100'), findsOneWidget);
  });
}
