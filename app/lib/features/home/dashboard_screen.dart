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

  @override
  void initState() {
    super.initState();
    // The queue syncs itself the moment the POS has network (SyncService runs
    // app-wide). Opening the dashboard just nudges it once so a pending batch
    // goes out right now instead of on the next tick.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<Session>().sync.kick();
    });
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
    // App-wide background sync state: rebuilt whenever a sync attempt finishes
    // or the queue length changes (Session forwards SyncService notifications).
    final sync = session.sync;
    final isAdmin = (session.role ?? 'CASHIER') == 'ADMIN';
    return Scaffold(
      appBar: AppBar(
        title: Text(isAdmin ? 'NFC Wallet - Retailer' : 'NFC Wallet - Terminal'),
        actions: [
          Badge(
            isLabelVisible: sync.pending > 0,
            label: Text('${sync.pending}'),
            child: IconButton(
              icon: const Icon(Icons.cloud_sync),
              tooltip: 'Offline queue',
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const OfflineQueueScreen()));
                sync.kick();
              },
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()));
              sync.refreshPending();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await sync.flush(force: true);
          if (isAdmin) await _search(_searchCtrl.text);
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
            if (sync.lastNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  sync.lastNote!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: sync.lastOk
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
                // A tap payment may have queued an offline txn: push it now.
                sync.kick();
              }),
              _actionTile(context, Icons.qr_code_scanner, 'Scan QR to pay',
                  'Scan the printed QR card; the customer enters their PIN',
                  () async {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const QrPayScreen()));
              }),
              const SizedBox(height: 24),
              _actionTile(context, Icons.cloud_sync, 'Offline queue',
                  '${sync.pending} unsynced transaction(s) - sync automatically '
                  'the moment the POS is back online',
                  () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const OfflineQueueScreen()));
                sync.kick();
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
                      sync.kick();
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
                // A tap payment may have queued an offline txn: push it now.
                sync.kick();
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
