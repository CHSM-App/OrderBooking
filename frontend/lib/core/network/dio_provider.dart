import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/interceptor.dart';
import 'package:order_booking_app/presentation/viewModels/network_model.dart';

import '../../data/api/api_service.dart';
import '../../data/repositories/auth_impl.dart';
import '../constant.dart';

// 15 s per request; sending gets longer for photo/ID-proof uploads (up to
// 5 MB on a slow mobile connection).
BaseOptions _options() => BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 60),
      headers: {'Accept': 'application/json'},
    );

/// Refresh calls use their own Dio without the token interceptor, so a failing
/// refresh can never trigger another refresh.
final authRepoProvider = Provider<AuthImpl>((ref) {
  return AuthImpl(ApiService(Dio(_options())));
});

final dioProvider = FutureProvider<Dio>((ref) {
  final dio = Dio(_options());
  dio.interceptors.add(TokenInterceptor(dio: dio, ref: ref, authRepository: ref.watch(authRepoProvider)));
  // Debug builds only, and never bodies: they carry OTPs and tokens.
  if (kDebugMode) dio.interceptors.add(LogInterceptor(requestBody: false, responseBody: false));
  return dio;
});

final apiServiceProvider = Provider<ApiService>((ref) {
  final dio = ref.watch(dioProvider).value;
  return ApiService(dio!);
});

final apiStateProvider = StateNotifierProvider<ApiStateNotifier, ApiState>((ref) {
  return ApiStateNotifier(ref.watch(apiServiceProvider));
});
