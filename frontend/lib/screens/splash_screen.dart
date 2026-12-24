import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/admin_bottom_nav.dart';
import 'package:order_booking_app/screens/employee_screen/main_navigation_screen.dart';
import 'package:order_booking_app/screens/platform.dart';

import 'login_screen.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    checkLogin();
  }

  Future<void> checkLogin() async {
    // Below the minimum version the dialog never closes (Phase 7).
    await checkForUpdate(context);
    if (!mounted) return;
    await ref.read(tokenProvider.notifier).loadTokens();
    if (!mounted) return;
    final tokenState = ref.read(tokenProvider);

    if (tokenState.isLoggedIn) {
      // The saved profile (company, user id, region) must be in place before
      // any screen's initState loads data with it.
      await ref.read(adminloginViewModelProvider.notifier).loadFromStorage();
      if (!mounted) return;
      if (tokenState.roleId == 1) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
        );
      } else if (tokenState.roleId == 2) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
        );
      } 
      else if (tokenState.roleId == 3) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
        );
      } 
      
      else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
