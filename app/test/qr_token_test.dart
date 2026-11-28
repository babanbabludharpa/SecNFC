import 'package:flutter_test/flutter_test.dart';
import 'package:merchant_app/core/qr_token.dart';

void main() {
  const token =
      'NWQ1.7Q2M4XR9T1B8K3V6Z5N0C2D4E6.9A1B3C5D7E9F1G3H5J7K9M1N3P';

  test('accepts a well-formed printed QR token', () {
    expect(QrToken.isWalletQr(token), isTrue);
    // Scanners may hand back whitespace / lowercase; the server MAC is
    // case-insensitive because the token is normalised before it is checked.
    expect(QrToken.isWalletQr('  ${token.toLowerCase()}  '), isTrue);
  });

  test('rejects legacy and foreign payloads instead of calling the server', () {
    expect(QrToken.isWalletQr('NWC1|NWABCDEF2345'), isFalse);
    expect(QrToken.isWalletQr('https://example.com/pay'), isFalse);
    expect(QrToken.isWalletQr(null), isFalse);
    expect(QrToken.isWalletQr(token.substring(0, 20)), isFalse);
    // One character missing from the MAC must not pass the shape check.
    expect(QrToken.isWalletQr(token.substring(0, token.length - 1)), isFalse);
  });
}
