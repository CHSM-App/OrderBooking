// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'auth_session.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

AuthSession _$AuthSessionFromJson(Map<String, dynamic> json) => AuthSession(
  status: (json['status'] as num?)?.toInt(),
  message: json['message'] as String?,
  registered: json['registered'] as bool?,
  accessToken: json['accessToken'] as String?,
  refreshToken: json['refreshToken'] as String?,
  roleId: (json['roleId'] as num?)?.toInt(),
  mobile: json['mobile'] as String?,
  signupToken: json['signupToken'] as String?,
  user: json['user'] == null
      ? null
      : LoginInfo.fromJson(json['user'] as Map<String, dynamic>),
);

Map<String, dynamic> _$AuthSessionToJson(AuthSession instance) =>
    <String, dynamic>{
      'status': instance.status,
      'message': instance.message,
      'registered': instance.registered,
      'accessToken': instance.accessToken,
      'refreshToken': instance.refreshToken,
      'roleId': instance.roleId,
      'mobile': instance.mobile,
      'signupToken': instance.signupToken,
      'user': instance.user,
    };
