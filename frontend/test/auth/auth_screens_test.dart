// Login -> OTP -> sign-up screens, driven like a user would, with only the
// auth repository faked (FakeLoginRepo).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/screens/admin_screen/admin_signUp.dart';
import 'package:order_booking_app/screens/login_screen.dart';
import 'package:order_booking_app/screens/otp_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

Future<void> _tall(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _enterOtp(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField).first, code); // pasted: spreads over the 6 boxes
  await tester.pump();
}

void main() {
  late FakeLoginRepo repo;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    // Whose offline data the phone holds (completeSignIn).
    SharedPreferences.setMockInitialValues({});
    // No device DB in widget tests: fail sqflite at once (sign-in catches it)
    // instead of a reply that lands outside the test's fake clock and hangs.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      (_) async => throw PlatformException(code: 'no-device-db'),
    );
    repo = FakeLoginRepo();
  });

  group('Step 1: login screen', () {
    for (final bad in ['', '98765', 'abcdefghij', '98765-4321']) {
      testWidgets('invalid number "$bad" is refused before calling the server', (tester) async {
        await tester.pumpWidget(authApp(repo, const LoginScreen()));
        await tester.enterText(find.byType(TextField), bad);
        await tester.tap(find.text('Send OTP'));
        await tester.pumpAndSettle();
        expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
        expect(repo.sentOtps, isEmpty);
      });
    }

    testWidgets('valid number -> OTP sent -> OTP screen for that number', (tester) async {
      await tester.pumpWidget(authApp(repo, const LoginScreen()));
      await tester.enterText(find.byType(TextField), '9876543210');
      await tester.tap(find.text('Send OTP'));
      await tester.pumpAndSettle();
      expect(repo.sentOtps, ['9876543210']);
      expect(find.byType(OTPScreen), findsOneWidget);
      expect(find.text('9876543210'), findsOneWidget);
    });

    testWidgets('server refuses (rate limit / WhatsApp down) -> message shown, stays on login', (tester) async {
      repo.sendOtpError = dioError(502, {'error': 'Could not send the OTP. Please try again.'});
      await tester.pumpWidget(authApp(repo, const LoginScreen()));
      await tester.enterText(find.byType(TextField), '9876543210');
      await tester.tap(find.text('Send OTP'));
      await tester.pumpAndSettle();
      expect(find.text('Could not send the OTP. Please try again.'), findsOneWidget);
      expect(find.byType(OTPScreen), findsNothing);
    });

    testWidgets('Sign Up / Sign In switch the screen mode', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(authApp(repo, const LoginScreen()));
      expect(find.text('Welcome Back! 👋'), findsOneWidget);
      await tester.tap(find.text('Sign Up'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account 🏢'), findsOneWidget);
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome Back! 👋'), findsOneWidget);
    });
  });

  group('Step 2: OTP screen', () {
    Widget otp() => authApp(repo, const OTPScreen(phoneNumber: '9876543210'));

    testWidgets('incomplete code is refused before calling the server', (tester) async {
      await tester.pumpWidget(otp());
      await _enterOtp(tester, '123');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter complete 6-digit OTP'), findsOneWidget);
      expect(repo.verified, isEmpty);
    });

    testWidgets('a pasted code fills all six boxes', (tester) async {
      await tester.pumpWidget(otp());
      await _enterOtp(tester, '482913');
      final boxes = tester.widgetList<TextField>(find.byType(TextField)).map((t) => t.controller!.text).join();
      expect(boxes, '482913');
    });

    for (final (code, message) in [
      ('OTP_INVALID', 'Invalid OTP'),
      ('OTP_INVALID', 'This OTP has expired. Please request a new one.'),
      ('LOCKED', 'Too many wrong codes. This number is temporarily locked.'),
      ('ACCOUNT_DISABLED', 'This account is disabled.'),
    ]) {
      testWidgets('$code: "$message" is shown and the user stays on the OTP screen', (tester) async {
        repo.onVerify = (_, _) => throw ApiException(400, message, code: code);
        await tester.pumpWidget(otp());
        await _enterOtp(tester, '000000');
        await tester.tap(find.text('Verify'));
        await tester.pumpAndSettle();
        expect(repo.verified.single, ('9876543210', '000000'));
        expect(find.text(message), findsOneWidget);
        expect(find.byType(OTPScreen), findsOneWidget);
        expect(find.text('Verify'), findsOneWidget, reason: 'button usable again');
      });
    }

    testWidgets('unregistered number -> sign-up form with the verified number filled in', (tester) async {
      repo.onVerify = (_, _) => AuthSession(registered: false, signupToken: 'signup-xyz');
      await tester.pumpWidget(otp());
      await _enterOtp(tester, '123456');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminSignup), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '9876543210'), findsOneWidget);
    });

    testWidgets('Resend OTP sends a new code and clears the boxes', (tester) async {
      await tester.pumpWidget(otp());
      await _enterOtp(tester, '111111');
      await tester.tap(find.text('Resend OTP'));
      await tester.pumpAndSettle();
      expect(repo.sentOtps, ['9876543210']);
      expect(find.text('A new OTP has been sent'), findsOneWidget);
      final boxes = tester.widgetList<TextField>(find.byType(TextField)).map((t) => t.controller!.text).join();
      expect(boxes, isEmpty);
    });

    testWidgets('Resend OTP when rate-limited shows the reason', (tester) async {
      repo.sendOtpError = dioError(429, {'error': 'Too many OTP requests. Try again in a few minutes.'});
      await tester.pumpWidget(otp());
      await tester.tap(find.text('Resend OTP'));
      await tester.pumpAndSettle();
      expect(find.text('Too many OTP requests. Try again in a few minutes.'), findsOneWidget);
    });

    testWidgets('tapping the number goes back to change it', (tester) async {
      await tester.pumpWidget(otp());
      await tester.tap(find.text('9876543210'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });

  group('Step 3: sign-up form', () {
    Widget signup() => authApp(repo, const AdminSignup(mobileNo: '9876543210', signupToken: 'signup-xyz'));
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    final submit = find.widgetWithText(ElevatedButton, 'Create Account');

    Future<void> fill(WidgetTester tester, {String email = 'neha@delta.in', String gst = '27aapfu0939f1zv'}) async {
      await tester.enterText(field('Company Name'), 'Delta Retail');
      await tester.enterText(field('Owner Name'), 'Neha');
      await tester.enterText(field('Email Address'), email);
      await tester.enterText(field('Business Address'), 'Main Road, Vengurla');
      await tester.enterText(field('GSTIN Number'), gst);
    }

    testWidgets('empty form: every field reports required, nothing sent', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(signup());
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('This field is required'), findsNWidgets(5));
      expect(repo.registered, isEmpty);
    });

    testWidgets('bad email and GSTIN are caught on the form', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(signup());
      await fill(tester, email: 'neha@', gst: '12345');
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsOneWidget);
      expect(find.text('GSTIN must be 15 letters/digits'), findsOneWidget);
      expect(repo.registered, isEmpty);
    });

    testWidgets('fields stop at the server limits (50 chars, GSTIN 15)', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(signup());
      await tester.enterText(field('Business Address'), 'x' * 80);
      await tester.enterText(field('GSTIN Number'), 'A' * 20);
      final address = tester.widget<TextField>(find.descendant(of: field('Business Address'), matching: find.byType(TextField)));
      final gst = tester.widget<TextField>(find.descendant(of: field('GSTIN Number'), matching: find.byType(TextField)));
      expect(address.controller!.text.length, 50);
      expect(gst.controller!.text.length, 15);
    });

    testWidgets('valid form -> registered with the sign-up token -> signed in at once (no approval wait)', (tester) async {
      // Role 0 stops the shared sign-in step just before it opens a home screen,
      // whose live API calls a widget test cannot serve.
      repo.registerRoleId = 0;
      await _tall(tester);
      await tester.pumpWidget(signup());
      await fill(tester);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      final (token, admin) = repo.registered.single;
      expect(token, 'signup-xyz');
      expect((admin.companyName, admin.adminName, admin.mobileNo, admin.email, admin.gstinNo),
          ('Delta Retail', 'Neha', '9876543210', 'neha@delta.in', '27aapfu0939f1zv'));
      final stored = TokenStorage.getTokens();
      await tester.pumpAndSettle();
      expect(await stored,
          {'accessToken': 'owner-access', 'refreshToken': 'owner-refresh', 'roleId': '0'},
          reason: "the owner's session is stored right after sign-up");
      expect(find.text('Unknown role!'), findsOneWidget, reason: 'went through completeSignIn, the OTP sign-in path');
      expect(find.byType(LoginScreen), findsNothing, reason: 'no detour back to login');
    });

    testWidgets('server refusal (already registered / verification expired) is shown, form kept', (tester) async {
      repo.registerError = dioError(409, {'error': 'This mobile number or email is already registered.'});
      await _tall(tester);
      await tester.pumpWidget(signup());
      await fill(tester);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('This mobile number or email is already registered.'), findsOneWidget);
      expect(find.byType(AdminSignup), findsOneWidget);
    });

    testWidgets('the mobile number cannot be edited (it is the verified one)', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(signup());
      final mobile = tester.widget<TextField>(find.descendant(of: field('9876543210'), matching: find.byType(TextField)));
      expect(mobile.readOnly, isTrue);
    });
  });
}
