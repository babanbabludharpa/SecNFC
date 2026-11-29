import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/ui_feedback.dart';
import '../common/brand_logos.dart';
import '../customers/customer_detail_screen.dart';
import '../customers/onboard_screen.dart';
import '../offline/offline_queue_screen.dart';
import '../settings/settings_screen.dart';
import '../wallet/pay_screen.dart';
import '../wallet/qr_pay_screen.dart';

/// Role-gated home screen.
///
/// - ADMIN (retailer device): customer search, onboarding, tag issuance,
///   recharge - the full Retailer App toolset.
/// - CASHIER (terminal device): tap-to-pay, QR pay and the offline queue ONLY.
///   A cashier must not see onboarding/search - they only accept payments.
///   (The server enforces permissions per endpoint regardless of what the
///   app shows; this gating is UX, the backend stays the police.)
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _searchCtrl = TextEditingController();
  List<CustomerSummary> _results = [];
  bool _searching = false;
  String? _error;
  int _pending = 0;
  String? _autoSyncNote;
  bool _autoSyncOk = false;

  @override
  void initState() {
    super.initState();
    _refreshPending();
    _autoSync();
  }

  /// Background sync attempt whenever the dashboard opens with network.
  /// The outcome is surfaced (not swallowed): a failed auto-sync now shows a
  /// one-line note so the badge count makes sense, and a successful sync
  /// records the synced counters (clean-sync state for the offline rules).
  Future<void> _autoSync() async {
    final session = context.read<Session>();
    if (session.deviceId == null) return;
    try {
      final items = await session.db.pendingTxns();
      if (items.isEmpty) return;
      final resp = await session.api
          .sync(session.deviceId!, items.map((t) => t.toSyncJson()).toList());
      final done = resp.results
          .where((r) => r.status == 'APPLIED' || r.status == 'DUPLICATE')
          .map((r) => r.idempotencyKey)
          .toList();
      // permanently rejected items leave the active queue (recorded with reason)
      final permRejected = resp.results
          .where((r) => r.status.startsWith('REJECTED') && !r.retryable)
          .map((r) => r.idempotencyKey)
          .toList();
      await session.db.deletePending([...done, ...permRejected]);
      if (permRejected.isNotEmpty) {
        await session.db.recordRejected(resp.results
            .where((r) => r.status.startsWith('REJECTED') && !r.retryable)
            .map((r) => RejectedTxn(
                  idempotencyKey: r.idempotencyKey,
                  walletCode: '?',
                  amountPaise: 0,
                  reason:
                      '${r.status}${r.message == null ? '' : ': ${r.message}'}',
                  rejectedAt: DateTime.now().toIso8601String(),
                ))
            .toList());
      }
      // Track confirmed counters per wallet (clean-sync state).
      for (final t in items) {
        for (final r in resp.results) {
          if (r.idempotencyKey == t.idempotencyKey &&
              (r.status == 'APPLIED' || r.status == 'DUPLICATE')) {
            await session.db.bumpSyncedCounter(t.walletCode, t.counter);
          }
        }
      }
      _refreshPending();
      if (mounted) {
        setState(() {
          _autoSyncOk = true;
          _autoSyncNote =
              'Auto-sync: ${resp.applied} applied, ${resp.duplicates} duplicates, '
              '${resp.rejected} rejected${permRejected.isNotEmpty ? ' (see offline queue)' : ''}';
        });
      }
    } catch (_) {
      // still offline - the manual queue screen reports details
      if (mounted) {
        setState(() {
          _autoSyncOk = false;
          _autoSyncNote =
              'Auto-sync failed (offline). Open the offline queue to retry.';
        });
      }
    }
  }

  Future<void> _refreshPending() async {
    final session = context.read<Session>();
    final count = await session.db.pendingCount();
    if (mounted) setState(() => _pending = count);
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _results = []);
      return;
    }
    setState(() => _searching = true);
    try {
      final results =
          await context.read<Session>().api.searchCustomers(q.trim());
      setState(() {
        _results = results;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final isAdmin = (session.role ?? 'CASHIER') == 'ADMIN';
    return Scaffold(
      appBar: AppBar(
        title: Text(isAdmin ? 'NFC Wallet - Retailer' : 'NFC Wallet - Terminal'),
        actions: [
          Badge(
            isLabelVisible: _pending > 0,
            label: Text('$_pending'),
            child: IconButton(
              icon: const Icon(Icons.cloud_sync),
              tooltip: 'Offline queue',
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const OfflineQueueScreen()));
                _refreshPending();
              },
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()));
              _refreshPending();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (isAdmin) {
            await _search(_searchCtrl.text);
          } else {
            await _autoSync();
            _refreshPending();
          }
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const BrandLogos(
              size: 56,
              caption: 'Tap  ·  QR  ·  Offline payments',
            ),
            const SizedBox(height: 20),
            Text(
                'Signed in as ${session.username ?? ''} (${session.role ?? ''})',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            if (session.deviceId == null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                      'This POS is not enrolled yet. Open Settings and enroll the device (admin login required).'),
                ),
              )
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                      'POS device #${session.deviceId} - enrolled and ready'),
                ),
              ),
            if (_autoSyncNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _autoSyncNote!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: _autoSyncOk
                            ? const Color(0xFF2E7D32)
                            : Theme.of(context).colorScheme.error,
                      ),
                ),
              ),
            const SizedBox(height: 16),

            // ---- CASHIER (terminal): accept payments only ----
            if (!isAdmin) ...[
              Text('Accept payment',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              _actionTile(context, Icons.contactless, 'Tap to accept payment',
                  'Customer taps the SLIX card; works online and offline',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const PayScreen()));
                _refreshPending();
              }),
              _actionTile(context, Icons.qr_code_scanner, 'Scan QR to pay',
                  'Scan the printed QR card; the customer enters their PIN',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const QrPayScreen()));
              }),
              _actionTile(context, Icons.add_card, 'Recharge with QR',
                  'Scan the printed QR card; the customer enters their PIN to '
                  'credit the wallet',
                  () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const QrPayScreen(recharge: true)));
              }),
              const SizedBox(height: 24),
              _actionTile(context, Icons.cloud_sync, 'Offline queue',
                  '$_pending unsynced transaction(s) - sync when back online',
                  () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const OfflineQueueScreen()));
                _refreshPending();
              }),
            ],

            // ---- ADMIN (retailer): full toolset ----
            if (isAdmin) ...[
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  labelText: 'Select customer - search by name or phone',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : (_searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchCtrl.clear();
                                _search('');
                              })),
                ),
                onChanged: (v) async => await _search(v),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              ..._results.map((c) => ListTile(
                    leading: CircleAvatar(
                        child: Text(
                            c.name.isNotEmpty ? c.name[0].toUpperCase() : '?')),
                    title: Text(c.name),
                    subtitle: Text(c.phone +
                        (c.walletCode != null
                            ? ' - ${_rupees(c.balancePaise ?? 0)}'
                                '${c.hasTag ? ' - NFC tag' : (c.hasQr ? ' - QR card' : '')}'
                            : ' - no wallet')),
                    trailing: c.hasTag
                        ? const Icon(Icons.contactless)
                        : (c.hasQr
                            ? const Icon(Icons.qr_code_2)
                            : const Icon(Icons.credit_card_off)),
                    onTap: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => CustomerDetailScreen(
                                  customerId: c.id)));
                      _search(_searchCtrl.text);
                      _refreshPending();
                    },
                  )),
              const SizedBox(height: 24),
              Text('Actions', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              _actionTile(context, Icons.person_add, 'Onboard customer',
                  'Register a customer, verify details, link an NFC tag',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const OnboardScreen()));
                _search(_searchCtrl.text);
              }),
              _actionTile(context, Icons.contactless, 'Tap to pay',
                  'Customer taps the SLIX card; works online and offline',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const PayScreen()));
                _refreshPending();
              }),
              _actionTile(context, Icons.qr_code_scanner, 'Scan QR to pay',
                  'Scan the printed QR card; the customer enters their PIN',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const QrPayScreen()));
              }),
              _actionTile(context, Icons.add_card, 'Recharge with QR',
                  'Scan the printed QR card; the customer enters their PIN to '
                  'credit the wallet',
                  () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const QrPayScreen(recharge: true)));
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionTile(BuildContext context, IconData icon, String title,
      String subtitle, Future<void> Function() onTap) {
    return Card(
      child: ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: Text(subtitle),
        onTap: () => onTap(),
      ),
    );
  }

  static String _rupees(int paise) => 'Rs ${(paise / 100).toStringAsFixed(2)}';
}
