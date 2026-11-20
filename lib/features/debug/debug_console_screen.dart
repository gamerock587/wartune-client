import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'debug_state.dart';

class DebugConsoleScreen extends ConsumerStatefulWidget {
  const DebugConsoleScreen({super.key});

  @override
  ConsumerState<DebugConsoleScreen> createState() =>
      _DebugConsoleScreenState();
}

class _DebugConsoleScreenState extends ConsumerState<DebugConsoleScreen> {
  bool _autoScroll = true;
  DebugLevel? _filterLevel;
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────

  static Color _colorFor(DebugLevel level) {
    switch (level) {
      case DebugLevel.error:
        return const Color(0xFFFF5252);
      case DebugLevel.warn:
        return const Color(0xFFFFD740);
      case DebugLevel.socket:
        return const Color(0xFFFF6E40);
      case DebugLevel.network:
        return const Color(0xFFFF9800);
      case DebugLevel.ruffle:
        return const Color(0xFF69F0AE);
      case DebugLevel.info:
        return const Color(0xFF40C4FF);
      case DebugLevel.debug:
        return const Color(0xFF9E9E9E);
      default:
        return const Color(0xFFE0E0E0);
    }
  }

  static String _labelFor(DebugLevel level) {
    switch (level) {
      case DebugLevel.error:
        return 'ERR';
      case DebugLevel.warn:
        return 'WRN';
      case DebugLevel.info:
        return 'INF';
      case DebugLevel.debug:
        return 'DBG';
      case DebugLevel.socket:
        return 'SOCK';
      case DebugLevel.network:
        return 'NET';
      case DebugLevel.ruffle:
        return 'RUFL';
      default:
        return 'LOG';
    }
  }

  void _copyAll(List<DebugEntry> entries) {
    final text = entries
        .map((e) =>
            '[${e.timestamp.toIso8601String()}] [${_labelFor(e.level)}] ${e.message}')
        .join('\n');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied to clipboard'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Auto-scroll when new entries arrive.
    ref.listen<List<DebugEntry>>(debugProvider, (_, entries) {
      if (_autoScroll && _scroll.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    });

    final entries = ref.watch(debugProvider);
    final filtered = _filterLevel == null
        ? entries
        : entries.where((e) => e.level == _filterLevel).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0D0D14),
      appBar: AppBar(
        title: Text(
          'Debug Console (${filtered.length})',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
        ),
        backgroundColor: const Color(0xFF1A1A2E),
        actions: [
          IconButton(
            icon: Icon(
              _autoScroll
                  ? Icons.vertical_align_bottom
                  : Icons.pause_circle_outline,
            ),
            tooltip: _autoScroll ? 'Auto-scroll ON' : 'Auto-scroll OFF',
            onPressed: () => setState(() => _autoScroll = !_autoScroll),
          ),
          IconButton(
            icon: const Icon(Icons.copy_all),
            tooltip: 'Copy all',
            onPressed: filtered.isEmpty ? null : () => _copyAll(filtered),
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep),
            tooltip: 'Clear',
            onPressed: () => ref.read(debugProvider.notifier).clear(),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: _FilterBar(
            current: _filterLevel,
            onChanged: (lvl) => setState(() => _filterLevel = lvl),
          ),
        ),
      ),
      body: filtered.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.terminal,
                      size: 48, color: Colors.white24),
                  const SizedBox(height: 12),
                  Text(
                    _filterLevel == null
                        ? 'No logs yet. Load the game page.'
                        : 'No entries for this filter.',
                    style: const TextStyle(
                        color: Colors.white38, fontFamily: 'monospace'),
                  ),
                ],
              ),
            )
          : ListView.builder(
              controller: _scroll,
              itemCount: filtered.length,
              itemBuilder: (ctx, i) {
                final e = filtered[i];
                return _LogRow(
                  entry: e,
                  color: _colorFor(e.level),
                  label: _labelFor(e.level),
                );
              },
            ),
    );
  }
}

// ── Filter bar ───────────────────────────────────────────────────────────────

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.current, required this.onChanged});

  final DebugLevel? current;
  final void Function(DebugLevel?) onChanged;

  static const _items = [
    (null, 'All'),
    (DebugLevel.error, 'ERR'),
    (DebugLevel.warn, 'WRN'),
    (DebugLevel.socket, 'SOCK'),
    (DebugLevel.network, 'NET'),
    (DebugLevel.ruffle, 'RUFL'),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: _items.map((item) {
          final (lvl, label) = item;
          final selected = current == lvl;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilterChip(
              label: Text(
                label,
                style: const TextStyle(
                    fontSize: 11, fontFamily: 'monospace'),
              ),
              selected: selected,
              onSelected: (_) => onChanged(lvl),
              visualDensity: VisualDensity.compact,
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ── Single log row ───────────────────────────────────────────────────────────

class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.entry,
    required this.color,
    required this.label,
  });

  final DebugEntry entry;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = entry.timestamp;
    final time =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.05)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            time,
            style: const TextStyle(
              color: Colors.white38,
              fontSize: 10,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 9,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(
              entry.message,
              style: TextStyle(
                color: color.withValues(alpha: 0.9),
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
