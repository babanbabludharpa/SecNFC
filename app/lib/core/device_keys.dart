import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import 'secure_store.dart';

/// POS device identity: an EC P-256 keypair used for
///  - ECIES unwrapping of per-wallet AES keys (ECDH half)
///  - signing offline transactions (ECDSA/SHA-256)
///
/// POC: the private key is generated here and stored in flutter_secure_storage.
/// Production upgrade path: move the key into Android StrongBox/Keystore
/// (non-exportable) so the private half can never leave the secure element.
class DeviceKeys {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static final ECDomainParameters _params = ECDomainParameters('prime256v1');

  ECPublicKey? _publicKey;
  ECPrivateKey? _privateKey;
  final Map<String, Uint8List> _walletKeyCache = {}; // walletCode -> K_w (RAM)

  ECPublicKey? get publicKey => _publicKey;
  ECPrivateKey? get privateKey => _privateKey;
  bool get hasKeys => _privateKey != null && _publicKey != null;

  /// Unwrapped wallet keys, cached in RAM and persisted to the OS keystore.
  ///
  /// Persisting them is what lets a POS that has already seen a card keep taking
  /// offline payments after an app restart - before this, every restart made
  /// offline payment impossible until the device went online once per card.
  static const _walletKeyPrefix = 'wallet_key_';

  Uint8List? cachedWalletKey(String walletCode) => _walletKeyCache[walletCode];

  /// RAM cache, then the keystore copy. Returns null when this device has never
  /// held the key for that wallet.
  Future<Uint8List?> loadCachedWalletKey(String walletCode) async {
    final mem = _walletKeyCache[walletCode];
    if (mem != null) return mem;
    try {
      final stored =
          await _storage.read(key: '$_walletKeyPrefix$walletCode');
      if (stored == null) return null;
      final key = base64Decode(stored);
      if (key.length != 32) return null;
      _walletKeyCache[walletCode] = key;
      return key;
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheWalletKey(String walletCode, Uint8List key) async {
    _walletKeyCache[walletCode] = key;
    try {
      await _storage.write(
          key: '$_walletKeyPrefix$walletCode', value: base64Encode(key));
    } catch (_) {
      // Keystore write failure only costs offline capability after a restart.
    }
  }

  void clearWalletKeyCache() => _walletKeyCache.clear();

  static SecureRandom _secureRandom() {
    final random = FortunaRandom();
    final seed = Uint8List.fromList(
        List.generate(32, (_) => Random.secure().nextInt(256)));
    random.seed(KeyParameter(seed));
    return random;
  }

  /// Load the existing device keypair or generate + persist a new one.
  Future<void> loadOrCreate() async {
    final privHex = await _storage.read(key: SecureStore.kDevicePrivKey);
    final pubB64 = await _storage.read(key: SecureStore.kDevicePubKey);
    if (privHex != null && pubB64 != null) {
      final d = BigInt.parse(privHex, radix: 16);
      _privateKey = ECPrivateKey(d, _params);
      _publicKey = _publicFromBytes(base64Decode(pubB64));
      return;
    }
    await generate();
  }

  Future<void> generate() async {
    final generator = ECKeyGenerator()
      ..init(ParametersWithRandom(
          ECKeyGeneratorParameters(_params), _secureRandom()));
    final pair = generator.generateKeyPair();
    _publicKey = pair.publicKey as ECPublicKey;
    _privateKey = pair.privateKey as ECPrivateKey;

    await _storage.write(
        key: SecureStore.kDevicePrivKey,
        value: _privateKey!.d!.toRadixString(16).padLeft(64, '0'));
    await _storage.write(
        key: SecureStore.kDevicePubKey,
        value: base64Encode(x509Bytes(_publicKey!)));
  }

  /// X509 SubjectPublicKeyInfo bytes (matches Java key.getEncoded() for EC P-256).
  static Uint8List x509Bytes(ECPublicKey pub) {
    final point = pub.Q!.getEncoded(false); // 65 bytes: 0x04 || X || Y
    const prefix = [
      0x30,
      0x59,
      0x30,
      0x13,
      0x06,
      0x07,
      0x2a,
      0x86,
      0x48,
      0xce,
      0x3d,
      0x02,
      0x01,
      0x06,
      0x08,
      0x2a,
      0x86,
      0x48,
      0xce,
      0x3d,
      0x03,
      0x01,
      0x07,
      0x03,
      0x42,
      0x00,
    ];
    return Uint8List.fromList([...prefix, ...point]);
  }

  /// Canonical offline transaction string. MUST match the backend byte for byte.
  static String canonicalTxn(String idemKey, String walletCode, int amountPaise,
      int counter, int timestampMs, String narration) {
    return 'v1|$idemKey|$walletCode|$amountPaise|$counter|$timestampMs|$narration';
  }

  /// ECDSA/SHA-256 over the canonical string, DER-encoded
  /// (Java SHA256withECDSA compatible). Deterministic RFC 6979 k.
  static Uint8List signWith(ECPrivateKey key, String message) {
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64));
    signer.init(true, PrivateKeyParameter<ECPrivateKey>(key));
    final sig =
        signer.generateSignature(Uint8List.fromList(utf8.encode(message)))
            as ECSignature;

    final seq = ASN1Sequence()
      ..add(ASN1Integer(sig.r))
      ..add(ASN1Integer(sig.s));
    return seq.encode();
  }

  /// Sign with this device's private key (throws when not generated/loaded).
  Uint8List sign(String message) {
    final priv = _privateKey;
    if (priv == null) {
      throw StateError('Device keypair not available');
    }
    return signWith(priv, message);
  }

  /// The ephemeral public key arrives from the server as X509 base64.
  static ECPoint decodeEphemeralPoint(String x509Base64) {
    final bytes = base64Decode(x509Base64.replaceAll(RegExp(r'\s'), ''));
    final pointBytes = bytes.sublist(bytes.length - 65);
    return _params.curve.decodePoint(pointBytes)!;
  }

  static Uint8List ecdhShared(ECPrivateKey priv, ECPoint otherPoint) {
    final agreement = ECDHBasicAgreement()..init(priv);
    final z = agreement.calculateAgreement(ECPublicKey(otherPoint, _params));
    final hexStr = z.toRadixString(16).padLeft(64, '0');
    return Uint8List.fromList([
      for (var i = 0; i < hexStr.length; i += 2)
        int.parse(hexStr.substring(i, i + 2), radix: 16)
    ]);
  }

  static ECPublicKey _publicFromBytes(Uint8List bytes) {
    final pointBytes = bytes.sublist(bytes.length - 65);
    final point = _params.curve.decodePoint(pointBytes)!;
    return ECPublicKey(point, _params);
  }
}
