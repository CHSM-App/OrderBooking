import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage (Keystore / Keychain) for the session and cached profile.
///
/// Every call runs through one serial queue: concurrent writes can corrupt the
/// store on some Android devices. The session (access + refresh token + role)
/// is one JSON value, written in a single call, so a kill mid-write can never
/// leave an access token paired with another session's refresh token.
class TokenStorage {
  static const _sessionKey = 'SESSION';
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<void> _tail = Future.value();

  /// For widget tests: each runs in its own fake-async zone, and a queue
  /// future from another zone never completes there.
  @visibleForTesting
  static void resetQueue() => _tail = Future.value();

  static Future<T> _serial<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  static Future<void> saveTokens(String accessToken, String refreshToken, int roleId) {
    final value = jsonEncode({'accessToken': accessToken, 'refreshToken': refreshToken, 'roleId': '$roleId'});
    return _serial(() => _storage.write(key: _sessionKey, value: value));
  }

  static Future<Map<String, String>?> getTokens() {
    return _serial(() async {
      final raw = await _storage.read(key: _sessionKey);
      if (raw == null) return null;
      try {
        final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        if (map['accessToken'] == null || map['refreshToken'] == null) return null;
        return map.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {
        return null; // unreadable: treat as signed out
      }
    });
  }

  /// Signs out: removes the session and every cached profile value.
  static Future<void> clear() => _serial(() => _storage.deleteAll());

  static Future<void> saveValue(String key, String value) =>
      _serial(() => _storage.write(key: key, value: value));

  static Future<String?> getValue(String key) => _serial(() => _storage.read(key: key));

  static Future<void> remove(String key) => _serial(() => _storage.delete(key: key));

  /// Admin field mode (see FieldMode): the SO/ASM role and region the admin
  /// chose, and their field account's emp_id. Override the cached profile.
  static const fieldRoleKey = 'field_role';
  static const fieldRegionKey = 'field_region_id';
  static const fieldEmpKey = 'field_emp_id';
}
