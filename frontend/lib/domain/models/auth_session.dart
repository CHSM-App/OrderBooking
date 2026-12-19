import 'package:json_annotation/json_annotation.dart';
import 'package:order_booking_app/domain/models/login_info.dart';

part 'auth_session.g.dart';

/// Response of POST api/auth/otp/verify.
/// Registered number: tokens + [user]. Unregistered: [registered] false and a
/// short-lived [signupToken] for api/auth/register.
@JsonSerializable()
class AuthSession {
  final int? status;
  final String? message;
  final bool? registered;
  final String? accessToken;
  final String? refreshToken;
  final int? roleId;
  final String? mobile;
  final String? signupToken;
  final LoginInfo? user;

  AuthSession({
    this.status,
    this.message,
    this.registered,
    this.accessToken,
    this.refreshToken,
    this.roleId,
    this.mobile,
    this.signupToken,
    this.user,
  });

  bool get isSignedIn => accessToken != null && refreshToken != null;

  factory AuthSession.fromJson(Map<String, dynamic> json) => _$AuthSessionFromJson(json);
  Map<String, dynamic> toJson() => _$AuthSessionToJson(this);
}
