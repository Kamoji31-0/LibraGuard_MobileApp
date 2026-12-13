import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'borrow_service.dart';
import 'notification_service.dart';
import 'pc_service.dart';

class NotificationCacheService {
  static const _borrowKey = 'lg_cache_borrow_status';
  static const _pcKey = 'lg_cache_pc_status';
  static const _gateKey = 'lg_cache_gate_logs';
  static const _borrowSeededKey = 'lg_cache_borrow_seeded';
  static const _pcSeededKey = 'lg_cache_pc_seeded';
  static const _gateSeededKey = 'lg_cache_gate_seeded';

  Future<Map<String, String>> _loadMap(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveMap(String key, Map<String, String> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(map));
  }

  String _norm(String s) => s.toLowerCase().trim();

  bool _isPending(String s) => _norm(s).contains('pending');
  bool _isCheckedOut(String s) =>
      _norm(s).contains('checked out') || _norm(s).contains('borrowed');
  bool _isApproved(String s) =>
      _norm(s).contains('approved') && !_isCheckedOut(s);
  bool _isReturned(String s) => _norm(s).contains('returned');
  bool _isRejected(String s) => _norm(s).contains('rejected');
  bool _isVoided(String s) => _norm(s).contains('void');
  bool _isCancelled(String s) => _norm(s).contains('cancelled');
  bool _isActive(String s) => _norm(s) == 'active';
  bool _isCompleted(String s) => _norm(s).contains('completed');

  String _borrowStatusAction(String s) {
    if (_isCheckedOut(s)) return 'checked_out';
    if (_isApproved(s)) return 'approved';
    if (_isReturned(s)) return 'returned';
    if (_isRejected(s)) return 'rejected';
    if (_isVoided(s)) return 'voided';
    if (_isCancelled(s)) return 'cancelled_borrow';
    return s.trim();
  }

  String _pcStatusAction(String s) {
    if (_isActive(s)) return 'active';
    if (_isCompleted(s)) return 'completed';
    if (_isRejected(s)) return 'rejected';
    if (_isCancelled(s)) return 'cancelled_pc';
    return s.trim();
  }

  /// Call immediately after a new borrow request is created, so the cache
  /// has a baseline status to diff against. Without this, a request that
  /// gets approved/rejected before the next poll/refresh cycle would be
  /// seen for the first time already in its new state, and the transition
  /// (and its notification) would be missed entirely.
  Future<void> seedBorrowStatus(String txId, String status) async {
    final cache = await _loadMap(_borrowKey);
    if (cache.containsKey(txId)) return; // don't clobber an existing entry
    cache[txId] = status;
    await _saveMap(_borrowKey, cache);
  }

  /// Same idea as [seedBorrowStatus] but for PC session reservations.
  Future<void> seedPcStatus(String sessId, String status) async {
    final cache = await _loadMap(_pcKey);
    if (cache.containsKey(sessId)) return;
    cache[sessId] = status;
    await _saveMap(_pcKey, cache);
  }

  /// Records a borrow status delivered via FCM so the next poll doesn't duplicate it.
  Future<void> recordBorrowStatusFromPush(String txId, String status) async {
    if (txId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final cache = await _loadMap(_borrowKey);
    cache[txId] = status;
    await _saveMap(_borrowKey, cache);
    await prefs.setBool(_borrowSeededKey, true);
  }

  /// Records a PC session status delivered via FCM so the next poll doesn't duplicate it.
  Future<void> recordPcStatusFromPush(String sessId, String status) async {
    if (sessId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final cache = await _loadMap(_pcKey);
    cache[sessId] = status;
    await _saveMap(_pcKey, cache);
    await prefs.setBool(_pcSeededKey, true);
  }

  /// Records a gate entry/exit delivered via FCM so the next poll doesn't duplicate it.
  Future<void> recordGateFromPush({
    required String logId,
    required String timeIn,
    String? timeOut,
    required bool isTimeOut,
  }) async {
    if (logId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> cache = {};
    try {
      final raw = prefs.getString(_gateKey);
      if (raw != null) {
        cache = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      }
    } catch (_) {}

    final existing = cache[logId] is Map
        ? Map<String, dynamic>.from(cache[logId] as Map)
        : <String, dynamic>{};
    cache[logId] = {
      'timeIn': timeIn,
      'timeOut': timeOut,
      'notifiedIn': true,
      'notifiedOut': isTimeOut || (existing['notifiedOut'] == true),
    };
    await prefs.setString(_gateKey, jsonEncode(cache));
    await prefs.setBool(_gateSeededKey, true);
  }

  Future<void> checkBorrowChanges(List<BorrowTransaction> fresh) async {
    final prefs = await SharedPreferences.getInstance();
    final cache = await _loadMap(_borrowKey);
    final bool isFirstSeed =
        !(prefs.getBool(_borrowSeededKey) ?? false) && cache.isEmpty;
    final updated = Map<String, String>.from(cache);

    for (final tx in fresh) {
      if (tx.id.isEmpty) continue;
      final prev = cache[tx.id];
      final curr = tx.status;

      if (prev == null) {
        updated[tx.id] = curr;
        if (!isFirstSeed && !_isPending(curr)) {
          await NotificationService.instance.showStatusNotification(
            type: 'borrow',
            status: _borrowStatusAction(curr),
            itemTitle: tx.bookTitle,
            id: tx.id,
          );
        }
        continue;
      }

      if (_norm(prev) == _norm(curr)) continue;

      if (_borrowStatusAction(prev) != _borrowStatusAction(curr)) {
        await NotificationService.instance.showStatusNotification(
          type: 'borrow',
          status: _borrowStatusAction(curr),
          itemTitle: tx.bookTitle,
          id: tx.id,
        );
      }

      updated[tx.id] = curr;
    }

    await _saveMap(_borrowKey, updated);
    await prefs.setBool(_borrowSeededKey, true);
  }

  Future<void> checkPcChanges(List<PcSession> fresh) async {
    final prefs = await SharedPreferences.getInstance();
    final cache = await _loadMap(_pcKey);
    final bool isFirstSeed =
        !(prefs.getBool(_pcSeededKey) ?? false) && cache.isEmpty;
    final updated = Map<String, String>.from(cache);

    for (final sess in fresh) {
      if (sess.id.isEmpty) continue;
      final prev = cache[sess.id];
      final curr = sess.status;

      if (prev == null) {
        updated[sess.id] = curr;
        if (!isFirstSeed && !_isPending(curr)) {
          await NotificationService.instance.showStatusNotification(
            type: 'pc',
            status: _pcStatusAction(curr),
            itemTitle: sess.computerName,
            id: sess.id,
          );
        }
        continue;
      }

      if (_norm(prev) == _norm(curr)) continue;

      if (_pcStatusAction(prev) != _pcStatusAction(curr)) {
        await NotificationService.instance.showStatusNotification(
          type: 'pc',
          status: _pcStatusAction(curr),
          itemTitle: sess.computerName,
          id: sess.id,
        );
      }

      updated[sess.id] = curr;
    }

    await _saveMap(_pcKey, updated);
    await prefs.setBool(_pcSeededKey, true);
  }

  Future<void> checkGateChanges(List<Map<String, dynamic>> fresh) async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> cache = {};
    try {
      final raw = prefs.getString(_gateKey);
      if (raw != null) {
        cache = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      }
    } catch (_) {}

    final isFirstSeed =
        !(prefs.getBool(_gateSeededKey) ?? false) && cache.isEmpty;
    final updated = Map<String, dynamic>.from(cache);

    for (final log in fresh) {
      final logId = log['id']?.toString() ??
          log['_id']?.toString() ??
          '${log['timeIn']}_${log['lane']}';
      if (logId.isEmpty) continue;

      final timeIn = log['timeIn']?.toString() ?? '';
      final timeOut = log['timeOut']?.toString();
      final lane = log['lane']?.toString() ?? 'N/A';
      final hasTimeOut = timeOut != null &&
          timeOut.isNotEmpty &&
          timeOut != 'null' &&
          timeOut != 'Active';

      final prev = cache[logId];

      if (prev == null) {
        final bool shouldNotifyIn = !isFirstSeed && timeIn.isNotEmpty;
        final bool shouldNotifyOut = !isFirstSeed && hasTimeOut;
        if (shouldNotifyIn) {
          await NotificationService.instance.showGateNotification(
            logId: logId,
            timeIn: timeIn,
            timeOut: timeOut,
            lane: lane,
            isTimeOut: false,
          );
        }
        if (shouldNotifyOut) {
          await NotificationService.instance.showGateNotification(
            logId: logId,
            timeIn: timeIn,
            timeOut: timeOut,
            lane: lane,
            isTimeOut: true,
          );
        }
        updated[logId] = {
          'timeIn': timeIn,
          'timeOut': timeOut,
          'notifiedIn': shouldNotifyIn || isFirstSeed,
          'notifiedOut': shouldNotifyOut || isFirstSeed,
        };
        continue;
      }

      final prevMap = Map<String, dynamic>.from(prev as Map);
      final prevHadOut = prevMap['timeOut'] != null &&
          prevMap['timeOut'].toString().isNotEmpty &&
          prevMap['timeOut'] != 'null' &&
          prevMap['timeOut'] != 'Active';
      final alreadyNotifiedOut = prevMap['notifiedOut'] == true;

      if (hasTimeOut && !prevHadOut && !alreadyNotifiedOut) {
        await NotificationService.instance.showGateNotification(
          logId: logId,
          timeIn: timeIn,
          timeOut: timeOut,
          lane: lane,
          isTimeOut: true,
        );
        updated[logId] = {
          'timeIn': timeIn,
          'timeOut': timeOut,
          'notifiedIn': prevMap['notifiedIn'] ?? true,
          'notifiedOut': true,
        };
      } else {
        updated[logId] = {
          'timeIn': timeIn,
          'timeOut': timeOut,
          'notifiedIn': prevMap['notifiedIn'] ?? true,
          'notifiedOut': prevMap['notifiedOut'] ?? false,
        };
      }
    }

    await prefs.setString(_gateKey, jsonEncode(updated));
    await prefs.setBool(_gateSeededKey, true);
  }

  static const _occupancyWasFullKey = 'lg_cache_occupancy_was_full';

  Future<void> checkOccupancyChanges(int count, int maxCapacity) async {
    final prefs = await SharedPreferences.getInstance();
    final bool wasFull = prefs.getBool(_occupancyWasFullKey) ?? false;

    if (count >= maxCapacity) {
      if (!wasFull) {
        await prefs.setBool(_occupancyWasFullKey, true);
        await NotificationService.instance
            .showLibraryFullNotification(maxCapacity: maxCapacity);
      }
    } else {
      if (wasFull) {
        // Library was at maximum capacity and a student got out, freeing up seats!
        await prefs.setBool(_occupancyWasFullKey, false);
        final int available = maxCapacity - count;
        await NotificationService.instance.showSeatsAvailableNotification(
          availableSeats: available > 0 ? available : 1,
          maxCapacity: maxCapacity,
        );
      }
    }
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_borrowKey);
    await prefs.remove(_pcKey);
    await prefs.remove(_gateKey);
    await prefs.remove(_borrowSeededKey);
    await prefs.remove(_pcSeededKey);
    await prefs.remove(_gateSeededKey);
    await prefs.remove(_occupancyWasFullKey);
  }
}
