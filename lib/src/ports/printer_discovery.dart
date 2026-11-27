/// Physical communication transport medium.
enum PrinterPortType {
  tcp,
  ble,
  bluetoothClassic,
  usb,
}

/// Discovered printer endpoint descriptor.
class DiscoveredPrinter {
  final String modelName;
  final String identifier; // IP Address, MAC, BLE UUID, or USB Device ID
  final PrinterPortType portType;
  final Map<String, dynamic> metadata;

  const DiscoveredPrinter({
    required this.modelName,
    required this.identifier,
    required this.portType,
    this.metadata = const <String, dynamic>{},
  });

  @override
  String toString() =>
      'DiscoveredPrinter(modelName: $modelName, identifier: $identifier, portType: $portType)';
}

/// Abstract discovery port for finding Brother printers across physical media.
abstract class PrinterDiscoveryService {
  /// Scans for available Brother printers across physical media.
  Stream<DiscoveredPrinter> discover({
    Duration timeout = const Duration(seconds: 10),
  });
}

