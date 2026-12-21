// Auth data layer: what each step sends to the API and keeps on the device.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';
import 'package:order_booking_app/data/repositories/login_impl.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/login_info.dart';
import 'package:order_booking_app/domain/usecase/login_usecase.dart';
import 'package:order_booking_app/presentation/viewModels/login_viewmodel.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('Step 1-2: OTP request and verify (AdminloginViewModel)', () {
    late FakeLoginRepo repo;
    late AdminloginViewModel vm;
    setUp(() {
      repo = FakeLoginRepo();
      vm = AdminloginViewModel(AdminloginUsecase(repo));
    });

    test('sendOtp: success returns null and clears loading', () async {
      expect(await vm.sendOtp('9876543210'), isNull);
      expect(repo.sentOtps, ['9876543210']);
      expect(vm.state.isLoading, isFalse);
    });

    test("sendOtp: the server's reason reaches the user", () async {
      repo.sendOtpError = dioError(429, {'error': 'Too many OTP requests. Try again in a few minutes.', 'code': 'RATE_LIMITED'});
      expect(await vm.sendOtp('9876543210'), 'Too many OTP requests. Try again in a few minutes.');
      expect(vm.state.isLoading, isFalse);
    });

    test('sendOtp: WhatsApp down (502) and offline are both readable', () async {
      repo.sendOtpError = dioError(502, {'error': 'Could not send the OTP. Please try again.'});
      expect(await vm.sendOtp('9876543210'), 'Could not send the OTP. Please try again.');
      repo.sendOtpError = dioError(null);
      expect(await vm.sendOtp('9876543210'), 'No internet connection. Please try again.');
    });

    test('verifyOtp: returns the session', () async {
      repo.onVerify = (_, _) => AuthSession(registered: true, accessToken: 'a', refreshToken: 'r', roleId: 1);
      final s = await vm.verifyOtp('9876543210', '123456');
      expect(s.isSignedIn, isTrue);
      expect(repo.verified.single, ('9876543210', '123456'));
    });

    for (final (status, code, message) in [
      (400, 'OTP_INVALID', 'Invalid OTP'),
      (400, 'OTP_INVALID', 'This OTP has expired. Please request a new one.'),
      (423, 'LOCKED', 'Too many wrong codes. This number is temporarily locked.'),
      (403, 'ACCOUNT_DISABLED', 'This account is disabled.'),
    ]) {
      test('verifyOtp: $code ($message) is thrown as a readable ApiException', () async {
        repo.onVerify = (_, _) => throw dioError(status, {'error': message, 'code': code});
        await expectLater(
          vm.verifyOtp('9876543210', '000000'),
          throwsA(isA<ApiException>().having((e) => e.code, 'code', code).having((e) => e.message, 'message', message)),
        );
        expect(vm.state.isLoading, isFalse);
      });
    }
  });

  group('Step 3: sign-up', () {
    test('register: success returns the owner session; failures throw the server message', () async {
      final repo = FakeLoginRepo();
      final vm = AdminloginViewModel(AdminloginUsecase(repo));
      final s = await vm.register('tok', AdminLogin(adminName: 'A', companyName: 'B'));
      expect((s.isSignedIn, s.roleId), (true, 1));
      repo.registerError = dioError(409, {'error': 'This mobile number or email is already registered.', 'code': 'ALREADY_REGISTERED'});
      await expectLater(vm.register('tok', AdminLogin()),
          throwsA(isA<ApiException>().having((e) => e.message, 'message', 'This mobile number or email is already registered.')));
      repo.registerError = dioError(401, {'error': 'Your verification expired. Please verify your number again.'});
      await expectLater(vm.register('tok', AdminLogin()),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(vm.state.isLoading, isFalse);
    });

    test('AdminloginImpl.register turns the 201 body into a signed-in session with the profile', () async {
      final s = await AdminloginImpl(FakeApi(), FakeLogoutDao()).register('signup-123', AdminLogin());
      expect((s.registered, s.accessToken, s.refreshToken, s.roleId), (true, 'owner-access', 'owner-refresh', 1));
      expect((s.user!.userId, s.user!.companyId, s.user!.isSuperadmin), (41, 'C00009', true));
    });

    test('AdminloginImpl.register sends the sign-up token as Bearer and only the form fields', () async {
      final api = FakeApi();
      await AdminloginImpl(api, FakeLogoutDao()).register('signup-123', AdminLogin(
        adminName: 'Neha', companyName: 'Delta', email: 'n@d.in', address: 'Vengurla', gstinNo: '27AAPFU0939F1ZV', mobileNo: '9876543210', role_id: 1,
      ));
      final (auth, body) = api.registerCalls.single;
      expect(auth, 'Bearer signup-123');
      expect(body, {'admin_name': 'Neha', 'company_name': 'Delta', 'email': 'n@d.in', 'address': 'Vengurla', 'gstin_no': '27AAPFU0939F1ZV'});
    });

    test('AdminloginImpl.verifyOtp sends mobile_no and otp', () async {
      final api = FakeApi();
      await AdminloginImpl(api, FakeLogoutDao()).verifyOtp('9876543210', '123456');
      expect(api.verifyBodies.single['mobile_no'], '9876543210');
      expect(api.verifyBodies.single['otp'], '123456');
    });
  });

  group('Step 4: session kept on the device', () {
    test('TokenNotifier: save -> signed in; reload after restart; clear -> signed out', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c.read(tokenProvider.notifier).saveTokens('acc', 'ref', 2);
      expect(c.read(tokenProvider).isLoggedIn, isTrue);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(tokenProvider.notifier).loadTokens();
      final s = restarted.read(tokenProvider);
      expect((s.accessToken, s.refreshToken, s.roleId, s.isLoading), ('acc', 'ref', 2, false));

      await restarted.read(tokenProvider.notifier).clearTokens();
      expect(restarted.read(tokenProvider).isLoggedIn, isFalse);
      expect(await TokenStorage.getTokens(), isNull);
    });

    test('no saved session -> signed out, not stuck loading', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c.read(tokenProvider.notifier).loadTokens();
      expect(c.read(tokenProvider).isLoggedIn, isFalse);
      expect(c.read(tokenProvider).isLoading, isFalse);
    });

    test('a corrupt stored session counts as signed out', () async {
      FlutterSecureStorage.setMockInitialValues({'SESSION': '{not json'});
      expect(await TokenStorage.getTokens(), isNull);
    });

    test('saveLoginProfile + loadFromStorage: the profile survives, missing values are empty not "null"', () async {
      await saveLoginProfile(LoginInfo(
        userId: 7, name: 'Esha', mobileNo: '9000000002', roleId: 2, companyName: 'Alpha', companyId: 'C00001', regionId: 3,
      ));
      expect(await TokenStorage.getValue('email'), '');
      expect(await TokenStorage.getValue('joining_date'), '');
      final vm = AdminloginViewModel(AdminloginUsecase(FakeLoginRepo()));
      await vm.loadFromStorage();
      expect(vm.state.userId, 7);
      expect(vm.state.name, 'Esha');
      expect(vm.state.companyId, 'C00001');
      expect(vm.state.regionId, 3);
      expect(vm.state.roleId, '2');
      expect(vm.state.isSuperadmin, isFalse);
    });
  });

  group('Step 6: logout', () {
    test('clearLogin revokes the refresh token on the server and wipes the device', () async {
      await TokenStorage.saveTokens('acc', 'ref-1', 1);
      await TokenStorage.saveValue('name', 'Asha');
      final repo = FakeLoginRepo();
      final vm = AdminloginViewModel(AdminloginUsecase(repo));
      await vm.clearLogin('ref-1');
      expect(repo.loggedOut, ['ref-1']);
      expect(await TokenStorage.getTokens(), isNull);
      expect(await TokenStorage.getValue('name'), isNull);
      expect(vm.state.name, isNull);
      expect(vm.state.userId, 0);
    });

    test('clearLogin still signs out locally when the server is unreachable, and never throws', () async {
      await TokenStorage.saveTokens('acc', 'ref-1', 1);
      final repo = FakeLoginRepo()..logoutError = dioError(null);
      await AdminloginViewModel(AdminloginUsecase(repo)).clearLogin('ref-1');
      expect(await TokenStorage.getTokens(), isNull);
    });

    test('AdminloginImpl.logoutUser clears offline data even if the server call fails', () async {
      final api = FakeApi()..logoutError = dioError(500);
      final dao = FakeLogoutDao();
      await expectLater(AdminloginImpl(api, dao).logoutUser('ref-9'), throwsA(anything));
      expect(api.logoutTokens, ['ref-9']);
      expect(dao.cleared, 1);
    });
  });
}
