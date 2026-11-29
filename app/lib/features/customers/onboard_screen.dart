import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui_feedback.dart';
import 'customer_detail_screen.dart';
import 'link_tag_screen.dart';

/// Customer onboarding wizard: details -> verify -> issue the wallet.
///
/// The wallet always belongs to the customer and is opened by the credential
/// they are given: an NFC tag, or - when they have no tag - a printed QR whose
/// wallet id is generated on the server exactly like a tag's. One wallet, one
/// credential.
class OnboardScreen extends StatefulWidget {
  const OnboardScreen({super.key});

  @override
  State<OnboardScreen> createState() => _OnboardScreenState();
}

class _OnboardScreenState extends State<OnboardScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  bool _busy = false;
  String? _error;
  int? _customerId;
  String _customerName = '';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _createCustomer() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = context.read<Session>();
      final c = await session.api.createCustomer(
          _nameCtrl.text.trim(), _phoneCtrl.text.trim(), _pinCtrl.text.trim());
      if (!mounted) return;
      setState(() {
        _customerId = c.id;
        _customerName = c.name;
      });
      showSuccess(context, 'Customer created. Now issue the wallet.');
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Onboard customer')),
      body: Stepper(
        currentStep: _customerId == null ? 0 : 1,
        controlsBuilder: (context, details) => const SizedBox.shrink(),
        steps: [
          Step(
            isActive: _customerId == null,
            title: const Text('Customer details'),
            subtitle: const Text(
                'Basic details + OTP-style verification (POC: phone validated by format)'),
            content: Form(
              key: _formKey,
              child: Column(
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(labelText: 'Full name'),
                    validator: (v) => (v == null || v.trim().length < 3)
                        ? 'Name must be at least 3 characters'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _phoneCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Phone (10 digits)'),
                    keyboardType: TextInputType.phone,
                    validator: (v) => (v == null ||
                            !RegExp(r'^[6-9]\d{9}$').hasMatch(v.trim()))
                        ? 'Enter a valid 10-digit mobile number'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pinCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Payment PIN (4-6 digits, for QR payments)'),
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    validator: (v) =>
                        (v == null || !RegExp(r'^\d{4,6}$').hasMatch(v))
                            ? 'PIN must be 4-6 digits'
                            : null,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createCustomer,
                    icon: const Icon(Icons.how_to_reg),
                    label: const Text('Verify and create customer'),
                  ),
                ],
              ),
            ),
          ),
          Step(
            isActive: _customerId != null,
            title: const Text('Issue the wallet'),
            subtitle: const Text(
                'Every customer gets one wallet - give them an NFC tag or a printed QR'),
            content: _customerId == null
                ? const Text('Complete step 1 first.')
                : _issueOptions(_customerId!),
          ),
        ],
      ),
    );
  }

  Widget _issueOptions(int customerId) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFE8F5E9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFA5D6A7)),
          ),
          child: Row(
            children: [
              const Icon(Icons.check_circle_outline,
                  color: Color(0xFF2E7D32)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${_customerName.isEmpty ? 'Customer' : _customerName} is '
                  'verified. Choose how this customer will pay.',
                  style: const TextStyle(color: Color(0xFF1B5E20)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: Icon(Icons.contactless, color: theme.colorScheme.primary),
            title: const Text('Link NFC tag'),
            subtitle: const Text(
                'Issue a physical card and write the wallet onto it. Works '
                'online and offline.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => LinkTagScreen(customerId: customerId)));
            },
          ),
        ),
        Card(
          child: ListTile(
            leading: Icon(Icons.qr_code_2, color: theme.colorScheme.primary),
            title: const Text('Assign printed QR'),
            subtitle: const Text(
                'Generates the wallet and opens the customer profile, where the '
                'QR is created and printed. Online payments only.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          CustomerDetailScreen(customerId: customerId)));
            },
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
