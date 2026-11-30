import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui_feedback.dart';

/// Terminal settings: server connection, POS enrollment, sign out.
///
/// No loose "save URL" field on the page: the current address is shown on one
/// row and edited in a dialog only when it actually needs to change.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _deviceNameCtrl = TextEditingController(text: 'POS-01');
  bool _busy = false;

  @override
  void dispose() {
    _deviceNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _editServer() async {
    final session = context.read<Session>();
    final controller = TextEditingController(text: session.baseUrl);
    // Preselect the current address so typing replaces it rather than
    // appending to it.
    controller.selection = TextSelection(
        baseOffset: 0, extentOffset: controller.text.length);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server address'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
              labelText: 'Server address', hintText: 'http://192.168.1.10:8080'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null || saved.isEmpty) return;
    await session.setBaseUrl(saved.trim());
    if (!mounted) return;
    showSuccess(context, 'Server address set to ${session.baseUrl}.');
  }

  Future<void> _enroll() async {
    final session = context.read<Session>();
    final name = _deviceNameCtrl.text.trim();
    setState(() => _busy = true);
    try {
      await session.enrollThisDevice(name.isEmpty ? 'POS-unnamed' : name);
      if (!mounted) return;
      showSuccess(context, 'POS enrolled. Device ID ${session.deviceId}.');
    } catch (e) {
      if (!mounted) return;
      showError(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Connection', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('Server connection'),
              subtitle: Text(session.baseUrl),
              trailing: const Icon(Icons.edit_outlined),
              onTap: _editServer,
            ),
          ),
          const Divider(height: 32),
          Text('POS device', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      'Status: ${session.deviceId == null ? "NOT ENROLLED" : "Enrolled as device #${session.deviceId}"}'),
                  Text(
                      'Device keypair: ${session.deviceKeys.hasKeys ? "present" : "missing"}',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 4),
                  const Text(
                    'The device private key (EC P-256) signs offline transactions and unwraps '
                    'wallet keys. It never leaves this device.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _deviceNameCtrl,
            decoration: const InputDecoration(
                labelText: 'Device name (shown in server logs)'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _enroll,
            icon: const Icon(Icons.devices),
            label: Text(session.deviceId == null
                ? 'Enroll this POS'
                : 'Re-enroll (new key)'),
          ),
          if (session.role != 'ADMIN')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Note: enrollment requires an ADMIN login (current role: ${session.role}).',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.error, fontSize: 12),
              ),
            ),
          const Divider(height: 32),
          Text('Session', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await context.read<Session>().logout();
              if (context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
