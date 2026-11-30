import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/tag_io.dart';
import '../../core/ui_feedback.dart';
import '../qr/qr_card_screen.dart';
import '../wallet/recharge_screen.dart';
import '../wallet/pay_screen.dart';
import '../wallet/qr_pay_screen.dart';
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
      setState(() => _error = friendlyError(e));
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
                        ..._noWalletSection(d)
                      else
                        ..._walletSection(d),
                      const SizedBox(height: 12),
                      Text('Last 10 transactions',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text('Money in (+) and money out (-)',
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 8),
                      if (d.txns.isEmpty)
                        const Card(
                            child: ListTile(title: Text('No transactions yet')))
                      else
                        ...d.txns.map((t) => _txnTile(context, t)),
                    ],
                  ),
                ),
      floatingActionButton:
          d == null || d.wallet == null ? null : _customerActions(d),
    );
  }

  /// Recharge + pay for a customer who already has a wallet. A QR customer has
  /// no card to read, so both actions go through the scanned paper + PIN.
  Widget _customerActions(CustomerDetail d) {
    final w = d.wallet!;
    final qrOnly = _isQrOnly(w);
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        FloatingActionButton.extended(
          heroTag: 'recharge',
          onPressed: () async {
            if (qrOnly) {
              await _openQrFlow(d.id, recharge: true);
            } else {
              await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => RechargeScreen(wallet: w)));
              _load();
            }
          },
          icon: const Icon(Icons.add_card),
          label: const Text('Recharge'),
        ),
        const SizedBox(height: 12),
        FloatingActionButton.extended(
          heroTag: 'pay',
          onPressed: () async {
            if (qrOnly) {
              await _openQrFlow(d.id, recharge: false);
            } else {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => PayScreen(walletCodeHint: w.code)));
            }
          },
          icon: Icon(qrOnly ? Icons.qr_code_scanner : Icons.contactless),
          label: Text(qrOnly ? 'QR pay' : 'Tap to pay'),
        ),
      ],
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
              _kv('Card type',
                  w.tagUid != null
                      ? 'NFC tag'
                      : (w.qrId != null ? 'Printed QR' : 'none')),
              _kv('Tag status', w.tagStatus ?? '-'),
              if (w.qrId != null) _kv('QR status', w.qrStatus ?? '-'),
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
                  if (w.tagUid != null) ...[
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
                  ],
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
              const Divider(),
              ..._credentialSection(d),
            ],
          ),
        ),
      ),
    ];
  }

  /// One movement on the wallet, in both directions: a recharge is money in
  /// (+), a payment or offline spend is money out (-).
  Widget _txnTile(BuildContext context, TxnView t) {
    final credit = t.isCredit;
    const green = Color(0xFF2E7D32);
    final amount = (t.amountPaise / 100).toStringAsFixed(2);
    final when = t.createdAt.length > 19
        ? t.createdAt.substring(0, 19)
        : t.createdAt;
    final note =
        t.narration != null && t.narration!.isNotEmpty ? ' - ${t.narration}' : '';
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: credit ? const Color(0xFFE8F5E9) : null,
          child: Icon(
            credit ? Icons.south_west : Icons.north_east,
            color: credit ? green : null,
            size: 20,
          ),
        ),
        title: Text(
          '${credit ? '+' : '-'} Rs $amount',
          style: TextStyle(
              fontWeight: FontWeight.w600, color: credit ? green : null),
        ),
        subtitle: Text('${credit ? 'Money in' : 'Payment'} - ${t.channel}'
            '${t.offline ? ' (offline)' : ''}$note - $when'),
      ),
    );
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
      _failed(e);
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
      _ok('Card repaired: wallet ${r.record.walletCode}, balance Rs '
          '${(r.record.balancePaise / 100).toStringAsFixed(2)}.');
    } catch (e) {
      _failed(e);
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
      _ok('Wallet $walletCode unfrozen.');
    } catch (e) {
      _failed(e);
    }
    _load();
  }

  /// A QR customer owns no NFC tag, so nothing can be read off a card: recharge
  /// and payment both go through the scanned paper + the customer PIN.
  bool _isQrOnly(WalletView w) => w.qrId != null && w.tagUid == null;

  /// A customer with no wallet yet is still credentialable either way - the
  /// wallet is created by whichever credential is issued first.
  List<Widget> _noWalletSection(CustomerDetail d) {
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('No wallet yet',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              const Text(
                  'This customer is registered but has no wallet yet. Issuing an '
                  'NFC tag or a printed QR opens the wallet and binds it to this '
                  'customer - one credential per wallet.'),
              const Divider(),
              ..._credentialSection(d),
            ],
          ),
        ),
      ),
    ];
  }

  /// Fetch the customer's current token, then run the printed-QR flow.
  Future<void> _openQrFlow(int customerId, {required bool recharge}) async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      _alert('Enroll this POS device first (Settings).');
      return;
    }
    setState(() => _loading = true);
    try {
      final card = await session.api.qrForCustomer(customerId);
      if (card == null) {
        _alert('This customer has no QR card. Assign one first.');
        return;
      }
      if (!mounted) return;
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) =>
                  QrPayScreen(recharge: recharge, initialToken: card.token)));
    } catch (e) {
      _failed(e);
    } finally {
      _load();
    }
  }

  /// One credential per wallet: an NFC tag XOR a printed QR.
  List<Widget> _credentialSection(CustomerDetail d) {
    final w = d.wallet;
    if (w == null) return _assignCredentialActions(d.id);
    if (w.qrId != null) {
      return [
        Text('Printed QR card', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text('QR id ${w.qrId}  -  status ${w.qrStatus ?? '-'}',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          FilledButton.tonalIcon(
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Show / print QR'),
            onPressed: () => _openQr(d.id),
          ),
          TextButton.icon(
            icon: const Icon(Icons.block),
            label: const Text('Revoke QR'),
            onPressed: () => _revokeQr(w.qrId!),
          ),
        ]),
      ];
    }
    if (w.tagUid == null) return _assignCredentialActions(d.id);
    return [
      Text(
          'This wallet is on an NFC tag. Retire the tag first to switch the '
          'customer to a printed QR.',
          style: Theme.of(context).textTheme.bodySmall),
    ];
  }

  /// The two ways to credential a customer. QR first is fine: assigning a
  /// printed QR creates the wallet, exactly like linking a tag does.
  List<Widget> _assignCredentialActions(int customerId) {
    return [
      Text('No credential yet', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(
          'Give the customer either an NFC tag or a printed QR - not both. '
          'Assigning a QR creates the wallet if there is none yet.',
          style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 4, children: [
        FilledButton.tonalIcon(
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Assign printed QR'),
          onPressed: () => _assignQr(customerId),
        ),
        TextButton.icon(
          icon: const Icon(Icons.add_link),
          label: const Text('Link NFC tag'),
          onPressed: () async {
            await Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => LinkTagScreen(customerId: customerId)));
            _load();
          },
        ),
      ]),
    ];
  }

  /// Issue the printed QR (or show the existing one - assignment is idempotent,
  /// so re-onboarding never invalidates paper the customer already has).
  Future<void> _assignQr(int customerId) async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      _alert('Enroll this POS device first (Settings).');
      return;
    }
    setState(() => _loading = true);
    try {
      final card = await session.api.assignQr(customerId, session.deviceId!);
      if (!mounted) return;
      if (card.alreadyAssigned) {
        _note('This customer already has a QR card - showing the existing one.');
      }
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => QrCardScreen(card: card)));
    } catch (e) {
      _failed(e);
    } finally {
      _load();
    }
  }

  Future<void> _openQr(int customerId) async {
    final session = context.read<Session>();
    setState(() => _loading = true);
    try {
      final card = await session.api.qrForCustomer(customerId);
      if (card == null) {
        _alert('No QR is assigned to this customer.');
        return;
      }
      if (!mounted) return;
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => QrCardScreen(card: card)));
    } catch (e) {
      _failed(e);
    } finally {
      _load();
    }
  }

  /// Revoke (damaged/returned) or report lost: the wallet is frozen and the
  /// printed qrId stops resolving immediately. Issue a replacement to unfreeze.
  Future<void> _revokeQr(String qrId) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke this QR?'),
        content: Text('QR $qrId stops working and the wallet is frozen until a '
            'replacement QR is issued. Choose why it is being stopped.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'REVOKED'),
              child: const Text('Damaged / returned')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'LOST'),
              child: const Text('Report lost')),
        ],
      ),
    );
    if (reason == null) return;
    try {
      await context.read<Session>().api.revokeQr(qrId, reason: reason);
      _ok('QR revoked. Issue a replacement QR to reactivate the wallet.');
    } catch (e) {
      _failed(e);
    }
    _load();
  }

  void _ok(String message) {
    if (!mounted) return;
    showSuccess(context, message);
  }

  void _note(String message) {
    if (!mounted) return;
    showInfo(context, message);
  }

  void _alert(String message) {
    if (!mounted) return;
    showError(context, message);
  }

  void _failed(Object error) {
    if (!mounted) return;
    showError(context, friendlyError(error));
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
      _ok(mine.isEmpty
          ? 'Wallet recovered: server counter rebased to ${record.counter} (card). Wallet unfrozen.'
          : 'Wallet recovered: server counter rebased to $target so '
              '${mine.length} queued offline txn(s) can apply on the next '
              'sync. Open the offline queue and sync now.');
    } catch (e) {
      _failed(e);
    } finally {
      _load();
    }
  }
}
