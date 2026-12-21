import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/logout_dao.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';
import 'package:order_booking_app/domain/models/token_response.dart';
import 'package:order_booking_app/domain/repository/login_repo.dart';
import 'package:order_booking_app/presentation/providers/repository_provider.dart';

/// The auth repository as the screens see it; each step's answer is swappable.
class FakeLoginRepo implements AdminloginRepository {
  final List<String> sentOtps = [];
  final List<(String, String)> verified = [];
  final List<(String, AdminLogin)> registered = [];
  final List<String> loggedOut = [];

  Object? sendOtpError;
  AuthSession Function(String mobile, String otp) onVerify =
      (_, _) => throw const ApiException(400, 'Invalid OTP', code: 'OTP_INVALID');
  Object? registerError;
  int registerRoleId = 1;
  Object? logoutError;

  @override
  Future<OtpResponse> sendOtp(OtpResponse payload) async {
    sentOtps.add(payload.mobileNo!);
    if (sendOtpError != null) throw sendOtpError!;
    return OtpResponse(status: 1, message: 'OTP sent successfully');
  }

  @override
  Future<AuthSession> verifyOtp(String mobileNo, String otp, {String? deviceDetails}) async {
    verified.add((mobileNo, otp));
    return onVerify(mobileNo, otp);
  }

  @override
  Future<AuthSession> register(String signupToken, AdminLogin admin) async {
    registered.add((signupToken, admin));
    if (registerError != null) throw registerError!;
    return AuthSession(registered: true, accessToken: 'owner-access', refreshToken: 'owner-refresh', roleId: registerRoleId);
  }

  @override
  Future<void> logoutUser(String refreshToken) async {
    loggedOut.add(refreshToken);
    if (logoutError != null) throw logoutError!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// ApiService with only the auth calls answered; records what was sent.
class FakeApi implements ApiService {
  final List<Map<String, dynamic>> verifyBodies = [];
  final List<(String, Map<String, dynamic>)> registerCalls = [];
  final List<String?> logoutTokens = [];
  final List<String?> refreshTokens = [];
  Object? logoutError;
  Future<TokenResponse> Function(TokenResponse) onRefresh =
      (_) async => TokenResponse(accessToken: 'new-access', refreshToken: 'new-refresh', roleId: 1);

  @override
  Future<OtpResponse> sendOtp(OtpResponse otpRequest) async => OtpResponse(status: 1);

  @override
  Future<AuthSession> verifyOtp(Map<String, dynamic> body) async {
    verifyBodies.add(body);
    return AuthSession(registered: false, signupToken: 'signup');
  }

  @override
  Future<dynamic> register(String authorization, Map<String, dynamic> body) async {
    registerCalls.add((authorization, body));
    // The server's 201 body: sign-up result plus a full session.
    return {
      'success': true, 'company_id': 'C00009', 'admin_id': 41, 'message': 'Registration successful',
      'registered': true, 'accessToken': 'owner-access', 'refreshToken': 'owner-refresh', 'roleId': 1, 'mobile': '9876543210',
      'user': {'user_id': 41, 'name': 'Neha', 'company_id': 'C00009', 'role_id': 1, 'is_superadmin': true},
    };
  }

  @override
  Future<dynamic> logOut(TokenResponse tokenResponse) async {
    logoutTokens.add(tokenResponse.refreshToken);
    if (logoutError != null) throw logoutError!;
    return {'success': true};
  }

  @override
  Future<TokenResponse> refreshAccessToken(TokenResponse tokenResponse) {
    refreshTokens.add(tokenResponse.refreshToken);
    return onRefresh(tokenResponse);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLogoutDao implements LogoutDao {
  int cleared = 0;

  @override
  Future<void> logout() async => cleared++;
}

DioException dioError(int? status, [Map<String, dynamic>? body]) {
  final options = RequestOptions(path: 'api/auth/x');
  return DioException(
    requestOptions: options,
    type: status == null ? DioExceptionType.connectionError : DioExceptionType.badResponse,
    response: status == null ? null : Response(requestOptions: options, statusCode: status, data: body),
  );
}

/// A screen inside the real providers, with only the repository faked.
/// Called inside each widget test, so the storage queue restarts in that
/// test's fake-async zone (a future from another zone would never complete).
Widget authApp(FakeLoginRepo repo, Widget home) {
  TokenStorage.resetQueue();
  return ProviderScope(
    overrides: [adminloginRepositoryProvider.overrideWithValue(repo)],
    child: MaterialApp(home: home),
  );
}
