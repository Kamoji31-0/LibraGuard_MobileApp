import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libraguard/services/borrow_service.dart';
import 'package:libraguard/services/notification_cache_service.dart';
import 'package:libraguard/services/notification_service.dart';
import 'package:libraguard/services/pc_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final notifService = NotificationService.instance;
  final cacheService = NotificationCacheService();

  Map<String, Object> userProfilePrefs() => {
        'user_profile': jsonEncode({
          'id': 'user-1',
          'email': 'student@libraguard.edu',
          'role': 'Student',
        }),
      };

  group('Deleted Notifications & Reinstall Baseline', () {
    test('fresh install baseline prevents old historical records from resurrecting',
        () async {
      final oldDate =
          DateTime.now().subtract(const Duration(days: 10)).toIso8601String();
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
        'cached_transactions_list': jsonEncode([
          {
            'id': 'tx-old-1',
            'userId': 'user-1',
            'bookId': 'b-1',
            'bookTitle': 'Clean Code',
            'borrowerName': 'Student',
            'borrowDate': oldDate,
            'dueDate': oldDate,
            'pickupDeadline': oldDate,
            'status': 'Approved',
            'penalty': '₱0.00',
          }
        ]),
        'cached_pc_sessions': jsonEncode([
          {
            'id': 'pc-old-1',
            'userId': 'user-1',
            'computerId': 'c4',
            'computerName': 'PC-4',
            'status': 'Completed',
            'duration': '1 hr',
            'startTime': oldDate,
            'endTime': oldDate,
          }
        ]),
        'cached_gate_logs': jsonEncode([
          {
            'id': 'gate-old-1',
            'userId': 'user-1',
            'lane': '2',
            'timeIn': oldDate,
            'timeOut': oldDate,
          }
        ]),
      });

      await notifService.syncNotificationsWithAccount();
      final stored = await notifService.getStoredNotifications();
      expect(stored, isEmpty);
    });

    test('deleted notification stays deleted and clearAll advances baseline',
        () async {
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
      });

      final recent = DateTime.now().add(const Duration(seconds: 5));
      await notifService.logNotification(NotificationItem(
        id: 'gate-1_in',
        title: '🚪 Library Check-In',
        subtitle: 'Checked in',
        type: 'gate',
        firedAt: recent,
      ));
      await notifService.deleteNotification('gate-1_in');

      // Re-logging the same gate check-in or sync_gate_ variant is blocked
      await notifService.logNotification(NotificationItem(
        id: 'sync_gate_gate-1_in',
        title: '🚪 Library Check-In',
        subtitle: 'Checked in',
        type: 'gate',
        firedAt: recent,
      ));
      expect(await notifService.getStoredNotifications(), isEmpty);

      // Clear All removes items and prevents older items from syncing back
      await notifService.logNotification(NotificationItem(
        id: 'tx-2_approved',
        title: 'Borrow Update',
        subtitle: 'Approved',
        type: 'status',
        firedAt: DateTime.now(),
      ));
      await notifService.clearAllStored();
      expect(await notifService.getStoredNotifications(), isEmpty);
    });
  });

  group('Transaction Pop-up / Notification Triggers', () {
    test('fires Check-In and Check-Out even when initial gate log cache was empty',
        () async {
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
      });

      // First seed with empty gate logs
      await cacheService.checkGateChanges([]);
      expect(await notifService.getStoredNotifications(), isEmpty);

      // User taps in at Lane 2
      final tIn = DateTime.now().toIso8601String();
      await cacheService.checkGateChanges([
        {
          'id': 'g-100',
          'lane': '2',
          'timeIn': tIn,
          'timeOut': null,
        }
      ]);

      var items = await notifService.getStoredNotifications();
      expect(items.length, equals(1));
      expect(items.first.id, equals('g-100_in'));
      expect(items.first.title, contains('Check-In'));

      // User later taps out at Lane 2 (same log id 'g-100')
      final tOut = DateTime.now().add(const Duration(minutes: 1)).toIso8601String();
      await cacheService.checkGateChanges([
        {
          'id': 'g-100',
          'lane': '2',
          'timeIn': tIn,
          'timeOut': tOut,
        }
      ]);

      items = await notifService.getStoredNotifications();
      expect(items.length, equals(2));
      expect(items.map((e) => e.id), containsAll(['g-100_in', 'g-100_out']));
    });

    test('fires distinct borrow updates for Approved, Checked Out, and Returned',
        () async {
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
      });

      BorrowTransaction makeTx(String status) => BorrowTransaction(
            id: 'tx-55',
            userId: 'user-1',
            bookId: 'b-1',
            bookTitle: 'Flutter in Action',
            borrowerName: 'Student',
            borrowDate: DateTime.now().toIso8601String(),
            dueDate: DateTime.now().add(const Duration(days: 7)).toIso8601String(),
            pickupDeadline:
                DateTime.now().add(const Duration(days: 1)).toIso8601String(),
            status: status,
            penalty: '₱0.00',
          );

      // Seed as Pending
      await cacheService.seedBorrowStatus('tx-55', 'Pending');

      // Pending -> Approved
      await cacheService.checkBorrowChanges([makeTx('Approved')]);
      // Approved -> Checked Out
      await cacheService.checkBorrowChanges([makeTx('Checked Out')]);
      // Checked Out -> Returned
      await cacheService.checkBorrowChanges([makeTx('Returned')]);

      final items = await notifService.getStoredNotifications();
      expect(items.length, equals(3));
      expect(
        items.map((e) => e.id),
        containsAll(['tx-55_approved', 'tx-55_checked_out', 'tx-55_returned']),
      );
    });

    test('fires PC session updates for Active and Completed', () async {
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
      });

      PcSession makeSess(String status) => PcSession(
            id: 'pc-99',
            userId: 'user-1',
            computerId: 'c-1',
            computerName: 'PC-01',
            status: status,
            duration: '60 mins',
          );

      await cacheService.seedPcStatus('pc-99', 'Pending');
      await cacheService.checkPcChanges([makeSess('Active')]);
      await cacheService.checkPcChanges([makeSess('Completed')]);

      final items = await notifService.getStoredNotifications();
      expect(items.length, equals(2));
      expect(
        items.map((e) => e.id),
        containsAll(['pc-99_active', 'pc-99_completed']),
      );
    });

    test('FCM push cache sync prevents duplicate poll alerts for the same update',
        () async {
      SharedPreferences.setMockInitialValues({
        ...userProfilePrefs(),
      });

      // Simulate FCM push arriving before the 30s poll sees Approved
      await cacheService.recordBorrowStatusFromPush('tx-77', 'Approved');
      await cacheService.recordGateFromPush(
        logId: 'g-77',
        timeIn: DateTime.now().toIso8601String(),
        isTimeOut: false,
      );

      final tx = BorrowTransaction(
        id: 'tx-77',
        userId: 'user-1',
        bookId: 'b-1',
        bookTitle: 'Dart Guide',
        borrowerName: 'Student',
        borrowDate: DateTime.now().toIso8601String(),
        dueDate: DateTime.now().add(const Duration(days: 7)).toIso8601String(),
        pickupDeadline:
            DateTime.now().add(const Duration(days: 1)).toIso8601String(),
        status: 'Approved',
        penalty: '₱0.00',
      );

      // Subsequent 30s poll sees the same Approved & Check-In -> should not re-fire
      await cacheService.checkBorrowChanges([tx]);
      await cacheService.checkGateChanges([
        {
          'id': 'g-77',
          'lane': '1',
          'timeIn': DateTime.now().toIso8601String(),
          'timeOut': null,
        }
      ]);

      expect(await notifService.getStoredNotifications(), isEmpty);
    });

    testWidgets('showForegroundBanner renders in-app pop-up banner and dismisses',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      );
      await tester.pumpAndSettle();

      notifService.showForegroundBanner(
        title: '📚 Borrow Request Update',
        body: 'Your request for "Clean Code" has been approved!',
        payload: 'status_borrow',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('📚 Borrow Request Update'), findsOneWidget);
      expect(
        find.text('Your request for "Clean Code" has been approved!'),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(find.text('📚 Borrow Request Update'), findsNothing);
    });
  });
}
