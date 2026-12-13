import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'login_screen.dart';
import 'services/auth_service.dart';
import 'terms_conditions_screen.dart';
import 'widgets/app_dialog.dart';
import 'widgets/glow_text_field.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _idController = TextEditingController();
  final _contactController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _ageController = TextEditingController();

  String? _selectedYearLevel;
  String? _selectedDepartment;
  String? _selectedEmploymentType;
  bool _showPasswordChecklist = false;
  bool _isLoading = false;
  bool _agreedToTerms = false;
  String _selectedRole = 'STUDENT';

  final AuthService _authService = AuthService();

  Color get _primaryColor => Theme.of(context).primaryColor;
  Color get _cardColor => Theme.of(context).cardColor;
  Color get _accentColor => Theme.of(context).colorScheme.secondary;
  Color get _textColor =>
      Theme.of(context).textTheme.bodyLarge?.color ?? const Color(0xFF1D2939);

  @override
  void initState() {
    super.initState();
    _passwordController.addListener(() {
      if (_showPasswordChecklist) setState(() {});
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idController.dispose();
    _contactController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _ageController.dispose();
    super.dispose();
  }

  Future<void> _openEmailApp([String? targetEmail]) async {
    final email = (targetEmail ?? _emailController.text).trim().toLowerCase();

    Uri webMailUri;
    if (email.endsWith('@yahoo.com')) {
      webMailUri = Uri.parse('https://mail.yahoo.com');
    } else if (email.endsWith('@outlook.com') || email.endsWith('@hotmail.com')) {
      webMailUri = Uri.parse('https://outlook.live.com');
    } else if (email.isNotEmpty) {
      webMailUri = Uri.parse(
          'https://mail.google.com/mail/u/?authuser=${Uri.encodeComponent(email)}');
    } else {
      webMailUri = Uri.parse('https://mail.google.com');
    }

    final Uri gmailUri = Uri.parse('googlegmail:///');
    final Uri mailtoUri =
        email.isNotEmpty ? Uri.parse('mailto:$email') : Uri.parse('mailto:');

    if (kIsWeb) {
      try {
        await launchUrl(webMailUri, mode: LaunchMode.platformDefault);
        return;
      } catch (_) {}
    }

    try {
      if (await canLaunchUrl(gmailUri)) {
        await launchUrl(gmailUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}

    try {
      if (await canLaunchUrl(mailtoUri)) {
        await launchUrl(mailtoUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}

    try {
      await launchUrl(webMailUri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  String get _apiRole => switch (_selectedRole) {
        'STUDENT' => 'Student',
        'VISITOR' => 'Visitor',
        'FACULTY' => 'Faculty',
        'ADMIN' => 'Admin',
        _ => 'Student',
      };

  bool get _isEmployeeRole =>
      _selectedRole == 'FACULTY' || _selectedRole == 'ADMIN';

  bool get _hasPasswordField => _selectedRole != 'ADMIN';

  void _register() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_agreedToTerms) {
      showAppNoticeDialog(
        context: context,
        title: 'Terms & Conditions',
        message: 'Please read and agree to the Terms & Conditions before registering your account.',
        buttonText: 'I Understand',
      );
      return;
    }
    setState(() => _isLoading = true);

    final result = await _authService.register(
      name: _nameController.text.trim(),
      email: _emailController.text.trim(),
      password: _hasPasswordField ? _passwordController.text : null,
      idNumber: _selectedRole == 'VISITOR' ? '' : _idController.text.trim(),
      age: _isEmployeeRole ? null : _ageController.text.trim(),
      department:
          _selectedRole == 'VISITOR' ? null : (_selectedDepartment ?? ''),
      yearLevel: _selectedRole == 'STUDENT' ? (_selectedYearLevel ?? '') : null,
      contact: _isEmployeeRole ? _contactController.text.trim() : null,
      employmentType: _selectedRole == 'FACULTY'
          ? _selectedEmploymentType
          : (_selectedRole == 'ADMIN' ? 'Full time' : null),
      role: _apiRole,
    );

    setState(() => _isLoading = false);
    if (!mounted) return;

    if (result['success']) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('has_seen_onboarding', true);
      } catch (_) {}
      if (!mounted) return;

      final registeredEmail = _emailController.text.trim();
      final bool emailWarning = result['emailWarning'] == true;
      final bool isAdminRole = _selectedRole == 'ADMIN';
      final String? serverMsg = result['message']?.toString().trim();

      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: _cardColor,
          elevation: 8,
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: emailWarning
                        ? Colors.orange.withValues(alpha: 0.12)
                        : _accentColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    emailWarning
                        ? Icons.warning_amber_rounded
                        : (isAdminRole
                            ? Icons.hourglass_top_rounded
                            : Icons.mark_email_read_outlined),
                    color: emailWarning ? Colors.orange : _accentColor,
                    size: 48,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  emailWarning
                      ? 'Account Created'
                      : (isAdminRole
                          ? 'Account Under Review'
                          : 'Check Your Email'),
                  style: TextStyle(
                    color: _textColor,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  emailWarning
                      ? 'Your account was created successfully, but the verification email could not be sent. Please contact the library administrator to activate your account.'
                      : isAdminRole
                          ? (serverMsg != null && serverMsg.isNotEmpty
                              ? serverMsg
                              : 'Your account will be reviewed. A password-set link will be emailed to you once approved.')
                          : 'A verification link has been sent to your email. Please verify your account before logging in.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _textColor.withValues(alpha: 0.8),
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                if (registeredEmail.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: _textColor.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      registeredEmail,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _textColor.withValues(alpha: 0.7),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
                if (!emailWarning) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.amber.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline,
                            size: 16,
                            color: Theme.of(context).brightness == Brightness.dark
                                ? Colors.amber.shade300
                                : Colors.amber.shade800),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Don\'t see the email? Please check your Spam or Junk folder.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).brightness == Brightness.dark
                                  ? Colors.amber.shade200
                                  : Colors.amber.shade900,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: Icon(
                      emailWarning
                          ? Icons.login_rounded
                          : Icons.mail_outline_rounded,
                      size: 20,
                    ),
                    label: Text(
                      emailWarning
                          ? 'BACK TO LOGIN'
                          : registeredEmail.toLowerCase().endsWith('@yahoo.com')
                              ? 'OPEN YAHOO MAIL'
                              : (registeredEmail.toLowerCase().endsWith('@outlook.com') ||
                                      registeredEmail.toLowerCase().endsWith('@hotmail.com'))
                                  ? 'OPEN OUTLOOK'
                                  : 'OPEN GMAIL',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                    onPressed: () async {
                      Navigator.of(context).pop();
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const LoginScreen()),
                      );
                      if (!emailWarning) await _openEmailApp(registeredEmail);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          emailWarning ? Colors.orange : _accentColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 2,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const LoginScreen()),
                      );
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: _textColor.withValues(alpha: 0.7),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text(
                      'BACK TO LOGIN',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      showAppNoticeDialog(
        context: context,
        title: 'Registration Error',
        message: result['message'] ?? 'Unable to complete registration. Please try again.',
        buttonText: 'Try Again',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _primaryColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 32.0, vertical: 40.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                    icon: const Icon(Icons.arrow_back,
                        color: Colors.white, size: 28),
                    onPressed: () => Navigator.pushReplacement(context,
                        MaterialPageRoute(builder: (_) => const LoginScreen())),
                  ),
                  const SizedBox(height: 16),
                  const Text('Create Account',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 32,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('Register to access the library system.',
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.8), fontSize: 16)),
                ],
              ),
            ),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(32.0),
                decoration: BoxDecoration(
                  color: _cardColor,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(40)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 10,
                      offset: const Offset(0, -5),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      key: ValueKey('register_role_$_selectedRole'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _buildRoleTab('STUDENT'),
                            const SizedBox(width: 6),
                            _buildRoleTab('VISITOR'),
                            const SizedBox(width: 6),
                            _buildRoleTab('FACULTY'),
                            const SizedBox(width: 6),
                            _buildRoleTab('ADMIN'),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Full Name
                        _buildLabel('Full Name'),
                        const SizedBox(height: 8),
                        GlowTextField(
                          hint: 'JUAN DELA CRUZ',
                          icon: Icons.person_outline,
                          controller: _nameController,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty)
                              return 'Please enter your full name';
                            if (v.trim().length < 2)
                              return 'Name must be at least 2 characters';
                            if (!RegExp(r"^[a-zA-ZñÑ\u00C0-\u017F\s.''-]+$")
                                .hasMatch(v.trim()))
                              return 'Name must contain letters only';
                            return null;
                          },
                        ),

                        // STUDENT-only
                        if (_selectedRole == 'STUDENT') ...[
                          const SizedBox(height: 24),
                          _buildLabel('Student ID Number'),
                          const SizedBox(height: 8),
                          GlowTextField(
                            key: const ValueKey('student_id_field'),
                            hint: '2023-00216',
                            icon: Icons.tag_outlined,
                            controller: _idController,
                            validator: (v) {
                              if (v == null || v.trim().isEmpty)
                                return 'Please enter your Student ID';
                              if (!RegExp(r'^\d{4}-\d{4,6}$').hasMatch(v.trim()))
                                return 'Format must be: 2023-00216';
                              return null;
                            },
                          ),
                          const SizedBox(height: 24),
                          _buildLabel('Year Level'),
                          const SizedBox(height: 8),
                          _buildYearLevelDropdown(),
                          const SizedBox(height: 24),
                          _buildLabel('Course / Department'),
                          const SizedBox(height: 8),
                          _buildDepartmentDropdown(),
                        ],

                        // FACULTY & ADMIN fields
                        if (_isEmployeeRole) ...[
                          const SizedBox(height: 24),
                          _buildLabel('Employee ID Number'),
                          const SizedBox(height: 8),
                          GlowTextField(
                            key: ValueKey('employee_id_$_selectedRole'),
                            hint: 'e.g. 2024-00001',
                            icon: Icons.tag_outlined,
                            controller: _idController,
                            validator: (v) {
                              if (v == null || v.trim().isEmpty)
                                return 'Please enter your Employee ID';
                              if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9\-]{2,24}$')
                                  .hasMatch(v.trim())) {
                                return 'Format must be e.g. 2024-00001';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 24),
                          _buildLabel('Contact Number'),
                          const SizedBox(height: 8),
                          GlowTextField(
                            key: ValueKey('contact_$_selectedRole'),
                            hint: '09XXXXXXXXX',
                            icon: Icons.tag_outlined,
                            controller: _contactController,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(11),
                            ],
                            validator: (v) {
                              if (v == null || v.trim().isEmpty)
                                return 'Please enter your contact number';
                              if (!RegExp(r'^09\d{9}$').hasMatch(v.trim()))
                                return 'Format must be: 09XXXXXXXXX (11 digits)';
                              return null;
                            },
                          ),
                          const SizedBox(height: 24),
                          _buildLabel('Department'),
                          const SizedBox(height: 8),
                          _buildDepartmentDropdown(),
                          const SizedBox(height: 24),
                          if (_selectedRole == 'FACULTY') ...[
                            _buildLabel('Employment Type'),
                            const SizedBox(height: 8),
                            _buildEmploymentTypeDropdown(),
                          ] else ...[
                            _buildFixedEmploymentTypeBox(),
                          ],
                        ],

                        // Age (Student & Visitor only)
                        if (!_isEmployeeRole) ...[
                          const SizedBox(height: 24),
                          _buildLabel('Age'),
                          const SizedBox(height: 8),
                          GlowTextField(
                            hint: 'e.g. 19',
                            icon: Icons.cake_outlined,
                            controller: _ageController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly
                            ],
                            validator: (v) {
                              if (v == null || v.trim().isEmpty)
                                return 'Please enter your age';
                              final age = int.tryParse(v.trim());
                              if (age == null || age < 10 || age > 120) {
                                return 'Please enter a valid age';
                              }
                              return null;
                            },
                          ),
                        ],

                        // Email
                        const SizedBox(height: 24),
                        _buildLabel('Email Address'),
                        const SizedBox(height: 8),
                        GlowTextField(
                          hint: 'scholar@libraguard.edu',
                          icon: Icons.email_outlined,
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty)
                              return 'Please enter your email';
                            if (!RegExp(
                                    r'^[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}$')
                                .hasMatch(v.trim()))
                              return 'Please enter a valid email address';
                            return null;
                          },
                        ),

                        // Password & Confirm Password (all roles except ADMIN)
                        if (_hasPasswordField) ...[
                          const SizedBox(height: 24),
                          _buildLabel('Password'),
                          const SizedBox(height: 8),
                          Focus(
                            onFocusChange: (hasFocus) =>
                                setState(() => _showPasswordChecklist = hasFocus),
                            child: GlowTextField(
                              hint: 'Create a strong password...',
                              icon: Icons.lock_outline,
                              isPassword: true,
                              controller: _passwordController,
                              validator: (v) {
                                if (v == null || v.isEmpty)
                                  return 'Please enter a password';
                                if (v.length < 8)
                                  return 'Password must be at least 8 characters';
                                if (!v.contains(RegExp(r'[A-Z]')))
                                  return 'Must contain at least one uppercase letter';
                                if (!v.contains(RegExp(r'[a-z]')))
                                  return 'Must contain at least one lowercase letter';
                                if (!v.contains(RegExp(r'[0-9]')))
                                  return 'Must contain at least one number';
                                return null;
                              },
                            ),
                          ),
                          if (_showPasswordChecklist) _buildPasswordChecklist(),

                          // Confirm Password
                          const SizedBox(height: 24),
                          _buildLabel('Confirm Password'),
                          const SizedBox(height: 8),
                          GlowTextField(
                            hint: 'Confirm your password...',
                            icon: Icons.lock_outline,
                            isPassword: true,
                            controller: _confirmController,
                            validator: (v) {
                              if (v == null || v.isEmpty)
                                return 'Please confirm your password';
                              if (v != _passwordController.text)
                                return 'Passwords do not match';
                              return null;
                            },
                          ),
                        ],

                        const SizedBox(height: 24),

                        // Visitor banner
                        if (_selectedRole == 'VISITOR') ...[
                          _buildInfoBanner(
                            icon: Icons.info_outline_rounded,
                            text:
                                'Visitor accounts have limited access. A librarian '
                                'may ask to verify your identity on first visit.',
                            color: const Color(0xFFFFF3CD),
                            textColor: const Color(0xFF856404),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Admin review banner
                        if (_selectedRole == 'ADMIN') ...[
                          _buildInfoBanner(
                            icon: Icons.mark_email_unread_outlined,
                            text:
                                'Your account will be reviewed. A password-set '
                                'link will be emailed to you once approved.',
                            color: const Color(0xFFFFF3CD),
                            textColor: const Color(0xFF856404),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Staff banner (all roles)
                        _buildInfoBanner(
                          icon: Icons.lock_outline_rounded,
                          boldPrefix: 'Library Staff? ',
                          text:
                              'Staff accounts are created by the administrator. '
                              'Check your email for an invite link.',
                          color: const Color(0xFFFDE8EA),
                          textColor: const Color(0xFF842029),
                        ),

                        const SizedBox(height: 20),

                        // Terms & Conditions Checkbox & Link
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 24,
                                height: 24,
                                child: Checkbox(
                                  value: _agreedToTerms,
                                  activeColor: _accentColor,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  onChanged: (val) =>
                                      setState(() => _agreedToTerms = val ?? false),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: GestureDetector(
                                  onTap: () async {
                                    final agreed = await Navigator.push<bool>(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => TermsConditionsScreen(
                                          showAcceptButton: true,
                                          onAccepted: () {
                                            setState(() => _agreedToTerms = true);
                                          },
                                        ),
                                      ),
                                    );
                                    if (agreed == true && mounted) {
                                      setState(() => _agreedToTerms = true);
                                    }
                                  },
                                  child: RichText(
                                    text: TextSpan(
                                      style: TextStyle(
                                        color: _textColor.withOpacity(0.8),
                                        fontSize: 13,
                                        height: 1.35,
                                      ),
                                      children: [
                                        const TextSpan(text: 'I agree to the '),
                                        TextSpan(
                                          text: 'Terms and Conditions',
                                          style: TextStyle(
                                            color: _accentColor,
                                            fontWeight: FontWeight.bold,
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                        const TextSpan(text: ' of LibraGuard.'),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 20),

                        // Register button
                        SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: ElevatedButton(
                            onPressed: _isLoading ? null : _register,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _accentColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16)),
                              elevation: 2,
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    height: 24,
                                    width: 24,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.person_add_outlined, size: 20),
                                      SizedBox(width: 8),
                                      Text('REGISTER',
                                          style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                              letterSpacing: 1.5)),
                                    ],
                                  ),
                          ),
                        ),

                        const SizedBox(height: 24),

                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('Already have an account? ',
                                style: TextStyle(
                                    color: _textColor.withOpacity(0.6),
                                    fontSize: 14)),
                            GestureDetector(
                              onTap: () => Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const LoginScreen())),
                              child: Text('Sign In',
                                  style: TextStyle(
                                      color: _accentColor,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 80),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoleTab(String role) {
    final isSelected = _selectedRole == role;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_selectedRole == role) return;
          setState(() {
            _selectedRole = role;
            _formKey = GlobalKey<FormState>();
            _idController.clear();
            _contactController.clear();
            _selectedYearLevel = null;
            _selectedDepartment = null;
            _selectedEmploymentType = null;
            _showPasswordChecklist = false;
            if (role == 'ADMIN') {
              _passwordController.clear();
              _confirmController.clear();
            }
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? _accentColor
                : (isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : const Color(0xFFF8FAFC)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? _accentColor
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : const Color(0xFFE2E8F0)),
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                        color: _accentColor.withValues(alpha: 0.28),
                        blurRadius: 6,
                        offset: const Offset(0, 2))
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              role,
              style: TextStyle(
                color: isSelected ? Colors.white : _textColor.withOpacity(0.7),
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLabel(String text) => Text(text,
      style: TextStyle(
          color: _textColor, fontSize: 14, fontWeight: FontWeight.bold));

  Widget _buildInfoBanner({
    required IconData icon,
    String? boldPrefix,
    required String text,
    required Color color,
    required Color textColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: textColor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(color: textColor, fontSize: 13, height: 1.4),
                children: [
                  if (boldPrefix != null)
                    TextSpan(
                        text: boldPrefix,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  TextSpan(text: text),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _dropdownDecoration(
      {required IconData icon, required bool isDark}) {
    return InputDecoration(
      fillColor:
          isDark ? Colors.white.withOpacity(0.05) : const Color(0xFFF8FAFC),
      filled: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      prefixIcon: Icon(icon, color: _textColor.withOpacity(0.5)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
            color: isDark
                ? Colors.white.withOpacity(0.1)
                : const Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: _accentColor, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFFB21A2D) : Colors.redAccent,
            width: 2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFFB21A2D) : Colors.redAccent,
            width: 2),
      ),
    );
  }

  Widget _buildYearLevelDropdown() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DropdownButtonFormField<String>(
      value: _selectedYearLevel,
      decoration:
          _dropdownDecoration(icon: Icons.history_edu_outlined, isDark: isDark),
      dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      hint: Text('Select year level...',
          style: TextStyle(color: _textColor.withOpacity(0.4))),
      style: TextStyle(color: _textColor, fontSize: 15),
      icon: Icon(Icons.keyboard_arrow_down_rounded,
          color: _textColor.withOpacity(0.5)),
      borderRadius: BorderRadius.circular(16),
      items: const [
        DropdownMenuItem(value: '1st Year', child: Text('1st Year')),
        DropdownMenuItem(value: '2nd Year', child: Text('2nd Year')),
        DropdownMenuItem(value: '3rd Year', child: Text('3rd Year')),
        DropdownMenuItem(value: '4th Year', child: Text('4th Year')),
      ],
      onChanged: (val) => setState(() => _selectedYearLevel = val),
      validator: (v) =>
          (v == null || v.isEmpty) ? 'Please select your year level' : null,
    );
  }

  static const List<Map<String, String>> _departments = [
    {'code': 'BSA', 'name': 'Bachelor of Science in Accountancy'},
    {
      'code': 'BSAIS',
      'name': 'Bachelor of Science in Accounting Information System'
    },
    {'code': 'BSAB', 'name': 'Bachelor of Science in Agribusiness'},
    {'code': 'BSBA', 'name': 'Bachelor of Science in Business Administration'},
    {'code': 'BSCE', 'name': 'Bachelor of Science in Civil Engineering'},
    {'code': 'BSCRIM', 'name': 'Bachelor of Science in Criminology'},
    {'code': 'BECED', 'name': 'Bachelor of Early Childhood Education'},
    {'code': 'BEED', 'name': 'Bachelor of Elementary Education'},
    {'code': 'BSHM', 'name': 'Bachelor of Science in Hospitality Management'},
    {
      'code': 'BSISM',
      'name': 'Bachelor of Science in Industrial Security Management'
    },
    {'code': 'BSIT', 'name': 'Bachelor of Science in Information Technology'},
    {'code': 'BSMID', 'name': 'Bachelor of Science in Midwifery'},
    {'code': 'BSED', 'name': 'Bachelor of Secondary Education'},
  ];

  static const List<String> _adminDepartments = [
    'Guidance',
    'HR',
    'Registrar',
    'OSA',
    'NSTP',
    'MIS',
    'QA',
    'OUR',
    'Cashier',
  ];

  static const List<String> _employmentTypes = [
    'Full time',
    'Part time',
  ];

  Widget _buildDepartmentDropdown() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool isAdmin = _selectedRole == 'ADMIN';
    final List<DropdownMenuItem<String>> items = isAdmin
        ? _adminDepartments
            .map((dept) => DropdownMenuItem<String>(
                  value: dept,
                  child: Text(dept, overflow: TextOverflow.ellipsis),
                ))
            .toList()
        : _departments.map((dept) {
            final value = '${dept['code']} - ${dept['name']}';
            return DropdownMenuItem<String>(
              value: value,
              child: Text(value, overflow: TextOverflow.ellipsis),
            );
          }).toList();

    final String hintText =
        _selectedRole == 'STUDENT' ? 'Select your course...' : 'Select department';

    return DropdownButtonFormField<String>(
      key: ValueKey('dept_dropdown_$_selectedRole'),
      value: _selectedDepartment,
      isExpanded: true,
      decoration: _dropdownDecoration(
          icon: Icons.account_balance_outlined, isDark: isDark),
      dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      hint: Text(hintText,
          style: TextStyle(color: _textColor.withOpacity(0.4))),
      style: TextStyle(color: _textColor, fontSize: 15),
      icon: Icon(Icons.keyboard_arrow_down_rounded,
          color: _textColor.withOpacity(0.5)),
      borderRadius: BorderRadius.circular(16),
      items: items,
      onChanged: (val) => setState(() => _selectedDepartment = val),
      validator: (v) => (v == null || v.isEmpty)
          ? (_selectedRole == 'STUDENT'
              ? 'Please select your course / department'
              : 'Please select your department')
          : null,
    );
  }

  Widget _buildEmploymentTypeDropdown() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DropdownButtonFormField<String>(
      key: const ValueKey('employment_type_faculty'),
      value: _selectedEmploymentType,
      isExpanded: true,
      decoration:
          _dropdownDecoration(icon: Icons.work_outline_rounded, isDark: isDark),
      dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      hint: Text('Select employment type',
          style: TextStyle(color: _textColor.withOpacity(0.4))),
      style: TextStyle(color: _textColor, fontSize: 15),
      icon: Icon(Icons.keyboard_arrow_down_rounded,
          color: _textColor.withOpacity(0.5)),
      borderRadius: BorderRadius.circular(16),
      items: _employmentTypes
          .map((type) => DropdownMenuItem<String>(
                value: type,
                child: Text(type),
              ))
          .toList(),
      onChanged: (val) => setState(() => _selectedEmploymentType = val),
      validator: (v) => (v == null || v.isEmpty)
          ? 'Please select your employment type'
          : null,
    );
  }

  Widget _buildFixedEmploymentTypeBox() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.indigo.withValues(alpha: 0.14)
            : const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.indigo.withValues(alpha: 0.35)
              : const Color(0xFFC7D2FE),
        ),
      ),
      child: Row(
        children: [
          Text(
            'Employment Type:',
            style: TextStyle(
              color: isDark ? Colors.indigo.shade200 : const Color(0xFF4F46E5),
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Full time',
              style: TextStyle(
                color: isDark ? Colors.indigo.shade100 : const Color(0xFF6366F1),
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
          ),
          Text(
            '(fixed)',
            style: TextStyle(
              color: (isDark ? Colors.indigo.shade200 : const Color(0xFF6366F1))
                  .withValues(alpha: 0.65),
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordChecklist() {
    final p = _passwordController.text;
    return Padding(
      padding: const EdgeInsets.only(top: 10.0, left: 4.0, bottom: 4.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _checkItem('At least 8 characters', p.length >= 8),
          const SizedBox(height: 6),
          _checkItem(
              'At least one uppercase letter', p.contains(RegExp(r'[A-Z]'))),
          const SizedBox(height: 6),
          _checkItem(
              'At least one lowercase letter', p.contains(RegExp(r'[a-z]'))),
          const SizedBox(height: 6),
          _checkItem('At least one number', p.contains(RegExp(r'[0-9]'))),
        ],
      ),
    );
  }

  Widget _checkItem(String text, bool met) => Row(
        children: [
          Icon(
            met ? Icons.check_circle : Icons.radio_button_unchecked,
            color: met ? Colors.green.shade600 : _textColor.withOpacity(0.3),
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: met ? _textColor : _textColor.withOpacity(0.55),
                fontSize: 13.5,
                fontWeight: met ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ],
      );
}
