import 'dart:convert';
import 'dart:io';

import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/repository/settings_repo.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// GET/PUT api/settings, with the last copy kept in shared_preferences so
/// every screen can read the switches offline.
class SettingsImpl implements SettingsRepository {
  static const _key = 'company_settings';

  final ApiService api;
  SettingsImpl(this.api);

  @override
  Future<CompanySettings?> cached(String companyId) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final s = CompanySettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      // Another company signed in on this device before: not ours.
      return s.companyId == companyId ? s : null;
    } catch (_) {
      return null; // unreadable copy: treat as none
    }
  }

  @override
  Future<CompanySettings> fetch() async => _keep(await api.getSettings());

  @override
  Future<CompanySettings> save(CompanySettings settings) async =>
      _keep(await api.updateSettings(settings.toJson()));

  @override
  Future<String> uploadLogo(File image) async {
    final res = await api.uploadLogo(image);
    return (res as Map)['logo_url'] as String;
  }

  Future<CompanySettings> _keep(CompanySettings s) async {
    // toJson leaves out the read-only fields; the copy needs them all.
    final json = s.toJson()
      ..['company_id'] = s.companyId
      ..['state_code'] = s.stateCode
      ..['logo_url'] = s.logoUrl;
    (await SharedPreferences.getInstance()).setString(_key, jsonEncode(json));
    return s;
  }
}
