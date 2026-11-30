import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api_client.dart';
import 'local_db.dart';
import 'models.dart';

/// One sync attempt's outcome, for the screens that want the detail.
class SyncReport {
  final int applied;
  final int duplicates;
  final int rejected;
  final int kept;
  final List<String> rejectedLines;

  SyncReport({
    required this.applied,
    required this.duplicates,
    required this.rejected,
    required this.kept,
    required this.rejectedLines,
  });

  static final empty = SyncReport(
    applied: 0,
    duplicates: 0,
    rejected: 0,
    kept: 0,
    rejectedLines: const [],
  );

  bool get didSomething => applied + duplicates + rejected > 0;

  /// One-line text for the dashboard.
  String get headline =>
      'Auto-sync: $applied applied, $duplicates duplicates, $rejected rejected'
      '${rejected > 0 ? ' (see offline queue)' : ''}';

  /// Full multi-line text for the offline queue screen.
  String get summary {
    final b = StringBuffer(
        'Synced: $applied applied, $duplicates duplicates, $rejected rejected.');
    for (final line in rejectedLines) {
      b.write('\n- $line');
    }
    if (kept > 0) {
      b.write('\n$kept item(s) kept for retry - another terminal has earlier '
          'pending items for this wallet.');
    }
    if (rejectedLines.any((l) => l.contains('REJECTED_ROLLBACK'))) {
      b.write('\nWARNING: rollback detected - the affected wallet was FROZEN '
          'by the server.');
    }
    return b.toString();
  }
}

/// App-wide offline-queue sync.
///
/// The POS no longer waits for someone to open the dashboard or tap "Sync now":
/// this service runs for the whole session and pushes the queue the moment the
/// device has network again -
///
///  - immediately after an offline payment is queued ([kick]),
///  - immediately when the app returns to the foreground,
///  - every few seconds while the queue is non-empty (the sync request itself
///    is the reachability probe; a failed attempt backs off up to 30 s so an
///    offline device does not hammer the server),
///  - and every 20 s while the queue is empty, which costs one local DB count
///    and no network at all.
///
/// Items are handled exactly like the old manual sync: APPLIED / DUPLICATE are
/// removed and their counters recorded, permanently rejected items leave the
/// active queue with the server's reason kept in `rejected_txns`, and retryable
/// rejections (another terminal's earlier items) stay queued for the next pass.
class SyncService extends ChangeNotifier with WidgetsBindingObserver {
  SyncService({
    required this.api,
    required this.db,
    required this.deviceId,
    required this.loggedIn,
  });

  final ApiClient api;
  final LocalDb db;
  final int? Function() deviceId;
  final bool Function() loggedIn;

  /// While something is queued: retry this often, so a POS that just regained
  /// network syncs within a few seconds without any user action.
  static const _queuedPoll = Duration(seconds: 4);

  /// Nothing queued: just look for newly queued items.
  static const _idlePoll = Duration(seconds: 20);

  Timer? _timer;
  bool _started = false;
  bool _observing = false;
  bool _syncing = false;
  bool _lastOk = true;
  int _pending = 0;
  int _consecutiveFailures = 0;
  String? _lastNote;
  DateTime? _lastAttemptAt;
  DateTime? _lastSyncAt;
  Duration _backoff = Duration.zero;

  int get pending => _pending;
  bool get syncing => _syncing;
  bool get lastOk => _lastOk;
  String? get lastNote => _lastNote;
  DateTime? get lastSyncAt => _lastSyncAt;

  /// Start the background loop (idempotent). Called once the POS is signed in,
  /// because sync needs a token and an enrolled device.
  void start() {
    if (_started) return;
    _started = true;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    kick();
  }

  /// Stop the loop when the session ends; the app is no longer allowed to sync.
  void pause() {
    _timer?.cancel();
    _timer = null;
    _started = false;
    _pending = 0;
    _consecutiveFailures = 0;
    _backoff = Duration.zero;
    _lastAttemptAt = null;
    _lastNote = null;
    _lastOk = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from the background is the most common way a POS is "online
    // again": try right away instead of waiting for the next tick.
    if (state == AppLifecycleState.resumed) kick();
  }

  /// Sync now, ignoring any pending backoff. Safe to call repeatedly: an
  /// in-flight attempt makes this a no-op.
  void kick() {
    _consecutiveFailures = 0;
    _backoff = Duration.zero;
    unawaited(flush(force: true));
    _schedule();
  }

  /// Re-read the local queue length (badge counts, dashboard tile).
  Future<void> refreshPending() async {
    try {
      final count = await db.pendingCount();
      if (count != _pending) {
        _pending = count;
        notifyListeners();
      }
    } catch (_) {
      // Local DB not ready yet - the next tick tries again.
    }
  }

  /// Push everything queued to the server. Returns the outcome, or null when
  /// nothing was attempted (no device / signed out / already syncing / a failed
  /// attempt is still backing off).
  Future<SyncReport?> flush({bool force = false}) async {
    final id = deviceId();
    if (id == null || !loggedIn() || _syncing) return null;
    if (!force &&
        _backoff > Duration.zero &&
        _lastAttemptAt != null &&
        DateTime.now().difference(_lastAttemptAt!) < _backoff) {
      return null;
    }

    _syncing = true;
    notifyListeners();
    try {
      final items = await db.pendingTxns();
      _pending = items.length;
      if (items.isEmpty) {
        _lastOk = true;
        _lastNote = null;
        _consecutiveFailures = 0;
        _backoff = Duration.zero;
        return SyncReport.empty;
      }

      _lastAttemptAt = DateTime.now();
      final resp =
          await api.sync(id, items.map((t) => t.toSyncJson()).toList());

      final byKey = <String, PendingTxn>{
        for (final t in items) t.idempotencyKey: t,
      };
      final remove = <String>[];
      final permanentlyRejected = <SyncItemResult>[];
      var kept = 0;
      for (final r in resp.results) {
        if (r.status == 'APPLIED' || r.status == 'DUPLICATE') {
          remove.add(r.idempotencyKey);
        } else if (r.retryable) {
          // Another terminal's earlier items have not landed yet: keep it
          // queued, it applies on a later attempt.
          kept++;
        } else {
          // Permanently rejected: the server never debited it. Drop it from the
          // active queue but keep the reason visible in the rejected list.
          remove.add(r.idempotencyKey);
          permanentlyRejected.add(r);
        }
      }

      await db.deletePending(remove);
      if (permanentlyRejected.isNotEmpty) {
        await db.recordRejected(permanentlyRejected.map((r) {
          final t = byKey[r.idempotencyKey];
          return RejectedTxn(
            idempotencyKey: r.idempotencyKey,
            walletCode: t?.walletCode ?? '?',
            amountPaise: t?.amountPaise ?? 0,
            reason: '${r.status}${r.message == null ? '' : ': ${r.message}'}',
            rejectedAt: DateTime.now().toIso8601String(),
          );
        }).toList());
      }

      // Clean-sync state per wallet, used by the offline rules.
      for (final r in resp.results) {
        if (r.status != 'APPLIED' && r.status != 'DUPLICATE') continue;
        final t = byKey[r.idempotencyKey];
        if (t != null) await db.bumpSyncedCounter(t.walletCode, t.counter);
      }

      _pending = await db.pendingCount();
      _lastOk = true;
      _lastSyncAt = DateTime.now();
      _consecutiveFailures = 0;
      _backoff = Duration.zero;

      final report = SyncReport(
        applied: resp.applied,
        duplicates: resp.duplicates,
        rejected: resp.rejected,
        kept: kept,
        rejectedLines: [
          for (final r in permanentlyRejected)
            ('${_shortKey(r.idempotencyKey)}: ${r.status} '
                    '${r.message ?? ''}')
                .trim(),
        ],
      );
      _lastNote = report.headline;
      return report;
    } catch (_) {
      _lastOk = false;
      _lastAttemptAt = DateTime.now();
      _consecutiveFailures++;
      _backoff = _retryDelay;
      _lastNote = 'Auto-sync failed (POS offline or server unreachable). '
          '$_pending transaction(s) stay queued and retry automatically.';
      return null;
    } finally {
      _syncing = false;
      notifyListeners();
      if (_started) _schedule();
    }
  }

  static String _shortKey(String key) =>
      key.length > 8 ? '${key.substring(0, 8)}...' : key;

  Duration get _retryDelay {
    if (_consecutiveFailures <= 1) return const Duration(seconds: 4);
    if (_consecutiveFailures == 2) return const Duration(seconds: 8);
    if (_consecutiveFailures == 3) return const Duration(seconds: 15);
    return const Duration(seconds: 30);
  }

  void _schedule() {
    if (!_started) return;
    _timer?.cancel();
    var delay = _pending > 0 ? _queuedPoll : _idlePoll;
    if (_backoff > delay) delay = _backoff;
    _timer = Timer(delay, () => unawaited(_tick()));
  }

  Future<void> _tick() async {
    await refreshPending();
    if (_pending > 0) {
      await flush();
    } else {
      _schedule();
    }
  }
}
