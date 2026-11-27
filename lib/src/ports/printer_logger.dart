import 'dart:convert';

/// Log severity level matching `bpes::Logging`.
enum PrinterLogLevel {
  debug(0),
  info(1),
  warning(2),
  error(3),
  none(4);

  final int code;
  const PrinterLogLevel(this.code);
}

/// Structured log entry emitted by [PrinterLogger].
class PrinterLogEntry {
  final DateTime timestamp;
  final PrinterLogLevel level;
  final String message;
  final String? sourceFile;
  final int? sourceLine;

  const PrinterLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
    this.sourceFile,
    this.sourceLine,
  });

  Map<String, dynamic> toJsonMap() => <String, dynamic>{
        'timestamp': timestamp.toIso8601String(),
        'level': level.name,
        'message': message,
        if (sourceFile != null) 'sourceFile': sourceFile,
        if (sourceLine != null) 'sourceLine': sourceLine,
      };

  String toJson() => jsonEncode(toJsonMap());
}

/// Callback signature for global log observers (`ILogCallback`).
typedef PrinterLogCallback = void Function(PrinterLogEntry entry);

/// Central diagnostic logger replacing `bpes::Logging` and:
/// - `setNewGlobalLoggingJNI` (`0x001a55c0`)
/// - `addCallbackGlobalLoggingJNI` (`0x001a57d0`)
/// - `sendLogToGlobalLoggingV3JNI` (`0x001a0860`)
/// - `sendLogToGlobalLoggingV4JNI` (`0x001a0ae0`)
class PrinterLogger {
  PrinterLogLevel _level = PrinterLogLevel.info;
  final List<PrinterLogCallback> _listeners = <PrinterLogCallback>[];

  PrinterLogger({PrinterLogLevel initialLevel = PrinterLogLevel.info})
      : _level = initialLevel;

  /// Current minimum log level.
  PrinterLogLevel get logLevel => _level;

  /// Sets the minimum log level (`setNewGlobalLoggingJNI`).
  void setLogLevel(PrinterLogLevel level) {
    _level = level;
  }

  /// Registers a log listener (`addCallbackGlobalLoggingJNI`).
  void addListener(PrinterLogCallback callback) {
    _listeners.add(callback);
  }

  /// Removes a previously registered log listener.
  void removeListener(PrinterLogCallback callback) {
    _listeners.remove(callback);
  }

  /// Clears all registered log listeners.
  void clearListeners() {
    _listeners.clear();
  }

  /// Emits a structured log message (`sendLogToGlobalLoggingV3JNI` / `V4JNI`).
  void log(
    PrinterLogLevel level,
    String message, {
    String? sourceFile,
    int? sourceLine,
  }) {
    if (level.code < _level.code || _level == PrinterLogLevel.none) return;
    final entry = PrinterLogEntry(
      timestamp: DateTime.now().toUtc(),
      level: level,
      message: message,
      sourceFile: sourceFile,
      sourceLine: sourceLine,
    );
    for (final listener in List<PrinterLogCallback>.of(_listeners)) {
      listener(entry);
    }
  }

  void debug(String message, {String? sourceFile, int? sourceLine}) =>
      log(PrinterLogLevel.debug, message, sourceFile: sourceFile, sourceLine: sourceLine);

  void info(String message, {String? sourceFile, int? sourceLine}) =>
      log(PrinterLogLevel.info, message, sourceFile: sourceFile, sourceLine: sourceLine);

  void warning(String message, {String? sourceFile, int? sourceLine}) =>
      log(PrinterLogLevel.warning, message, sourceFile: sourceFile, sourceLine: sourceLine);

  void error(String message, {String? sourceFile, int? sourceLine}) =>
      log(PrinterLogLevel.error, message, sourceFile: sourceFile, sourceLine: sourceLine);
}

