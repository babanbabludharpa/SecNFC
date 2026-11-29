import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart' show ApiException;
import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/tag_io.dart';
import '../../core/ui_feedback.dart';

class RechargeScreen extends StatefulWidget {
  final WalletView wallet;
  const RechargeScreen({super.key, required this.wallet});

  @override
  State<RechargeScreen> createState() => _RechargeScreenState();
}

class _RechargeScreenState extends State<RechargeScreen> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String _method = 'CASH';
  bool _busy = false;
  String? _error;
  WalletOpResponse? _result;

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  int? _paise() {
    final text = _amountCtrl.text.trim();
    if (text.isEmpty || !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) {
      return null;
    }
    return (double.parse(text) * 100).round();
  }

  Future<void> _submit() async {
    final paise = _paise();
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter a valid amount, e.g. 250 or 250.50');
      return;
    }
    final session = context.read<Session>();
    if (session.deviceId == null) {
      setState(() => _error = 'Enroll this POS device in Settings first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Tag-counter parity: the server refuses a recharge whose tagCounter is
      // ahead of its own (unsynced offline spends on the card) - writing the
      // post-recharge snapshot onto that card would un-spend offline money and
      // later look like a rollback. Read the card FIRST and send its counter.
      int? tagCounter;
      try {
        final read = await TagIo.readVerified(session);
        tagCounter = read.record.counter;
      } on CardDamagedException catch (e) {
        setState(() => _error =
            'The card needs repair before it can be recharged (${e.message})');
        return;
      } on Exception catch (e) {
        setState(() => _error =
            'Read the card first so the recharge can be parity-checked: $e');
        return;
      }

      final idem = const Uuid().v4();
      WalletOpResponse resp;
      try {
        resp = await session.api.recharge(
            widget.wallet.code, paise, _method, session.deviceId!, idem,
            tagCounter: tagCounter);
      } on ApiException catch (e) {
        if (e.code != 'SYNC_REQUIRED') rethrow;
        // The card holds offline spends this device has not pushed yet. Syncing
        // the queue is exactly what restores counter parity - do it here and
        // retry once instead of sending the cashier to another screen.
        setState(() => _error = 'This card has unsynced offline transactions. '
            'Syncing them now, then retrying the recharge...');
        final synced = await _syncQueue(session);
        if (!synced) rethrow;
        final fresh = await TagIo.readVerified(session);
        resp = await session.api.recharge(
            widget.wallet.code, paise, _method, session.deviceId!, idem,
            tagCounter: fresh.record.counter);
      }
      setState(() {
        _result = resp;
        _error = null;
      });
      if (!mounted) return;
      showSuccess(
          context,
          resp.duplicate
              ? 'This recharge was already applied - no double credit.'
              : 'Rs ${(paise / 100).toStringAsFixed(2)} credited to '
                  '${widget.wallet.code}. New balance Rs '
                  '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}.');
    } on ApiException catch (e) {
      if (e.code == 'SYNC_REQUIRED') {
        setState(() => _error =
            'This card still carries offline spends made on ANOTHER POS. Sync '
            'that POS (or wait for it to sync), then recharge with the card in '
            'hand - the counter must match the server first.');
      } else if (e.code == 'TAG_STALE') {
        setState(() => _error =
            'Card state is older than the server. Refresh the card from the '
            'customer profile (snapshot write), then recharge.');
      } else {
        setState(() => _error = friendlyError(e));
      }
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Push this device's offline queue. Returns true when at least one item was
  /// accepted (that is what advances the server counter towards the card).
  Future<bool> _syncQueue(Session session) async {
    if (session.deviceId == null) return false;
    final items = await session.db.pendingTxns();
    if (items.isEmpty) return false;
    try {
      final resp = await session.api
          .sync(session.deviceId!, items.map((t) => t.toSyncJson()).toList());
      final remove = <String>[];
      for (final r in resp.results) {
        if (r.status == 'APPLIED' || r.status == 'DUPLICATE') {
          remove.add(r.idempotencyKey);
        } else if (!r.retryable) {
          remove.add(r.idempotencyKey);
        }
      }
      await session.db.deletePending(remove);
      await session.db.recordRejected(resp.results
          .where((r) =>
              r.status.startsWith('REJECTED') && !r.retryable)
          .map((r) => RejectedTxn(
                idempotencyKey: r.idempotencyKey,
                walletCode: widget.wallet.code,
                amountPaise: 0,
                reason: '${r.status}${r.message == null ? '' : ': ${r.message}'}',
                rejectedAt: DateTime.now().toIso8601String(),
              ))
          .toList());
      return resp.applied + resp.duplicates > 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _writeTag() async {
    final session = context.read<Session>();
    setState(() => _busy = true);
    try {
      final snap = _result!.snapshot;
      final key = await session.walletKeyFor(snap);
      if (key == null) throw 'No wallet key available.';
      await TagIo.writeSnapshot(session, snap, key);
      if (!mounted) return;
      showSuccess(context, 'Card updated with the new balance.');
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wallet;
    return Scaffold(
      appBar: AppBar(title: Text('Recharge - ${w.code}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(w.code, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                      'Current balance: Rs ${(w.balancePaise / 100).toStringAsFixed(2)}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            decoration: const InputDecoration(
                labelText: 'Amount (Rs)',
                hintText: 'e.g. 500',
                prefixText: 'Rs '),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                  value: 'CASH',
                  label: Text('Cash'),
                  icon: Icon(Icons.payments)),
              ButtonSegment(
                  value: 'MOCK_UPI',
                  label: Text('Mock UPI'),
                  icon: Icon(Icons.qr_code)),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          const SizedBox(height: 20),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (_result == null)
            FilledButton.icon(
              onPressed: _busy ? null : _submit,
              icon: const Icon(Icons.add_card),
              label: const Text('Recharge wallet'),
            )
          else ...[
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(_result!.duplicate
                        ? 'Duplicate request - no double credit.'
                        : 'Recharge successful.'),
                    Text(
                        'New server balance: Rs ${(_result!.snapshot.balancePaise / 100).toStringAsFixed(2)}',
                        style: Theme.of(context).textTheme.titleLarge),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _writeTag,
              icon: const Icon(Icons.contactless),
              label: const Text('Hold the card now to update its balance'),
            ),
            const SizedBox(height: 8),
            Text(
              'If the customer is not present, skip this - the card picks up the new '
              'balance the next time it is refreshed after a payment.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
