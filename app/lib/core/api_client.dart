import 'package:dio/dio.dart';

import 'models.dart';
import 'nfc/nfc_debug.dart';

/// Thin typed API client. Handles the auth header and one transparent
/// access-token refresh on 401 - and on 403, because some backends and
/// proxies answer an expired/invalid token with 403 instead of 401, which
/// previously surfaced as a hard, cryptic failure.
///
/// Every request/response line lands in the NFC-DBG trace with tag [NET]
/// (the Authorization header is never logged). 4xx/5xx errors carry the
/// method, full URL, status code and a body snippet, so the failing call
/// is identifiable straight from the error text on screen.
class ApiClient {
  late final Dio dio;
  String? _accessToken;
  String? _refreshToken;

  // Mutable on purpose: Session wires these callbacks after construction.
  void Function(String access, String refresh)? onTokensRotated;
  void Function()? onSessionExpired;

  ApiClient({this.onTokensRotated, this.onSessionExpired}) {
    dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      // 4xx must throw DioException so the 401/403 -> refresh -> retry
      // interceptor fires.
      validateStatus: (code) => code != null && code < 400,
    ));
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        options.extra['t0'] = DateTime.now();
        NfcDbg.log(
            '>> ${options.method} ${options.uri.path}'
            '${options.uri.hasQuery ? '?${options.uri.query}' : ''}'
            ' (auth: ${_accessToken != null ? 'yes' : 'NO'})',
            tag: 'NET');
        if (_accessToken != null) {
          options.headers['Authorization'] = 'Bearer $_accessToken';
        }
        handler.next(options);
      },
      onResponse: (r, handler) {
        NfcDbg.log(
            '<< ${r.statusCode} ${r.requestOptions.method} '
            '${r.requestOptions.uri.path} in ${_ms(r.requestOptions)}ms',
            tag: 'NET');
        handler.next(r);
      },
      onError: (err, handler) async {
        final req = err.requestOptions;
        final status = err.response?.statusCode;
        NfcDbg.log('<< FAILED ${req.method} ${req.path}: ${_describe(err)}',
            tag: 'NET');
        final isAuthPath = req.path.contains('/api/auth/');
        // 403 is refreshed too: a backend that answers expired tokens with
        // 403 would otherwise never trigger the refresh flow.
        final wantRefresh = (status == 401 || status == 403) &&
            !isAuthPath &&
            _refreshToken != null;
        // 'retried' guards against loops: a request that already went through
        // one refresh+retry must fail loudly instead of retrying again.
        if (wantRefresh && req.extra['retried'] != true) {
          try {
            NfcDbg.log(
                'HTTP $status on ${req.method} ${req.path} -> '
                'refreshing tokens once',
                tag: 'NET');
            final rotated = await _refreshTokens();
            req.extra['retried'] = true;
            req.headers['Authorization'] = 'Bearer ${rotated.accessToken}';
          } catch (e) {
            NfcDbg.log(
                'refresh failed (${NfcDbg.short(e, 160)}) -> session expired',
                tag: 'NET');
            onSessionExpired?.call();
            handler.next(err);
            return;
          }
          try {
            final resp = await dio.fetch(req);
            handler.resolve(resp);
          } on DioException catch (e) {
            // Tokens refreshed fine, but the retried request still failed
            // (e.g. a genuine permission 403) - surface that error as-is.
            handler.next(e);
          }
          return;
        }
        handler.next(err);
      },
    ));
  }

  int _ms(RequestOptions req) {
    final t0 = req.extra['t0'];
    return t0 is DateTime ? DateTime.now().difference(t0).inMilliseconds : -1;
  }

  void setBaseUrl(String url) {
    dio.options.baseUrl =
        url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    NfcDbg.log('base URL -> ${dio.options.baseUrl}', tag: 'NET');
  }

  void setTokens(String? access, String? refresh) {
    _accessToken = access;
    _refreshToken = refresh;
    NfcDbg.log(
        'auth tokens ${access == null ? 'CLEARED' : 'set '
            '(access + ${refresh == null ? 'no' : 'yes'} refresh)'}',
        tag: 'NET');
  }

  // ---------- error formatting ----------

  /// One-line description of a failed exchange for the trace log.
  String _describe(DioException e) {
    final r = e.response;
    if (r != null) {
      final b = StringBuffer('HTTP ${r.statusCode}');
      final data = r.data;
      if (data is Map && data['message'] != null) {
        b.write(' ${data['message']}');
      } else if (data is Map && data['error'] != null) {
        b.write(' ${data['error']}');
      } else {
        final body = data == null
            ? ''
            : data.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        if (body.isEmpty) {
          b.write(' (empty body)');
        } else {
          b.write(' ${NfcDbg.short(body, 140)}');
        }
      }
      final ct = r.headers.value(Headers.contentTypeHeader) ?? '';
      if (ct.contains('html')) b.write(' [HTML - not the wallet backend]');
      return b.toString();
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'timeout';
      case DioExceptionType.connectionError:
        return 'no connection';
      case DioExceptionType.badCertificate:
        return 'bad certificate';
      case DioExceptionType.cancel:
        return 'cancelled';
      case DioExceptionType.badResponse:
        return 'bad response';
      case DioExceptionType.unknown:
        return NfcDbg.short(e.error ?? e.message, 120);
      default:
        // Newer Dio variants add enum values (e.g. transformTimeout);
        // fall back to the generic description instead of failing to compile.
        return e.type.name;
    }
  }

  /// Human-readable message for an error dialog: identifies the exact call,
  /// the status, and what the server actually said.
  String _message(Object e) {
    if (e is DioException) {
      final r = e.response;
      final req = r?.requestOptions;
      if (r != null && req != null) {
        final b = StringBuffer(
            'HTTP ${r.statusCode} on ${req.method} ${req.uri}: ');
        final data = r.data;
        if (data is Map && data['message'] != null) {
          b.write(data['message'].toString());
        } else if (data is Map && data['error'] != null) {
          b.write(data['error'].toString());
        } else {
          final body = data == null
              ? ''
              : data.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
          b.write(body.isEmpty ? 'no response body' : NfcDbg.short(body, 160));
        }
        final ct = r.headers.value(Headers.contentTypeHeader) ?? '';
        if (ct.contains('html')) {
          b.write(' (body is HTML - this host is NOT the wallet backend; '
              'fix the server URL in Settings)');
        }
        return b.toString();
      }
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Timeout talking to ${dio.options.baseUrl}. Is the server '
              'running and the URL correct?';
        case DioExceptionType.connectionError:
          return 'Cannot connect to ${dio.options.baseUrl}. Check the URL '
              '(right IP and port, http:// prefix) and that phone and server '
              'are on the same network.';
        case DioExceptionType.badCertificate:
          return 'TLS certificate rejected by ${dio.options.baseUrl}.';
        case DioExceptionType.cancel:
          return 'Request was cancelled.';
        case DioExceptionType.badResponse:
          return NfcDbg.short(e.message, 200);
        case DioExceptionType.unknown:
          return NfcDbg.short(e.error ?? e.message ?? 'Network error', 200);
        default:
          // Newer Dio variants add enum values (e.g. transformTimeout).
          return 'Network error (${e.type.name}) talking to '
              '${dio.options.baseUrl}.';
      }
    }
    return e.toString();
  }

  String _code(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['code'] != null) return data['code'].toString();
      final status = e.response?.statusCode;
      if (status != null) return 'HTTP_$status';
    }
    return 'NETWORK_ERROR';
  }

  bool _ok(Response r) =>
      r.statusCode != null && r.statusCode! >= 200 && r.statusCode! < 300;

  Never _fail(Object e) => throw ApiException(_code(e), _message(e));

  // ---------- auth ----------

  Future<AuthSession> login(String username, String password) async {
    try {
      final r = await dio.post('/api/auth/login',
          data: {'username': username, 'password': password});
      if (!_ok(r)) _fail(r);
      final s = AuthSession.fromJson(r.data);
      setTokens(s.accessToken, s.refreshToken);
      NfcDbg.log('login OK as ${s.username} (role ${s.role})', tag: 'NET');
      return s;
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<AuthSession> _refreshTokens() async {
    NfcDbg.log('POST /api/auth/refresh (rotating tokens)', tag: 'NET');
    final bare = Dio(BaseOptions(
      baseUrl: dio.options.baseUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
    ));
    final r = await bare
        .post('/api/auth/refresh', data: {'refreshToken': _refreshToken});
    if (r.statusCode != 200) throw Exception('refresh failed');
    final s = AuthSession.fromJson(r.data);
    setTokens(s.accessToken, s.refreshToken);
    onTokensRotated?.call(s.accessToken, s.refreshToken);
    NfcDbg.log('token refresh OK', tag: 'NET');
    return s;
  }

  // ---------- devices ----------

  Future<int> enrollDevice(String name, String publicKeyBase64) async {
    try {
      final r = await dio.post('/api/devices/enroll',
          data: {'name': name, 'publicKey': publicKeyBase64});
      if (!_ok(r)) _fail(r);
      return (r.data['deviceId'] as num).toInt();
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  // ---------- customers ----------

  Future<List<CustomerSummary>> searchCustomers(String q) async {
    try {
      final r =
          await dio.get('/api/customers', queryParameters: {'q': q, 'limit': 30});
      if (!_ok(r)) _fail(r);
      return ((r.data as List)).map((c) => CustomerSummary.fromJson(c)).toList();
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<CustomerDetail> customerDetail(int id) async {
    try {
      final r = await dio.get('/api/customers/$id');
      if (!_ok(r)) _fail(r);
      return CustomerDetail.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<CustomerSummary> createCustomer(
      String name, String phone, String pin) async {
    try {
      final r = await dio.post('/api/customers',
          data: {'name': name, 'phone': phone, 'pin': pin});
      if (!_ok(r)) _fail(r);
      return CustomerSummary.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  // ---------- tags / wallets ----------

  Future<WalletOpResponse> issueTag(
      String uid, int customerId, int deviceId) async {
    try {
      final r = await dio.post('/api/tags/issue',
          data: {'uid': uid, 'customerId': customerId, 'deviceId': deviceId});
      if (!_ok(r)) _fail(r);
      return WalletOpResponse.fromJson({
        'duplicate': false,
        'snapshot': r.data['snapshot'],
      });
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Retire a tag: frees the UID for reissue, freezes its wallet.
  Future<void> retireTag(String uid) async {
    try {
      final r = await dio.post('/api/tags/retire', data: {'uid': uid});
      if (!_ok(r)) _fail(r);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Mark a tag lost: wallet frozen, card data dead.
  Future<void> markTagLost(String uid) async {
    try {
      final r = await dio.post('/api/tags/lost', data: {'uid': uid});
      if (!_ok(r)) _fail(r);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Replace a customer's card: retires the old tag, links the new physical
  /// UID to the SAME wallet and reactivates the wallet if the old card was
  /// reported lost/retired. Returns the snapshot to write onto the new card.
  Future<WalletOpResponse> reissueTag(
      String oldUid, String newUid, int customerId, int deviceId) async {
    try {
      final r = await dio.post('/api/tags/reissue', data: {
        'oldUid': oldUid,
        'newUid': newUid,
        'customerId': customerId,
        'deviceId': deviceId,
      });
      if (!_ok(r)) _fail(r);
      return WalletOpResponse.fromJson({
        'duplicate': false,
        'snapshot': r.data['snapshot'],
      });
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  // ---------- printed QR credentials ----------

  /// Assign (or fetch) the customer's printed QR.
  ///
  /// The server refuses when the customer already holds an NFC tag: a wallet
  /// carries either a tag or a QR, never both.
  Future<QrCardDto> assignQr(int customerId, int deviceId) async {
    try {
      final r = await dio.post('/api/qr/assign',
          data: {'customerId': customerId, 'deviceId': deviceId});
      if (!_ok(r)) _fail(r);
      return QrCardDto.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// The customer's current QR credential, or null when they have none.
  Future<QrCardDto?> qrForCustomer(int customerId) async {
    try {
      final r = await dio.get('/api/qr/customer/$customerId');
      if (!_ok(r)) _fail(r);
      if (r.statusCode == 204 || r.data == null) return null;
      return QrCardDto.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Same physical QR, another print (the server records the print count).
  Future<QrCardDto> reprintQr(String qrId, int deviceId) async {
    try {
      final r = await dio.post('/api/qr/reprint',
          data: {'qrId': qrId, 'deviceId': deviceId});
      if (!_ok(r)) _fail(r);
      return QrCardDto.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Revoke / report lost: freezes the wallet and the printed qrId stops
  /// resolving. Same policy as retiring an NFC tag.
  Future<void> revokeQr(String qrId, {String reason = 'REVOKED'}) async {
    try {
      final r = await dio.post('/api/qr/revoke',
          data: {'qrId': qrId, 'reason': reason});
      if (!_ok(r)) _fail(r);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Pay with a scanned printed QR. ONLINE ONLY: the server authorizes the
  /// PIN and the live balance - the token is only a pointer.
  Future<QrRedeemResult> redeemQr({
    required String token,
    required int amountPaise,
    String? narration,
    required String pin,
    required int deviceId,
    required String idempotencyKey,
  }) async {
    try {
      final r = await dio.post('/api/qr/redeem', data: {
        'token': token,
        'amountPaise': amountPaise,
        'narration': narration ?? '',
        'pin': pin,
        'deviceId': deviceId,
        'idempotencyKey': idempotencyKey,
      });
      if (!_ok(r)) _fail(r);
      return QrRedeemResult.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  // ---------- admin recovery ----------

  /// Clear a freeze (ADMIN only on the server).
  Future<void> unfreezeWallet(String walletCode) async {
    try {
      final r = await dio.post('/api/admin/wallets/$walletCode/unfreeze');
      if (!_ok(r)) _fail(r);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Rebase a wallet's server counter to what the physical card carries
  /// (forward-only). Used when the card is AHEAD of the server - e.g. after a
  /// DB re-seed or a lost offline queue - which otherwise deadlocks sync
  /// (COUNTER_GAP forever) and recharge (SYNC_REQUIRED).
  Future<void> rebaseWalletCounter(String walletCode, int targetCounter) async {
    try {
      await dio.post('/api/admin/wallets/$walletCode/rebase',
          queryParameters: {'targetCounter': targetCounter});
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  /// Credit the wallet behind a scanned printed QR. PIN-authorized, exactly
  /// like a QR payment: the paper is a pointer, never a bearer credit token.
  Future<WalletOpResponse> rechargeQr({
    required String token,
    required int amountPaise,
    required String method,
    required String pin,
    required int deviceId,
    required String idempotencyKey,
  }) async {
    try {
      final r = await dio.post('/api/qr/recharge', data: {
        'token': token,
        'amountPaise': amountPaise,
        'method': method,
        'pin': pin,
        'deviceId': deviceId,
        'idempotencyKey': idempotencyKey,
      });
      if (!_ok(r)) _fail(r);
      return WalletOpResponse.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<WalletOpResponse> recharge(String walletCode, int amountPaise,
      String method, int deviceId, String idempotencyKey,
      {int? tagCounter}) async {
    try {
      final r = await dio.post('/api/wallets/$walletCode/recharge', data: {
        'amountPaise': amountPaise,
        'method': method,
        'deviceId': deviceId,
        'idempotencyKey': idempotencyKey,
        if (tagCounter != null) 'tagCounter': tagCounter,
      });
      if (!_ok(r)) _fail(r);
      return WalletOpResponse.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<WalletOpResponse> deduct(String walletCode, int amountPaise,
      String narration, String channel, int deviceId, String idempotencyKey,
      {String? pin, int? tagCounter}) async {
    try {
      final r = await dio.post('/api/wallets/$walletCode/deduct', data: {
        'amountPaise': amountPaise,
        'narration': narration,
        'channel': channel,
        'deviceId': deviceId,
        'idempotencyKey': idempotencyKey,
        if (pin != null) 'pin': pin,
        if (tagCounter != null) 'tagCounter': tagCounter,
      });
      if (!_ok(r)) _fail(r);
      return WalletOpResponse.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<SnapshotDto> snapshot(String walletCode, int deviceId) async {
    try {
      final r = await dio.get('/api/wallets/$walletCode/snapshot',
          queryParameters: {'deviceId': deviceId});
      if (!_ok(r)) _fail(r);
      return SnapshotDto.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  // ---------- sync ----------

  Future<SyncResponseDto> sync(
      int deviceId, List<Map<String, dynamic>> items) async {
    try {
      final r = await dio
          .post('/api/sync', data: {'deviceId': deviceId, 'items': items});
      if (!_ok(r)) _fail(r);
      return SyncResponseDto.fromJson(r.data);
    } on ApiException {
      rethrow;
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> logout() async {
    try {
      if (_refreshToken != null) {
        await dio
            .post('/api/auth/logout', data: {'refreshToken': _refreshToken});
      }
    } catch (_) {}
  }
}

class ApiException implements Exception {
  final String code;
  final String message;
  ApiException(this.code, this.message);
  @override
  String toString() => message;
}
