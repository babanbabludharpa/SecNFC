import 'package:flutter/material.dart';

import 'api_client.dart';

/// Plain-language messages for the merchant.
///
/// The transport detail (method, URL, IP, status code) belongs in the network
/// trace, never on screen: a cashier must read "Incorrect PIN", not
/// "HTTP 400 on POST http://192.168.1.9:8080/api/qr/redeem".
const Map<String, String> _friendly = {
  // Credentials / PIN
  'INVALID_PIN': 'Incorrect PIN. Ask the customer to try again.',
  'PIN_LOCKED':
      'Too many wrong PIN attempts. This wallet is locked - an admin must '
          'unlock it.',
  'PIN_NOT_SET':
      'This customer has no payment PIN yet. Set one before taking QR '
          'payments.',
  'QR_NEEDS_PIN':
      'This customer needs a payment PIN before a QR card can be issued.',
  'QR_INVALID_TOKEN': 'That QR card is not recognised. Scan the printed QR again.',
  'QR_UNKNOWN': 'That QR card is not on this server.',
  'QR_NOT_ACTIVE': 'This QR card has been stopped. Issue a replacement QR.',
  'QR_REVOKED':
      'This QR card was revoked. Issue a replacement QR to reactivate the '
          'wallet.',
  'QR_LOST': 'This QR card was reported lost. Issue a replacement QR.',
  // Customers / credentials
  'PHONE_TAKEN': 'A customer with this phone number already exists.',
  'WALLET_HAS_TAG':
      'This wallet already uses an NFC tag. A wallet carries either a tag or '
          'a QR, not both.',
  'WALLET_HAS_QR':
      'This wallet already uses a printed QR. Revoke the QR before linking a '
          'tag.',
  'TAG_ALREADY_ASSIGNED': 'This NFC tag is already linked to another wallet.',
  'NO_WALLET': 'This customer has no wallet yet.',
  // Money
  'INSUFFICIENT_FUNDS': 'Not enough balance in this wallet.',
  'SYNC_INSUFFICIENT_FUNDS': 'Not enough balance in this wallet.',
  'OVER_TXN_LIMIT':
      'That amount is above the per-transaction limit for this wallet.',
  'INVALID_AMOUNT': 'Enter an amount greater than zero.',
  'WALLET_FROZEN':
      'This wallet is frozen. Unfreeze it or issue a replacement before taking '
          'payments.',
  'WALLET_EXPIRED': 'This wallet has expired.',
  // Cards
  'TAG_COUNTER_REQUIRED': 'Hold the customer card on the phone and try again.',
  'SYNC_REQUIRED':
      'This card has offline payments that are not synced yet. Sync the '
          'offline queue, then try again.',
  'TAG_STALE':
      'This card is out of date. Refresh it from the customer profile, then '
          'try again.',
  'INVALID_UID': 'This card could not be read. Hold it flat and try again.',
  'TAG_NOT_OWNED': 'That card belongs to a different customer.',
  // Session / server
  'VALIDATION_FAILED': 'Some details are not valid. Check them and try again.',
  'DUPLICATE': 'This request was already processed.',
  'NOT_FOUND': 'That record was not found. Pull to refresh and try again.',
  'UNAUTHORIZED': 'Your session has expired. Sign in again.',
  'NETWORK_ERROR': 'Cannot reach the server. Check the connection and try again.',
  'HTTP_400': 'That request was refused. Check the details and try again.',
  'HTTP_401': 'Your session has expired. Sign in again.',
  'HTTP_403': 'You do not have permission to do that.',
  'HTTP_404': 'That record was not found. Pull to refresh and try again.',
  'HTTP_409': 'That clashes with something already saved. Refresh and try again.',
  'HTTP_500': 'The server had a problem. Please try again.',
  'HTTP_502': 'The server is not reachable right now. Please try again.',
  'HTTP_503': 'The server is busy. Please try again.',
  'HTTP_504': 'The server took too long to answer. Please try again.',
};

/// One short, human sentence for any thrown error.
String friendlyError(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
}) {
  if (error is ApiException) {
    final known = _friendly[error.code];
    if (known != null) return known;
    final message = error.message.trim();
    if (message.isEmpty || message.startsWith('HTTP ')) return fallback;
    return _tidy(message, fallback);
  }
  return _tidy(
    error.toString().replaceFirst(
        RegExp(r'^(Exception|StateError|Error|Bad state):\s*'), ''),
    fallback,
  );
}

String _tidy(String raw, String fallback) {
  var text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) return fallback;
  text = text[0].toUpperCase() + text.substring(1);
  if (!text.endsWith('.') && !text.endsWith('!') && !text.endsWith('?')) {
    text = '$text.';
  }
  return text;
}

/// Green confirmation for something that worked.
void showSuccess(BuildContext context, String message) =>
    _show(context, message, const Color(0xFF2E7D32),
        Icons.check_circle_outline);

/// Red explanation for something that did not.
void showError(BuildContext context, String message) => _show(
    context, message, const Color(0xFFC62828), Icons.error_outline,
    seconds: 5);

/// Neutral note (nothing failed, nothing was promised).
void showInfo(BuildContext context, String message) =>
    _show(context, message, const Color(0xFF37474F), Icons.info_outline);

void _show(
  BuildContext context,
  String message,
  Color color,
  IconData icon, {
  int seconds = 4,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: color,
      duration: Duration(seconds: seconds),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      content: Row(
        children: [
          Icon(icon, color: Colors.white, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    ));
}
