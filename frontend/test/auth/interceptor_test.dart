// Step 5: session renewal. The real dioProvider + TokenInterceptor, with the
// network replaced by a scripted adapter and the refresh call by FakeApi.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/data/repositories/auth_impl.dart';
import 'package:order_booking_app/domain/models/token_response.dart';

import 'fakes.dart';

/// Answers 401 to any request whose bearer token is not [validToken].
class _Server implements HttpClientAdapter {
  String validToken;
  final List<String> seen = [];
  _Server(this.validToken);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final auth = options.headers['Authorization'] as String?;
    seen.add('${options.path} $auth');
    final ok = auth == 'Bearer $validToken';
    return ResponseBody.fromString(
      jsonEncode(ok ? {'ok': true} : {'error': 'Session expired. Please sign in again.', 'code': 'TOKEN_INVALID'}),
      ok ? 200 : 401,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeApi api;
  late _Server server;
  late ProviderContainer c;
  late Dio dio;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    api = FakeApi();
    server = _Server('new-access');
    c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(AuthImpl(api))]);
    await c.read(tokenProvider.notifier).saveTokens('old-access', 'old-refresh', 1);
    dio = await c.read(dioProvider.future);
    dio.httpClientAdapter = server;
  });
  tearDown(() => c.dispose());

  test('every request carries the current access token', () async {
    server.validToken = 'old-access';
    await dio.get('api/orders');
    expect(server.seen.single, 'api/orders Bearer old-access');
  });

  test('401 -> refresh once -> retry with the new token; both new tokens are saved', () async {
    final res = await dio.get('api/orders');
    expect(res.statusCode, 200);
    expect(api.refreshTokens, ['old-refresh']);
    expect(server.seen, ['api/orders Bearer old-access', 'api/orders Bearer new-access']);
    final t = c.read(tokenProvider);
    expect((t.accessToken, t.refreshToken), ('new-access', 'new-refresh'));
  });

  test('several requests failing together trigger a single refresh', () async {
    await Future.wait([dio.get('api/a'), dio.get('api/b'), dio.get('api/c')]);
    expect(api.refreshTokens.length, 1, reason: 'a second refresh would look like token theft and end the session');
  });

  test('refresh rejected (401) -> signed out', () async {
    api.onRefresh = (_) async => throw dioError(401, {'error': 'Session expired. Please sign in again.'});
    await expectLater(dio.get('api/orders'), throwsA(isA<DioException>()));
    expect(c.read(tokenProvider).isLoggedIn, isFalse);
  });

  test('refresh unreachable or 5xx -> request fails but the user stays signed in', () async {
    api.onRefresh = (_) async => throw dioError(null);
    await expectLater(dio.get('api/orders'), throwsA(isA<DioException>()));
    expect(c.read(tokenProvider).isLoggedIn, isTrue);

    api.onRefresh = (_) async => throw dioError(503);
    await expectLater(dio.get('api/orders'), throwsA(isA<DioException>()));
    expect(c.read(tokenProvider).refreshToken, 'old-refresh');
  });

  test('a still-401 retry is not refreshed again (no loop)', () async {
    api.onRefresh = (_) async => TokenResponse(accessToken: 'also-wrong', refreshToken: 'r2', roleId: 1);
    await expectLater(dio.get('api/orders'), throwsA(isA<DioException>()));
    expect(api.refreshTokens.length, 1);
    expect(server.seen.length, 2);
  });

  test('401 from an auth endpoint (wrong OTP etc.) is passed through, never refreshed', () async {
    await expectLater(dio.post('api/auth/otp/verify'), throwsA(isA<DioException>()));
    expect(api.refreshTokens, isEmpty);
    expect(c.read(tokenProvider).isLoggedIn, isTrue);
  });
}
