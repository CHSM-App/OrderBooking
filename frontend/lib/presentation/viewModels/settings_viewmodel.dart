import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/usecase/settings_usecase.dart';

/// The company's settings as the app knows them: [CompanySettings.defaults]
/// (today's flow) until loaded, then the device copy, then the server's.
/// Screens read switches synchronously: `ref.watch(settingsProvider).gstEnabled`.
class SettingsViewModel extends StateNotifier<CompanySettings> {
  final SettingsUsecase usecase;
  SettingsViewModel(this.usecase) : super(CompanySettings.defaults);

  /// Device copy first (works offline), then the server's. A failed fetch
  /// keeps what we have.
  Future<void> load(String companyId) async {
    final cached = await usecase.cached(companyId);
    if (cached != null && mounted) state = cached;
    try {
      final fresh = await usecase.fetch();
      if (mounted) state = fresh;
    } catch (_) {}
  }

  /// Throws with the server's reason (e.g. "Enter the company GSTIN to turn GST on.").
  Future<void> save(CompanySettings settings) async {
    state = await usecase.save(settings);
  }

  Future<void> uploadLogo(File image) async {
    await usecase.uploadLogo(image);
    state = await usecase.fetch();
  }
}
