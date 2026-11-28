/// Printed-QR token format (must match the backend's QrTokenService).
///
///   NWQ1.<26-char base32 qrId>.<26-char base32 HMAC>
///
/// The token is opaque: it contains no wallet code, no name and no balance.
/// Only the server can resolve it, and every payment still needs the customer
/// PIN - so a photographed card is useless on its own.
///
/// The app checks the SHAPE here (so a random QR on a poster is ignored instead
/// of being sent to the server), and the server checks the HMAC.
class QrToken {
  static final RegExp _pattern =
      RegExp(r'^NWQ1\.[0-9A-Z]{26}\.[0-9A-Z]{26}$');

  static bool isWalletQr(String? value) {
    if (value == null) return false;
    return _pattern.hasMatch(value.trim().toUpperCase());
  }

  static String normalize(String value) => value.trim().toUpperCase();

  /// Short, non-sensitive label for the screen ("NWQ1.R7K2...").
  static String shortLabel(String token) {
    final t = normalize(token);
    return t.length <= 12 ? t : '${t.substring(0, 12)}...';
  }
}
