import 'dart:io';

import 'package:order_booking_app/domain/models/company_settings.dart';

abstract class SettingsRepository {
  /// The last settings saved on this device for [companyId], or null.
  Future<CompanySettings?> cached(String companyId);

  /// From the server; also refreshes the device copy.
  Future<CompanySettings> fetch();

  /// Owner only. Returns what the server saved.
  Future<CompanySettings> save(CompanySettings settings);

  /// Owner only. Returns the new logo URL.
  Future<String> uploadLogo(File image);
}
