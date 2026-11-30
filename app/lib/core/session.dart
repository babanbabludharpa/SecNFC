import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'device_keys.dart';
import 'local_db.dart';
import 'models.dart';
import 'secure_store.dart';
import 'sync_service.dart';
import 'wallet_crypto.dart';

/// App session state: auth, device identity, local database, wallet-key cache.
class Session extends ChangeNotifier {
  final ApiClient api = ApiClient();
  final DeviceKeys deviceKeys = DeviceKeys();
  final LocalDb db = LocalDb();

  /// App-wide offline-queue sync: pushes queued payments the moment this POS
  /// has network again, without waiting for a screen to be opened.
  late final SyncService sync = SyncService(
    api: api,
    db: db,
    deviceId: () => deviceId,
    loggedIn: () => loggedIn,
  );

  bool booting = true;
  bool loggedIn = false;
  String? username;
  String? role;
  int? merchantId;
  int? deviceId;
  /// Fallback only: used the first time the app runs, before a server address
  /// has ever been saved. Everything after that comes from [SecureStore].
  static const defaultBaseUrl = 'http://192.168.29.149:8080';
  String baseUrl = defaultBaseUrl;

  int? get deviceIdOrNull => deviceId;

  /// Turns whatever the merchant typed into a usable base URL:
  /// "192.168.1.42:8080/" -> "http://192.168.1.42:8080".
  /// Without this a missing scheme made Dio treat the address as a relative
  /// path, so the request silently kept going to the previous server.
  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return url;
    if (!url.contains('://')) url = 'http://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Session() {
    api.onTokensRotated = (a, r) async {
      await SecureStore.write(SecureStore.kAccessToken, a);
      await SecureStore.write(SecureStore.kRefreshToken, r);
    };
    api.onSessionExpired = () => _forceLogout();
    // Screens watch Session, so a sync in the background (applied / rejected /
    // queued count) refreshes badges and notes without extra wiring.
    sync.addListener(notifyListeners);
  }

  Future<void> bootstrap() async {
    final storedUrl = await SecureStore.read(SecureStore.kBaseUrl);
    if (storedUrl != null && storedUrl.isNotEmpty) {
      // Normalise on read too, so an address saved by an older build (no
      // scheme, trailing slash) still points where the merchant meant.
      baseUrl = normalizeBaseUrl(storedUrl);
    }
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

    // Resume the queue as soon as the app starts, not when a screen opens.
    if (loggedIn) sync.start();
  }

  /// Change the server the app talks to. Takes effect on the very next
  /// request (no restart), is persisted for the next launch, and notifies
  /// listeners so every screen showing the address refreshes.
  Future<void> setBaseUrl(String url) async {
    final next = normalizeBaseUrl(url);
    if (next.isEmpty) return;
    baseUrl = next;
    api.setBaseUrl(baseUrl);
    notifyListeners();
    await SecureStore.write(SecureStore.kBaseUrl, baseUrl);

    // A new address should pick up the queue immediately.
    sync.kick();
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

    // Start/retry the background queue right after signing in.
    sync.start();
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

  @override
  void dispose() {
    // The background sync timer and the lifecycle observer live with the
    // session: stop them when the provider tears it down.
    sync.removeListener(notifyListeners);
    sync.dispose();
    super.dispose();
  }

  Future<void> _forceLogout() async {
    await SecureStore.clearSession();
    deviceKeys.clearWalletKeyCache();
    sync.pause();
    api.setTokens(null, null);
    loggedIn = false;
    username = null;
    role = null;
    merchantId = null;
    notifyListeners();
  }
}
