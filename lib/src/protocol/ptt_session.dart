import 'dart:convert';
import 'dart:typed_data';
import '../ports/printer_transport.dart';

/// P-Touch Template (PTT) Command Session & Protocol Builder.
///
/// Replaces:
/// - `initPTTCommandJNI` (`0x001a98d0` / `0x001aa600`) -> `TemplatePrint::initPTTCommand`
/// - `replaceTextJNI` (`0x001a9980` / `0x001aa6a0`) -> `TemplatePrint::replaceText`
/// - `replaceTextIndexJNI` (`0x001a9b00` / `0x001aa780`)
/// - `replaceTextNameJNI` (`0x001a9cb0` / `0x001aa870`)
/// - `printPTTCommandJNI` (`0x001a9e70` / `0x001aa9a0`) -> `TemplatePrint::printPTTCommand`
/// - `addToPTTCommandJNI` (`0x001aa030` / `0x001aaa80`)
class TemplatePrintSettings {
  final int templateKey;
  final int copies;
  final bool autoCut;
  final bool halfCut;
  final bool chainPrint;

  const TemplatePrintSettings({
    required this.templateKey,
    this.copies = 1,
    this.autoCut = true,
    this.halfCut = false,
    this.chainPrint = false,
  });
}

/// Stateful builder and session for P-Touch Template (`^II`, `^TS`, `^ON`, `^DI`, `^CN`, `^FF`)
/// command streams.
class PttSession {
  final BytesBuilder _buffer = BytesBuilder();
  int? _activeTemplateId;

  /// Current accumulated PTT command bytes.
  Uint8List get commandBytes => _buffer.toBytes();

  /// Active template ID initialized via [initialize].
  int? get activeTemplateId => _activeTemplateId;

  /// Initializes a P-Touch Template session (`initPTTCommandJNI`).
  ///
  /// Emits `^II` (Initialize) + `^TS` + 3-digit ASCII template number (e.g. `^TS001`).
  void initialize(int templateId, {TemplatePrintSettings? settings}) {
    if (templateId < 1 || templateId > 999) {
      throw RangeError.range(templateId, 1, 999, 'templateId');
    }
    _buffer.clear();
    _activeTemplateId = templateId;
    // ^II (Initialize template mode)
    _buffer.add(ascii.encode('^II'));
    // ^TSnnn (Template Select)
    final idStr = templateId.toString().padLeft(3, '0');
    _buffer.add(ascii.encode('^TS$idStr'));
    if (settings != null && settings.copies > 1) {
      final copiesStr = settings.copies.clamp(1, 999).toString().padLeft(3, '0');
      _buffer.add(ascii.encode('^CN$copiesStr'));
    }
  }

  /// Replaces text in the current sequential template object (`replaceTextJNI`).
  ///
  /// Emits `^DI` + 2-byte Little-Endian length + raw text bytes.
  void replaceText(String text, {Encoding encoding = latin1}) {
    replaceTextBytes(Uint8List.fromList(encoding.encode(text)));
  }

  /// Replaces text in the current sequential template object using raw bytes.
  void replaceTextBytes(Uint8List textBytes) {
    final len = textBytes.length;
    _buffer.add(ascii.encode('^DI'));
    _buffer.addByte(len & 0xFF);
    _buffer.addByte((len >> 8) & 0xFF);
    _buffer.add(textBytes);
  }

  /// Replaces text in a template object selected by 1-based [objectIndex] (`replaceTextIndexJNI`).
  ///
  /// Emits `^OS` + 2-digit index + `^DI` + 2-byte LE length + text bytes.
  void replaceTextByIndex(
    int objectIndex,
    String text, {
    Encoding encoding = latin1,
  }) {
    if (objectIndex < 1 || objectIndex > 99) {
      throw RangeError.range(objectIndex, 1, 99, 'objectIndex');
    }
    final idxStr = objectIndex.toString().padLeft(2, '0');
    _buffer.add(ascii.encode('^OS$idxStr'));
    replaceText(text, encoding: encoding);
  }

  /// Replaces text in a template object selected by [objectName] (`replaceTextNameJNI`).
  ///
  /// Emits `^ON` + [objectName] + `0x00` + `^DI` + 2-byte LE length + text bytes.
  void replaceTextByName(
    String objectName,
    String text, {
    Encoding encoding = latin1,
  }) {
    _buffer.add(ascii.encode('^ON'));
    _buffer.add(encoding.encode(objectName));
    _buffer.addByte(0x00); // Null terminator for object name
    replaceText(text, encoding: encoding);
  }

  /// Appends raw ESC/P or PTT template command bytes directly (`addToPTTCommandJNI`).
  void appendRaw(List<int> rawBytes) {
    _buffer.add(rawBytes);
  }

  /// Finalizes the PTT stream by appending the `^FF` print trigger command and returns
  /// the complete binary command packet.
  Uint8List buildPrintPayload() {
    final out = BytesBuilder()
      ..add(_buffer.toBytes())
      ..add(ascii.encode('^FF'));
    return out.toBytes();
  }

  /// Issues the PTT trigger print command (`^FF`) over [transport] (`printPTTCommandJNI`).
  Future<Uint8List> print(PrinterTransport transport) async {
    final payload = buildPrintPayload();
    await transport.write(payload);
    return payload;
  }
}

