/// Pure-Dart Brother Mobile & Industrial Printer SDK.
///
/// A complete, thread-safe, cross-platform replacement for `libcreatedata.so`
/// supporting P-Touch (PT), Quick Label (QL), RuggedJet (RJ), Thermal Desktop (TD),
/// PocketJet (PJ), and MPrint (MW) printers.
library;

// Core Math, Extensions, Checksums, Custom Paper, Model Registry, Status Parser
export 'src/core/c_parity_extensions.dart';
export 'src/core/checksum.dart';
export 'src/core/custom_paper.dart';
export 'src/core/model_registry.dart';
export 'src/core/status_parser.dart';

// Imaging, Halftoning, Dithering, Color LUTs, File Decoding
export 'src/imaging/color_lut.dart';
export 'src/imaging/halftone.dart';
export 'src/imaging/image_file_decoder.dart';

// Protocol Command Creator, Raster Compressors (PackBits & Mode 9), PTT Templates
export 'src/protocol/command_creator.dart';
export 'src/protocol/ptt_session.dart';
export 'src/protocol/raster_compressor.dart';

// Hexagonal Ports (Abstract Interfaces)
export 'src/ports/printer_discovery.dart';
export 'src/ports/printer_logger.dart';
export 'src/ports/printer_transport.dart';

// Transport Adapters (TCP dart:io, Wi-Fi + SNMP, BLE, Serial/USB, In-Memory Mock)
export 'src/adapters/mock_printer_transport.dart';
export 'src/adapters/plugin_transport_adapters.dart';
export 'src/adapters/snmp_printer_client.dart';
export 'src/adapters/tcp_printer_transport.dart';
export 'src/adapters/wifi_printer_transport.dart';

// Domain Orchestrators & Hardware Capability Specifications
export 'src/domain/device_managers.dart';
export 'src/domain/printer_session.dart';
export 'src/domain/printer_spec.dart';
