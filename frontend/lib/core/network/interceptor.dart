import 'package:dio/dio.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/domain/models/token_response.dart';
import 'package:order_booking_app/main.dart';
import 'package:order_booking_app/screens/login_screen.dart';

import '../../data/repositories/auth_impl.dart';
import 'token_provider.dart';

/// Adds the access token and renews it on 401.
///
/// QueuedInterceptor runs onError calls one at a time, so when several
/// requests fail with 401 together only the first refreshes; the rest see the
/// token already changed and just retry. Two refreshes never race (the server
/// would treat the second as token reuse and end the session).
///
/// Only a 401/403 from the refresh endpoint itself ends the session. Network
/// errors and 5xx during refresh are transient: the request fails, the user
/// stays signed in.
class TokenInterceptor extends QueuedInterceptor {
  final Dio dio;
  final Ref ref;
  final AuthImpl authRepository;

  TokenInterceptor({
    required this.dio,
    required this.ref,
    required this.authRepository,
  });

  static const _retriedKey = 'auth_retried';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // Last seen and app version for the admin's employee list (Phase 7).
    options.headers['X-App-Version'] = appVersion;
    final token = ref.read(tokenProvider).accessToken;
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    if (err.response?.statusCode != 401 ||
        options.path.contains('api/auth/') ||
        options.extra[_retriedKey] == true) {
      return handler.next(err);
    }

    // Another request already refreshed while this one was queued.
    final current = ref.read(tokenProvider).accessToken;
    if (current != null && options.headers['Authorization'] != 'Bearer $current') {
      return _retry(options, handler, err);
    }

    final refreshToken = ref.read(tokenProvider).refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      await _endSession();
      return handler.next(err);
    }

    try {
      final tokens = await authRepository.refreshAccessToken(TokenResponse(refreshToken: refreshToken));
      await ref.read(tokenProvider.notifier).saveTokens(
            tokens.accessToken!,
            tokens.refreshToken!,
            tokens.roleId ?? 0,
          );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) await _endSession();
      return handler.next(err);
    } catch (_) {
      return handler.next(err);
    }
    return _retry(options, handler, err);
  }

  Future<void> _retry(RequestOptions options, ErrorInterceptorHandler handler, DioException original) async {
    options.extra[_retriedKey] = true;
    options.headers['Authorization'] = 'Bearer ${ref.read(tokenProvider).accessToken}';
    try {
      // Not dio.fetch: a failing retry would queue behind this very onError
      // (QueuedInterceptor) and hang the request and every later error.
      final retryDio = Dio()..httpClientAdapter = dio.httpClientAdapter;
      handler.resolve(await retryDio.fetch(options));
    } on DioException catch (e) {
      handler.next(e);
    } catch (_) {
      handler.next(original);
    }
  }

  Future<void> _endSession() async {
    await ref.read(tokenProvider.notifier).clearTokens();
    Future.microtask(() {
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const LoginScreen()),
        (route) => false,
      );
    });
  }
}
