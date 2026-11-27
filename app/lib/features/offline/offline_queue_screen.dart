import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/session.dart';

/// The offline queue: every unsynced signed transaction, with a manual Sync now.
/// Auto-sync happens whenever the dashboard is opened with network available.
///
/// Sync outcome handling (the fix for the "it does not sync" bug):
///  - APPLIED / DUPLICATE items are removed from the queue;
///  - REJECTED items marked retryable STAY queued and retry next time;
///    (cross-terminal items are applied immediately now - the sync accepts
///    them out of order, so a second POS no longer blocks on this queue)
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

  @override
  void initState() {
    super.initState();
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
      final items = await session.db.pendingTxns();
      if (items.isEmpty) {
        setState(() => _summary = 'Queue is empty.');
        return;
      }
      final resp = await session.api
          .sync(session.deviceId!, items.map((t) => t.toSyncJson()).toList());

      final removeKeys = <String>[];
      final buffer = StringBuffer(
          'Synced: ${resp.applied} applied, ${resp.duplicates} duplicates'
          ', ${resp.rejected} rejected.');
      for (final r in resp.results) {
        if (r.status == 'APPLIED' || r.status == 'DUPLICATE') {
          removeKeys.add(r.idempotencyKey);
        } else if (r.retryable) {
          // keep it queued; it applies once the other terminal's items land
          buffer.write('\n- ...: ${r.status} (kept for retry - another '
              'terminal has earlier pending items for this wallet)');
        } else {
          // permanently rejected: drop from the active queue (recorded below);
          // the server never debited it, and the card's balance self-corrects
          // on the next server-authorized write.
          removeKeys.add(r.idempotencyKey);
        }
      }
      await session.db.deletePending(removeKeys);
      await session.db.recordRejected(resp.results
          .where((r) =>
              r.status != 'APPLIED' &&
              r.status != 'DUPLICATE' &&
              !r.retryable)
          .map((r) => RejectedTxn(
                idempotencyKey: r.idempotencyKey,
                walletCode: _walletCodeOf(items, r.idempotencyKey),
                amountPaise: _amountOf(items, r.idempotencyKey),
                reason: '${r.status}${r.message == null ? '' : ': ${r.message}'}',
                rejectedAt: DateTime.now().toIso8601String(),
              ))
          .toList());
      await _load();

      final rejected = resp.results
          .where((r) => r.status.startsWith('REJECTED') && !r.retryable)
          .toList();
      for (final r in rejected) {
        buffer.write(
            '\n- ${r.idempotencyKey.substring(0, 8)}...: ${r.status} ${r.message ?? ''}');
      }
      if (resp.results.any((r) => r.status == 'REJECTED_ROLLBACK')) {
        buffer.write(
            '\nWARNING: rollback detected - the affected wallet was FROZEN by the server.');
      }
      setState(() => _summary = buffer.toString());
    } catch (e) {
      setState(() => _summary = 'Sync failed (offline?): $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _walletCodeOf(List<PendingTxn> items, String key) {
    for (final t in items) {
      if (t.idempotencyKey == key) return t.walletCode;
    }
    return '?';
  }

  static int _amountOf(List<PendingTxn> items, String key) {
    for (final t in items) {
      if (t.idempotencyKey == key) return t.amountPaise;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Offline queue')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Text('${_items.length} unsynced transaction(s), total '
                      'Rs ${(_items.fold<int>(0, (s, t) => s + t.amountPaise) / 100).toStringAsFixed(2)}'),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _syncNow,
                  icon: const Icon(Icons.cloud_sync),
                  label: const Text('Sync now'),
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
