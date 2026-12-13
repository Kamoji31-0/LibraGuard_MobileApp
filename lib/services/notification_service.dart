import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_10y.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'borrow_service.dart';
import 'pc_service.dart';
import 'secure_storage_service.dart';

class NotificationItem {
  final String id;
  final String title;
  final String? subtitle;
  final String type; // 'deadline' | 'pc_alarm' | 'status' | 'gate'
  final DateTime firedAt;
  bool isRead;

  NotificationItem({
    required this.id,
    required this.title,
    this.subtitle,
    required this.type,
    required this.firedAt,
    this.isRead = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'type': type,
        'firedAt': firedAt.toIso8601String(),
        'isRead': isRead,
      };

  factory NotificationItem.fromJson(Map<String, dynamic> json) =>
      NotificationItem(
        id: json['id'] as String,
        title: json['title'] as String,
        subtitle: json['subtitle'] as String?,
        type: json['type'] as String,
        firedAt: DateTime.parse(json['firedAt'] as String),
        isRead: json['isRead'] as bool? ?? false,
      );
}

// Global navigator key so notification taps can navigate even when they
// fire from outside the widget tree (background/terminated callbacks).
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  static const String _notificationsLogKey = 'notifications_log_list';

  /// Increments whenever the stored notification list changes so open screens
  /// (e.g. Home bell badge or NotificationScreen) refresh immediately.
  final ValueNotifier<int> notificationRefreshNotifier = ValueNotifier<int>(0);

  OverlayEntry? _activeBannerEntry;
  Timer? _activeBannerTimer;

  // [handleLaunchDetails] is only safe to run when a real Flutter UI/widget
  // tree exists (i.e. app started from main()). The WorkManager background
  // isolate (see background_task.dart) also calls initialize() but has no
  // UI, so it passes false to skip navigation-related setup.
  Future<void> initialize({bool handleLaunchDetails = true}) async {
    tz.initializeTimeZones();

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
    );

    await _notifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse details) {
        _handleNotificationTap(details.payload);
      },
    );

    if (handleLaunchDetails) {
      // If the app was fully closed and got launched by tapping a
      // notification, jump straight to the relevant screen once the
      // first frame is up.
      final NotificationAppLaunchDetails? launchDetails =
          await _notifications.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp ?? false) {
        final String? payload = launchDetails?.notificationResponse?.payload;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleNotificationTap(payload);
        });
      }
    }

    // Create default channels for Android
    await _createNotificationChannels();
  }

  void _handleNotificationTap(String? payload) {
    switch (payload) {
      case 'deadline':
        navigatorKey.currentState?.pushNamed('/profile/borrowing');
        break;
      case 'pc_alarm':
      case 'status_pc':
        navigatorKey.currentState?.pushNamed('/profile/computer');
        break;
      case 'status_borrow':
        navigatorKey.currentState?.pushNamed('/profile/borrowing');
        break;
      case 'gate':
        navigatorKey.currentState?.pushNamed('/profile/gate');
        break;
      case 'capacity':
        navigatorKey.currentState?.pushNamed('/notifications');
        break;
      default:
        navigatorKey.currentState?.pushNamed('/notifications');
    }
  }

  /// Routes an FCM push tap based on its `data` payload.
  void handleFcmNavigation(Map<String, dynamic> data) {
    final String? type = data['type']?.toString();
    final String? entity = data['entity']?.toString();
    if (type == 'status_change') {
      _handleNotificationTap(entity == 'pc' ? 'status_pc' : 'status_borrow');
    } else if (type == 'gate_log') {
      _handleNotificationTap('gate');
    } else if (type == 'capacity') {
      _handleNotificationTap('capacity');
    } else {
      _handleNotificationTap(data['payload']?.toString());
    }
  }

  void _dismissActiveBanner() {
    _activeBannerTimer?.cancel();
    _activeBannerTimer = null;
    try {
      _activeBannerEntry?.remove();
    } catch (_) {}
    _activeBannerEntry = null;
  }

  /// Shows a non-blocking top pop-up banner inside the app when in foreground
  /// (especially important on Web where browsers suppress foreground system banners).
  void showForegroundBanner({
    required String title,
    required String body,
    String? payload,
  }) {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return;

    _dismissActiveBanner();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        final accent = theme.colorScheme.secondary;
        final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
        final textColor = isDark ? Colors.white : const Color(0xFF1D2939);

        return Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: -24.0, end: 0.0),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                builder: (context, offsetY, child) => Transform.translate(
                  offset: Offset(0, offsetY),
                  child: child,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: GestureDetector(
                    onTap: () {
                      _dismissActiveBanner();
                      _handleNotificationTap(payload);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.35),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.16),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.notifications_active_rounded,
                              color: accent,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: textColor,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (body.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    body,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textColor.withValues(alpha: 0.78),
                                      fontSize: 12.5,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close,
                                size: 18,
                                color: textColor.withValues(alpha: 0.5)),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                                minWidth: 28, minHeight: 28),
                            onPressed: _dismissActiveBanner,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    _activeBannerEntry = entry;
    overlay.insert(entry);
    _activeBannerTimer = Timer(const Duration(seconds: 5), () {
      if (_activeBannerEntry == entry) {
        _dismissActiveBanner();
      }
    });
  }

  Future<void> requestPermissions() async {
    final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidImplementation != null) {
      await androidImplementation.requestNotificationsPermission();
      await androidImplementation.requestExactAlarmsPermission();
    }
  }

  Future<void> _createNotificationChannels() async {
    final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidImplementation == null) return;

    // 1. Book Deadlines Channel
    const AndroidNotificationChannel deadlinesChannel =
        AndroidNotificationChannel(
      'lg_deadlines',
      'Book Deadlines',
      description: 'Reminders for book pickup and return due dates',
      importance: Importance.high,
      enableVibration: true,
      playSound: true,
    );

    // 2. PC Session Alarm Channel (max priority + custom sound/buzzer via system alarm)
    const AndroidNotificationChannel pcAlarmChannel =
        AndroidNotificationChannel(
      'lg_pc_alarm_v2',
      'PC Session Alarm',
      description: 'High priority alerts when computer sessions are ending',
      importance: Importance.max,
      enableVibration: true,
      playSound: true,
      sound:
          UriAndroidNotificationSound("content://settings/system/alarm_alert"),
      audioAttributesUsage: AudioAttributesUsage.alarm,
    );

    // 3. Status Updates Channel (high importance for heads-up popups)
    const AndroidNotificationChannel statusChannel = AndroidNotificationChannel(
      'lg_status_v2',
      'Status Updates',
      description: 'Approval/rejection notifications for borrow/PC requests',
      importance: Importance.high,
      enableVibration: true,
      playSound: true,
    );

    // 4. Gate Log Channel (high importance for heads-up popups)
    const AndroidNotificationChannel gateChannel = AndroidNotificationChannel(
      'lg_gate_v2',
      'Gate Logs',
      description: 'Instant notification on entry/exit gate records',
      importance: Importance.high,
      enableVibration: true,
      playSound: true,
    );

    // 5. Library Capacity Channel
    const AndroidNotificationChannel capacityChannel =
        AndroidNotificationChannel(
      'lg_capacity',
      'Capacity Alerts',
      description: 'Alerts when library is full or seats become available',
      importance: Importance.high,
      enableVibration: true,
      playSound: true,
    );

    await androidImplementation.createNotificationChannel(deadlinesChannel);
    await androidImplementation.createNotificationChannel(pcAlarmChannel);
    await androidImplementation.createNotificationChannel(statusChannel);
    await androidImplementation.createNotificationChannel(gateChannel);
    await androidImplementation.createNotificationChannel(capacityChannel);
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Scheduled Notifications
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> scheduleBookDeadlines(List<BorrowTransaction> txs) async {
    // Clean up any previously scheduled notifications
    await _cancelNotificationsByRange(10000, 14000);

    for (final tx in txs) {
      final int txHash = tx.id.hashCode.abs() % 8000;

      // Only schedule notifications for PENDING or APPROVED requests
      if (!tx.status.toLowerCase().contains('pending') &&
          !tx.status.toLowerCase().contains('approved') &&
          !tx.status.toLowerCase().contains('checked out')) {
        continue;
      }

      // Schedule Pickup Deadlines if pending
      if (tx.status.toLowerCase().contains('pending') &&
          tx.pickupDeadline.isNotEmpty) {
        try {
          final DateTime deadline = DateTime.parse(tx.pickupDeadline).toLocal();

          // 1. One day before pickup deadline (9:00 AM)
          final DateTime dayBefore =
              DateTime(deadline.year, deadline.month, deadline.day - 1, 9, 0);
          if (dayBefore.isAfter(DateTime.now())) {
            await _schedule(
              id: 10000 + txHash,
              title: '⏰ Pickup Reminder',
              body: 'Don\'t forget to pick up "${tx.bookTitle}" by tomorrow!',
              scheduledTime: dayBefore,
              channelId: 'lg_deadlines',
              channelName: 'Book Deadlines',
              payload: 'deadline',
            );
          }

          // 2. Day of pickup deadline (8:00 AM)
          final DateTime dayOf =
              DateTime(deadline.year, deadline.month, deadline.day, 8, 0);
          if (dayOf.isAfter(DateTime.now())) {
            await _schedule(
              id: 11000 + txHash,
              title: '⚠️ Last Day to Pick Up',
              body: 'Today is your last day to pick up "${tx.bookTitle}".',
              scheduledTime: dayOf,
              channelId: 'lg_deadlines',
              channelName: 'Book Deadlines',
              payload: 'deadline',
            );
          }
        } catch (_) {}
      }

      // Schedule Return Deadlines if approved/checked out
      if ((tx.status.toLowerCase().contains('approved') ||
              tx.status.toLowerCase().contains('checked out')) &&
          tx.dueDate.isNotEmpty) {
        try {
          final DateTime due = DateTime.parse(tx.dueDate).toLocal();

          // 3. One day before due date (9:00 AM)
          final DateTime dueDayBefore =
              DateTime(due.year, due.month, due.day - 1, 9, 0);
          if (dueDayBefore.isAfter(DateTime.now())) {
            await _schedule(
              id: 12000 + txHash,
              title: '📚 Book Due Tomorrow',
              body: '"${tx.bookTitle}" is due for return tomorrow.',
              scheduledTime: dueDayBefore,
              channelId: 'lg_deadlines',
              channelName: 'Book Deadlines',
              payload: 'deadline',
            );
          }

          // 4. Day of due date (9:00 AM)
          final DateTime dueDayOf =
              DateTime(due.year, due.month, due.day, 9, 0);
          if (dueDayOf.isAfter(DateTime.now())) {
            await _schedule(
              id: 13000 + txHash,
              title: '🚨 Book Due Today',
              body:
                  '"${tx.bookTitle}" is due today. Please return it to avoid penalties.',
              scheduledTime: dueDayOf,
              channelId: 'lg_deadlines',
              channelName: 'Book Deadlines',
              payload: 'deadline',
            );
          }
        } catch (_) {}
      }
    }
  }

  Future<void> schedulePcSessionAlarm(PcSession sess) async {
    final int sessHash = sess.id.hashCode.abs() % 8000;
    await cancelPcAlarm(sess.id);

    if (!sess.status.toLowerCase().contains('active') ||
        sess.endTime == null ||
        sess.endTime!.isEmpty) {
      return;
    }

    try {
      final DateTime end = DateTime.parse(sess.endTime!).toLocal();

      // 1. 5 minutes before end
      final DateTime warningTime = end.subtract(const Duration(minutes: 5));
      if (warningTime.isAfter(DateTime.now())) {
        await _scheduleAlarm(
          id: 20000 + sessHash,
          title: '⚠️ PC Session Ending Soon',
          body:
              '5 minutes left on ${sess.computerName}! Please save your work.',
          scheduledTime: warningTime,
          payload: 'pc_alarm',
        );
      }

      // 2. Exact end time
      if (end.isAfter(DateTime.now())) {
        await _scheduleAlarm(
          id: 21000 + sessHash,
          title: '🔴 PC Session Ended',
          body: 'Your reserved time on ${sess.computerName} has expired.',
          scheduledTime: end,
          payload: 'pc_alarm',
        );
      }
    } catch (_) {}
  }

  Future<void> cancelBookSchedule(String txId) async {
    if (kIsWeb) return;
    final int hash = txId.hashCode.abs() % 8000;
    await _notifications.cancel(id: 10000 + hash);
    await _notifications.cancel(id: 11000 + hash);
    await _notifications.cancel(id: 12000 + hash);
    await _notifications.cancel(id: 13000 + hash);
  }

  Future<void> cancelPcAlarm(String sessId) async {
    if (kIsWeb) return;
    final int hash = sessId.hashCode.abs() % 8000;
    await _notifications.cancel(id: 20000 + hash);
    await _notifications.cancel(id: 21000 + hash);
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Immediate Notifications
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> showStatusNotification({
    required String type,
    required String status,
    required String itemTitle,
    required String id,
  }) async {
    final String lower = status.toLowerCase().trim();
    final String statusKey = lower.replaceAll(RegExp(r'\s+'), '_');
    final int idHash = '${type}_${id}_$statusKey'.hashCode.abs() % 8000;
    final int notifId = (type == 'borrow' ? 30000 : 31000) + idHash;

    String bodyText = '';
    if (type == 'borrow') {
      if (lower.contains('checked_out') ||
          lower.contains('checked out') ||
          lower.contains('borrowed')) {
        bodyText = '"$itemTitle" has been checked out!';
      } else if (lower.contains('approved')) {
        bodyText = 'Your request for "$itemTitle" has been approved!';
      } else if (lower.contains('returned')) {
        bodyText = '"$itemTitle" has been marked as returned. Thank you!';
      } else if (lower.contains('rejected')) {
        bodyText = 'Your request for "$itemTitle" was rejected.';
      } else if (lower.contains('void')) {
        bodyText = 'Your request for "$itemTitle" was voided.';
      } else if (lower.contains('cancelled')) {
        bodyText = 'Your request for "$itemTitle" was cancelled.';
      } else {
        bodyText = 'Your request for "$itemTitle" updated to: $status';
      }
    } else {
      if (lower.contains('active')) {
        bodyText = 'Your PC session for "$itemTitle" is now active!';
      } else if (lower.contains('completed')) {
        bodyText = 'Your PC session for "$itemTitle" has completed.';
      } else if (lower.contains('rejected')) {
        bodyText = 'Your PC reservation for "$itemTitle" was rejected.';
      } else if (lower.contains('cancelled')) {
        bodyText = 'Your PC reservation for "$itemTitle" was cancelled.';
      } else {
        bodyText = 'Your PC session for "$itemTitle" updated to: $status';
      }
    }

    final String titleText = type == 'borrow'
        ? '📚 Borrow Request Update'
        : '💻 PC Reservation Update';
    final String payloadStr = type == 'borrow' ? 'status_borrow' : 'status_pc';

    if (!kIsWeb) {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'lg_status_v2',
        'Status Updates',
        channelDescription: 'Approval/rejection updates',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        visibility: NotificationVisibility.public,
      );

      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      await _safeShowNotification(
        id: notifId,
        title: titleText,
        body: bodyText,
        details: details,
        payload: payloadStr,
      );
    }

    showForegroundBanner(
      title: titleText,
      body: bodyText,
      payload: payloadStr,
    );

    // Save to dynamic log list with status-scoped ID so subsequent updates aren't deduplicated away
    await logNotification(NotificationItem(
      id: '${id}_$statusKey',
      title: type == 'borrow' ? 'Borrow Update' : 'PC Session Update',
      subtitle: bodyText,
      type: 'status',
      firedAt: DateTime.now(),
    ));
  }

  Future<void> showGateNotification({
    required String timeIn,
    required String? timeOut,
    required String lane,
    required String logId,
    required bool isTimeOut,
  }) async {
    final int notifId = isTimeOut
        ? 41000 + logId.hashCode.abs() % 8000
        : 40000 + logId.hashCode.abs() % 8000;

    final bool isEntry = !isTimeOut;
    final String timeStr =
        _formatTimeString(isEntry ? timeIn : (timeOut ?? ''));

    final String title =
        isEntry ? '🚪 Library Check-In' : '🚪 Library Check-Out';
    final String bodyText = isEntry
        ? 'Welcome to the library! Checked in at Lane $lane — $timeStr.'
        : 'Thank you for visiting! Checked out at Lane $lane — $timeStr.';

    if (!kIsWeb) {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'lg_gate_v2',
        'Gate Logs',
        channelDescription: 'RFID entry/exit notifications',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        visibility: NotificationVisibility.public,
      );

      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      await _safeShowNotification(
        id: notifId,
        title: title,
        body: bodyText,
        details: details,
        payload: 'gate',
      );
    }

    showForegroundBanner(
      title: title,
      body: bodyText,
      payload: 'gate',
    );

    final String logItemId = isTimeOut ? '${logId}_out' : '${logId}_in';
    await logNotification(NotificationItem(
      id: logItemId,
      title: title,
      subtitle: bodyText,
      type: 'gate',
      firedAt: DateTime.now(),
    ));
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Helper Scheduling Core Methods
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _schedule({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    required String channelId,
    required String channelName,
    String? payload,
  }) async {
    final tz.TZDateTime tzTime = tz.TZDateTime.from(scheduledTime, tz.local);

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      channelId,
      channelName,
      importance: Importance.high,
      priority: Priority.high,
    );

    final NotificationDetails details =
        NotificationDetails(android: androidDetails);

    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tzTime,
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      payload: payload,
    );
  }

  Future<void> _scheduleAlarm({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    String? payload,
  }) async {
    final tz.TZDateTime tzTime = tz.TZDateTime.from(scheduledTime, tz.local);

    const AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      'lg_pc_alarm_v2',
      'PC Session Alarm',
      importance: Importance.max,
      priority: Priority.max,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      fullScreenIntent: true,
      sound:
          UriAndroidNotificationSound("content://settings/system/alarm_alert"),
      playSound: true,
      enableVibration: true,
      category: AndroidNotificationCategory.alarm,
      visibility: NotificationVisibility.public,
    );

    const NotificationDetails details =
        NotificationDetails(android: androidDetails);

    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tzTime,
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      payload: payload,
    );
  }

  Future<void> _cancelNotificationsByRange(int start, int end) async {
    for (int i = start; i < end; i++) {
      try {
        await _notifications.cancel(id: i);
      } catch (_) {}
    }
  }

  Future<void> cancelAll() async {
    if (kIsWeb) return;
    await _notifications.cancelAll();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Notification Log storage (dynamic in-app center)
  // ───────────────────────────────────────────────────────────────────────────

  Future<String?> _getCurrentUserId() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? data = prefs.getString('user_profile');
      if (data != null) {
        final Map<String, dynamic> profile = jsonDecode(data);
        final String? userId = (profile['id'] ?? profile['_id'] ?? profile['studentId'] ?? profile['email'])?.toString();
        if (userId != null && userId.isNotEmpty) {
          return userId;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String> _getLogKey() async {
    final userId = await _getCurrentUserId();
    if (userId == null || userId.isEmpty) {
      return _notificationsLogKey;
    }
    return '${_notificationsLogKey}_$userId';
  }

  static const String _deletedNotificationsKey = 'deleted_notifications_ids';
  static const String _syncBaselineKey = 'notifications_sync_baseline';

  Future<String> _getDeletedLogKey() async {
    final userId = await _getCurrentUserId();
    if (userId == null || userId.isEmpty) {
      return _deletedNotificationsKey;
    }
    return '${_deletedNotificationsKey}_$userId';
  }

  Future<String> _getSyncBaselineKey() async {
    final userId = await _getCurrentUserId();
    if (userId == null || userId.isEmpty) {
      return _syncBaselineKey;
    }
    return '${_syncBaselineKey}_$userId';
  }

  Future<DateTime> _getOrInitSyncBaseline() async {
    final prefs = await SharedPreferences.getInstance();
    final key = await _getSyncBaselineKey();
    final logKey = await _getLogKey();

    String? raw = prefs.getString(key);
    raw ??= await SecureStorageService().readString(key);

    if (raw != null && raw.isNotEmpty) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) {
        if (prefs.getString(key) == null) {
          await prefs.setString(key, parsed.toIso8601String());
        }
        return parsed;
      }
    }

    // Fresh install / reinstall (empty log): anchor baseline to now so old
    // historical records from prior installs are not resurrected as unread/old alerts.
    final bool hasExistingLogs = (prefs.getString(logKey) ?? '').isNotEmpty;
    final DateTime baseline = hasExistingLogs
        ? DateTime.fromMillisecondsSinceEpoch(0)
        : DateTime.now();
    await _setSyncBaseline(baseline);
    return baseline;
  }

  Future<void> _setSyncBaseline(DateTime time) async {
    final prefs = await SharedPreferences.getInstance();
    final key = await _getSyncBaselineKey();
    final iso = time.toIso8601String();
    await prefs.setString(key, iso);
    await SecureStorageService().writeString(key, iso);
  }

  Future<Set<String>> getDeletedNotificationIds() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getDeletedLogKey();
      final List<String>? list = prefs.getStringList(key);
      if (list != null && list.isNotEmpty) {
        return list.toSet();
      }

      // Best-effort restore from secure storage (survives reinstall on platforms with Keychain/backup)
      final secureRaw = await SecureStorageService().readString(key);
      if (secureRaw != null && secureRaw.isNotEmpty) {
        final decoded = (jsonDecode(secureRaw) as List).map((e) => e.toString()).toList();
        await prefs.setStringList(key, decoded);
        return decoded.toSet();
      }
    } catch (_) {}
    return {};
  }

  Set<String> _expandDeletedVariants(String id) {
    final variants = <String>{id};
    const syncPrefixes = [
      'sync_borrow_',
      'sync_pickup_',
      'sync_due_',
      'sync_pc_end_',
      'sync_pc_',
      'sync_gate_',
    ];

    String base = id;
    for (final prefix in syncPrefixes) {
      if (base.startsWith(prefix)) {
        base = base.substring(prefix.length);
        variants.add(base);
        break;
      }
    }

    if (id.startsWith('sync_gate_') && (base.endsWith('_in') || base.endsWith('_out'))) {
      variants.add(base);
    } else if (!id.startsWith('sync_') && (id.endsWith('_in') || id.endsWith('_out'))) {
      variants.add('sync_gate_$id');
    } else if (!id.startsWith('sync_')) {
      variants.add('sync_borrow_$base');
      variants.add('sync_pc_$base');
      // If deleting a status-suffixed item like "<txId>_approved", also block sync_borrow_<txId>
      for (final suffix in [
        '_approved',
        '_checked_out',
        '_borrowed',
        '_returned',
        '_rejected',
        '_voided',
        '_cancelled_borrow',
        '_cancelled_pc',
        '_cancelled',
        '_active',
        '_completed',
      ]) {
        if (base.endsWith(suffix)) {
          final entityId = base.substring(0, base.length - suffix.length);
          if (entityId.isNotEmpty) {
            variants.add(entityId);
            variants.add('sync_borrow_$entityId');
            variants.add('sync_pc_$entityId');
          }
        }
      }
    }

    return variants;
  }

  bool _isNotificationDeleted(Set<String> deletedIds, String id) {
    if (deletedIds.contains(id)) return true;
    for (final v in _expandDeletedVariants(id)) {
      if (deletedIds.contains(v)) return true;
    }
    return false;
  }

  Future<void> _recordDeletedNotificationId(String id) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getDeletedLogKey();
      final Set<String> deleted = await getDeletedNotificationIds();
      deleted.addAll(_expandDeletedVariants(id));
      final list = deleted.toList();
      if (list.length > 500) {
        list.removeRange(0, list.length - 500);
      }
      await prefs.setStringList(key, list);
      await SecureStorageService().writeString(key, jsonEncode(list));
    } catch (_) {}
  }

  Future<void> deleteNotification(String id) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getLogKey();
      final List<NotificationItem> currentList = await getStoredNotifications();
      final variants = _expandDeletedVariants(id);

      final updatedList = currentList
          .where((n) => !variants.contains(n.id) && n.id != id)
          .toList();

      final String rawJson =
          jsonEncode(updatedList.map((e) => e.toJson()).toList());
      await prefs.setString(key, rawJson);

      await _recordDeletedNotificationId(id);
      notificationRefreshNotifier.value++;
    } catch (_) {}
  }

  Future<void> logNotification(NotificationItem item) async {
    try {
      final Set<String> deletedIds = await getDeletedNotificationIds();
      if (_isNotificationDeleted(deletedIds, item.id)) {
        return;
      }

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getLogKey();
      final List<NotificationItem> currentList = await getStoredNotifications();
      
      // Prevent duplicates
      if (currentList.any((n) => n.id == item.id)) {
        return;
      }

      currentList.add(item);
      // Ensure latest / most recent notifications are placed at the top
      currentList.sort((a, b) => b.firedAt.compareTo(a.firedAt));

      // Cap at 100 history items to save space
      if (currentList.length > 100) {
        currentList.removeRange(100, currentList.length);
      }

      final String rawJson =
          jsonEncode(currentList.map((e) => e.toJson()).toList());
      await prefs.setString(key, rawJson);
      notificationRefreshNotifier.value++;
    } catch (_) {}
  }

  Future<List<NotificationItem>> getStoredNotifications() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getLogKey();
      final String? data = prefs.getString(key);
      if (data == null) return [];

      final List<dynamic> rawList = jsonDecode(data) as List;
      final list = rawList
          .map((e) => NotificationItem.fromJson(e as Map<String, dynamic>))
          .toList();
      // Always sort newest on top (most recent date first)
      list.sort((a, b) => b.firedAt.compareTo(a.firedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<int> getUnreadCount() async {
    final List<NotificationItem> list = await getStoredNotifications();
    return list.where((n) => !n.isRead).length;
  }

  Future<void> clearAllStored() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<NotificationItem> currentList = await getStoredNotifications();
      for (final item in currentList) {
        await _recordDeletedNotificationId(item.id);
      }
      final String key = await _getLogKey();
      await prefs.remove(key);
      await _setSyncBaseline(DateTime.now());
      notificationRefreshNotifier.value++;
    } catch (_) {}
  }

  Future<void> markAsRead(String id) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getLogKey();
      final List<NotificationItem> currentList = await getStoredNotifications();
      bool updated = false;
      for (final item in currentList) {
        if (item.id == id) {
          item.isRead = true;
          updated = true;
        }
      }
      if (updated) {
        final String rawJson =
            jsonEncode(currentList.map((e) => e.toJson()).toList());
        await prefs.setString(key, rawJson);
        notificationRefreshNotifier.value++;
      }
    } catch (_) {}
  }

  Future<void> markAllAsRead() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String key = await _getLogKey();
      final List<NotificationItem> currentList = await getStoredNotifications();
      for (final item in currentList) {
        item.isRead = true;
      }
      final String rawJson =
          jsonEncode(currentList.map((e) => e.toJson()).toList());
      await prefs.setString(key, rawJson);
      notificationRefreshNotifier.value++;
    } catch (_) {}
  }

  Future<void> syncNotificationsWithAccount() async {
    try {
      final userId = await _getCurrentUserId();
      if (userId == null || userId.isEmpty) return;

      final DateTime baseline = await _getOrInitSyncBaseline();
      final Set<String> deletedIds = await getDeletedNotificationIds();
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      // 1. Reconstruct from Borrow Transactions (only events after baseline)
      try {
        final txs = await BorrowService().getPersistentCachedTransactions();
        for (final tx in txs) {
          final syncId = 'sync_borrow_${tx.id}';
          if (!_isNotificationDeleted(deletedIds, syncId) &&
              !_isNotificationDeleted(deletedIds, tx.id)) {
            String bodyText = '';
            if (tx.status.toLowerCase().contains('approved') || tx.status.toLowerCase().contains('checked out')) {
              bodyText = 'Your request for "${tx.bookTitle}" has been approved!';
            } else if (tx.status.toLowerCase().contains('returned')) {
              bodyText = '"${tx.bookTitle}" has been marked as returned. Thank you!';
            } else if (tx.status.toLowerCase().contains('rejected')) {
              bodyText = 'Your request for "${tx.bookTitle}" was rejected.';
            } else if (tx.status.toLowerCase().contains('void')) {
              bodyText = 'Your request for "${tx.bookTitle}" was voided.';
            } else if (tx.status.toLowerCase().contains('cancelled')) {
              bodyText = 'Your request for "${tx.bookTitle}" was cancelled.';
            } else if (tx.status.toLowerCase().contains('pending')) {
              bodyText = 'Your request for "${tx.bookTitle}" is pending review.';
            }

            if (bodyText.isNotEmpty) {
              final DateTime? parsedBorrowDate = tx.borrowDate.isNotEmpty
                  ? DateTime.tryParse(tx.borrowDate)?.toLocal()
                  : null;
              final DateTime? parsedReturnDate =
                  (tx.returnDate != null && tx.returnDate!.isNotEmpty)
                      ? DateTime.tryParse(tx.returnDate!)?.toLocal()
                      : null;
              final DateTime? fired = parsedReturnDate ?? parsedBorrowDate;

              if (fired != null && fired.isAfter(baseline)) {
                await logNotification(NotificationItem(
                  id: syncId,
                  title: 'Borrow Update',
                  subtitle: bodyText,
                  type: 'status',
                  firedAt: fired,
                  isRead: true,
                ));
              }
            }
          }

          // Also check for pickup reminder if reached after baseline
          if (tx.status.toLowerCase().contains('pending') && tx.pickupDeadline.isNotEmpty) {
            try {
              final DateTime deadline = DateTime.parse(tx.pickupDeadline).toLocal();
              final DateTime triggerAt = deadline.subtract(const Duration(days: 1));
              final syncDeadlineId = 'sync_pickup_${tx.id}';
              if (!_isNotificationDeleted(deletedIds, syncDeadlineId) &&
                  !_isNotificationDeleted(deletedIds, tx.id)) {
                if (DateTime.now().isAfter(triggerAt) && triggerAt.isAfter(baseline)) {
                  await logNotification(NotificationItem(
                    id: syncDeadlineId,
                    title: '⏰ Pickup Reminder',
                    subtitle: 'Don\'t forget to pick up "${tx.bookTitle}".',
                    type: 'deadline',
                    firedAt: triggerAt,
                    isRead: true,
                  ));
                }
              }
            } catch (_) {}
          }

          // Also check for due date reminder if reached after baseline
          if ((tx.status.toLowerCase().contains('approved') || tx.status.toLowerCase().contains('checked out')) && tx.dueDate.isNotEmpty) {
            try {
              final DateTime due = DateTime.parse(tx.dueDate).toLocal();
              final DateTime triggerAt = due.subtract(const Duration(days: 1));
              final syncDueId = 'sync_due_${tx.id}';
              if (!_isNotificationDeleted(deletedIds, syncDueId) &&
                  !_isNotificationDeleted(deletedIds, tx.id)) {
                if (DateTime.now().isAfter(triggerAt) && triggerAt.isAfter(baseline)) {
                  await logNotification(NotificationItem(
                    id: syncDueId,
                    title: '🚨 Book Due Reminder',
                    subtitle: '"${tx.bookTitle}" is due for return.',
                    type: 'deadline',
                    firedAt: triggerAt,
                    isRead: true,
                  ));
                }
              }
            } catch (_) {}
          }
        }
      } catch (_) {}

      // 2. Reconstruct from PC Sessions (only events after baseline)
      try {
        final sessions = await PcService().getPersistentCachedSessions();
        for (final sess in sessions) {
          final syncId = 'sync_pc_${sess.id}';
          if (!_isNotificationDeleted(deletedIds, syncId) &&
              !_isNotificationDeleted(deletedIds, sess.id)) {
            String bodyText = '';
            if (sess.status.toLowerCase().contains('active')) {
              bodyText = 'Your PC session for "${sess.computerName}" is now active!';
            } else if (sess.status.toLowerCase().contains('completed')) {
              bodyText = 'Your PC session for "${sess.computerName}" has completed.';
            } else if (sess.status.toLowerCase().contains('cancelled')) {
              bodyText = 'Your PC reservation for "${sess.computerName}" was cancelled.';
            } else if (sess.status.toLowerCase().contains('pending')) {
              bodyText = 'Your PC reservation for "${sess.computerName}" is pending.';
            }

            if (bodyText.isNotEmpty) {
              DateTime? fired;
              if (sess.startTime != null && sess.startTime!.isNotEmpty) {
                fired = DateTime.tryParse(sess.startTime!)?.toLocal();
              } else if (sess.createdAt != null && sess.createdAt!.isNotEmpty) {
                fired = DateTime.tryParse(sess.createdAt!)?.toLocal();
              }

              if (fired != null && fired.isAfter(baseline)) {
                await logNotification(NotificationItem(
                  id: syncId,
                  title: 'PC Session Update',
                  subtitle: bodyText,
                  type: 'status',
                  firedAt: fired,
                  isRead: true,
                ));
              }
            }
          }

          if (sess.endTime != null && sess.endTime!.isNotEmpty) {
            try {
              final DateTime end = DateTime.parse(sess.endTime!).toLocal();
              final DateTime triggerAt = end.subtract(const Duration(minutes: 5));
              final syncEndId = 'sync_pc_end_${sess.id}';
              if (!_isNotificationDeleted(deletedIds, syncEndId) &&
                  !_isNotificationDeleted(deletedIds, sess.id)) {
                if (DateTime.now().isAfter(triggerAt) && triggerAt.isAfter(baseline)) {
                  await logNotification(NotificationItem(
                    id: syncEndId,
                    title: '⚠️ PC Session Alert',
                    subtitle: 'Session for "${sess.computerName}" ending/ended.',
                    type: 'status',
                    firedAt: triggerAt,
                    isRead: true,
                  ));
                }
              }
            } catch (_) {}
          }
        }
      } catch (_) {}

      // 3. Reconstruct from Gate Logs (only events after baseline)
      try {
        final gateLogsRaw = prefs.getString('cached_gate_logs');
        if (gateLogsRaw != null) {
          final List<dynamic> gateLogs = jsonDecode(gateLogsRaw);
          for (final log in gateLogs) {
            final logMap = Map<String, dynamic>.from(log as Map);
            final logId = logMap['id']?.toString() ??
                logMap['_id']?.toString() ??
                '${logMap['timeIn']}_${logMap['lane']}';
            if (logId.isEmpty) continue;

            final timeIn = logMap['timeIn']?.toString() ?? '';
            final timeOut = logMap['timeOut']?.toString();
            final lane = logMap['lane']?.toString() ?? 'N/A';

            final syncInId = 'sync_gate_${logId}_in';
            final syncOutId = 'sync_gate_${logId}_out';

            if (timeIn.isNotEmpty &&
                !_isNotificationDeleted(deletedIds, syncInId) &&
                !_isNotificationDeleted(deletedIds, logId)) {
              final DateTime? fired = DateTime.tryParse(timeIn)?.toLocal();
              if (fired != null && fired.isAfter(baseline)) {
                final timeStr = _formatTimeString(timeIn);
                await logNotification(NotificationItem(
                  id: syncInId,
                  title: '🚪 Library Check-In',
                  subtitle: 'Welcome to the library! Checked in at Lane $lane — $timeStr.',
                  type: 'gate',
                  firedAt: fired,
                  isRead: true,
                ));
              }
            }

            if (timeOut != null &&
                timeOut.isNotEmpty &&
                timeOut != 'null' &&
                timeOut != 'Active' &&
                !_isNotificationDeleted(deletedIds, syncOutId) &&
                !_isNotificationDeleted(deletedIds, logId)) {
              final DateTime? fired = DateTime.tryParse(timeOut)?.toLocal();
              if (fired != null && fired.isAfter(baseline)) {
                final timeStr = _formatTimeString(timeOut);
                await logNotification(NotificationItem(
                  id: syncOutId,
                  title: '🚪 Library Check-Out',
                  subtitle: 'Thank you for visiting! Checked out at Lane $lane — $timeStr.',
                  type: 'gate',
                  firedAt: fired,
                  isRead: true,
                ));
              }
            }
          }
        }
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> showLibraryFullNotification({int maxCapacity = 70}) async {
    const int notifId = 50000;
    const String title = '🚨 Library Capacity Alert';
    final String bodyText =
        'The library has reached its maximum capacity of $maxCapacity seats.';

    if (!kIsWeb) {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'lg_capacity',
        'Capacity Alerts',
        channelDescription: 'Alerts when library is full or seats become available',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        playSound: true,
      );

      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      await _safeShowNotification(
        id: notifId,
        title: title,
        body: bodyText,
        details: details,
        payload: 'capacity',
      );
    }

    showForegroundBanner(
      title: title,
      body: bodyText,
      payload: 'capacity',
    );

    await logNotification(NotificationItem(
      id: 'capacity_full_${DateTime.now().millisecondsSinceEpoch}',
      title: 'Library Capacity Full',
      subtitle: bodyText,
      type: 'status',
      firedAt: DateTime.now(),
    ));
  }

  Future<void> showSeatsAvailableNotification({
    required int availableSeats,
    int maxCapacity = 70,
  }) async {
    const int notifId = 50001;
    const String title = '🪑 Seats Available!';
    final String bodyText = availableSeats == 1
        ? 'A seat is now available in the library! ($availableSeats of $maxCapacity seats vacant).'
        : 'Seats are now available in the library! ($availableSeats of $maxCapacity seats vacant).';

    if (!kIsWeb) {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'lg_capacity',
        'Capacity Alerts',
        channelDescription: 'Alerts when library is full or seats become available',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        playSound: true,
      );

      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      await _safeShowNotification(
        id: notifId,
        title: title,
        body: bodyText,
        details: details,
        payload: 'capacity',
      );
    }

    showForegroundBanner(
      title: title,
      body: bodyText,
      payload: 'capacity',
    );

    await logNotification(NotificationItem(
      id: 'capacity_avail_${DateTime.now().millisecondsSinceEpoch}',
      title: 'Seats Available',
      subtitle: bodyText,
      type: 'status',
      firedAt: DateTime.now(),
    ));
  }

  Future<void> showGenericNotification({
    required String title,
    required String body,
    String? payload,
    String? type,
  }) async {
    final int notifId = DateTime.now().millisecondsSinceEpoch.remainder(100000);
    if (!kIsWeb) {
      const AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        'lg_status_v2',
        'Status Updates',
        channelDescription: 'Library notifications',
        importance: Importance.high,
        priority: Priority.high,
        enableVibration: true,
        playSound: true,
        visibility: NotificationVisibility.public,
      );

      const NotificationDetails details =
          NotificationDetails(android: androidDetails);

      await _safeShowNotification(
        id: notifId,
        title: title,
        body: body,
        details: details,
        payload: payload ?? 'general',
      );
    }

    showForegroundBanner(
      title: title,
      body: body,
      payload: payload ?? 'general',
    );

    await logNotification(NotificationItem(
      id: notifId.toString(),
      title: title,
      subtitle: body,
      type: type ?? 'status',
      firedAt: DateTime.now(),
    ));
  }

  /// Displays a local notification banner safely so logging still succeeds if
  /// the platform plugin is unavailable (e.g., in headless/unit-test runs).
  Future<void> _safeShowNotification({
    required int id,
    required String title,
    required String body,
    required NotificationDetails details,
    String? payload,
  }) async {
    try {
      await _notifications.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
    } catch (_) {}
  }

  String _formatTimeString(String rawIso) {
    try {
      final DateTime dt = DateTime.parse(rawIso).toLocal();
      final String hour =
          (dt.hour == 0 || dt.hour == 12) ? '12' : (dt.hour % 12).toString();
      final String minute = dt.minute.toString().padLeft(2, '0');
      final String ampm = dt.hour >= 12 ? 'PM' : 'AM';
      return '$hour:$minute $ampm';
    } catch (_) {
      return rawIso;
    }
  }
}
