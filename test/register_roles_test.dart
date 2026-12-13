import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libraguard/register_screen.dart';
import 'package:libraguard/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RegisterScreen 4-Role UI & Switching', () {
    Widget createRegisterApp() {
      return const MaterialApp(
        home: RegisterScreen(),
      );
    }

    testWidgets('displays all 4 role tabs and switches without state conflicts',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(createRegisterApp());
      await tester.pumpAndSettle();

      // All 4 tabs visible
      expect(find.text('STUDENT'), findsOneWidget);
      expect(find.text('VISITOR'), findsOneWidget);
      expect(find.text('FACULTY'), findsOneWidget);
      expect(find.text('ADMIN'), findsOneWidget);

      // Default is STUDENT
      expect(find.text('Student ID Number'), findsOneWidget);
      expect(find.text('Year Level'), findsOneWidget);
      expect(find.text('Course / Department'), findsOneWidget);
      expect(find.text('Age'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Confirm Password'), findsOneWidget);

      // Switch to VISITOR
      await tester.tap(find.text('VISITOR'));
      await tester.pumpAndSettle();
      expect(find.text('Student ID Number'), findsNothing);
      expect(find.text('Employee ID Number'), findsNothing);
      expect(find.text('Age'), findsOneWidget);
      expect(
        find.textContaining(
          'Visitor accounts have limited access.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('Password'), findsOneWidget);

      // Switch to FACULTY
      await tester.tap(find.text('FACULTY'));
      await tester.pumpAndSettle();
      expect(find.text('Employee ID Number'), findsOneWidget);
      expect(find.text('Contact Number'), findsOneWidget);
      expect(find.text('Department'), findsOneWidget);
      expect(find.text('Employment Type'), findsOneWidget);
      expect(find.text('Select employment type'), findsOneWidget);
      expect(find.text('Age'), findsNothing);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Confirm Password'), findsOneWidget);

      // Open Faculty Employment Type dropdown and verify options
      final empDropdown =
          find.byKey(const ValueKey('employment_type_faculty'));
      await tester.ensureVisible(empDropdown);
      await tester.pumpAndSettle();
      await tester.tap(empDropdown);
      await tester.pumpAndSettle();
      expect(find.text('Full time').last, findsOneWidget);
      expect(find.text('Part time').last, findsOneWidget);
      await tester.tap(find.text('Full time').last);
      await tester.pumpAndSettle();

      // Switch to ADMIN (should clear Faculty dropdown selection and hide Password)
      await tester.ensureVisible(find.text('ADMIN'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ADMIN'));
      await tester.pumpAndSettle();
      expect(find.text('Employee ID Number'), findsOneWidget);
      expect(find.text('Contact Number'), findsOneWidget);
      expect(find.text('Department'), findsOneWidget);
      expect(find.text('Employment Type:'), findsOneWidget);
      expect(find.text('Full time'), findsOneWidget);
      expect(find.text('(fixed)'), findsOneWidget);
      expect(find.text('Age'), findsNothing);
      expect(find.text('Password'), findsNothing);
      expect(find.text('Confirm Password'), findsNothing);
      expect(
        find.textContaining(
          'Your account will be reviewed.',
          findRichText: true,
        ),
        findsOneWidget,
      );

      // Open Admin Department dropdown and verify all 9 admin offices
      final adminDeptDropdown =
          find.byKey(const ValueKey('dept_dropdown_ADMIN'));
      await tester.ensureVisible(adminDeptDropdown);
      await tester.pumpAndSettle();
      await tester.tap(adminDeptDropdown);
      await tester.pumpAndSettle();
      for (final dept in [
        'Guidance',
        'HR',
        'Registrar',
        'OSA',
        'NSTP',
        'MIS',
        'QA',
        'OUR',
        'Cashier',
      ]) {
        expect(find.text(dept).last, findsOneWidget);
      }
      await tester.tap(find.text('MIS').last);
      await tester.pumpAndSettle();

      // Switch back to STUDENT after Admin selection -> no dropdown value mismatch!
      await tester.ensureVisible(find.text('STUDENT'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('STUDENT'));
      await tester.pumpAndSettle();
      expect(find.text('Student ID Number'), findsOneWidget);
      expect(find.text('Select your course...'), findsOneWidget);
    });
  });

  group('Role-Aware Missing Credentials & Account Isolation', () {
    test('getMissingProfileFields checks only role-relevant credentials', () {
      // Visitor only needs name, contact, age (not ID/Dept/Year)
      expect(
        AuthService.getMissingProfileFields({
          'role': 'Visitor',
          'name': 'Juan Dela Cruz',
          'contact': '09171234567',
          'age': '25',
        }),
        isEmpty,
      );

      // Faculty does not require Year Level or Age
      expect(
        AuthService.getMissingProfileFields({
          'role': 'Faculty',
          'name': 'Prof. Cruz',
          'idNumber': '2024-00001',
          'contact': '09171234567',
          'dept': 'BSIT - Bachelor of Science in Information Technology',
        }),
        isEmpty,
      );

      // Admin does not require Year Level or Age
      expect(
        AuthService.getMissingProfileFields({
          'role': 'Admin',
          'name': 'Admin Reyes',
          'idNumber': '2024-00002',
          'contact': '09171234568',
          'dept': 'MIS',
        }),
        isEmpty,
      );

      // Student requires Year Level as well
      expect(
        AuthService.getMissingProfileFields({
          'role': 'Student',
          'name': 'Maria Clara',
          'idNumber': '2023-00216',
          'contact': '09171234569',
          'age': '20',
          'dept': 'BSIT',
        }),
        equals(['Year Level']),
      );
    });

    test('logout clears session state and legacy pending keys', () async {
      SharedPreferences.setMockInitialValues({
        'jwt_token': 'header.payload.sig',
        'first_name': 'Maria',
        'user_profile': '{"email":"maria@edu","role":"Student"}',
        '2fa_enabled': true,
        'pending_dept': 'BSIT',
        'pending_year': '2nd Year',
        'local_year_maria@edu': '2nd Year',
      });

      await AuthService().logout();
      final prefs = await SharedPreferences.getInstance();

      expect(prefs.getString('jwt_token'), isNull);
      expect(prefs.getString('user_profile'), isNull);
      expect(prefs.getBool('2fa_enabled'), isNull);
      expect(prefs.getString('pending_dept'), isNull);
      expect(prefs.getString('pending_year'), isNull);
      // Email-scoped preference stays isolated to that email
      expect(prefs.getString('local_year_maria@edu'), equals('2nd Year'));
    });
  });
}
