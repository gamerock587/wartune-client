import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DebugLevel { log, info, warn, error, debug, socket, network, ruffle }

class DebugEntry {
  const DebugEntry({
    required this.level,
    required this.message,
    required this.timestamp,
  });

  final DebugLevel level;
  final String message;
  final DateTime timestamp;

  static DebugLevel _parseLevel(String s) {
    switch (s) {
      case 'error':
        return DebugLevel.error;
      case 'warn':
      case 'warning':
        return DebugLevel.warn;
      case 'info':
        return DebugLevel.info;
      case 'debug':
        return DebugLevel.debug;
      default:
        return DebugLevel.log;
    }
  }

  factory DebugEntry.fromJson(
    Map<String, dynamic> json, {
    DebugLevel? forceLevel,
  }) {
    return DebugEntry(
      level: forceLevel ?? _parseLevel(json['level'] as String? ?? 'log'),
      message: json['message'] as String? ?? '',
      timestamp: DateTime.fromMillisecondsSinceEpoch(
        (json['ts'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

class DebugNotifier extends Notifier<List<DebugEntry>> {
  static const int _maxEntries = 500;

  @override
  List<DebugEntry> build() => [];

  void add(DebugEntry entry) {
    final next = [...state, entry];
    state = next.length > _maxEntries
        ? next.sublist(next.length - _maxEntries)
        : next;
  }

  void clear() => state = [];
}

final debugProvider =
    NotifierProvider<DebugNotifier, List<DebugEntry>>(DebugNotifier.new);
