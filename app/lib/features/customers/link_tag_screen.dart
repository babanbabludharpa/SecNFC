import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/tag_io.dart';
import '../../core/nfc/slix_tag.dart';
import '../../core/ui_feedback.dart';

/// Issue/link a physical SLIX tag to a customer:
/// tap tag -> read UID -> register server-side (creates wallet if needed) ->
/// write the encrypted wallet record to the tag.
///
/// Failures are shown in full (not just "Failed") together with the NFC debug
/// trace, so the failing step is visible on the device itself.
class LinkTagScreen extends StatefulWidget {
  final int customerId;

  /// When set, this screen REPLACES that card: the server retires the old tag,
  /// links the new UID to the same wallet and reactivates the wallet, then the
  /// new plastic is written. Without it, a first issue is performed.
  final String? replaceUid;

  const LinkTagScreen({super.key, required this.customerId, this.replaceUid});

  @override
  State<LinkTagScreen> createState() => _LinkTagScreenState();
}

class _LinkTagScreenState extends State<LinkTagScreen> {
  String _status = 'Hold the SLIX card against the back of the phone...';
  bool _busy = true;
  String? _error;
  String? _walletCode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final session = context.read<Session>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (session.deviceId == null) {
        throw const SlixException('Enroll this POS device in Settings first.');
      }

      // 1. read the physical tag (UID + capacity check)
      final uidHex = await SlixTag.withTag<String>((tag) async {
        await tag.ensureFitsRecord();
        return TagIo.uidHex(tag.uid);
      });
      _set('Tag read: $uidHex. Registering...');

      // 2. register the tag + wallet server-side (replace retires the old card)
      final resp = widget.replaceUid == null
          ? await session.api
              .issueTag(uidHex, widget.customerId, session.deviceId!)
          : await session.api.reissueTag(
              widget.replaceUid!, uidHex, widget.customerId, session.deviceId!);
      final snap = resp.snapshot;
      _set('Wallet ${snap.walletCode} registered. Unwrapping key...');

      // 3. unwrap the wallet key for this device
      final key = await session.walletKeyFor(snap);
      if (key == null) {
        throw const SlixException('Could not unwrap the wallet key.');
      }

      // 4. write the encrypted record to the tag (second tap)
      _set('Now hold the SAME card again to write the wallet...');
      await TagIo.writeSnapshot(session, snap, key);
      setState(() {
        _busy = false;
        _walletCode = snap.walletCode;
        _status = widget.replaceUid == null
            ? 'Card issued successfully.'
            : 'Card replaced - the old card is retired and the wallet is active.';
      });
      if (!mounted) return;
      showSuccess(context, _status);
    } catch (e) {
      setState(() {
        _busy = false;
        _error = friendlyError(e);
        _status = 'Failed - reason below';
      });
    }
  }

  void _set(String s) {
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.replaceUid == null
              ? 'Link NFC tag'
              : 'Replace card (reissue)')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(_error == null ? Icons.contactless : Icons.error_outline,
                  size: 64,
                  color: _error == null ? cs.primary : cs.error),
              const SizedBox(height: 16),
              Text(_status, textAlign: TextAlign.center),
              if (_walletCode != null) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        const Text(
                            'Wallet code (print as QR on the card back)'),
                        const SizedBox(height: 4),
                        Text(_walletCode!,
                            style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 4),
                        Text('QR content: NWC1|$_walletCode',
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text('Why it failed:',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: cs.error)),
                const SizedBox(height: 4),
                SelectableText(_error!,
                    style: TextStyle(color: cs.error, fontSize: 13)),
              ],
              const SizedBox(height: 8),
              if (_error != null) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _run,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ] else if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: CircularProgressIndicator(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
