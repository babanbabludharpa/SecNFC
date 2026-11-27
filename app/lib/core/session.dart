import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'device_keys.dart';
import 'local_db.dart';
import 'models.dart';
import 'secure_store.dart';
import 'wallet_crypto.dart';

/// App session state: auth, device identity, local database, wallet-key cache.
class Session extends ChangeNotifier {
  final ApiClient api = ApiClient();
  final DeviceKeys deviceKeys = DeviceKeys();
  final LocalDb db = LocalDb();

  bool booting = true;
  bool loggedIn = false;
  String? username;
  String? role;
  int? merchantId;
  int? deviceId;
  String baseUrl = 'http://192.168.29.149:8080'; // Android emulator -> host localhost

  int? get deviceIdOrNull => deviceId;

  Session() {
    api.onTokensRotated = (a, r) async {
      await SecureStore.write(SecureStore.kAccessToken, a);
      await SecureStore.write(SecureStore.kRefreshToken, r);
    };
    api.onSessionExpired = () => _forceLogout();
  }

  Future<void> bootstrap() async {
    final storedUrl = await SecureStore.read(SecureStore.kBaseUrl);
    if (storedUrl != null && storedUrl.isNotEmpty) baseUrl = storedUrl;
    api.setBaseUrl(baseUrl);

    await deviceKeys.loadOrCreate();

    final access = await SecureStore.read(SecureStore.kAccessToken);
    final refresh = await SecureStore.read(SecureStore.kRefreshToken);
    final storedDevice = await SecureStore.read(SecureStore.kDeviceId);
    if (storedDevice != null) deviceId = int.tryParse(storedDevice);

    if (access != null && refresh != null) {
      api.setTokens(access, refresh);
      username = await SecureStore.read(SecureStore.kUsername);
      role = await SecureStore.read(SecureStore.kRole);
      final mid = await SecureStore.read(SecureStore.kMerchantId);
      merchantId = mid == null ? null : int.tryParse(mid);
      loggedIn = true;
    }

    booting = false;
    notifyListeners();
  }

  Future<void> setBaseUrl(String url) async {
    baseUrl = url.trim();
    api.setBaseUrl(baseUrl);
    await SecureStore.write(SecureStore.kBaseUrl, baseUrl);
  }

  Future<void> login(String user, String password) async {
    final s = await api.login(user, password);
    username = s.username;
    role = s.role;
    merchantId = s.merchantId;
    loggedIn = true;

    await SecureStore.write(SecureStore.kAccessToken, s.accessToken);
    await SecureStore.write(SecureStore.kRefreshToken, s.refreshToken);
    await SecureStore.write(SecureStore.kUsername, s.username);
    await SecureStore.write(SecureStore.kRole, s.role);
    await SecureStore.write(SecureStore.kMerchantId, s.merchantId.toString());
    notifyListeners();
  }

  Future<void> enrollThisDevice(String name) async {
    if (!deviceKeys.hasKeys) await deviceKeys.generate();
    final pubB64 = base64Encode(DeviceKeys.x509Bytes(deviceKeys.publicKey!));
    final id = await api.enrollDevice(name, pubB64);
    deviceId = id;
    await SecureStore.write(SecureStore.kDeviceId, id.toString());
    await SecureStore.write(SecureStore.kDeviceName, name);
    notifyListeners();
  }

  /// Get K_w for a wallet: RAM cache first, else unwrap from a fresh server snapshot.
  Future<Uint8List?> walletKeyFor(SnapshotDto snapshot) async {
    final cached = deviceKeys.cachedWalletKey(snapshot.walletCode);
    if (cached != null) return cached;
    if (deviceKeys.privateKey == null) return null;
    final key = WalletCrypto.unwrapWalletKey(
        snapshot.wrappedKey, deviceKeys.privateKey!);
    await deviceKeys.cacheWalletKey(snapshot.walletCode, key);
    return key;
  }

  Future<void> logout() async {
    await api.logout();
    await _forceLogout();
  }

  Future<void> _forceLogout() async {
    await SecureStore.clearSession();
    deviceKeys.clearWalletKeyCache();
    api.setTokens(null, null);
    loggedIn = false;
    username = null;
    role = null;
    merchantId = null;
    notifyListeners();
  }
}
