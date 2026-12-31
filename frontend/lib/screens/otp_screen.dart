import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/data/local/logout_dao.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/screens/admin_screen/admin_signUp.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/admin_bottom_nav.dart';
import 'package:order_booking_app/screens/login_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'employee_screen/main_navigation_screen.dart';

/// Whose offline data this phone holds (role:company:user).
const _lastUserKey = 'offline_data_user';

/// After a verified OTP or a sign-up: keeps the session, drops the previous
/// user's offline data and opens the home screen for the role. The same user
/// signing in again (e.g. after the session expired) keeps it: anything still
/// waiting to sync is theirs and goes up.
Future<void> completeSignIn(BuildContext context, WidgetRef ref, AuthSession session) async {
  await ref.read(authViewModelProvider.notifier).startSession(session);
  await ref.read(adminloginViewModelProvider.notifier).loadFromStorage();
  final roleId = ref.read(tokenProvider).roleId ?? 0;
  final login = ref.read(adminloginViewModelProvider);
  final user = '$roleId:${login.companyId}:${login.userId}';
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_lastUserKey) != user) {
      await LogoutDao().logout(); // drop another user's cached offline data
      await prefs.setString(_lastUserKey, user);
    }
  } catch (_) {}
  if (!context.mounted) return;

  final Widget? home = roleId == 1
      ? const AdminDashboardScreen()
      : (roleId == 2 || roleId == 3)
          ? const MainNavigationScreen()
          : null;
  if (home == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Unknown role!'), backgroundColor: Color.fromARGB(255, 255, 238, 82)),
    );
    return;
  }
  Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => home), (_) => false);
}

class OTPScreen extends ConsumerStatefulWidget {
  final String phoneNumber;

  const OTPScreen({Key? key, required this.phoneNumber}) : super(key: key);

  @override
  ConsumerState<OTPScreen> createState() => _OTPScreenState();
}

class _OTPScreenState extends ConsumerState<OTPScreen> {
  final List<TextEditingController> _otpControllers = List.generate(
    6,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < 6; i++) {
      final index = i;
      _otpControllers[index].addListener(() => _onControllerChanged(index));
    }
  }

  void _onControllerChanged(int index) {
    final text = _otpControllers[index].text;
    if (text.length > 1) {
      _distributePastedOtp(text);
    }
  }

  void _distributePastedOtp(String pasted) {
    final digits = pasted.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return;

    for (int i = 0; i < 6; i++) {
      if (i < digits.length) {
        _otpControllers[i].text = digits[i];
        _otpControllers[i].selection = TextSelection.fromPosition(
          TextPosition(offset: _otpControllers[i].text.length),
        );
      } else {
        _otpControllers[i].clear();
      }
    }

    final nextEmpty = digits.length < 6 ? digits.length : 5;
    _focusNodes[nextEmpty].requestFocus();
  }

  // The server rate-limits (3 per 10 min) and says so in the error.
  Future<void> _resendOtp() async {
    setState(() => _isLoading = true);
    final error = await ref
        .read(adminloginViewModelProvider.notifier)
        .sendOtp(widget.phoneNumber);
    if (!mounted) return;
    setState(() => _isLoading = false);
    for (final c in _otpControllers) {
      c.clear();
    }
    _focusNodes.first.requestFocus();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ?? 'A new OTP has been sent'),
      backgroundColor: error == null ? null : Colors.redAccent,
    ));
  }

  void _verifyOTP() async {
    String otp = _otpControllers.map((c) => c.text).join();
    if (otp.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter complete 6-digit OTP'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    final AuthSession session;
    try {
      session = await ref
          .read(adminloginViewModelProvider.notifier)
          .verifyOtp(widget.phoneNumber, otp);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.redAccent),
      );
      return;
    }
    if (!mounted) return;

    if (session.registered == false && session.signupToken != null) {
      setState(() => _isLoading = false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => AdminSignup(mobileNo: widget.phoneNumber, signupToken: session.signupToken!),
        ),
      );
      return;
    }

    await completeSignIn(context, ref, session);
    if (mounted) setState(() => _isLoading = false);
  }

  @override
  Widget build(BuildContext context) {
    double screenWidth = MediaQuery.of(context).size.width;
    double otpFieldWidth = (screenWidth - 80) / 8;
    if (otpFieldWidth < 40) otpFieldWidth = 40;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Align(alignment: Alignment.topLeft),
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: const BoxDecoration(
                            color: Colors.orange,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.lock_outline,
                            size: 60,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Enter Verification Code',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'We sent a code to ',
                              style: TextStyle(
                                fontSize: 16,
                                color: Colors.grey,
                              ),
                            ),
                            GestureDetector(
                              onTap: () => Navigator.pushAndRemoveUntil(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const LoginScreen(),
                                ),
                                (route) => false,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.phoneNumber,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      color: Colors.orange,
                                      fontWeight: FontWeight.bold,
                                      decoration: TextDecoration.underline,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.edit_rounded,
                                    size: 15,
                                    color: Colors.orange,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 32),

                        // OTP Card
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.08),
                                blurRadius: 20,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: List.generate(6, (index) {
                                  return Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      child: TextField(
                                        controller: _otpControllers[index],
                                        focusNode: _focusNodes[index],
                                        keyboardType: TextInputType.number,
                                        textAlign: TextAlign.center,
                                        inputFormatters: [
                                          FilteringTextInputFormatter.digitsOnly,
                                        ],
                                        decoration: InputDecoration(
                                          counterText: '',
                                          border: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  vertical: 15),
                                        ),
                                        onChanged: (value) {
                                          if (value.length == 1) {
                                            if (index < 5) {
                                              _focusNodes[index + 1]
                                                  .requestFocus();
                                            }
                                          } else if (value.isEmpty &&
                                              index > 0) {
                                            _focusNodes[index - 1]
                                                .requestFocus();
                                          }
                                        },
                                      ),
                                    ),
                                  );
                                }),
                              ),
                              const SizedBox(height: 24),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton(
                                  onPressed: _isLoading ? null : _verifyOTP,
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 16,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    backgroundColor: Colors.orange,
                                  ),
                                  child: _isLoading
                                      ? const CircularProgressIndicator(
                                          color: Colors.white,
                                        )
                                      : const Text(
                                          'Verify',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextButton(
                                onPressed: _isLoading ? null : _resendOtp,
                                child: const Text(
                                  'Resend OTP',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (var c in _otpControllers) c.dispose();
    for (var f in _focusNodes) f.dispose();
    super.dispose();
  }
}