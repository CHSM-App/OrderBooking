import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/data/repositories/auth_impl.dart';
import 'package:order_booking_app/data/repositories/login_impl.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';

class AuthViewModel extends StateNotifier<AsyncValue<void>> {
  final Ref ref;

  final AuthImpl authRepository;

  AuthViewModel(this.ref, this.authRepository)
    : super(const AsyncValue.data(null));

  /// Stores a verified-OTP session: tokens (secure storage + Riverpod) and the
  /// profile the rest of the app reads from storage.
  Future<void> startSession(AuthSession session) async {
    await ref
        .read(tokenProvider.notifier)
        .saveTokens(session.accessToken!, session.refreshToken!, session.roleId ?? 0);
    if (session.user != null) await saveLoginProfile(session.user!);
  }
}
