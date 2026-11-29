import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import '../../core/qr_token.dart';
import '../../core/session.dart';
import '../../core/ui_feedback.dart';

/// Printed-QR counter flow: pay, or recharge, the wallet behind the QR card.
///
/// ONLINE ONLY, by design. The printed QR is a static, opaque pointer: it holds
/// no balance, no counter and nothing that could authorize anything on its own.
/// The server authorizes against the live balance and the customer PIN, so there
/// is nothing to replay and nothing to double-spend between syncs - which is
/// exactly the property a paper QR cannot offer offline.
///
/// [recharge] turns the same flow into a top-up: the shop takes the cash (or the
/// mock UPI) and the PIN credits the customer's wallet. [initialToken] skips the
/// scanner when the customer profile already knows the card.
///
/// When the terminal has no connection this screen says so plainly and points
/// at the path that DOES work offline: the customer's NFC card.
class QrPayScreen extends StatefulWidget {
  final bool recharge;
  final String? initialToken;
  const QrPayScreen({super.key, this.recharge = false, this.initialToken});

  @override
  State<QrPayScreen> createState() => _QrPayScreenState();
}

class _QrPayScreenState extends State<QrPayScreen> {
  String? _token;
  late String _status = _idle;
  bool _busy = false;

  String get _idle => widget.recharge
      ? 'Scan the QR printed on the customer card to recharge it.'
      : 'Scan the QR printed on the customer card.';

  String get _title => widget.recharge ? 'Recharge with QR' : 'Scan QR to pay';

  @override
  void initState() {
    super.initState();
    final token = widget.initialToken;
    if (token != null && QrToken.isWalletQr(token)) {
      _token = QrToken.normalize(token);
      _status = 'QR card ${QrToken.shortLabel(_token!)} recognised.';
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_token != null) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (!QrToken.isWalletQr(value)) continue;
      setState(() {
        _token = QrToken.normalize(value!);
        _status = 'QR card ${QrToken.shortLabel(_token!)} recognised. '
            'Enter the amount.';
      });
      return;
    }
  }

  Future<void> _submit() async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      setState(() => _status = 'Enroll this POS device in Settings first.');
      return;
    }
    final input = await _askAmountAndPin();
    if (input == null) return;
    final (amount, narration, pin, method) = input;

    setState(() => _busy = true);
    try {
      final idem = const Uuid().v4();
      if (widget.recharge) {
        final resp = await session.api.rechargeQr(
          token: _token!,
          amountPaise: amount,
          method: method,
          pin: pin,
          deviceId: session.deviceId!,
          idempotencyKey: idem,
        );
        setState(() {
          _status = 'Recharged. New balance: Rs '
              '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}';
          _token = null;
        });
        if (!mounted) return;
        showSuccess(context, _status);
      } else {
        final resp = await session.api.redeemQr(
          token: _token!,
          amountPaise: amount,
          narration: narration,
          pin: pin,
          deviceId: session.deviceId!,
          idempotencyKey: idem,
        );
        setState(() {
          _status = 'Paid. New balance: Rs '
              '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}';
          _token = null;
        });
        if (!mounted) return;
        showSuccess(context, _status);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = e.code == 'NETWORK_ERROR' || e.code.startsWith('HTTP_5')
            ? 'No connection: the server must authorise the PIN and the '
                'balance. Ask the customer to tap their NFC card instead.'
            : friendlyError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(int, String, String, String)?> _askAmountAndPin() {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    String method = 'CASH';
    return showDialog<(int, String, String, String)>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(widget.recharge ? 'Recharge QR card' : 'Charge QR card'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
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
                  decoration: InputDecoration(
                      labelText: widget.recharge
                          ? 'Note (optional)'
                          : 'Narration / note'),
                ),
                if (widget.recharge) ...[
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'CASH', label: Text('Cash')),
                      ButtonSegment(value: 'MOCK_UPI', label: Text('Mock UPI')),
                    ],
                    selected: {method},
                    onSelectionChanged: (s) =>
                        setDialogState(() => method = s.first),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                      labelText: 'Customer PIN',
                      helperText: 'Ask the customer to enter it themselves'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final text = amountCtrl.text.trim();
                final pin = pinCtrl.text.trim();
                if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text) ||
                    pin.length < 4) {
                  return;
                }
                Navigator.pop(ctx, (
                  (double.parse(text) * 100).round(),
                  noteCtrl.text.trim(),
                  pin,
                  method
                ));
              },
              child: Text(widget.recharge ? 'Recharge' : 'Charge'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : _token == null
              ? Column(
                  children: [
                    Expanded(
                      child: MobileScanner(
                        onDetect: _onDetect,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_status, textAlign: TextAlign.center),
                    ),
                  ],
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.qr_code_2, size: 72),
                        const SizedBox(height: 16),
                        Text(_status, textAlign: TextAlign.center),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          onPressed: _submit,
                          icon: Icon(widget.recharge
                              ? Icons.add_card
                              : Icons.payments),
                          label: Text(widget.recharge
                              ? 'Enter amount and PIN to credit'
                              : 'Enter amount and PIN'),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _token = null;
                            _status = _idle;
                          }),
                          child: const Text('Scan a different card'),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
