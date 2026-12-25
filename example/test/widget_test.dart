import 'package:another_brother_native/brother_printer.dart';
import 'package:brother_printer_example/android/adapters/android_printer_adapters.dart';
import 'package:brother_printer_example/android/delegates/android_printer_delegates.dart';
import 'package:brother_printer_example/ios/adapters/ios_printer_adapters.dart';
import 'package:brother_printer_example/ios/delegates/ios_printer_delegates.dart';
import 'package:brother_printer_example/macos/adapters/macos_printer_adapters.dart';
import 'package:brother_printer_example/macos/delegates/macos_printer_delegates.dart';
import 'package:brother_printer_example/windows/adapters/windows_printer_adapters.dart';
import 'package:brother_printer_example/windows/delegates/windows_printer_delegates.dart';
import 'package:brother_printer_example/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isMacOSOverride: false),
    );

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

    // 4. Pick QL-820NWB printer -> defaults to Bluetooth + W62RB (62mm Red/Black) tape (Bluetooth, Wi-Fi & USB only; no BLE)
    await tester.tap(find.text('QL-820NWB'));
    await tester.pump();

    expect(find.textContaining('Brother QL-820NWB (ID 53) — Bluetooth'), findsOneWidget);
    expect(find.textContaining('Discovered Bluetooth Devices'), findsOneWidget);
    expect(find.text('W62RB (62mm Red/Black)'), findsOneWidget);
    expect(find.text('Bluetooth'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('USB'), findsOneWidget);
    expect(find.text('BLE'), findsNothing);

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

  test(
      'Android discovery adapters and transport delegates use flutter_classic_bluetooth, permission_handler, and flutter_android_usb_bulk_transfer plugins',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    const btClassicChannel =
        MethodChannel('flutter_classic_bluetooth/methods');
    const permissionChannel =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const usbBulkChannel = MethodChannel('flutter_android_usb_bulk_transfer');

    final writtenRfcommChunks = <Uint8List>[];
    final writtenUsbChunks = <Uint8List>[];
    final requestedPermissionSets = <List<int>>[];

    messenger.setMockMethodCallHandler(permissionChannel,
        (MethodCall call) async {
      if (call.method == 'requestPermissions') {
        final perms = (call.arguments as List<Object?>).cast<int>();
        requestedPermissionSets.add(perms);
        return <int, int>{
          for (final p in perms) p: 1, // 1 == PermissionStatus.granted
        };
      }
      return null;
    });

    messenger.setMockMethodCallHandler(btClassicChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'getPairedDevices':
          return <Map<String, Object?>>[
            <String, Object?>{
              'address': '00:80:77:11:10:AA',
              'name': 'QL-1110NWB',
              'bondState': 'bonded',
              'type': 'classic',
              'uuids': <String>[],
            },
          ];
        case 'startDiscovery':
        case 'stopDiscovery':
          return null;
        case 'connect':
          final args = call.arguments as Map<Object?, Object?>;
          return <String, Object?>{
            'id': 1,
            'address': args['address'],
          };
        case 'write':
          final args = call.arguments as Map<Object?, Object?>;
          writtenRfcommChunks.add(args['data'] as Uint8List);
          return null;
        case 'disconnect':
          return null;
      }
      return null;
    });

    messenger.setMockMethodCallHandler(usbBulkChannel, (MethodCall call) async {
      switch (call.method) {
        case 'listUsbDevices':
          return <Map<String, Object?>>[
            <String, Object?>{
              'deviceName': '/dev/bus/usb/001/002',
              'vendorId': 0x04f9,
              'productId': 0x20a8,
              'productName': 'QL-1110NWB',
              'manufacturerName': 'Brother',
              'deviceId': 100,
              'deviceClass': 7,
              'deviceProtocol': 2,
            },
          ];
        case 'connect':
          return true;
        case 'write':
          writtenUsbChunks.add(call.arguments as Uint8List);
          return null;
        case 'read':
          return Uint8List.fromList(List<int>.filled(32, 0x80));
        case 'disconnect':
          return null;
        case 'isConnected':
          return true;
      }
      return null;
    });

    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(permissionChannel, null);
      messenger.setMockMethodCallHandler(btClassicChannel, null);
      messenger.setMockMethodCallHandler(usbBulkChannel, null);
    });

    // 1. Verify Android Bluetooth Classic discovery requests permissions via permission_handler and queries flutter_classic_bluetooth
    final btDevices = await AndroidBluetoothDiscoveryService()
        .discover(timeout: const Duration(milliseconds: 200))
        .toList();
    expect(requestedPermissionSets, isNotEmpty);
    expect(btDevices, hasLength(1));
    expect(btDevices.single.modelName, 'QL-1110NWB');
    expect(btDevices.single.identifier, '00:80:77:11:10:AA');
    expect(btDevices.single.portType, PrinterPortType.bluetoothClassic);

    // 2. Verify Android USB OTG discovery via flutter_android_usb_bulk_transfer
    final usbDevices = await AndroidUsbDiscoveryService().discover().toList();
    expect(usbDevices, hasLength(1));
    expect(usbDevices.single.modelName, 'QL-1110NWB');
    expect(usbDevices.single.identifier, '/dev/bus/usb/001/002');
    expect(usbDevices.single.portType, PrinterPortType.usb);

    // 3. Verify Android RFCOMM delegate via flutter_classic_bluetooth (including multiple open/close cycles)
    for (int cycle = 0; cycle < 2; cycle++) {
      final rfcommDelegate =
          AndroidRfcommEndpointDelegate.fromDiscovered(btDevices.single);
      await rfcommDelegate.open();
      expect(rfcommDelegate.isOpen, isTrue);
      await rfcommDelegate
          .writeBytes(Uint8List.fromList(const <int>[0x1B, 0x40]));
      await rfcommDelegate.close();
      expect(rfcommDelegate.isOpen, isFalse);
    }
    expect(writtenRfcommChunks, hasLength(2));

    // 4. Verify Android USB delegate via flutter_android_usb_bulk_transfer
    final usbDelegate =
        AndroidUsbDeviceDelegate.fromDiscovered(usbDevices.single);
    await usbDelegate.open();
    expect(usbDelegate.isOpen, isTrue);
    await usbDelegate
        .bulkTransferOut(Uint8List.fromList(const <int>[0x1B, 0x69, 0x53]));
    expect(writtenUsbChunks, hasLength(1));
    final statusReply = await usbDelegate.bulkTransferIn(32);
    expect(statusReply, hasLength(32));
    await usbDelegate.close();
    expect(usbDelegate.isOpen, isFalse);

    // 5. Verify Android BLE delegate factory construction for flutter_blue_plus
    final bleDelegate = AndroidBleGattDeviceDelegate.fromDiscovered(
      const DiscoveredPrinter(
        modelName: 'RJ-4250WB_50EC',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'localName': 'RJ-4250WB_50EC',
          'macAddress': 'DC:0D:30:42:50:EC',
        },
      ),
    );
    expect(bleDelegate.macAddress, 'DC:0D:30:42:50:EC');
    expect(bleDelegate.localName, 'RJ-4250WB_50EC');
  });

  testWidgets('Android UI mode and compact mobile viewport work end-to-end',
      (WidgetTester tester) async {
    // Test compact Android portrait viewport (412x915)
    tester.view.physicalSize = const Size(540, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isAndroidOverride: true),
    );

    // Default QL-1110NWB on Android Bluetooth
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated Android BT)'), findsOneWidget);

    // Switch to USB mode on Android (scroll horizontally into view on compact screen)
    await tester.ensureVisible(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated Android USB)'), findsOneWidget);
    expect(find.textContaining('Device: /dev/bus/usb/001/002'), findsOneWidget);
  });

  test(
      'macOS discovery adapters and transport delegates use flutter_classic_bluetooth, IOKit USB, and flutter_blue_plus',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    const classicBtChannel =
        MethodChannel('flutter_classic_bluetooth/methods');
    const mockUsbChannel =
        MethodChannel('another_brother_native/macos_usb_mock');

    final writtenRfcommChunks = <Uint8List>[];
    final writtenUsbChunks = <Uint8List>[];

    messenger.setMockMethodCallHandler(classicBtChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'getPairedDevices':
          return <Map<String, Object?>>[
            <String, Object?>{
              'address': '00:80:77:11:10:AA',
              'name': 'QL-1110NWB',
              'bondState': 'bonded',
              'type': 'classic',
              'uuids': <String>[],
            },
          ];
        case 'startDiscovery':
        case 'stopDiscovery':
          return null;
        case 'connect':
          final args = call.arguments as Map<Object?, Object?>;
          return <String, Object?>{
            'id': 1,
            'address': args['address'],
          };
        case 'write':
          final args = call.arguments as Map<Object?, Object?>;
          writtenRfcommChunks.add(args['data'] as Uint8List);
          return null;
        case 'disconnect':
          return null;
      }
      return null;
    });

    messenger.setMockMethodCallHandler(mockUsbChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'connectUsb':
          return true;
        case 'writeUsb':
          final args = call.arguments as Map<Object?, Object?>;
          writtenUsbChunks.add(args['data'] as Uint8List);
          return null;
        case 'readUsb':
          return Uint8List.fromList(List<int>.filled(32, 0x80));
        case 'disconnectUsb':
          return null;
      }
      return null;
    });

    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(classicBtChannel, null);
      messenger.setMockMethodCallHandler(mockUsbChannel, null);
    });

    // 1. Verify macOS Bluetooth Classic discovery via flutter_classic_bluetooth
    final btDevices = await MacosBluetoothDiscoveryService()
        .discover(timeout: const Duration(milliseconds: 200))
        .toList();
    expect(btDevices, isNotEmpty);
    expect(btDevices.first.modelName, 'QL-1110NWB');
    expect(btDevices.first.identifier, '00:80:77:11:10:AA');
    expect(btDevices.first.portType, PrinterPortType.bluetoothClassic);

    // 2. Verify macOS USB discovery via IOKit device lister
    final usbDevices = await MacosUsbDiscoveryService(
      deviceLister: () async => <Map<String, dynamic>>[
        <String, dynamic>{
          'deviceName': 'iokit://0x04f9:0x20a8@0x14100000',
          'vendorId': 0x04f9,
          'productId': 0x20a8,
          'locationId': 0x14100000,
          'productName': 'QL-1110NWB',
          'serialNumber': 'A1B2C3D4',
        },
      ],
    ).discover().toList();
    expect(usbDevices, hasLength(1));
    expect(usbDevices.single.modelName, 'QL-1110NWB');
    expect(usbDevices.single.identifier, 'iokit://0x04f9:0x20a8@0x14100000');
    expect(usbDevices.single.portType, PrinterPortType.usb);

    // 3. Verify macOS RFCOMM delegate via flutter_classic_bluetooth (including multiple open/close cycles)
    for (int cycle = 0; cycle < 2; cycle++) {
      final rfcommDelegate =
          MacosRfcommEndpointDelegate.fromDiscovered(btDevices.first);
      await rfcommDelegate.open();
      expect(rfcommDelegate.isOpen, isTrue);
      expect(rfcommDelegate.activeChannel, 1);
      await rfcommDelegate
          .writeBytes(Uint8List.fromList(const <int>[0x1B, 0x40]));
      await rfcommDelegate.close();
      expect(rfcommDelegate.isOpen, isFalse);
    }
    expect(writtenRfcommChunks, hasLength(2));

    // 4. Verify macOS USB delegate
    final usbDelegate = MacosUsbDeviceDelegate.fromDiscovered(
      usbDevices.single,
      channel: mockUsbChannel,
    );
    await usbDelegate.open();
    expect(usbDelegate.isOpen, isTrue);
    await usbDelegate
        .bulkTransferOut(Uint8List.fromList(const <int>[0x1B, 0x69, 0x53]));
    expect(writtenUsbChunks, hasLength(1));
    final statusReply = await usbDelegate.bulkTransferIn(32);
    expect(statusReply, hasLength(32));
    await usbDelegate.close();
    expect(usbDelegate.isOpen, isFalse);

    // 5. Verify macOS BLE delegate factory construction for flutter_blue_plus (CoreBluetooth)
    final bleDelegate = MacosBleGattDeviceDelegate.fromDiscovered(
      const DiscoveredPrinter(
        modelName: 'RJ-4250WB_50EC',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'localName': 'RJ-4250WB_50EC',
          'macAddress': 'DC:0D:30:42:50:EC',
        },
      ),
    );
    expect(bleDelegate.macAddress, 'DC:0D:30:42:50:EC');
    expect(bleDelegate.localName, 'RJ-4250WB_50EC');
  });

  testWidgets('macOS UI mode works end-to-end across Bluetooth and IOKit USB',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isMacOSOverride: true),
    );

    // Default QL-1110NWB on macOS Bluetooth
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated macOS BT)'), findsOneWidget);

    // Switch to USB mode on macOS
    await tester.tap(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated macOS USB)'), findsOneWidget);
    expect(
        find.textContaining('Device: iokit://0x04f9:0x20a8'), findsOneWidget);
  });

  test(
      'iOS discovery adapters and transport delegates use flutter_classic_bluetooth MFi ExternalAccessory, permission_handler, and flutter_blue_plus',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    const classicBtChannel =
        MethodChannel('flutter_classic_bluetooth/methods');
    const permissionChannel =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const mockIosUsbChannel =
        MethodChannel('another_brother_native/ios_usb_mock');

    final writtenRfcommChunks = <Uint8List>[];
    final writtenUsbChunks = <Uint8List>[];
    final requestedPermissionSets = <List<int>>[];

    messenger.setMockMethodCallHandler(permissionChannel,
        (MethodCall call) async {
      if (call.method == 'requestPermissions') {
        final perms = (call.arguments as List<Object?>).cast<int>();
        requestedPermissionSets.add(perms);
        return <int, int>{
          for (final p in perms) p: 1,
        };
      }
      return null;
    });

    messenger.setMockMethodCallHandler(classicBtChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'getPairedDevices':
          return <Map<String, Object?>>[
            <String, Object?>{
              'address': '00:80:77:11:10:AA',
              'name': 'QL-1110NWB',
              'bondState': 'bonded',
              'type': 'unknown',
              'uuids': <String>['com.brother.ptcbp'],
            },
          ];
        case 'connect':
          final args = call.arguments as Map<Object?, Object?>;
          return <String, Object?>{
            'id': 1,
            'address': args['address'],
          };
        case 'write':
          final args = call.arguments as Map<Object?, Object?>;
          writtenRfcommChunks.add(args['data'] as Uint8List);
          return null;
        case 'disconnect':
          return null;
      }
      return null;
    });

    messenger.setMockMethodCallHandler(mockIosUsbChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'connectUsb':
          return true;
        case 'writeUsb':
          final args = call.arguments as Map<Object?, Object?>;
          writtenUsbChunks.add(args['data'] as Uint8List);
          return null;
        case 'readUsb':
          return Uint8List.fromList(List<int>.filled(32, 0x80));
        case 'disconnectUsb':
          return null;
      }
      return null;
    });

    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(permissionChannel, null);
      messenger.setMockMethodCallHandler(classicBtChannel, null);
      messenger.setMockMethodCallHandler(mockIosUsbChannel, null);
    });

    // 1. Verify iOS Bluetooth Classic (MFi ExternalAccessory) discovery
    final btDevices = await IosBluetoothDiscoveryService()
        .discover(timeout: const Duration(milliseconds: 200))
        .toList();
    expect(requestedPermissionSets, isNotEmpty);
    expect(btDevices, hasLength(1));
    expect(btDevices.single.modelName, 'QL-1110NWB');
    expect(btDevices.single.identifier, '00:80:77:11:10:AA');
    expect(
      btDevices.single.metadata['mfiProtocol'],
      'com.brother.ptcbp',
    );
    expect(btDevices.single.portType, PrinterPortType.bluetoothClassic);

    // 2. Verify iOS USB / ExternalAccessory discovery
    final usbDevices = await IosUsbDiscoveryService().discover().toList();
    expect(usbDevices, hasLength(1));
    expect(usbDevices.single.modelName, 'QL-1110NWB');
    expect(usbDevices.single.identifier, '00:80:77:11:10:AA');
    expect(usbDevices.single.portType, PrinterPortType.usb);

    // 3. Verify iOS MFi RFCOMM delegate via flutter_classic_bluetooth
    for (int cycle = 0; cycle < 2; cycle++) {
      final rfcommDelegate =
          IosRfcommEndpointDelegate.fromDiscovered(btDevices.single);
      expect(rfcommDelegate.mfiProtocol, 'com.brother.ptcbp');
      await rfcommDelegate.open();
      expect(rfcommDelegate.isOpen, isTrue);
      await rfcommDelegate
          .writeBytes(Uint8List.fromList(const <int>[0x1B, 0x40]));
      await rfcommDelegate.close();
      expect(rfcommDelegate.isOpen, isFalse);
    }
    expect(writtenRfcommChunks, hasLength(2));

    // 4. Verify iOS USB delegate
    final usbDelegate = IosUsbDeviceDelegate.fromDiscovered(
      usbDevices.single,
      channel: mockIosUsbChannel,
    );
    await usbDelegate.open();
    expect(usbDelegate.isOpen, isTrue);
    await usbDelegate
        .bulkTransferOut(Uint8List.fromList(const <int>[0x1B, 0x69, 0x53]));
    expect(writtenUsbChunks, hasLength(1));
    final statusReply = await usbDelegate.bulkTransferIn(32);
    expect(statusReply, hasLength(32));
    await usbDelegate.close();
    expect(usbDelegate.isOpen, isFalse);

    // 5. Verify iOS BLE delegate factory construction for flutter_blue_plus (CoreBluetooth)
    final bleDelegate = IosBleGattDeviceDelegate.fromDiscovered(
      const DiscoveredPrinter(
        modelName: 'RJ-4250WB_50EC',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'localName': 'RJ-4250WB_50EC',
          'macAddress': 'DC:0D:30:42:50:EC',
        },
      ),
    );
    expect(bleDelegate.macAddress, 'DC:0D:30:42:50:EC');
    expect(bleDelegate.localName, 'RJ-4250WB_50EC');
  });

  testWidgets('iOS UI mode and compact mobile viewport work end-to-end',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(540, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isIOSOverride: true),
    );

    // Default QL-1110NWB on iOS Bluetooth
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated iOS BT)'), findsOneWidget);

    // Switch to USB mode on iOS
    await tester.ensureVisible(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated iOS USB)'), findsOneWidget);
    expect(find.textContaining('Device: ea://0x04f9:0x20a8'), findsOneWidget);
  });

  test(
      'iOS Bluetooth and USB discovery services surface PlatformException instead of swallowing errors',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    const classicBtChannel =
        MethodChannel('flutter_classic_bluetooth/methods');
    messenger.setMockMethodCallHandler(classicBtChannel,
        (MethodCall call) async {
      if (call.method == 'getPairedDevices') {
        throw PlatformException(
          code: 'UNSUPPORTED',
          message: 'ExternalAccessory unavailable',
        );
      }
      return null;
    });

    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(classicBtChannel, null);
    });

    await expectLater(
      IosBluetoothDiscoveryService().discover().toList(),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('ExternalAccessory unavailable'),
        ),
      ),
    );
    await expectLater(
      IosUsbDiscoveryService().discover().toList(),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('ExternalAccessory unavailable'),
        ),
      ),
    );
  });

  testWidgets(
      'iOS USB scan shows explicit unsupported message and surfaces discovery errors',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(540, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const classicBtChannel =
        MethodChannel('flutter_classic_bluetooth/methods');

    bool failDiscovery = false;
    messenger.setMockMethodCallHandler(classicBtChannel,
        (MethodCall call) async {
      if (call.method == 'getPairedDevices') {
        if (failDiscovery) {
          throw PlatformException(
            code: 'EA_ERROR',
            message: 'Simulated EA failure',
          );
        }
        return <Map<String, Object?>>[];
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(classicBtChannel, null);
    });

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isIOSOverride: true),
    );

    await tester.ensureVisible(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('USB'));
    await tester.pump();

    final scanButton = find.widgetWithIcon(FilledButton, Icons.usb);
    await tester.ensureVisible(scanButton);
    await tester.tap(scanButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.textContaining('Wired USB/OTG printing is not supported on iOS'),
      findsOneWidget,
    );

    failDiscovery = true;
    await tester.tap(scanButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.textContaining('Simulated EA failure'),
      findsOneWidget,
    );
  });

  test(
      'Windows discovery adapters and transport delegates use flutter_classic_bluetooth, permission_handler, usbprint.sys, and flutter_blue_plus',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    const classicBtChannel =
        MethodChannel('flutter_classic_bluetooth/methods');
    const permissionChannel =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const mockWindowsUsbChannel =
        MethodChannel('another_brother_native/windows_usb_mock');

    final writtenRfcommChunks = <Uint8List>[];
    final writtenUsbChunks = <Uint8List>[];
    final requestedPermissionSets = <List<int>>[];

    messenger.setMockMethodCallHandler(permissionChannel,
        (MethodCall call) async {
      if (call.method == 'requestPermissions') {
        final perms = (call.arguments as List<Object?>).cast<int>();
        requestedPermissionSets.add(perms);
        return <int, int>{
          for (final p in perms) p: 1,
        };
      }
      return null;
    });

    messenger.setMockMethodCallHandler(classicBtChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'getPairedDevices':
          return <Map<String, Object?>>[
            <String, Object?>{
              'address': '00:80:77:11:10:AA',
              'name': 'QL-1110NWB',
              'bondState': 'bonded',
              'type': 'classic',
              'uuids': <String>[],
            },
          ];
        case 'startDiscovery':
        case 'stopDiscovery':
          return null;
        case 'connect':
          final args = call.arguments as Map<Object?, Object?>;
          return <String, Object?>{
            'id': 1,
            'address': args['address'],
          };
        case 'write':
          final args = call.arguments as Map<Object?, Object?>;
          writtenRfcommChunks.add(args['data'] as Uint8List);
          return null;
        case 'disconnect':
          return null;
      }
      return null;
    });

    messenger.setMockMethodCallHandler(mockWindowsUsbChannel,
        (MethodCall call) async {
      switch (call.method) {
        case 'connectUsb':
          return true;
        case 'writeUsb':
          final args = call.arguments as Map<Object?, Object?>;
          writtenUsbChunks.add(args['data'] as Uint8List);
          return null;
        case 'readUsb':
          return Uint8List.fromList(List<int>.filled(32, 0x80));
        case 'disconnectUsb':
          return null;
      }
      return null;
    });

    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(permissionChannel, null);
      messenger.setMockMethodCallHandler(classicBtChannel, null);
      messenger.setMockMethodCallHandler(mockWindowsUsbChannel, null);
    });

    // 1. Verify Windows Bluetooth Classic discovery via flutter_classic_bluetooth + permission_handler
    final btDevices = await WindowsBluetoothDiscoveryService()
        .discover(timeout: const Duration(milliseconds: 200))
        .toList();
    expect(requestedPermissionSets, isNotEmpty);
    expect(btDevices, isNotEmpty);
    expect(btDevices.first.modelName, 'QL-1110NWB');
    expect(btDevices.first.identifier, '00:80:77:11:10:AA');
    expect(btDevices.first.portType, PrinterPortType.bluetoothClassic);

    // 2. Verify Windows USB discovery via usbprint.sys device lister
    final expectedUsbPath =
        WindowsUsbDiscoveryService.buildUsbPrintSymbolicLink(
      vidHex: '04f9',
      pidHex: '20a8',
      serial: 'A1B2C3D4',
    );
    final usbDevices = await WindowsUsbDiscoveryService(
      deviceLister: () async => <Map<String, dynamic>>[
        <String, dynamic>{
          'vendorId': 0x04f9,
          'productId': 0x20a8,
          'productName': 'QL-1110NWB',
          'serialNumber': 'A1B2C3D4',
        },
      ],
    ).discover().toList();
    expect(usbDevices, hasLength(1));
    expect(usbDevices.single.modelName, 'QL-1110NWB');
    expect(usbDevices.single.identifier, expectedUsbPath);
    expect(usbDevices.single.portType, PrinterPortType.usb);

    // 2b. Verify composite Brother USB pnputil parsing preserves &MI_00 and filters out
    // non-printer composite parent (usb.inf) and problem vendor (MI_01) nodes.
    const samplePnpOutput = '''
Instance ID:                USB\\VID_04F9&PID_20A8&MI_01\\8&22338022&0&c001
Device Description:         QL-1110NWB
Status:                     Problem

Instance ID:                USB\\VID_04F9&PID_20A8&MI_00\\8&22338022&0&0000
Device Description:         Brother QL-1110NWB
Status:                     Started
Driver Name:                usbprint.inf
Interfaces:
    Interface Path:         \\\\?\\USB#VID_04F9&PID_20A8&MI_00#8&22338022&0&0000#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}

Instance ID:                USB\\VID_04F9&PID_20A8\\000K1Z477102
Device Description:         USB Composite Device
Status:                     Started
Driver Name:                usb.inf
''';
    final parsedPnp =
        WindowsUsbDiscoveryService.parseWindowsPnpUsbOutput(samplePnpOutput);
    expect(parsedPnp, hasLength(1));
    expect(
      parsedPnp.single['deviceName'],
      r'\\?\USB#VID_04F9&PID_20A8&MI_00#8&22338022&0&0000#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
    );
    expect(parsedPnp.single['productName'], 'QL-1110NWB');
    expect(
      WindowsUsbDeviceDelegate.candidateDevicePaths(
        r'\\?\usb#vid_04f9&pid_20a8#8&22338022&0&0000#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
      ),
      contains(
        r'\\?\usb#vid_04f9&pid_20a8&mi_00#8&22338022&0&0000#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
      ),
    );
    final ippJobPacket = WindowsUsbDeviceDelegate.buildIppPrintJobRequest(
      Uint8List.fromList(const <int>[0x1B, 0x40, 0x1A]),
    );
    expect(
      String.fromCharCodes(ippJobPacket.take(64)),
      startsWith('POST /ipp/print HTTP/1.1\r\n'),
    );

    // 2c. Verify IPP Get-Printer-Attributes status parsing overrides selected
    // paper template with actual physical media loaded in the printer (so wrong
    // paper selection fails with ERROR_WRONG_LABEL).
    final wrong62mmTemplate = Uint8List(32)
      ..[0] = 0x80
      ..[1] = 0x20
      ..[2] = 0x42
      ..[3] = 0x34
      ..[4] = 0x44 // QL-1110NWB
      ..[10] = 62 // Selected W62 (62mm)
      ..[11] = 0x0A;
    final sampleIppResp = Uint8List.fromList(<int>[
      ...'HTTP/1.1 200 OK\r\nContent-Type: application/ipp\r\n\r\n'.codeUnits,
      0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, // IPP 2.0 OK
      0x04, // printer-attributes-tag
      0x44, // keyword
      0x00, 0x0B, ...'media-ready'.codeUnits,
      0x00, 0x14, ...'roll_current_103x0mm'.codeUnits,
      0x03, // end-of-attributes-tag
    ]);
    final parsedIppStatus =
        WindowsUsbDeviceDelegate.parseIppResponseToBrotherStatus(
      sampleIppResp,
      baseTemplate: wrong62mmTemplate,
    );
    expect(parsedIppStatus[10], 103);
    expect(parsedIppStatus[11], 0x0A);
    expect(parsedIppStatus[17], 0);

    // 3. Verify Windows RFCOMM delegate via flutter_classic_bluetooth (including multiple open/close cycles)
    for (int cycle = 0; cycle < 2; cycle++) {
      final rfcommDelegate =
          WindowsRfcommEndpointDelegate.fromDiscovered(btDevices.first);
      await rfcommDelegate.open();
      expect(rfcommDelegate.isOpen, isTrue);
      expect(rfcommDelegate.activeChannel, 1);
      await rfcommDelegate
          .writeBytes(Uint8List.fromList(const <int>[0x1B, 0x40]));
      await rfcommDelegate.close();
      expect(rfcommDelegate.isOpen, isFalse);
    }
    expect(writtenRfcommChunks, hasLength(2));

    // 4. Verify Windows USB delegate
    final usbDelegate = WindowsUsbDeviceDelegate.fromDiscovered(
      usbDevices.single,
      channel: mockWindowsUsbChannel,
    );
    await usbDelegate.open();
    expect(usbDelegate.isOpen, isTrue);
    await usbDelegate
        .bulkTransferOut(Uint8List.fromList(const <int>[0x1B, 0x69, 0x53]));
    expect(writtenUsbChunks, hasLength(1));
    final statusReply = await usbDelegate.bulkTransferIn(32);
    expect(statusReply, hasLength(32));
    await usbDelegate.close();
    expect(usbDelegate.isOpen, isFalse);

    // 5. Verify Windows BLE delegate factory construction for flutter_blue_plus (WinRT)
    final bleDelegate = WindowsBleGattDeviceDelegate.fromDiscovered(
      const DiscoveredPrinter(
        modelName: 'RJ-4250WB_50EC',
        identifier: 'DC:0D:30:42:50:EC',
        portType: PrinterPortType.ble,
        metadata: <String, dynamic>{
          'localName': 'RJ-4250WB_50EC',
          'macAddress': 'DC:0D:30:42:50:EC',
        },
      ),
    );
    expect(bleDelegate.macAddress, 'DC:0D:30:42:50:EC');
    expect(bleDelegate.localName, 'RJ-4250WB_50EC');
  });

  testWidgets('Windows UI mode works end-to-end across Bluetooth and usbprint.sys USB',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const BrotherLinuxExampleApp(isWindowsOverride: true),
    );

    // Default QL-1110NWB on Windows Bluetooth
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated Windows BT)'), findsOneWidget);

    // Switch to USB mode on Windows
    await tester.tap(find.text('USB'));
    await tester.pump();
    await tester.tap(find.text('Add Simulated QL-1110NWB'));
    await tester.pump();
    expect(find.text('QL-1110NWB (Simulated Windows USB)'), findsOneWidget);
    expect(
      find.textContaining(
        r'Device: \\?\usb#vid_04f9&pid_20a8#0000#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
      ),
      findsOneWidget,
    );
  });
}
