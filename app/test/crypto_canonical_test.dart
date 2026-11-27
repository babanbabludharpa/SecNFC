// Unit tests for the wallet-record crypto and the device-signature canonical
// string - the two parity surfaces between this POS app and the Java backend.
// A mismatch in either would make every tag unreadable or every sync item
// signature-invalid, so they are pinned here exactly.
//
// The canonical string MUST equal SyncService.canonical() on the server:
//   "v1|" + idem + "|" + walletCode + "|" + amount + "|" + counter + "|" + ts + "|" + narration

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:pointycastle/asn1.dart';

import 'package:merchant_app/core/device_keys.dart';
import 'package:merchant_app/core/wallet_crypto.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // DeviceKeys.generate() persists to flutter_secure_storage; stub the
  // plugin channel so tests run without the native plugin.
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => '');

  group('canonicalTxn (must match the server byte-for-byte)', () {
    test('builds the v1 pipe format in the exact field order', () {
      final c = DeviceKeys.canonicalTxn(
          'idem-1', 'NWABC123', 2500, 7, 1700000000000, 'two chai');
      expect(c, 'v1|idem-1|NWABC123|2500|7|1700000000000|two chai');
    });

    test('empty narration stays empty (server nulls map to "")', () {
      final c = DeviceKeys.canonicalTxn(
          'idem-2', 'NWXYZ9', 100, 1, 1700000000001, '');
      expect(c, 'v1|idem-2|NWXYZ9|100|1|1700000000001|');
    });
  });

  group('WalletCrypto record round-trip', () {
    const walletCode = 'NWTESTCODE';
    final tagUid =
        Uint8List.fromList([0x04, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0x11]);

    Uint8List build(Uint8List key, {int balance = 50000, int counter = 1}) =>
        WalletCrypto.buildRecord(
          walletKey: key,
          tagUid: tagUid,
          walletCode: walletCode,
          balancePaise: balance,
          maxTxnPaise: 50000,
          maxTxnOfflinePaise: 50000,
          offlineCapPaise: 50000,
          offlineSpentPaise: 0,
          offlineTxnCount: 0,
          offlineTxnLimit: 5,
          validUntilEpochSec: 0,
          counter: counter,
          lastTwo: const [],
        );

    test('buildRecord parses back to identical field values', () {
      final key = Uint8List.fromList(List.generate(32, (i) => i + 1));
      final raw = build(key);
      expect(raw, isNotEmpty);

      final parsed = WalletCrypto.parseRecord(raw, tagUid, key);
      expect(parsed, isNotNull, reason: 'GCM auth must succeed');
      expect(parsed!.walletCode, walletCode);
      expect(parsed.balancePaise, 50000);
      expect(parsed.counter, 1);
      expect(parsed.offlineTxnLimit, 5);
    });

    test('tampered payload fails GCM auth (returns null)', () {
      final key = Uint8List.fromList(List.generate(32, (i) => 90 - i));
      final raw = build(key, balance: 1234);
      final tampered = Uint8List.fromList(raw);
      tampered[tampered.length ~/ 2] ^= 0xFF;
      expect(WalletCrypto.parseRecord(tampered, tagUid, key), isNull);
    });

    test('wrong key fails GCM auth (returns null)', () {
      final key = Uint8List.fromList(List.generate(32, (i) => i + 1));
      final other = Uint8List.fromList(List.generate(32, (i) => 200 - i));
      final raw = build(key, balance: 1234);
      expect(WalletCrypto.parseRecord(raw, tagUid, other), isNull);
    });
  });

  group('DeviceKeys signature <-> Java SHA256withECDSA', () {
    test('generate + sign + local verify round-trip', () async {
      final dk = DeviceKeys();
      await dk.generate();
      expect(dk.hasKeys, isTrue);

      final canonical = DeviceKeys.canonicalTxn(
          'idem-3', 'NWSIGTST', 300, 4, 1700000000002, 'sig test');
      final sig = dk.sign(canonical);
      expect(sig, isNotEmpty);

      // Verify with pointycastle's verifier + the device public key,
      // the same math Java's SHA256withECDSA uses.
      final verifier = ECDSASigner(SHA256Digest());
      verifier.init(false,
          PublicKeyParameter<ECPublicKey>(dk.publicKey as ECPublicKey));
      final ok = verifier.verifySignature(
          Uint8List.fromList(utf8.encode(canonical)),
          _derToECSignature(sig));
      expect(ok, isTrue, reason: 'own signature must verify');

      final bad = verifier.verifySignature(
          Uint8List.fromList(utf8.encode('$canonical-tampered')),
          _derToECSignature(sig));
      expect(bad, isFalse, reason: 'tampered canonical must NOT verify');
    });
  });
}

/// Parse a DER-encoded ECDSA signature into (r, s).
ECSignature _derToECSignature(Uint8List der) {
  final parser = ASN1Parser(der);
  final seq = parser.nextObject() as ASN1Sequence;
  final r = (seq.elements![0] as ASN1Integer).integer!;
  final s = (seq.elements![1] as ASN1Integer).integer!;
  return ECSignature(r, s);
}
