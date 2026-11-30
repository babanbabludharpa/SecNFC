import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/sync_service.dart';

/// The offline queue: every unsynced signed transaction.
///
/// The queue is no longer waiting to be pushed by hand: [SyncService] runs for
/// the whole session and syncs the moment the POS has network again (right
/// after a payment is queued, when the app returns to the foreground, and then
/// every few seconds while items remain). This screen shows the queue, the
/// latest automatic result, and keeps a manual "Sync now" for a forced retry.
///
/// Sync outcome handling:
///  - APPLIED / DUPLICATE items are removed from the queue;
///  - REJECTED items marked retryable STAY queued and retry automatically
///    (cross-terminal items are applied out of order, so a second POS no longer
///    blocks on this queue);
///  - permanently rejected items are dropped from the active queue and kept
///    only in a local "rejected" list with the server's reason. Left queued,
///    they would block the wallet's offline exposure on this device forever
///    and re-freeze a wallet after every admin unfreeze.
class OfflineQueueScreen extends StatefulWidget {
  const OfflineQueueScreen({super.key});

  @override
  State<OfflineQueueScreen> createState() => _OfflineQueueScreenState();
}

class _OfflineQueueScreenState extends State<OfflineQueueScreen> {
  List<PendingTxn> _items = [];
  bool _busy = false;
  String? _summary;
  SyncService? _sync;

  @override
  void initState() {
    super.initState();
    _load();
    // Follow the background sync so this list shrinks by itself the moment the
    // POS is back online, without pulling to refresh.
    final sync = context.read<Session>().sync;
    _sync = sync..addListener(_onSyncChanged);
    sync.refreshPending();
    sync.kick();
  }

  @override
  void dispose() {
    _sync?.removeListener(_onSyncChanged);
    super.dispose();
  }

  void _onSyncChanged() {
    if (!mounted) return;
    final note = _sync?.lastNote;
    if (note != null && !_busy) {
      setState(() => _summary = note);
    }
    _load();
  }

  Future<void> _load() async {
    final items = await context.read<Session>().db.pendingTxns();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _syncNow() async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      setState(() => _summary = 'Device not enrolled.');
      return;
    }
    setState(() => _busy = true);
    try {
      final report = await session.sync.flush(force: true);
      if (!mounted) return;
      setState(() {
        if (report == null) {
          _summary = session.sync.lastNote ??
              'Sync failed (offline). The POS retries automatically when it is '
                  'back online.';
        } else if (report.didSomething || report.kept > 0) {
          _summary = report.summary;
        } else {
          _summary = 'Queue is empty. All payments are synced.';
        }
      });
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Offline queue')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                          '${_items.length} unsynced transaction(s), total '
                          'Rs ${(_items.fold<int>(0, (s, t) => s + t.amountPaise) / 100).toStringAsFixed(2)}'),
                    ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _syncNow,
                      icon: const Icon(Icons.cloud_sync),
                      label: const Text('Sync now'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Syncs automatically - queued payments are pushed the moment '
                  'this POS has network again.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (_summary != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_summary!,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ),
            ),
          Expanded(
            child: _items.isEmpty
                ? const Center(
                    child: Text('Nothing queued. All payments are synced.'))
                : ListView.builder(
                    itemCount: _items.length,
                    itemBuilder: (_, i) {
                      final t = _items[i];
                      return ListTile(
                        leading: const Icon(Icons.cloud_upload_outlined),
                        title: Text(
                            '${t.walletCode} - Rs ${(t.amountPaise / 100).toStringAsFixed(2)}'),
                        subtitle: Text(
                            '${t.narration.isEmpty ? "no note" : t.narration} - counter ${t.counter}'
                            ' - ${t.createdAtLocal.substring(0, 19)}'),
                        trailing: const Tooltip(
                          message: 'Signed by this POS device key',
                          child: Icon(Icons.verified_user_outlined),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
