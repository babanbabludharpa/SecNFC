import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tiny always-on trace buffer for the NFC / issue-card flow.
///
/// Every line is mirrored to `debugPrint` with the `[NFC-DBG]` prefix so it
/// shows up in `flutter run` / `adb logcat -s flutter` on debug builds.
/// Release builds strip debugPrint, so the in-memory ring buffer below is
/// what the Link-tag screen displays after a failure - copy it from there
/// and paste it back for diagnosis.
class NfcDbg {
  static const _maxLines = 800;
  static final List<String> _lines = [];
  static int _seq = 0;

  static void log(String message, {String tag = 'APP'}) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final line =
        '$hh:$mm:$ss.$ms #${_seq++} [$tag] $message';
    _lines.add(line);
    if (_lines.length > _maxLines) {
      _lines.removeRange(0, _lines.length - _maxLines);
    }
    debugPrint('[NFC-DBG] $line');
  }

  /// Truncate long values (stack traces, platform maps) for the buffer.
  static String short(Object? o, [int n = 600]) {
    final s = o.toString();
    return s.length <= n ? s : '${s.substring(0, n)}...(truncated)';
  }

  static List<String> get lines => List.unmodifiable(_lines);

  static String get dump => _lines.join('\n');

  static void clear() => _lines.clear();

  static String hex(List<int> bytes, [int max = 64]) {
    final s = StringBuffer();
    for (var i = 0; i < bytes.length && i < max; i++) {
      s.write(bytes[i].toRadixString(16).padLeft(2, '0').toUpperCase());
      if (i < bytes.length - 1 && i < max - 1) s.write(' ');
    }
    if (bytes.length > max) s.write(' ..(+${bytes.length - max}B)');
    return s.toString();
  }
}

/// On-screen panel: the last N trace lines + a copy button.
/// Shown by the Link-tag screen so failures can be reported even from a
/// release APK with no adb attached.
class NfcTracePanel extends StatelessWidget {
  const NfcTracePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = NfcDbg.lines;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      initiallyExpanded: false,
      title: Text('Debug trace (${lines.length} events)'),
      subtitle: const Text(
          'What the app did, step by step. Copy it when reporting a failure.'),
      children: [
        Container(
          height: 240,
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: lines.isEmpty
              ? Center(
                  child: Text('No events yet.',
                      style: TextStyle(color: cs.onSecondaryContainer)))
              : ListView(
                  children: lines
                      .map((l) => Text(l,
                          style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: cs.onSecondaryContainer)))
                      .toList(),
                ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy full trace'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: NfcDbg.dump));
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Trace copied to clipboard')));
            },
          ),
        ),
      ],
    );
  }
}
