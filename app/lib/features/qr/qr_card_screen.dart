import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models.dart';
import '../../core/session.dart';
import '../../core/ui_feedback.dart';

/// The printed card - and nothing else.
///
/// Design rule (deliberate): the paper carries ONLY the QR. No name, no phone
/// number, no wallet code, no balance, no store branding. Anything printed next
/// to the QR is readable by whoever picks the card up, so a lost card must not
/// leak who the customer is or how much money it holds. Everything else stays
/// server-side and is resolved from the opaque token.
class QrCardScreen extends StatefulWidget {
  final QrCardDto card;
  const QrCardScreen({super.key, required this.card});

  @override
  State<QrCardScreen> createState() => _QrCardScreenState();
}

class _QrCardScreenState extends State<QrCardScreen> {
  late QrCardDto _card = widget.card;
  bool _busy = false;

  /// 40 mm square: fits the 48 mm printable width of a 58 mm thermal roll, and
  /// error correction Q keeps a faded/creased print scannable.
  static const double _printMm = 40;

  Future<Uint8List> _qrPng() async {
    final painter = QrPainter(
      data: _card.token,
      version: QrVersions.auto,
      errorCorrectionLevel: QrErrorCorrectLevel.Q,
      gapless: true,
    );
    final data = await painter.toImageData(1024);
    if (data == null) throw StateError('Could not render the QR');
    return data.buffer.asUint8List();
  }

  Future<void> _print() async {
    setState(() => _busy = true);
    try {
      final png = await _qrPng();
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: pdf.PdfPageFormat(
            _printMm * pdf.PdfPageFormat.mm, _printMm * pdf.PdfPageFormat.mm),
        margin: pw.EdgeInsets.all(1.5 * pdf.PdfPageFormat.mm),
        build: (_) => pw.Container(
          color: pdf.PdfColors.white,
          child: pw.Center(
            child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.contain),
          ),
        ),
      ));
      await Printing.layoutPdf(
        onLayout: (_) async => doc.save(),
        name: 'wallet-qr-${_card.qrId}',
      );
    } catch (e) {
      _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Same physical card, one more print (the server records the count so a pile
  /// of duplicate prints is visible in the audit trail).
  Future<void> _reprint() async {
    final session = context.read<Session>();
    if (session.deviceId == null) {
      _alert('Enroll this POS device first (Settings).');
      return;
    }
    setState(() => _busy = true);
    try {
      final fresh = await session.api.reprintQr(_card.qrId, session.deviceId!);
      setState(() => _card = fresh);
      _ok('Ready to print again (print #${fresh.printCount}).');
    } catch (e) {
      _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _ok(String message) {
    if (!mounted) return;
    showSuccess(context, message);
  }

  void _alert(String message) {
    if (!mounted) return;
    showError(context, message);
  }

  void _failed(Object error) {
    if (!mounted) return;
    showError(context, friendlyError(error));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Printed QR card')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: QrImageView(
                data: _card.token,
                version: QrVersions.auto,
                errorCorrectionLevel: QrErrorCorrectLevel.Q,
                size: 240,
                backgroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'This is exactly what gets printed: only the QR, nothing else.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Online payments only'),
              subtitle: Text(
                  'A printed QR cannot carry a counter or a balance, so it is '
                  'authorized by the server together with the customer PIN. '
                  'It will not work while the POS is offline.'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.qr_code_2),
                  title: const Text('QR id'),
                  subtitle: Text(_card.qrId),
                ),
                ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: const Text('Wallet'),
                  subtitle: Text(_card.walletCode),
                ),
                ListTile(
                  leading: const Icon(Icons.print_outlined),
                  title: const Text('Printed'),
                  subtitle: Text(
                      '${_card.printCount} time(s) - status ${_card.status}'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text('Merchant-only details. None of this is on the paper.',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : _print,
                  icon: const Icon(Icons.print),
                  label: const Text('Print QR'),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _reprint,
                icon: const Icon(Icons.refresh),
                label: const Text('Reprint'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Prints at 40 x 40 mm through any Android print service. The '
            'built-in 58 mm thermal printer needs an ESC/POS driver, which is '
            'not wired up yet.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
