import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart' show ApiException;
import '../../core/nfc/slix_tag.dart';
import '../../core/session.dart';
import '../../core/tag_io.dart';
import '../../core/ui_feedback.dart';
import '../../core/wallet_crypto.dart';

/// NFC tap-to-pay.
///
/// Online: server-approved debit, then the new state is written to the card.
/// Offline: the CARD is the authority (its own balance and its own offline
/// window), the debit is written to the card and the signed transaction is
/// queued for sync.
///
/// The card's offline window is shared by every terminal, so charging offline
/// works from ANY POS. When the card still carries unsynced offline spends from
/// another terminal, the server answers SYNC_REQUIRED for an online debit; that
/// is not a refusal of the payment - the card already holds the money state, so
/// this POS charges offline and queues its own item. Both terminals' items then
/// reconcile in any order at sync time.
class PayScreen extends StatefulWidget {
  final String? walletCodeHint;
  const PayScreen({super.key, this.walletCodeHint});

  @override
  State<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends State<PayScreen> {
  String _status = 'Tap-to-pay: hold the customer card against the phone.';
  bool _busy = false;

  void _set(String s) {
    if (mounted) setState(() => _status = s);
  }

  Future<void> _start() async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      _set('Enroll this POS device in Settings first.');
      return;
    }
    setState(() => _busy = true);
    try {
      TagRead read;
      try {
        read = await TagIo.readForPayment(session);
      } on CardDamagedException catch (e) {
        await _offerRepair(session, e);
        return;
      }
      _set('Card: ${read.record.walletCode} - balance Rs '
          '${(read.record.balancePaise / 100).toStringAsFixed(2)} '
          '(counter ${read.record.counter}).');

      final input = await _askAmount(read.record);
      if (input == null) {
        _set('Cancelled.');
        return;
      }
      final (amount, narration) = input;

      // Try the online path first; the server is the source of truth.
      try {
        final idem = const Uuid().v4();
        final resp = await session.api.deduct(read.record.walletCode, amount,
            narration, 'NFC', session.deviceId!, idem,
            tagCounter: read.record.counter);

        final key = await session.walletKeyFor(resp.snapshot);
        if (key == null) {
          _set('Approved online for Rs ${(amount / 100).toStringAsFixed(2)}. '
              'New server balance Rs '
              '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}. '
              'No wallet key on this POS to write the card - it refreshes on '
              'the next online tap.');
          return;
        }
        _set('Approved online. Hold the SAME card again to write the new balance...');
        try {
          await TagIo.writeSnapshot(session, resp.snapshot, key);
          _set('Paid Rs ${(amount / 100).toStringAsFixed(2)}. New balance Rs '
              '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}. Card updated.');
          if (mounted) {
            showSuccess(
                context,
                'Payment of Rs ${(amount / 100).toStringAsFixed(2)} approved. '
                'New balance Rs '
                '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}.');
          }
        } catch (e) {
          // The money is already taken server-side. Never let this look like a
          // failed payment (the cashier would charge the customer twice).
          _set('Paid Rs ${(amount / 100).toStringAsFixed(2)} - APPROVED, new '
              'server balance Rs '
              '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}. Only '
              'the card write failed ($e). Do NOT charge again: the card picks '
              'up the new balance on the next online tap.');
        }
      } on ApiException catch (e) {
        if (e.code == 'TAG_STALE') {
          // Card state is older than the server (e.g. a QR payment happened in
          // between). Pull the truth, rewrite the card, ask to tap and retry.
          _set('Card is out of date. Hold the card now to refresh it, then tap '
              'again to pay.');
          final snap = await session.api
              .snapshot(read.record.walletCode, session.deviceId!);
          final freshKey = await session.walletKeyFor(snap);
          if (freshKey != null) {
            await TagIo.writeSnapshot(session, snap, freshKey);
          }
          _set('Card refreshed to server balance Rs '
              '${(snap.balancePaise / 100).toStringAsFixed(2)}. Start again to charge.');
        } else if (e.code == 'SYNC_REQUIRED') {
          // The card carries offline spends from ANOTHER terminal. The server
          // cannot safely apply an online debit on top of them, but the card
          // itself holds the authoritative balance - charge offline here.
          await _chargeOffline(session, read, amount, narration,
              why: 'This card still carries unsynced offline spends from '
                  'another POS, so the server cannot take it online');
        } else if (e.code == 'NETWORK_ERROR' || e.code.startsWith('HTTP_')) {
          await _chargeOffline(session, read, amount, narration);
        } else if (e.code == 'WALLET_FROZEN' ||
            e.code.startsWith('WALLET_')) {
          _set('This wallet is ${e.code.replaceFirst('WALLET_', '')}. Payment '
              'refused. Unfreeze or replace the card from the customer profile '
              'first.');
        } else {
          rethrow;
        }
      } on DioException {
        // Transport-level failure with no HTTP response at all -> offline path.
        await _chargeOffline(session, read, amount, narration);
      }
    } on SlixException catch (e) {
      _set('Payment failed. ${e.message}');
    } on CardDamagedException catch (e) {
      await _offerRepair(session, e);
    } catch (e) {
      _set('Payment failed. ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Charge against the CARD. Needs one more tap because the read session above
  /// is already closed by the time the server has answered.
  Future<void> _chargeOffline(
      Session session, TagRead read, int amount, String narration,
      {String? why}) async {
    _set('${why ?? 'No connection'} - processing OFFLINE. '
        'Hold the same card again...');
    try {
      final newRec = await TagIo.offlineDebit(session, read, amount, narration);
      if (mounted) {
        showSuccess(
            context,
            'Offline payment of Rs ${(amount / 100).toStringAsFixed(2)} '
            'recorded. It syncs automatically when back online.');
      }
      _set('OFFLINE payment recorded: Rs ${(amount / 100).toStringAsFixed(2)}. '
          'New card balance Rs ${(newRec.balancePaise / 100).toStringAsFixed(2)}. '
          'Queued for sync - the card window is now '
          '${newRec.offlineTxnCount}/${newRec.offlineTxnLimit} txns.');
    } on SlixException catch (e) {
      _set('Payment failed. ${e.message}');
    }
  }

  /// A card that does not authenticate is almost always a half-written record,
  /// not a clone. Offer the one-tap repair instead of a dead end.
  Future<void> _offerRepair(Session session, CardDamagedException e) async {
    _set(e.message);
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Repair this card?'),
        content: Text('${e.message}\n\n'
            'Wallet: ${e.walletCode}\nTag UID: ${e.uidHex}\n\n'
            'The card will be rewritten from the server balance. Keep it flat '
            'against the phone during the write.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Repair card')),
        ],
      ),
    );
    if (confirm != true) return;
    _set('Repairing card - keep it still...');
    try {
      final r = await TagIo.repairCard(session, expectedWalletCode: e.walletCode);
      _set('Card repaired: wallet ${r.record.walletCode}, balance Rs '
          '${(r.record.balancePaise / 100).toStringAsFixed(2)}. Tap to pay again.');
    } catch (err) {
      _set('Repair failed: $err\n\nIf the tag itself is damaged, use "Replace '
          'card" on the customer profile.');
    }
  }

  Future<(int, String)?> _askAmount(TagRecord record) {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    return showDialog<(int, String)>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('Charge wallet ${record.walletCode}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                'Card balance: Rs ${(record.balancePaise / 100).toStringAsFixed(2)}'
                '  |  offline ${record.offlineTxnCount}/${record.offlineTxnLimit} txns'
                '  |  limit Rs ${(record.maxTxnOfflinePaise / 100).toStringAsFixed(0)}/txn'),
            const SizedBox(height: 12),
            TextField(
              controller: amountCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
              ],
              decoration: const InputDecoration(
                  labelText: 'Amount (Rs)', prefixText: 'Rs '),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(labelText: 'Narration / note'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final text = amountCtrl.text.trim();
              if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) return;
              Navigator.pop(ctx,
                  ((double.parse(text) * 100).round(), noteCtrl.text.trim()));
            },
            child: const Text('Charge'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tap to pay')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.contactless,
                  size: 96, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 24),
              Text(_status, textAlign: TextAlign.center),
              const SizedBox(height: 24),
              if (_busy)
                const CircularProgressIndicator()
              else
                FilledButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.nfc),
                  label: const Text('Start - tap card'),
                ),
              const SizedBox(height: 24),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Online: server-approved, card rewritten.\n'
                    'Offline: the card is the authority - its balance, its own '
                    'offline window (5 txns / Rs 500 between syncs) and rollback '
                    'detection. Every POS can spend that window; the queued items '
                    'reconcile in any order at sync.',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
