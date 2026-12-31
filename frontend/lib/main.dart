
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/presentation/controllers/sync_controller.dart';
import 'package:order_booking_app/screens/splash_screen.dart';
import 'package:order_booking_app/screens/theme.dart';
import 'package:order_booking_app/services/delivery_reminders.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();//Global navigator access
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =GlobalKey<ScaffoldMessengerState>();//Global scaffold messenger access

void main() async {
    WidgetsFlutterBinding.ensureInitialized();
  // sqflite has no desktop backend; the offline cache needs the FFI one there.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  // Update pushes that land while the app is closed (Firebase console; platform.dart).
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      FirebaseMessaging.onBackgroundMessage(updatePushInBackground);
    } catch (e) {
      debugPrint('No background pushes: $e');
    }
  }

  // Tokens load in the splash screen, inside the app's own ProviderScope.
  runApp(
    ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          ref.read(syncControllerProvider);
          return const EmployeePortalApp();
        },
      ),
    ),
  );
}

class EmployeePortalApp extends StatelessWidget {
  const EmployeePortalApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey, // the interceptor's sign-out and the phone-numbers prompt use it
      title: 'Order Portal',
      debugShowCheckedModeBanner: false,
          builder: (context, child) {
      return Stack(
        children: [
          child!,
          Padding(
            padding: const EdgeInsets.only(bottom: kBottomNavigationBarHeight),
            child: const Align(
              alignment: Alignment.bottomCenter,
              // child: NetworkBanner(),
            ),
          ),
        ],
      );
    },
      theme: AppTheme.lightTheme,
      themeMode: ThemeMode.light,
      home: const SplashScreen(), // ✅ Auto-login logic
    );
  }
}


//checking changes










// on:
//   pull_request:
//     branches:
//       - main
//       - master
//   push:
//     branches:
//       - main
//       - master
//       - develop
// name: "Build & Release"
// jobs:
//   build:
//     name: Build & Release
//     runs-on: macos-latest
//     steps:
//       - uses: actions/checkout@v3
//       - uses: subosito/flutter-action@v2
//         with:
//           channel: 'stable'
//           architecture: x64

//       - run: flutter build apk --release --split-per-abi
//       - name: Push to Releases
//         uses: ncipollo/release-action@v1
//         with:
//           artifacts: "build/app/outputs/apk/release/*"
//           tag: v1.0.${{ github.run_number }}
//           token: ${{ secrets.TOKEN }}






// # push to master, main, develop
// # pull request on main master
