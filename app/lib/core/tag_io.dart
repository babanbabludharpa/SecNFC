import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'device_keys.dart';
import 'models.dart';
import 'session.dart';
import 'wallet_crypto.dart';
import 'nfc/nfc_debug.dart';
import 'nfc/slix_tag.dart';

/// High-level tag operations shared by the screens.
class TagIo {
  static const _uuid = Uuid();

  static String uidHex(Uint8List uid) =>
      uid.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();

  /// Read the tag, find the wallet key, verify GCM.
  /// The key comes from the RAM cache, then from the on-device persistent
  /// cache (so a POS that has seen the card keeps working offline after an app
  /// restart), and only as a last resort from a server snapshot (network).
  static Future<TagRead> readVerified(Session session) {
    return SlixTag.withTag<TagRead>((tag) => _readAndVerify(session, tag));
  }

  /// Read + verify for a PAYMENT.
  ///
  /// Additionally: when the card's offline window is used up (5/5 txns or the
  /// cumulative cap) but the SERVER says that window is clean, the card was
  /// synced but never rewritten. The card is refreshed in the SAME tap, so the
  /// next 5 offline transactions are allowed again - otherwise a customer who
  /// did 5 offline payments once could never pay offline from that card again
  /// until someone happened to recharge it while holding it.
  static Future<TagRead> readForPayment(Session session) {
    return SlixTag.withTag<TagRead>((tag) async {
      final read = await _readAndVerify(session, tag);
      final rec = read.record;
      final windowUsed = (rec.offlineTxnLimit > 0 &&
              rec.offlineTxnCount >= rec.offlineTxnLimit) ||
          (rec.offlineCapPaise > 0 && rec.offlineSpentPaise >= rec.offlineCapPaise);
      if (!windowUsed || session.deviceId == null) return read;
      try {
        final snap =
            await session.api.snapshot(rec.walletCode, session.deviceId!);
        final key = await session.walletKeyFor(snap) ?? read.key;
        // Only rewrite when the server and the card agree on the exact state
        // (same counter and same balance). Otherwise the card still carries
        // offline spends that are not on the server, and overwriting it would
        // "un-spend" them - the false-rollback bug of the old build.
        final safe = snap.walletStatus == 'ACTIVE' &&
            snap.counter == rec.counter &&
            snap.balancePaise == rec.balancePaise &&
            snap.offlineTxnCount == 0 &&
            snap.offlineSpentPaise == 0;
        if (!safe) return read;
        NfcDbg.log('FLOW read: card offline window is used up and the server '
            'state is clean - rewriting the card to reset it', tag: 'FLOW');
        final record = _recordFromSnapshot(snap, read.tagUidBytes, key);
        final verified = WalletCrypto.parseRecord(record, read.tagUidBytes, key);
        if (verified == null) return read;
        await tag.writeRecord(record);
        await session.db.bumpSeenCounter(snap.walletCode, snap.counter);
        return TagRead(
            uidHex: read.uidHex,
            tagUidBytes: read.tagUidBytes,
            record: verified,
            snapshot: snap,
            key: key);
      } catch (e) {
        NfcDbg.log(
            'FLOW read: offline-window refresh skipped (${NfcDbg.short(e, 200)})',
            tag: 'FLOW');
        return read;
      }
    });
  }

  static Future<TagRead> _readAndVerify(Session session, SlixTag tag) async {
    NfcDbg.log('FLOW read: start (verify card)', tag: 'FLOW');
    final uid = tag.uid;
    final raw = await tag.readRecord();
    final code = WalletCrypto.plainWalletCode(raw);
    NfcDbg.log('FLOW read: header=${raw[0]}/${raw[1]} walletCode=$code',
        tag: 'FLOW');
    if (code == null) {
      NfcDbg.log('FLOW read: no wallet record on this tag', tag: 'FLOW');
      throw const SlixException(
          'This tag has no wallet record. Issue it to a customer first.');
    }

    Uint8List? key = session.deviceKeys.cachedWalletKey(code) ??
        await session.deviceKeys.loadCachedWalletKey(code);
    SnapshotDto? snapshot;
    if (key == null) {
      NfcDbg.log('FLOW read: no cached key, fetching server snapshot for '
          '$code (needs network)', tag: 'FLOW');
      if (session.deviceId == null) {
        throw const SlixException(
            'POS device not enrolled. Enroll in Settings first.');
      }
      try {
        snapshot = await session.api.snapshot(code, session.deviceId!);
      } catch (e) {
        NfcDbg.log('FLOW read: snapshot fetch FAILED: ${NfcDbg.short(e, 300)}',
            tag: 'FLOW');
        throw const SlixException(
            'Offline with no cached wallet key for this card. Do one online read first, '
            'then offline payments will work.');
      }
      key = await session.walletKeyFor(snapshot);
      if (key == null) {
        NfcDbg.log('FLOW read: key unwrap returned null', tag: 'FLOW');
        throw const SlixException(
            'Could not obtain the wallet key for this tag.');
      }
    } else {
      NfcDbg.log('FLOW read: using cached wallet key', tag: 'FLOW');
    }

    final record = WalletCrypto.parseRecord(raw, uid, key);
    if (record == null) {
      NfcDbg.log('FLOW read: GCM AUTH FAILED (damaged / wrong key / clone)',
          tag: 'FLOW');
      // A record whose auth-tag area (bytes 76..91) is all zeros was written
      // by a build with the missing-GCM-tag bug - it can never authenticate.
      var zeroTag = true;
      for (var i = 76; i < 92 && i < raw.length; i++) {
        if (raw[i] != 0) {
          zeroTag = false;
          break;
        }
      }
      if (zeroTag) {
        NfcDbg.log('FLOW read: auth-tag area is all zero -> card written by '
            'the buggy build, needs a repair write', tag: 'FLOW');
        throw CardDamagedException(
          walletCode: code,
          uidHex: uidHex(uid),
          tagUidBytes: uid,
          key: key,
          message: 'This card was written without a valid authentication tag '
              '(old app build or an interrupted write), so it can never '
              'verify. Rewrite it once with "Repair card".',
        );
      }
      throw CardDamagedException(
        walletCode: code,
        uidHex: uidHex(uid),
        tagUidBytes: uid,
        key: key,
        message: 'Card data could not be verified. This is what a half-written '
            'record looks like (the card was pulled away during a write) and it '
            'is NOT necessarily a clone. Rewrite the card from the server with '
            '"Repair card", or replace it if the tag itself is damaged.',
      );
    }
    NfcDbg.log('FLOW read: OK - ${record.walletCode} balance '
        'Rs ${record.balancePaise / 100} counter ${record.counter}', tag: 'FLOW');
    return TagRead(
        uidHex: uidHex(uid),
        tagUidBytes: uid,
        record: record,
        snapshot: snapshot,
        key: key);
  }

  /// Recovery helper: read the card and return its wallet code + counter.
  /// Uses the full verified read (network fetches the wrapped key if this
  /// device has no cached key), so the counter is GCM-authenticated - the
  /// rebase trusts real card state, not tampered bytes.
  static Future<({String walletCode, int counter})> readCounterOnly(
      Session session, String expectedWalletCode) async {
    final read = await readVerified(session);
    if (read.record.walletCode != expectedWalletCode) {
      throw SlixException(
          'Wrong card: it holds wallet ${read.record.walletCode}, expected '
          '$expectedWalletCode. Hold the customer\'s card to the phone.');
    }
    NfcDbg.log('FLOW recover: card ${read.record.walletCode} counter '
        '${read.record.counter}', tag: 'FLOW');
    return (walletCode: read.record.walletCode, counter: read.record.counter);
  }

  /// Write a server snapshot onto the (freshly tapped) tag.
  static Future<void> writeSnapshot(
      Session session, SnapshotDto snap, Uint8List key) {
    return SlixTag.withTag<void>((tag) async {
      NfcDbg.log('FLOW write: start - wallet ${snap.walletCode}, balance '
          'Rs ${snap.balancePaise / 100}, counter ${snap.counter}',
          tag: 'FLOW');
      final uid = tag.uid;
      final raw = await tag.readRecord();
      final code = WalletCrypto.plainWalletCode(raw);
      NfcDbg.log('FLOW write: tag currently holds walletCode=$code '
          '(null = empty/fresh tag)', tag: 'FLOW');
      if (code != null && code != snap.walletCode) {
        NfcDbg.log('FLOW write: WRONG CARD - refusing', tag: 'FLOW');
        throw SlixException(
            'Wrong card: tag belongs to wallet $code, expected ${snap.walletCode}.');
      }
      final record = _recordFromSnapshot(snap, uid, key);
      // Self-check: prove this build can read back what it is about to write.
      // Never put a record on a card that would fail verification on read.
      if (WalletCrypto.parseRecord(record, uid, key) == null) {
        NfcDbg.log('FLOW write: ABORTED - built record failed self-check '
            '(card left untouched)', tag: 'FLOW');
        throw const SlixException('Internal error: wallet record failed '
            'self-verification. Write aborted, card untouched.');
      }
      NfcDbg.log('FLOW write: record built (${record.length}B) + self-check '
          'OK, writing blocks...', tag: 'FLOW');
      await tag.writeRecord(record);
      await session.db.bumpSeenCounter(snap.walletCode, snap.counter);
      NfcDbg.log('FLOW write: DONE - card now holds wallet '
          '${snap.walletCode}', tag: 'FLOW');
    });
  }

  /// Repair / re-write a card from the server's authoritative state.
  ///
  /// This is the way out of a "tampered or cloned" dead end that is really a
  /// half-written record: the wallet code header is public, so it is read off
  /// the damaged card (or supplied by the customer profile), the server
  /// snapshot is fetched and the whole 96-byte record - header, ciphertext and
  /// authentication tag - is rewritten in one tap. The wallet balance is never
  /// changed here; only the card image is rebuilt.
  static Future<TagRead> repairCard(Session session,
      {String? expectedWalletCode}) {
    return SlixTag.withTag<TagRead>((tag) async {
      if (session.deviceId == null) {
        throw const SlixException(
            'POS device not enrolled. Enroll in Settings first.');
      }
      final uid = tag.uid;
      Uint8List raw;
      try {
        raw = await tag.readRecord();
      } catch (e) {
        throw SlixException(
            'Could not read the card at all ($e). If the tag is physically '
            'damaged, replace it with "Replace card".');
      }
      var code = WalletCrypto.plainWalletCode(raw) ?? expectedWalletCode;
      if (expectedWalletCode != null) {
        if (code != null && code != expectedWalletCode) {
          throw SlixException('Wrong card: it holds wallet $code, expected '
              '$expectedWalletCode. Hold the customer\'s card to the phone.');
        }
        code = expectedWalletCode;
      }
      if (code == null) {
        throw const SlixException(
            'This tag has no readable wallet header, so it cannot be repaired. '
            'Issue it as a new card instead ("Replace card").');
      }
      NfcDbg.log('FLOW repair: rebuilding card for wallet $code', tag: 'FLOW');
      final snap = await session.api.snapshot(code, session.deviceId!);
      if (snap.walletStatus != 'ACTIVE') {
        throw SlixException(
            'Wallet ${snap.walletCode} is ${snap.walletStatus}. Unfreeze it (or '
            'replace the card) first, then repair.');
      }
      final key = await session.walletKeyFor(snap);
      if (key == null) {
        throw const SlixException(
            'Could not obtain the wallet key for this card.');
      }
      final record = _recordFromSnapshot(snap, uid, key);
      final verified = WalletCrypto.parseRecord(record, uid, key);
      if (verified == null) {
        throw const SlixException('Internal error: the rebuilt wallet record '
            'failed self-verification. Card untouched.');
      }
      await tag.writeRecord(record);
      await session.db.bumpSeenCounter(snap.walletCode, snap.counter);
      NfcDbg.log('FLOW repair: DONE - card rebuilt from server state',
          tag: 'FLOW');
      return TagRead(
          uidHex: uidHex(uid),
          tagUidBytes: uid,
          record: verified,
          snapshot: snap,
          key: key);
    });
  }

  static Uint8List _recordFromSnapshot(
      SnapshotDto snap, Uint8List tagUid, Uint8List walletKey) {
    return WalletCrypto.buildRecord(
      walletKey: walletKey,
      tagUid: tagUid,
      walletCode: snap.walletCode,
      balancePaise: snap.balancePaise,
      maxTxnPaise: snap.maxTxnPaise,
      maxTxnOfflinePaise: snap.maxTxnOfflinePaise,
      offlineCapPaise: snap.offlineCapPaise,
      // Server-authorized write: the offline window comes from the server,
      // which resets it on a clean sync and on an online NFC debit.
      offlineSpentPaise: snap.offlineSpentPaise,
      offlineTxnCount: snap.offlineTxnCount,
      offlineTxnLimit: snap.offlineTxnLimit,
      validUntilEpochSec: snap.validUntilEpochSec ?? 0,
      counter: snap.counter,
      lastTwo: snap.lastTwo,
    );
  }

  /// Offline debit: verify tag, enforce the card's own limits (the offline
  /// counters live ON the tag, so the offline window is global across every
  /// terminal, not per-terminal), write the new state, queue the
  /// device-signed transaction for later sync.
  static Future<TagRecord> offlineDebit(
      Session session, TagRead read, int amountPaise, String narration) async {
    final record = read.record;
    final now = DateTime.now().millisecondsSinceEpoch;
    NfcDbg.log('FLOW debit: Rs ${amountPaise / 100} from '
        '${record.walletCode} (balance Rs ${record.balancePaise / 100}, '
        'counter ${record.counter}, offline spent Rs '
        '${record.offlineSpentPaise / 100} in ${record.offlineTxnCount} txns)',
        tag: 'FLOW');

    // POS queue cap: this device holds at most 10 unsynced offline
    // transactions; the 11th is refused until a sync empties the queue.
    // (Tag-side caps below are the customer's: 5 txns / Rs 500 between syncs.)
    final queuedCount = await session.db.pendingCount();
    if (queuedCount >= 10) {
      NfcDbg.log('FLOW debit: REFUSED - POS offline queue full '
          '($queuedCount/10)', tag: 'FLOW');
      throw SlixException(
          'This POS already holds $queuedCount unsynced offline transactions '
          '(limit 10). Go online and sync the offline queue first.');
    }

    // validity
    if (record.validUntilEpochSec != 0 &&
        now ~/ 1000 > record.validUntilEpochSec) {
      NfcDbg.log('FLOW debit: REFUSED - wallet expired', tag: 'FLOW');
      throw const SlixException('Wallet validity has expired.');
    }
    // offline per-txn cap (stricter than the online cap)
    if (amountPaise > record.maxTxnOfflinePaise) {
      NfcDbg.log('FLOW debit: REFUSED - over offline per-txn cap', tag: 'FLOW');
      throw SlixException(
          'Amount exceeds the OFFLINE per-transaction limit (Rs ${record.maxTxnOfflinePaise / 100}).');
    }
    // no negative balance, ever
    if (record.balancePaise - amountPaise < 0) {
      NfcDbg.log('FLOW debit: REFUSED - insufficient balance', tag: 'FLOW');
      throw SlixException(
          'Insufficient balance on tag (Rs ${record.balancePaise / 100}).');
    }
    // Cumulative offline amount cap. The CARD's counter already includes every
    // offline transaction written to it - including the ones this POS still has
    // queued - so nothing is added for the local queue here (adding it counted
    // the same money twice and refused payments early).
    if (record.offlineSpentPaise + amountPaise > record.offlineCapPaise) {
      NfcDbg.log('FLOW debit: REFUSED - offline exposure cap '
          '(card Rs ${record.offlineSpentPaise / 100})', tag: 'FLOW');
      throw SlixException(
          'Offline limit reached (Rs ${record.offlineSpentPaise / 100} of '
          'Rs ${record.offlineCapPaise / 100} used). This payment cannot be '
          'taken offline. Go online once - the card window resets on the next '
          'online charge or sync.');
    }
    // offline transaction COUNT limit, read from the CARD (0 = unlimited)
    final txnLimit = record.offlineTxnLimit;
    if (txnLimit > 0 && record.offlineTxnCount + 1 > txnLimit) {
      NfcDbg.log('FLOW debit: REFUSED - offline txn count limit '
          '(${record.offlineTxnCount} used, limit $txnLimit)', tag: 'FLOW');
      throw SlixException(
          'Offline transaction limit reached (${record.offlineTxnCount} of '
          '$txnLimit used between syncs). Go online once - the card window '
          'resets on the next online charge or sync.');
    }
    // device-side rollback detection
    final seen = await session.db.getSeenCounter(record.walletCode);
    if (record.counter < seen) {
      NfcDbg.log('FLOW debit: REFUSED - ROLLBACK (tag counter '
          '${record.counter} < seen $seen)', tag: 'FLOW');
      throw const SlixException(
          'ROLLBACK DETECTED: this tag is older than the newest state seen on this POS. Refusing; the wallet will be reviewed at sync.');
    }

    final newRecord = record.withDebit(
      offline: true,
      newBalance: record.balancePaise - amountPaise,
      merchantId: session.merchantId ?? 0,
      amountPaise: amountPaise,
      epochSec: now ~/ 1000,
    );

    final updatedRaw = WalletCrypto.buildRecord(
      walletKey: read.key,
      tagUid: read.tagUidBytes,
      walletCode: newRecord.walletCode,
      balancePaise: newRecord.balancePaise,
      maxTxnPaise: newRecord.maxTxnPaise,
      maxTxnOfflinePaise: newRecord.maxTxnOfflinePaise,
      offlineCapPaise: newRecord.offlineCapPaise,
      offlineSpentPaise: newRecord.offlineSpentPaise,
      offlineTxnCount: newRecord.offlineTxnCount,
      offlineTxnLimit: newRecord.offlineTxnLimit,
      validUntilEpochSec: newRecord.validUntilEpochSec,
      counter: newRecord.counter,
      lastTwo: newRecord.lastTwo,
    );

    // Self-check: prove this build can read back what it is about to write.
    if (WalletCrypto.parseRecord(updatedRaw, read.tagUidBytes, read.key) ==
        null) {
      NfcDbg.log('FLOW debit: ABORTED - built record failed self-check '
          '(card left untouched, nothing queued)', tag: 'FLOW');
      throw const SlixException('Internal error: wallet record failed '
          'self-verification. Debit aborted, card untouched.');
    }

    await SlixTag.withTag<void>((tag) async {
      final raw = await tag.readRecord();
      final code = WalletCrypto.plainWalletCode(raw);
      if (code != record.walletCode) {
        NfcDbg.log('FLOW debit: REFUSED - different card presented for write',
            tag: 'FLOW');
        throw const SlixException(
            'Wrong or changed card presented for writing.');
      }
      await tag.writeRecord(updatedRaw);
    });

    await session.db.bumpSeenCounter(newRecord.walletCode, newRecord.counter);

    final idem = _uuid.v4();
    final canonical = DeviceKeys.canonicalTxn(idem, record.walletCode,
        amountPaise, newRecord.counter, now, narration);
    final sig = session.deviceKeys.sign(canonical);

    await session.db.enqueue(PendingTxn(
      idempotencyKey: idem,
      walletCode: record.walletCode,
      amountPaise: amountPaise,
      counter: newRecord.counter,
      timestampMs: now,
      narration: narration,
      signatureBase64: base64Encode(sig),
      createdAtLocal: DateTime.now().toIso8601String(),
    ));
    NfcDbg.log('FLOW debit: DONE - new balance Rs '
        '${newRecord.balancePaise / 100}, counter ${newRecord.counter}, '
        'queued for sync', tag: 'FLOW');

    // Do not wait for a screen or a manual "Sync now": if this POS is actually
    // online (the offline path was chosen because the tap could not reach the
    // server), push the item immediately.
    session.sync.kick();

    return newRecord;
  }
}

class TagRead {
  final String uidHex;
  final Uint8List tagUidBytes;
  final TagRecord record;
  final SnapshotDto? snapshot; // non-null when fetched online during this read
  final Uint8List key;

  TagRead({
    required this.uidHex,
    required this.tagUidBytes,
    required this.record,
    required this.snapshot,
    required this.key,
  });
}

/// The tag holds a wallet record that does not authenticate, which in practice
/// is a half-written / legacy record far more often than an attack. Carries the
/// data needed to repair it (the wallet code is public, it is printed on the
/// card) so the screens can offer "Repair card" instead of dead-ending the
/// customer with "tampered or cloned".
class CardDamagedException implements Exception {
  final String message;
  final String walletCode;
  final String uidHex;
  final Uint8List tagUidBytes;
  final Uint8List? key;

  const CardDamagedException({
    required this.message,
    required this.walletCode,
    required this.uidHex,
    required this.tagUidBytes,
    this.key,
  });

  @override
  String toString() => message;
}
