import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import '../../core/qr_token.dart';
import '../../core/session.dart';

/// Printed-QR payment: scan the customer's QR card, then take the amount and
/// the customer's PIN.
///
/// ONLINE ONLY, by design. The printed QR is a static, opaque pointer: it holds
/// no balance, no counter and nothing that could authorize a payment on its
/// own. The server authorizes against the live balance and the PIN, so there is
/// nothing to replay and nothing to double-spend between syncs - which is
/// exactly the property a paper QR cannot offer offline.
///
/// When the terminal has no connection this screen says so plainly and points
/// at the two paths that DO work offline: the customer's NFC card, or a
/// recharge that is queued and synced later.
class QrPayScreen extends StatefulWidget {
  const QrPayScreen({super.key});

  @override
  State<QrPayScreen> createState() => _QrPayScreenState();
}

class _QrPayScreenState extends State<QrPayScreen> {
  String? _token;
  String _status = 'Scan the QR printed on the customer card.';
  bool _busy = false;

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

  Future<void> _pay() async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      setState(() => _status = 'Enroll this POS device in Settings first.');
      return;
    }
    final input = await _askAmountAndPin();
    if (input == null) return;
    final (amount, narration, pin) = input;

    setState(() => _busy = true);
    try {
      final resp = await session.api.redeemQr(
        token: _token!,
        amountPaise: amount,
        narration: narration,
        pin: pin,
        deviceId: session.deviceId!,
        idempotencyKey: const Uuid().v4(),
      );
      setState(() {
        _status = 'Paid. New balance: Rs '
            '${(resp.snapshot.balancePaise / 100).toStringAsFixed(2)}';
        _token = null;
      });
    } on ApiException catch (e) {
      setState(() {
        _status = e.code == 'NETWORK_ERROR' || e.code.startsWith('HTTP_5')
            ? 'No connection: QR payments are online-only (the server must '
                'authorize the PIN and the balance). Ask the customer to tap '
                'their NFC card instead.'
            : 'Payment failed: ${e.message}';
      });
    } catch (e) {
      setState(() => _status = 'Payment failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(int, String, String)?> _askAmountAndPin() {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    return showDialog<(int, String, String)>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Charge QR card'),
        content: Column(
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
              decoration: const InputDecoration(labelText: 'Narration / note'),
            ),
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
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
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
                pin
              ));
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
      appBar: AppBar(title: const Text('Scan QR to pay')),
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
                          onPressed: _pay,
                          icon: const Icon(Icons.payments),
                          label: const Text('Enter amount and PIN'),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _token = null;
                            _status =
                                'Scan the QR printed on the customer card.';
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
