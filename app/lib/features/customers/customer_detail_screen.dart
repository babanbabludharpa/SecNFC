import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/tag_io.dart';
import '../wallet/recharge_screen.dart';
import '../wallet/pay_screen.dart';
import 'link_tag_screen.dart';

class CustomerDetailScreen extends StatefulWidget {
  final int customerId;
  const CustomerDetailScreen({super.key, required this.customerId});

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  CustomerDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d =
          await context.read<Session>().api.customerDetail(widget.customerId);
      setState(() {
        _detail = d;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      appBar: AppBar(title: const Text('Customer')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : d == null
              ? Center(child: Text(_error ?? 'Not found'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                CircleAvatar(
                                    radius: 26,
                                    child: Text(d.name.isNotEmpty
                                        ? d.name[0].toUpperCase()
                                        : '?')),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(d.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge),
                                      Text(d.phone),
                                      Text('Status: ${d.status}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                    ],
                                  ),
                                ),
                              ]),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (d.wallet == null)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('No wallet yet',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold)),
                                const SizedBox(height: 4),
                                const Text(
                                    'This customer is registered but not linked to an NFC tag. '
                                    'Use Onboard / Issue tag to link a card.'),
                                const SizedBox(height: 8),
                                FilledButton.tonal(
                                  onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                          builder: (_) =>
                                              LinkTagScreen(customerId: d.id))),
                                  child: const Text('Link a tag now'),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        ..._walletSection(d),
                      const SizedBox(height: 12),
                      Text('Recent transactions',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      if (d.txns.isEmpty)
                        const Card(
                            child: ListTile(title: Text('No transactions yet')))
                      else
                        ...d.txns.map((t) => Card(
                              child: ListTile(
                                leading: Icon(
                                  t.channel == 'QR'
                                      ? Icons.qr_code
                                      : (t.offline
                                          ? Icons.cloud_off
                                          : Icons.contactless),
                                ),
                                title: Text(
                                    '- Rs ${(t.amountPaise / 100).toStringAsFixed(2)}'
                                    '${t.narration != null && t.narration!.isNotEmpty ? '  (${t.narration})' : ''}'),
                                subtitle: Text(
                                    '${t.channel}${t.offline ? ' (offline)' : ''} - ${t.createdAt.substring(0, t.createdAt.length > 19 ? 19 : t.createdAt.length)}'),
                              ),
                            )),
                    ],
                  ),
                ),
      floatingActionButton: d?.wallet == null
          ? null
          : Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FloatingActionButton.extended(
                  heroTag: 'recharge',
                  onPressed: () async {
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                RechargeScreen(wallet: d!.wallet!)));
                    _load();
                  },
                  icon: const Icon(Icons.add_card),
                  label: const Text('Recharge'),
                ),
                const SizedBox(height: 12),
                FloatingActionButton.extended(
                  heroTag: 'pay',
                  onPressed: () {
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                PayScreen(walletCodeHint: d!.wallet!.code)));
                  },
                  icon: const Icon(Icons.contactless),
                  label: const Text('Tap to pay'),
                ),
              ],
            ),
    );
  }

  List<Widget> _walletSection(CustomerDetail d) {
    final w = d.wallet!;
    final valid = w.validUntil == null
        ? 'no expiry'
        : w.validUntil.toString().substring(0, 10);
    return [
      Card(
        color: w.status == 'ACTIVE'
            ? null
            : Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Wallet balance',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('Rs ${(w.balancePaise / 100).toStringAsFixed(2)}',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: Theme.of(context).colorScheme.primary)),
                ],
              ),
              const Divider(),
              _kv('Wallet code', w.code),
              _kv('Status', w.status),
              _kv('NTAG / card UID', w.tagUid ?? 'none linked'),
              _kv('Tag status', w.tagStatus ?? '-'),
              _kv('Per-txn limit (online)',
                  'Rs ${(w.maxTxnPaise / 100).toStringAsFixed(0)}'),
              _kv('Per-txn limit (offline)',
                  'Rs ${(w.maxTxnOfflinePaise / 100).toStringAsFixed(0)}'),
              _kv('Offline cap',
                  'Rs ${(w.offlineCapPaise / 100).toStringAsFixed(0)}'),
              _kv('Offline txn limit', '${w.offlineTxnLimit} between syncs'),
              _kv('Valid until', valid),
              if (w.tagUid != null &&
                  (w.tagStatus == 'ACTIVE' || w.tagStatus == 'PENDING')) ...[
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.block),
                      label: const Text('Retire tag'),
                      onPressed: () => _confirmTagAction(
                          'Retire this tag? The wallet is frozen and the card '
                          'stops working. The UID can be reissued later.',
                          () => context
                              .read<Session>()
                              .api
                              .retireTag(w.tagUid!)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.report_problem_outlined),
                      label: const Text('Report lost'),
                      onPressed: () => _confirmTagAction(
                          'Mark this tag lost? The wallet is frozen until an '
                          'admin clears it, and the card data is dead.',
                          () => context
                              .read<Session>()
                              .api
                              .markTagLost(w.tagUid!)),
                    ),
                  ],
                ),
              ],
              const Divider(),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.autorenew),
                    label: const Text('Replace card'),
                    onPressed: () => _replaceCard(d.id, w.tagUid),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.healing_outlined),
                    label: const Text('Repair card'),
                    onPressed: () => _repairCard(w.code),
                  ),
                  if (w.status == 'FROZEN')
                    TextButton.icon(
                      icon: const Icon(Icons.lock_open),
                      label: const Text('Unfreeze wallet'),
                      onPressed: () => _unfreezeWallet(w.code),
                    ),
                ],
              ),
              if (w.status == 'FROZEN') ...[
                const Divider(),
                Text(
                    'This wallet is FROZEN: the card is blocked until the '
                    'wallet is cleared. Replace the card (a replacement '
                    'reactivates the wallet) or unfreeze it, then repair or '
                    're-issue the card.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.build_circle_outlined),
                  label: const Text('Recover: re-read card + rebase'),
                  onPressed: () => _recoverFrozenWallet(w.code),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: Theme.of(context).textTheme.bodySmall),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /// Confirmation dialog for the destructive tag actions (retire / lost):
  /// both freeze the wallet, so they must never fire on a single tap.
  Future<void> _confirmTagAction(
      String message, Future<void> Function() action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Are you sure?'),
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes, do it')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await action();
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Tag action failed: $e')));
      }
    }
  }

  /// Replace the physical card. The server retires the old tag, links the new
  /// UID to the same wallet and reactivates it, then the new plastic is written.
  Future<void> _replaceCard(int customerId, String? oldUid) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                LinkTagScreen(customerId: customerId, replaceUid: oldUid)));
    _load();
  }

  /// Rebuild a card whose record does not authenticate (half-written / legacy
  /// write). The card is rewritten from the server balance - no money moves.
  Future<void> _repairCard(String walletCode) async {
    final session = context.read<Session>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Repair this card?'),
        content: Text('Hold wallet $walletCode\'s card against the phone when '
            'you confirm. The whole card record is rebuilt from the server '
            'balance; the balance does not change.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Repair')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _loading = true);
    try {
      final r = await TagIo.repairCard(session, expectedWalletCode: walletCode);
      _snack('Card repaired: wallet ${r.record.walletCode}, balance Rs '
          '${(r.record.balancePaise / 100).toStringAsFixed(2)}.');
    } catch (e) {
      _snack('Repair failed: $e\nIf the tag is physically damaged, use '
          '"Replace card".');
    } finally {
      _load();
    }
  }

  /// Clear a freeze (server: ADMIN).
  Future<void> _unfreezeWallet(String walletCode) async {
    final session = context.read<Session>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unfreeze this wallet?'),
        content: Text('Wallet $walletCode becomes ACTIVE again. Only do this '
            'when you know why it was frozen.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Unfreeze')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await session.api.unfreezeWallet(walletCode);
      _snack('Wallet $walletCode unfrozen.');
    } catch (e) {
      _snack('Unfreeze failed: $e');
    }
    _load();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Recovery for a FROZEN wallet whose card is ahead of the server: read the
  /// card's current counter, then rebase the server counter to it (forward
  /// only, audited). After this, sync/recharge work again and the wallet is
  /// unfrozen. Uses the tag as the source of truth for the COUNTER only; the
  /// balance stays server-side (check /reconcile if you suspect drift).
  Future<void> _recoverFrozenWallet(String walletCode) async {
    setState(() => _loading = true);
    final session = context.read<Session>();
    try {
      // Read the counter off the physical card.
      final record = await TagIo.readCounterOnly(session, walletCode);
      // Rebase target: if this device still holds queued offline items for
      // this wallet, they must be able to APPLY after the rebase - so the
      // server counter must be set just BEFORE the earliest queued item's
      // counter, not to the card's final counter (that would make the last
      // queued item look like a rollback and re-freeze the wallet).
      final queued = await session.db.pendingTxns();
      final mine = queued
          .where((t) => t.walletCode == walletCode)
          .map((t) => t.counter)
          .toList()
        ..sort();
      final target = mine.isEmpty ? record.counter : (mine.first - 1);
      await session.api.rebaseWalletCounter(walletCode, target);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(mine.isEmpty
                ? 'Wallet recovered: server counter rebased to ${record.counter} (card). Wallet unfrozen.'
                : 'Wallet recovered: server counter rebased to $target so '
                    '${mine.length} queued offline txn(s) can apply on the next '
                    'sync. Open the offline queue and sync now.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Recovery failed: $e - hold the card to the phone and retry.')));
      }
    } finally {
      _load();
    }
  }
}
