import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'auth_service.dart';
import 'notification_cache_service.dart';
import 'notification_service.dart';

/// Public VAPID key generated from Firebase Console -> Project Settings -> Cloud Messaging -> Web Push certificates.
const String fcmVapidKey =
    'BHTC0CpFjtDXOYkOgKge3MW6d1AQkThMrEywQQs9PoC1ilSwSqFitcFt3mDNGbhVU9H9je73NaD8vX5msa1EUAg';

@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  if (!kIsWeb) {
    try {
      await Firebase.initializeApp();
      await NotificationService.instance.initialize(handleLaunchDetails: false);
    } catch (_) {}
  }

  if (kDebugMode) {
    print('Handling a background message: ${message.messageId}');
    print('Background message data: ${message.data}');
  }

  // Handle parsing FCM background payload
  await _handleIncomingMessage(message);
}

Future<void> _handleIncomingMessage(RemoteMessage message) async {
  final Map<String, dynamic> data = message.data;
  final String? type = data['type']?.toString();
  bool handled = false;

  if (type == 'status_change') {
    final String? entityType = data['entity']?.toString(); // 'borrow' | 'pc'
    final String? status = data['status']?.toString();
    final String? id = data['entityId']?.toString();
    final String? title = data['title']?.toString();

    if (entityType != null && status != null && id != null && title != null) {
      if (entityType == 'borrow') {
        await NotificationCacheService().recordBorrowStatusFromPush(id, status);
      } else if (entityType == 'pc') {
        await NotificationCacheService().recordPcStatusFromPush(id, status);
      }
      await NotificationService.instance.showStatusNotification(
        type: entityType,
        status: status,
        itemTitle: title,
        id: id,
      );
      handled = true;
    }
  } else if (type == 'gate_log') {
    final String? logId = data['logId']?.toString();
    final String? timeIn = data['timeIn']?.toString();
    final String? timeOut = data['timeOut']?.toString();
    final String? lane = data['lane']?.toString();

    if (logId != null && timeIn != null && lane != null) {
      final bool isOut = timeOut != null &&
          timeOut != 'null' &&
          timeOut.isNotEmpty &&
          timeOut != 'Active';
      await NotificationCacheService().recordGateFromPush(
        logId: logId,
        timeIn: timeIn,
        timeOut: timeOut == 'null' ? null : timeOut,
        isTimeOut: isOut,
      );
      await NotificationService.instance.showGateNotification(
        timeIn: timeIn,
        timeOut: timeOut == 'null' ? null : timeOut,
        lane: lane,
        logId: logId,
        isTimeOut: isOut,
      );
      handled = true;
    }
  }

  // Fallback: If message wasn't structured as status_change or gate_log,
  // display the notification banner and save to notification center.
  if (!handled) {
    final String? fallbackTitle = message.notification?.title ??
        data['title']?.toString() ??
        data['header']?.toString();
    final String? fallbackBody = message.notification?.body ??
        data['body']?.toString() ??
        data['message']?.toString() ??
        data['content']?.toString();

    if (fallbackTitle != null && fallbackTitle.isNotEmpty) {
      await NotificationService.instance.showGenericNotification(
        title: fallbackTitle,
        body: fallbackBody ?? '',
        type: data['type']?.toString() ?? 'status',
      );
    }
  }
}

class FcmService {
  static bool _isInitialized = false;
  final FirebaseMessaging _fcm = FirebaseMessaging.instance;

  Future<void> initialize() async {
    if (_isInitialized) {
      await refreshAndSaveToken();
      return;
    }
    _isInitialized = true;

    // 1. Set background message handler (Mobile only; Web uses firebase-messaging-sw.js)
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);
    }

    // 2. Request permissions for iOS / Android 13+ / Web PWA
    await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    // 3. Configure foreground presentation options (Mobile only)
    if (!kIsWeb) {
      await _fcm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }

    // 4. Set foreground message handler
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      if (kDebugMode) {
        print('Foreground message received: ${message.messageId}');
        print('Foreground message data: ${message.data}');
      }
      _handleIncomingMessage(message);
    });

    // 5. Handle tapping on notifications when app is in background but not terminated
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      if (kDebugMode) {
        print('Notification clicked! Opened app: ${message.messageId}');
      }
      NotificationService.instance.handleFcmNavigation(message.data);
    });

    // 6. Handle notification click that opened the app from terminated state
    final RemoteMessage? initialMessage = await _fcm.getInitialMessage();
    if (initialMessage != null) {
      if (kDebugMode) {
        print('App opened from terminated state via notification: ${initialMessage.messageId}');
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        NotificationService.instance.handleFcmNavigation(initialMessage.data);
      });
    }

    // 7. Get and save FCM Token
    await refreshAndSaveToken();

    // 8. Listen for token refresh
    _fcm.onTokenRefresh.listen((String token) async {
      await _uploadToken(token);
    });
  }

  Future<void> refreshAndSaveToken() async {
    try {
      final String? token;
      if (kIsWeb) {
        token = await _fcm.getToken(
          vapidKey: fcmVapidKey.isNotEmpty ? fcmVapidKey : null,
        );
      } else {
        token = await _fcm.getToken();
      }
      if (token != null) {
        await _uploadToken(token);
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error getting FCM token: $e');
      }
    }
  }

  Future<void> _uploadToken(String token) async {
    if (kDebugMode) {
      print('FCM Token generated: $token');
    }
    // Save to SharedPreferences and push to API
    final AuthService authService = AuthService();
    await authService.saveFcmTokenLocally(token);
    await authService.syncFcmTokenWithServer(token);
  }
}
