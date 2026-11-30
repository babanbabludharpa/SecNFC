/// Data models mirrored from the backend DTOs. All money fields are integer paise.
library models;

class AuthSession {
  final String accessToken;
  final String refreshToken;
  final int expiresInSeconds;
  final int userId;
  final String username;
  final String role;
  final int merchantId;

  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresInSeconds,
    required this.userId,
    required this.username,
    required this.role,
    required this.merchantId,
  });

  factory AuthSession.fromJson(Map<String, dynamic> j) => AuthSession(
        accessToken: j['accessToken'],
        refreshToken: j['refreshToken'],
        expiresInSeconds: (j['expiresInSeconds'] ?? 900) as int,
        userId: (j['userId'] ?? 0) as int,
        username: j['username'] ?? '',
        role: j['role'] ?? 'CASHIER',
        merchantId: (j['merchantId'] ?? 0) as int,
      );
}

class CustomerSummary {
  final int id;
  final String name;
  final String phone;
  final String status;
  final String? walletCode;
  final int? balancePaise;
  final bool hasTag;
  final bool hasQr;

  CustomerSummary(this.id, this.name, this.phone, this.status, this.walletCode,
      this.balancePaise, this.hasTag,
      {this.hasQr = false});

  factory CustomerSummary.fromJson(Map<String, dynamic> j) => CustomerSummary(
        j['id'],
        j['name'],
        j['phone'],
        j['status'],
        j['walletCode'],
        j['balancePaise'] == null ? null : (j['balancePaise'] as num).toInt(),
        j['hasTag'] ?? false,
        hasQr: j['hasQr'] ?? false,
      );
}

class WalletView {
  final String code;
  final int balancePaise;
  final int maxTxnPaise;
  final int maxTxnOfflinePaise;
  final int offlineCapPaise;
  final int offlineTxnLimit;
  final DateTime? validUntil;
  final String status;
  final String? tagUid;
  final String? tagStatus;
  final String? qrId;
  final String? qrStatus;

  WalletView(
      this.code,
      this.balancePaise,
      this.maxTxnPaise,
      this.maxTxnOfflinePaise,
      this.offlineCapPaise,
      this.offlineTxnLimit,
      this.validUntil,
      this.status,
      this.tagUid,
      this.tagStatus,
      {this.qrId, this.qrStatus});

  factory WalletView.fromJson(Map<String, dynamic> j) => WalletView(
        j['code'],
        (j['balancePaise'] ?? 0) as int,
        (j['maxTxnPaise'] ?? 0) as int,
        (j['maxTxnOfflinePaise'] ?? j['maxTxnPaise'] ?? 0) as int,
        (j['offlineCapPaise'] ?? 0) as int,
        (j['offlineTxnLimit'] ?? 5) as int,
        j['validUntil'] == null ? null : DateTime.parse(j['validUntil']),
        j['status'] ?? 'ACTIVE',
        j['tagUid'],
        j['tagStatus'],
        qrId: j['qrId'],
        qrStatus: j['qrStatus'],
      );
}

class TxnView {
  final int id;
  final int amountPaise;
  final String? narration;
  final String channel;
  final bool offline;
  final String createdAt;

  /// CREDIT = money into the wallet (recharge), DEBIT = money out (payment,
  /// offline spend). Older servers do not send it; every one of those rows was
  /// a payment, so DEBIT is the safe default.
  final String direction;

  /// RECHARGE, PAYMENT, OFFLINE_PAYMENT, REFUND, ADJUSTMENT.
  final String type;

  TxnView(this.id, this.amountPaise, this.narration, this.channel, this.offline,
      this.createdAt,
      {this.direction = 'DEBIT', this.type = ''});

  bool get isCredit => direction == 'CREDIT';

  factory TxnView.fromJson(Map<String, dynamic> j) => TxnView(
        j['id'],
        (j['amountPaise'] ?? 0) as int,
        j['narration'],
        j['channel'] ?? '',
        j['offline'] ?? false,
        j['createdAt'] ?? '',
        direction: (j['direction'] as String?) ?? 'DEBIT',
        type: (j['type'] as String?) ?? '',
      );
}

class CustomerDetail {
  final int id;
  final String name;
  final String phone;
  final String status;
  final WalletView? wallet;
  final List<TxnView> txns;

  CustomerDetail(
      this.id, this.name, this.phone, this.status, this.wallet, this.txns);

  factory CustomerDetail.fromJson(Map<String, dynamic> j) => CustomerDetail(
        j['id'],
        j['name'],
        j['phone'],
        j['status'],
        j['wallet'] == null ? null : WalletView.fromJson(j['wallet']),
        ((j['txns'] ?? []) as List).map((t) => TxnView.fromJson(t)).toList(),
      );
}

class WrappedKeyDto {
  final String eph;
  final String iv;
  final String ct;
  final int keyVersion;

  WrappedKeyDto(this.eph, this.iv, this.ct, this.keyVersion);

  factory WrappedKeyDto.fromJson(Map<String, dynamic> j) =>
      WrappedKeyDto(j['eph'], j['iv'], j['ct'], (j['keyVersion'] ?? 1) as int);
}

class LastTxnDto {
  final int merchantId;
  final int amountPaise;
  final int epochSec;

  LastTxnDto(this.merchantId, this.amountPaise, this.epochSec);

  factory LastTxnDto.fromJson(Map<String, dynamic> j) => LastTxnDto(
        (j['merchantId'] ?? 0) as int,
        (j['amountPaise'] ?? 0) as int,
        (j['epochSec'] ?? 0) as int,
      );
}

/// Server wallet snapshot + the wallet key wrapped to this POS device.
class SnapshotDto {
  final String walletCode;
  final int balancePaise;
  final int maxTxnPaise;
  final int maxTxnOfflinePaise;
  final int offlineCapPaise;
  final int offlineSpentPaise;
  final int offlineTxnLimit;
  final int offlineTxnCount;
  final int? validUntilEpochSec;
  final int counter;
  final List<LastTxnDto> lastTwo;
  final WrappedKeyDto wrappedKey;
  final String? tagUid;
  final String walletStatus;
  final String? qrId;

  SnapshotDto({
    required this.walletCode,
    required this.balancePaise,
    required this.maxTxnPaise,
    required this.maxTxnOfflinePaise,
    required this.offlineCapPaise,
    required this.offlineSpentPaise,
    required this.offlineTxnLimit,
    required this.offlineTxnCount,
    this.validUntilEpochSec,
    required this.counter,
    required this.lastTwo,
    required this.wrappedKey,
    this.tagUid,
    required this.walletStatus,
    this.qrId,
  });

  factory SnapshotDto.fromJson(Map<String, dynamic> j) => SnapshotDto(
        walletCode: j['walletCode'],
        balancePaise: (j['balancePaise'] ?? 0) as int,
        maxTxnPaise: (j['maxTxnPaise'] ?? 0) as int,
        maxTxnOfflinePaise: (j['maxTxnOfflinePaise'] ?? 50000) as int,
        offlineCapPaise: (j['offlineCapPaise'] ?? 200000) as int,
        offlineSpentPaise: (j['offlineSpentPaise'] ?? 0) as int,
        offlineTxnLimit: (j['offlineTxnLimit'] ?? 5) as int,
        offlineTxnCount: (j['offlineTxnCount'] ?? 0) as int,
        validUntilEpochSec: j['validUntilEpochSec'] == null
            ? null
            : (j['validUntilEpochSec'] as num).toInt(),
        counter: (j['counter'] ?? 0) as int,
        lastTwo: ((j['lastTwo'] ?? []) as List)
            .map((t) => LastTxnDto.fromJson(t))
            .toList(),
        wrappedKey: WrappedKeyDto.fromJson(j['wrappedKey']),
        tagUid: j['tagUid'],
        walletStatus: j['walletStatus'] ?? 'ACTIVE',
        qrId: j['qrId'],
      );
}

class WalletOpResponse {
  final bool duplicate;
  final SnapshotDto snapshot;

  WalletOpResponse(this.duplicate, this.snapshot);

  factory WalletOpResponse.fromJson(Map<String, dynamic> j) => WalletOpResponse(
      j['duplicate'] ?? false, SnapshotDto.fromJson(j['snapshot']));
}

class SyncItemResult {
  final String idempotencyKey;
  final String status;
  final String? message;
  final bool retryable;

  SyncItemResult(this.idempotencyKey, this.status, this.message,
      {this.retryable = false});

  factory SyncItemResult.fromJson(Map<String, dynamic> j) => SyncItemResult(
      j['idempotencyKey'], j['status'], j['message'],
      retryable: j['retryable'] ?? false);
}

class SyncResponseDto {
  final int batchId;
  final int applied;
  final int rejected;
  final int duplicates;
  final List<SyncItemResult> results;
  final Map<String, SnapshotDto> snapshots;

  SyncResponseDto(this.batchId, this.applied, this.rejected, this.duplicates,
      this.results, this.snapshots);

  factory SyncResponseDto.fromJson(Map<String, dynamic> j) {
    Map<String, SnapshotDto> snaps = {};
    (j['snapshots'] as Map<String, dynamic>? ?? {})
        .forEach((k, v) => snaps[k] = SnapshotDto.fromJson(v));
    return SyncResponseDto(
      (j['batchId'] ?? 0) as int,
      (j['applied'] ?? 0) as int,
      (j['rejected'] ?? 0) as int,
      (j['duplicates'] ?? 0) as int,
      ((j['results'] ?? []) as List)
          .map((r) => SyncItemResult.fromJson(r))
          .toList(),
      snaps,
    );
  }
}

/// Local queued offline transaction (customer, tag, money, note - plus the device signature).
class PendingTxn {  final String idempotencyKey;
  final String walletCode;
  final int amountPaise;
  final int counter;
  final int timestampMs;
  final String narration;
  final String signatureBase64;
  final String createdAtLocal;

  PendingTxn({
    required this.idempotencyKey,
    required this.walletCode,
    required this.amountPaise,
    required this.counter,
    required this.timestampMs,
    required this.narration,
    required this.signatureBase64,
    required this.createdAtLocal,
  });

  Map<String, dynamic> toSyncJson() => {
        'idempotencyKey': idempotencyKey,
        'walletCode': walletCode,
        'amountPaise': amountPaise,
        'counter': counter,
        'timestampMs': timestampMs,
        'narration': narration,
        'signatureBase64': signatureBase64,
      };
}

/// A sync item the server PERMANENTLY rejected (bad signature, over limit,
/// insufficient funds, rollback...). Kept visible with the server's reason so
/// the merchant knows what was refused; it is NOT in the active retry queue.
class RejectedTxn {
  final String idempotencyKey;
  final String walletCode;
  final int amountPaise;
  final String reason;
  final String rejectedAt;

  RejectedTxn({
    required this.idempotencyKey,
    required this.walletCode,
    required this.amountPaise,
    required this.reason,
    required this.rejectedAt,
  });
}

/// A customer's printed QR credential.
///
/// [token] is the printable value: opaque, no wallet code, no name, no balance.
/// Only the server can resolve it, and every payment still needs the customer
/// PIN, so the paper itself is not a bearer token.
class QrCardDto {
  final String qrId;
  final String token;
  final String walletCode;
  final String status;
  final int printCount;
  final bool alreadyAssigned;
  final SnapshotDto? snapshot;

  QrCardDto({
    required this.qrId,
    required this.token,
    required this.walletCode,
    required this.status,
    required this.printCount,
    required this.alreadyAssigned,
    this.snapshot,
  });

  factory QrCardDto.fromJson(Map<String, dynamic> j) => QrCardDto(
        qrId: j['qrId'],
        token: j['token'],
        walletCode: j['walletCode'],
        status: j['status'] ?? 'ACTIVE',
        printCount: (j['printCount'] ?? 0) as int,
        alreadyAssigned: j['alreadyAssigned'] ?? false,
        snapshot:
            j['snapshot'] == null ? null : SnapshotDto.fromJson(j['snapshot']),
      );
}

/// Result of redeeming a scanned printed QR.
class QrRedeemResult {
  final String qrId;
  final String walletCode;
  final bool duplicate;
  final SnapshotDto snapshot;

  QrRedeemResult(this.qrId, this.walletCode, this.duplicate, this.snapshot);

  factory QrRedeemResult.fromJson(Map<String, dynamic> j) => QrRedeemResult(
        j['qrId'],
        j['walletCode'],
        j['duplicate'] ?? false,
        SnapshotDto.fromJson(j['snapshot']),
      );
}
