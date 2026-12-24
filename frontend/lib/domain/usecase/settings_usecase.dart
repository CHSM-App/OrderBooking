import 'dart:io';

import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/repository/settings_repo.dart';

class SettingsUsecase {
  final SettingsRepository repository;
  SettingsUsecase(this.repository);

  Future<CompanySettings?> cached(String companyId) => repository.cached(companyId);
  Future<CompanySettings> fetch() => repository.fetch();
  Future<CompanySettings> save(CompanySettings settings) => repository.save(settings);
  Future<String> uploadLogo(File image) => repository.uploadLogo(image);
}
