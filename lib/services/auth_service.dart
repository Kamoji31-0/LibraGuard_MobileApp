import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'background_task.dart';
import 'notification_cache_service.dart';
import 'notification_service.dart';
import 'secure_storage_service.dart';

class AuthService {
  static const String baseUrl = 'https://libraguard-system.onrender.com/api';

  static String cleanErrorMessage(dynamic e, [String defaultMsg = 'Unable to connect to the server. Please try again.']) {
    final str = e.toString();
    if (str.contains('FormatException') ||
        str.contains('Unexpected token') ||
        str.contains('DOCTYPE') ||
        str.contains('SyntaxError')) {
      return 'The server is temporarily unavailable. Please try again shortly.';
    }
    if (str.contains('SocketException') ||
        str.contains('Failed host lookup') ||
        str.contains('ClientException') ||
        str.contains('Connection refused') ||
        str.contains('Network is unreachable')) {
      return 'Unable to reach the server. Please check your internet connection.';
    }
    if (str.contains('TimeoutException')) {
      return 'The connection timed out. Please try again.';
    }
    return defaultMsg;
  }


  final SecureStorageService _secureStorage = SecureStorageService();

  Future<void> saveToken(String token) async {
    print('DEBUG: Attempting to save token: ${token.substring(0, 10)}...');
    await _secureStorage.saveToken(token);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', token);
    print('DEBUG: Token saved successfully to both storage layers');
  }

  Future<String?> getToken() async {
    try {
      String? token = await _secureStorage.getToken();
      if (token != null && token.isNotEmpty) {
        print('DEBUG: Token found in SecureStorage');
        return token;
      }
    } catch (e) {
      print('DEBUG: SecureStorage error: $e');
    }

    final prefs = await SharedPreferences.getInstance();
    String? token = prefs.getString('jwt_token');
    if (token != null && token.isNotEmpty) {
      print('DEBUG: Token found in SharedPreferences');

      await _secureStorage.saveToken(token);
    } else {
      print('DEBUG: No token found in SharedPreferences either');
    }
    return token;
  }

  Future<void> saveFcmTokenLocally(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('fcm_device_token', token);
  }

  Future<String?> getFcmTokenLocally() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('fcm_device_token');
  }

  Future<void> syncFcmTokenWithServer(String token) async {
    final jwt = await getToken();
    if (jwt == null || jwt.isEmpty) return;

    final body = jsonEncode({
      'fcmToken': token,
      'fcm_token': token,
      'deviceToken': token,
    });

    final endpoints = [
      '$baseUrl/users/profile',
      '$baseUrl/users/fcm-token',
    ];

    for (final url in endpoints) {
      final uri = Uri.parse(url);
      final headers = {
        'Authorization': 'Bearer $jwt',
        'Content-Type': 'application/json',
      };

      try {
        final putRes = await http.put(uri, headers: headers, body: body);
        if (putRes.statusCode == 200 || putRes.statusCode == 204) {
          print('DEBUG: Sync FCM token success with PUT $url');
          return;
        }

        final patchRes = await http.patch(uri, headers: headers, body: body);
        if (patchRes.statusCode == 200 || patchRes.statusCode == 204) {
          print('DEBUG: Sync FCM token success with PATCH $url');
          return;
        }

        if (url.endsWith('/fcm-token')) {
          final postRes = await http.post(uri, headers: headers, body: body);
          if (postRes.statusCode == 200 ||
              postRes.statusCode == 201 ||
              postRes.statusCode == 204) {
            print('DEBUG: Sync FCM token success with POST $url');
            return;
          }
        }
      } catch (e) {
        print('DEBUG: Failed to sync FCM token with $url: $e');
      }
    }
  }

  Future<void> logout() async {
    try { await cancelBackgroundPollTasks(); } catch (_) {}
    try { await NotificationService.instance.cancelAll(); } catch (_) {}
    try { await NotificationCacheService().clearAll(); } catch (_) {}

    try { await _secureStorage.deleteToken(); } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('jwt_token');
      await prefs.remove('first_name');
      await prefs.remove('user_profile');
      await prefs.remove('fcm_device_token');
      await prefs.remove('2fa_enabled');
      await prefs.remove('cached_2fa_setup');
      await prefs.remove('cached_gate_logs');
      await prefs.remove('cached_pc_sessions');
      await prefs.remove('cached_pc_list');
      await prefs.remove('cached_transactions_list');
      await prefs.remove('pending_dept');
      await prefs.remove('pending_year');
    } catch (_) {}
  }

  bool _isValidJwt(String? token) {
    if (token == null || token.trim().isEmpty) return false;
    final parts = token.trim().split('.');
    return parts.length == 3 && parts.every((p) => p.isNotEmpty);
  }

  Future<void> saveFirstName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('first_name', name);
  }

  Future<String?> getFirstName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('first_name');
  }

  Future<void> saveProfile(Map<String, dynamic> user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_profile', jsonEncode(user));
  }

  Future<Map<String, dynamic>?> getCachedProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('user_profile');
    if (data != null) {
      return jsonDecode(data);
    }
    return null;
  }

  Future<void> saveThemePreference(String email, String mode) async {
    final prefs = await SharedPreferences.getInstance();
    final normalizedEmail = email.trim().toLowerCase();
    await prefs.setString('themeMode_$normalizedEmail', mode);

    await prefs.setBool('isDarkTheme_$normalizedEmail', mode == 'dark');

    await prefs.setString('app_theme_mode', mode);
  }

  Future<String> getThemePreference(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final normalizedEmail = email.trim().toLowerCase();

    final mode = prefs.getString('themeMode_$normalizedEmail');
    if (mode != null) return mode;

    final isDark = prefs.getBool('isDarkTheme_$normalizedEmail');
    if (isDark != null) {
      return isDark ? 'dark' : 'light';
    }

    return prefs.getString('app_theme_mode') ?? 'system';
  }

  Future<void> _clearStaleSessionCachesForLogin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_2fa_setup');
      await prefs.remove('cached_gate_logs');
      await prefs.remove('cached_pc_sessions');
      await prefs.remove('cached_transactions_list');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> login(String email, String password) async {
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final response = await http.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': email.trim(),
          'password': password,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 202) {
        await _clearStaleSessionCachesForLogin();

        final String msg = data['message']?.toString().toLowerCase() ?? '';
        final bool msgMentions2FA = msg.contains('2fa') ||
            msg.contains('mfa') ||
            msg.contains('verification') ||
            msg.contains('two-factor') ||
            msg.contains('two factor') ||
            msg.contains('challenge');

        final bool serverRequires2FA = data['require2fa'] == true ||
            data['requires2FA'] == true ||
            data['twoFactorRequired'] == true ||
            data['mfa_required'] == true ||
            data['status'] == '2fa_required' ||
            msgMentions2FA ||
            (data['user'] != null && data['user']['is2faEnabled'] == true);

        if (serverRequires2FA) {
          await set2FAEnabled(true);
          return {
            'success': true,
            'require2fa': true,
            'tempToken': data['tempToken'],
            'data': data
          };
        }

        final user = data['user'] ?? data['data'] ?? data;
        final bool profile2FA = user is Map &&
            (user['twoFactorEnabled'] == true ||
                user['is2faEnabled'] == true ||
                user['isTwoFactorEnabled'] == true);
        await set2FAEnabled(profile2FA);

        final String userEmail = (user is Map
                ? (user['email'] ?? user['emailAddress'] ?? normalizedEmail)
                : normalizedEmail)
            .toString()
            .trim()
            .toLowerCase();
        final String userRole =
            (user is Map ? (user['role'] ?? '') : '').toString().trim();

        final String? token = data['token'] ??
            data['accessToken'] ??
            data['data']?['token'] ??
            data['user']?['token'];

        if (token != null) {
          final trimmed = token.trim();
          if (_isValidJwt(trimmed)) {
            await saveToken(trimmed);
            await _applyPendingRegistrationFields(
              trimmed,
              email: userEmail,
              role: userRole,
            );
          }
        }

        if (user is Map<String, dynamic>) {
          await saveProfile(user);
        } else if (user is Map) {
          await saveProfile(Map<String, dynamic>.from(user));
        }

        final fullName =
            (user['name'] ?? user['fullName'] ?? '').toString().trim();
        if (fullName.isNotEmpty) {
          final firstName = fullName.split(' ').first;
          await saveFirstName(firstName);
        }
        return {'success': true, 'data': data};
      } else {
        final String errCode = data['error']?.toString().toUpperCase() ?? '';
        final String msg = data['message']?.toString().toLowerCase() ?? '';

        final bool isUnverified = errCode == 'UNVERIFIED_ACCOUNT' ||
            msg.contains('not verified') ||
            msg.contains('verify your email') ||
            msg.contains('verification link');

        if (isUnverified) {
          return {
            'success': false,
            'isUnverified': true,
            'message': data['message'] ??
                'Account not verified. Please check your email for the verification link.',
          };
        }

        final bool is2FARelated = msg.contains('2fa') ||
            msg.contains('mfa') ||
            msg.contains('two-factor') ||
            msg.contains('two factor') ||
            msg.contains('authenticator') ||
            (msg.contains('verification') &&
                (msg.contains('code') ||
                    msg.contains('otp') ||
                    msg.contains('challenge')));

        if ((response.statusCode == 401 ||
                response.statusCode == 403 ||
                response.statusCode == 422) &&
            is2FARelated) {
          await set2FAEnabled(true);
          return {'success': true, 'require2fa': true, 'data': data};
        }

        return {
          'success': false,
          'message': data['message'] ?? 'Login failed',
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  static String _pendingFieldsKey(String email) =>
      'pending_reg_fields_${email.trim().toLowerCase()}';

  /// Returns missing profile credential labels tailored to the user's role.
  static List<String> getMissingProfileFields(Map<String, dynamic> profile) {
    final role = (profile['role'] ?? 'Student').toString().trim().toLowerCase();
    final name =
        (profile['name'] ?? profile['fullName'] ?? '').toString().trim();
    final idNumber = (profile['idNumber'] ?? '').toString().trim();
    final contact =
        (profile['contact'] ?? profile['contactNumber'] ?? profile['phone'] ?? '')
            .toString()
            .trim();
    final age = (profile['age'] ?? '').toString().trim();
    final dept =
        (profile['dept'] ?? profile['department'] ?? '').toString().trim();
    final year =
        (profile['year'] ?? profile['yearLevel'] ?? '').toString().trim();

    final missing = <String>[];
    if (name.isEmpty) missing.add('Full Name');

    if (role == 'visitor') {
      if (contact.isEmpty) missing.add('Contact Number');
      if (age.isEmpty || age == '0') missing.add('Age');
      return missing;
    }

    final bool isStaffOrFaculty =
        role.contains('faculty') ||
            role.contains('instructor') ||
            role.contains('admin');

    if (idNumber.isEmpty) {
      missing.add(isStaffOrFaculty ? 'Employee ID' : 'ID Number');
    }
    if (contact.isEmpty) missing.add('Contact Number');
    if (!isStaffOrFaculty && (age.isEmpty || age == '0')) missing.add('Age');
    if (dept.isEmpty || dept == 'N/A') missing.add('Department');

    if (!isStaffOrFaculty && (year.isEmpty || year == 'N/A')) {
      missing.add('Year Level');
    }
    return missing;
  }

  Future<void> _savePendingRegistrationFields({
    required String email,
    required String role,
    String? dept,
    String? year,
    String? contact,
    String? employmentType,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    if (normalizedEmail.isEmpty) return;

    final map = <String, String>{'role': role};
    if (dept != null && dept.trim().isNotEmpty) map['dept'] = dept.trim();
    if (role.toLowerCase() == 'student' &&
        year != null &&
        year.trim().isNotEmpty) {
      map['year'] = year.trim();
    }
    if (contact != null && contact.trim().isNotEmpty) {
      map['contact'] = contact.trim();
    }
    if (employmentType != null && employmentType.trim().isNotEmpty) {
      map['employmentType'] = employmentType.trim();
    }

    if (map.length <= 1) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingFieldsKey(normalizedEmail), jsonEncode(map));
  }

  Future<void> _applyPendingRegistrationFields(
    String token, {
    required String email,
    String? role,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    // Always clear legacy unscoped keys so they never bleed across accounts.
    await prefs.remove('pending_dept');
    await prefs.remove('pending_year');

    final normalizedEmail = email.trim().toLowerCase();
    if (normalizedEmail.isEmpty) return;

    final raw = prefs.getString(_pendingFieldsKey(normalizedEmail));
    if (raw == null || raw.isEmpty) return;

    Map<String, dynamic> pending;
    try {
      pending = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      await prefs.remove(_pendingFieldsKey(normalizedEmail));
      return;
    }

    final pendingRole = (pending['role'] ?? '').toString().trim().toLowerCase();
    final actualRole = (role ?? '').trim().toLowerCase();
    if (pendingRole.isNotEmpty &&
        actualRole.isNotEmpty &&
        pendingRole != actualRole) {
      await prefs.remove(_pendingFieldsKey(normalizedEmail));
      return;
    }

    final body = <String, dynamic>{};
    final dept = pending['dept']?.toString().trim();
    final year = pending['year']?.toString().trim();
    final contact = pending['contact']?.toString().trim();
    final employmentType = pending['employmentType']?.toString().trim();

    if (dept != null && dept.isNotEmpty) {
      body['dept'] = dept;
      body['department'] = dept;
    }
    final isStudent =
        (actualRole.isNotEmpty ? actualRole : pendingRole) == 'student';
    if (isStudent && year != null && year.isNotEmpty) {
      body['year'] = year;
      body['yearLevel'] = year;
    }
    if (contact != null && contact.isNotEmpty) {
      body['contact'] = contact;
    }
    if (employmentType != null && employmentType.isNotEmpty) {
      body['employmentType'] = employmentType;
    }

    if (body.isNotEmpty) {
      try {
        for (final method in ['PATCH', 'PUT']) {
          final uri = Uri.parse('$baseUrl/users/profile');
          final res = method == 'PATCH'
              ? await http.patch(uri,
                  headers: {
                    'Authorization': 'Bearer $token',
                    'Content-Type': 'application/json',
                  },
                  body: jsonEncode(body))
              : await http.put(uri,
                  headers: {
                    'Authorization': 'Bearer $token',
                    'Content-Type': 'application/json',
                  },
                  body: jsonEncode(body));
          if (res.statusCode == 200) break;
        }
      } catch (_) {}
    }

    await prefs.remove(_pendingFieldsKey(normalizedEmail));
  }

  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    String? password,
    required String idNumber,
    String? age,
    String? department,
    String? yearLevel,
    String? contact,
    String? employmentType,
    String? accessCode,
    String role = 'Student',
  }) async {
    try {
      final String normalizedRole = switch (role.trim().toUpperCase()) {
        'STUDENT' => 'Student',
        'VISITOR' => 'Visitor',
        'FACULTY' => 'Faculty',
        'ADMIN' => 'Admin',
        _ => role.trim(),
      };
      final String trimmedEmail = email.trim();
      final String trimmedId = idNumber.trim();
      final String trimmedAge = age?.trim() ?? '';
      final String trimmedDept = department?.trim() ?? '';
      final String trimmedYear = yearLevel?.trim() ?? '';
      final String trimmedContact = contact?.trim() ?? '';
      final String trimmedEmploymentType = employmentType?.trim() ?? '';
      final String trimmedAccessCode = accessCode?.trim() ?? '';

      final Map<String, dynamic> payload = {
        'name': name.trim(),
        'email': trimmedEmail,
        if (password != null && password.isNotEmpty) 'password': password,
        'idNumber': trimmedId,
        'role': normalizedRole,
        if (trimmedAge.isNotEmpty)
          'age': int.tryParse(trimmedAge) ?? trimmedAge,
        if (trimmedDept.isNotEmpty) ...{
          'dept': trimmedDept,
          'department': trimmedDept,
        },
        if (trimmedYear.isNotEmpty) ...{
          'year': trimmedYear,
          'yearLevel': trimmedYear,
        },
        if (trimmedContact.isNotEmpty) ...{
          'contact': trimmedContact,
          'contactNumber': trimmedContact,
        },
        if (trimmedEmploymentType.isNotEmpty)
          'employmentType': trimmedEmploymentType,
        if (trimmedAccessCode.isNotEmpty) 'accessCode': trimmedAccessCode,
      };

      final response = await http.post(
        Uri.parse('$baseUrl/auth/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
      print(
          'DEBUG AUTH: register body sent → role=$normalizedRole, dept=$trimmedDept, year=$trimmedYear, employmentType=$trimmedEmploymentType, age=$trimmedAge, status=${response.statusCode}');
      print('DEBUG AUTH: register response → ${response.body}');

      dynamic data;
      try {
        data = jsonDecode(response.body);
      } catch (_) {
        data = null;
      }

      if (response.statusCode == 200 || response.statusCode == 201) {
        await _savePendingRegistrationFields(
          email: trimmedEmail,
          role: normalizedRole,
          dept: trimmedDept,
          year: trimmedYear,
          contact: trimmedContact,
          employmentType: trimmedEmploymentType,
        );

        final token = data is Map
            ? (data['token'] ?? data['data']?['token'] ?? data['user']?['token'])
            : null;
        if (token != null) {
          final trimmed = token.toString().trim();
          if (_isValidJwt(trimmed)) {
            await _applyPendingRegistrationFields(
              trimmed,
              email: trimmedEmail,
              role: normalizedRole,
            );
          }
        }

        // Surface emailWarning and server message so the UI can show appropriate messaging
        final bool emailWarning =
            data is Map && (data['emailWarning'] == true);
        final String? serverMessage =
            data is Map ? data['message']?.toString() : null;
        return {
          'success': true,
          'data': data ?? {},
          if (serverMessage != null && serverMessage.isNotEmpty)
            'message': serverMessage,
          if (emailWarning) 'emailWarning': true,
        };
      } else {
        String message = 'Registration failed';
        if (data is Map) {
          message = data['message']?.toString() ??
              data['error']?.toString() ??
              'Registration failed';
        } else if (response.statusCode == 400) {
          message = 'Invalid registration details. Please verify your information.';
        } else if (response.statusCode == 409) {
          message = 'An account with this email or ID number already exists.';
        } else if (response.statusCode >= 500) {
          message = 'Server is currently unavailable. Please try again shortly.';
        }
        return {
          'success': false,
          'message': message,
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<Map<String, dynamic>> forgotPassword(String email) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/forgot-password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email}),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode == 200) {
        return {
          'success': true,
          'message': data['message'] ?? 'Password reset link sent to $email'
        };
      } else {
        return {
          'success': false,
          'message': data['message'] ?? 'Failed to send reset link'
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<Map<String, dynamic>> resetPassword(
      {required String resetToken, required String newPassword}) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/reset-password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'token': resetToken,
          'newPassword': newPassword,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode == 200) {
        return {
          'success': true,
          'message': data['message'] ?? 'Password reset successfully!'
        };
      } else {
        return {
          'success': false,
          'message': data['message'] ?? 'Failed to reset password'
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<Map<String, dynamic>> getProfile() async {
    final token = await getToken();

    if (token == null) {
      final cached = await getCachedProfile();
      if (cached != null) return {'success': true, 'data': cached};
      return {'success': false, 'message': 'Not authenticated'};
    }

    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/me'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final user = data['user'] ?? data['data'] ?? data;
        await saveProfile(user);
        return {'success': true, 'data': user};
      } else {
        final cached = await getCachedProfile();
        if (cached != null) return {'success': true, 'data': cached};
        return {'success': false, 'message': 'Failed to fetch profile'};
      }
    } catch (e) {
      final cached = await getCachedProfile();
      if (cached != null) return {'success': true, 'data': cached};
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<Map<String, dynamic>> updateSecurity(
      String currentPassword, String newPassword) async {
    try {
      final token = await getToken();
      if (token == null) {
        return {
          'success': false,
          'isAuthError': true,
          'message': 'Session expired. Please log in again.',
        };
      }

      final response = await http.put(
        Uri.parse('$baseUrl/users/security'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode == 200) {
        return {
          'success': true,
          'message': data['message'] ?? 'Password updated successfully'
        };
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'isAuthError': true,
          'message': 'Session expired. Please log in again.',
        };
      } else {
        return {
          'success': false,
          'message': data['message'] ?? 'Update failed'
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<List<dynamic>> getTransactions() async {
    final token = await getToken();
    if (token == null) return [];

    try {
      final response = await http.get(
        Uri.parse('$baseUrl/transactions'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  Future<List<dynamic>> getComputerSessions() async {
    final token = await getToken();
    if (token == null) return [];

    try {
      final response = await http.get(
        Uri.parse('$baseUrl/computers/sessions'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  static const String _gateLogsCacheKey = 'cached_gate_logs';

  Future<void> _saveGateLogsToCache(List<dynamic> logs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_gateLogsCacheKey, jsonEncode(logs));
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getCachedGateLogs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString(_gateLogsCacheKey);
      if (data != null) {
        final List<dynamic> list = jsonDecode(data);
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<Map<String, dynamic>>> getGateLogs() async {
    final token = await getToken();
    if (token == null) return [];

    try {
      final profileRes = await getProfile();
      final String currentUserId = profileRes['data']?['id']?.toString() ??
          profileRes['data']?['_id']?.toString() ??
          profileRes['data']?['studentId']?.toString() ??
          '';

      final response = await http.get(
        Uri.parse('$baseUrl/rfid/my-logs'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> list =
            body is List ? body : (body['data'] ?? body['logs'] ?? []);

        final filteredList = currentUserId.isNotEmpty
            ? list.where((log) {
                final logMap = log is Map ? log : {};
                final logUid = (logMap['userId'] ??
                        logMap['studentId'] ??
                        logMap['user']?['id'] ??
                        logMap['user']?['_id'])
                    ?.toString();
                return logUid == currentUserId;
              }).toList()
            : [];

        final results = filteredList.map((log) {
          final logMap = Map<String, dynamic>.from(log as Map);
          final timeIn = logMap['timeIn']?.toString() ?? '';
          final timeOut = logMap['timeOut']?.toString() ?? 'Active';
          final lane = logMap['lane']?.toString() ?? 'N/A';
          final date = logMap['date']?.toString() ?? '';

          return <String, dynamic>{
            ...logMap,
            'action': 'Gate entry/exit (Lane $lane)',
            'createdAt': date.isNotEmpty ? date : timeIn,
            'status': timeOut == 'null' ||
                    timeOut.isEmpty ||
                    logMap['timeOut'] == null
                ? 'Active'
                : 'Completed',
          };
        }).toList();

        _saveGateLogsToCache(results);

        return results;
      }

      return await getCachedGateLogs();
    } catch (e) {
      return await getCachedGateLogs();
    }
  }

  Future<Map<String, dynamic>> getLibraryOccupancy() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/rfid/occupancy'),
        headers: {
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return {
          'count': data['count'] ?? 0,
          'maxCapacity': data['maxCapacity'] ?? 70,
        };
      }
    } catch (_) {}

    return {'count': 0, 'maxCapacity': 70};
  }

  Future<Map<String, dynamic>> updateProfile({
    required String name,
    required String idNumber,
    required String contact,
    required String gender,
    String? age,
    String? dept,
    String? year,
    String? imageBase64,
  }) async {
    final token = await getToken();
    if (token == null) return {'success': false, 'message': 'No token found'};

    try {
      final body = {
        'name': name,
        'idNumber': idNumber,
        'contact': contact,
        'gender': gender,
      };
      if (age != null && age.isNotEmpty) body['age'] = age;
      if (dept != null) body['dept'] = dept;
      if (year != null) body['year'] = year;
      if (imageBase64 != null) {
        body['image'] = imageBase64;
      }

      print('DEBUG: Profile Update Token: Bearer ${token.substring(0, 15)}...');
      final response = await http.put(
        Uri.parse('$baseUrl/users/profile'),
        headers: {
          'Authorization': 'Bearer ${token.trim()}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final user = (data is Map && data['user'] != null)
            ? data['user']
            : (data is Map && data['data'] != null)
                ? data['data']
                : data;
        await saveProfile(user);
        return {'success': true, 'data': user};
      } else {
        final data = jsonDecode(response.body);
        return {
          'success': false,
          'message': data['message'] ?? 'Failed to update profile'
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  static const String _2faEnabledKey = '2fa_enabled';

  Future<bool> is2FAEnabled() async {
    final prefs = await SharedPreferences.getInstance();

    final localFlag = prefs.getBool(_2faEnabledKey);
    if (localFlag != null) {
      return localFlag;
    }

    final profile = await getCachedProfile();
    if (profile != null) {
      final enabled = profile['twoFactorEnabled'] == true ||
          profile['is2faEnabled'] == true ||
          profile['isTwoFactorEnabled'] == true;

      await set2FAEnabled(enabled);
      return enabled;
    }

    return false;
  }

  Future<void> set2FAEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_2faEnabledKey, enabled);
  }

  Future<Map<String, dynamic>> get2FASetup() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('cached_2fa_setup');
    if (cached != null) {
      return jsonDecode(cached);
    }

    final token = await getToken();
    if (token == null)
      return {'success': false, 'message': 'Not authenticated'};

    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/2fa/setup'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final setup = {
          'qrCodeUrl': data['qrCodeUrl'] ?? data['qr_code_url'],
          'manualKey': data['manualKey'] ?? data['manual_key'],
          'secret': data['secret'],
          'otpauthUri': data['otpauthUri'] ?? data['otpauth_url'],
        };
        await prefs.setString('cached_2fa_setup', jsonEncode(setup));
        return setup;
      }
      return {'success': false, 'message': 'Failed to fetch 2FA setup'};
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<void> clear2FACache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cached_2fa_setup');
  }

  Future<Map<String, dynamic>> enable2FA(String code, String secret) async {
    final token = await getToken();
    if (token == null)
      return {'success': false, 'message': 'Not authenticated'};

    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/2fa/enable'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'secret': secret,
          'code': code,
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 || response.statusCode == 201) {
        await set2FAEnabled(true);

        await getProfile();
        return {
          'success': true,
          'message': data['message'] ??
              'Two-Factor Authentication enabled successfully!'
        };
      }
      return {
        'success': false,
        'message':
            data['message'] ?? 'Invalid verification code. Please try again.'
      };
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<Map<String, dynamic>> disable2FA(String password, String code) async {
    final token = await getToken();
    if (token == null)
      return {'success': false, 'message': 'Not authenticated'};

    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/2fa/disable'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'password': password,
          'code': code,
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200) {
        await set2FAEnabled(false);

        await getProfile();
        return {
          'success': true,
          'message': data['message'] ?? 'Two-Factor Authentication disabled.'
        };
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Invalid password or verification code.'
      };
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }

  Future<int> getNotificationCount() async {
    final enabled = await is2FAEnabled();
    return enabled ? 0 : 1;
  }

  Future<Map<String, dynamic>> verify2FALogin(
      String code, String? tempToken) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/2fa/verify'),
        headers: {
          'Content-Type': 'application/json',
          if (tempToken != null) 'Authorization': 'Bearer $tempToken',
        },
        body: jsonEncode({
          'code': code,
          if (tempToken != null) 'tempToken': tempToken,
        }),
      );

      final data = jsonDecode(response.body);

      print('DEBUG: 2FA Status: ${response.statusCode}');
      print('DEBUG: 2FA Response Body: ${response.body}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        String? token = data['token'] ??
            data['accessToken'] ??
            data['jwt'] ??
            data['authToken'] ??
            data['access_token'] ??
            data['data']?['token'] ??
            data['user']?['token'];

        if (token == null) {
          print('DEBUG: Greedy scanning for JWT...');
          data.forEach((key, value) {
            if (value is String &&
                value.trim().startsWith('ey') &&
                value.trim().split('.').length == 3) {
              token = value.trim();
              print('DEBUG: Greedily found token in key: $key');
            }
          });

          if (token == null && data['data'] is Map) {
            (data['data'] as Map).forEach((key, value) {
              if (value is String &&
                  value.trim().startsWith('ey') &&
                  value.trim().split('.').length == 3) {
                token = value.trim();
                print('DEBUG: Greedily found token in data.$key');
              }
            });
          }
        }

        if (token != null) {
          await saveToken(token!);
        } else if (tempToken != null) {
          print(
              'DEBUG: No new token in 2FA response. Saving tempToken as session token.');
          await saveToken(tempToken);
        } else {
          print('DEBUG: WARNING - No token found anywhere. Update will fail.');
        }
        final user = data['user'] ?? data['data'] ?? data;
        await saveProfile(user);
        return {'success': true, 'data': data};
      } else {
        return {
          'success': false,
          'message': data['message'] ?? 'Verification failed',
        };
      }
    } catch (e) {
      return {'success': false, 'message': cleanErrorMessage(e)};
    }
  }
}
