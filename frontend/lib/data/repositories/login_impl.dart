import 'package:order_booking_app/core/storage/token_storage.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/logout_dao.dart';
import 'package:order_booking_app/services/delivery_reminders.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/login_info.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';
import 'package:order_booking_app/domain/models/token_response.dart';

import 'package:order_booking_app/domain/repository/login_repo.dart';

/// Profile fields the app reads from secure storage (AdminloginViewModel.loadFromStorage).
Future<void> saveLoginProfile(LoginInfo user) async {
  final values = {
    'user_id': user.userId,
    'name': user.name,
    'mobile_no': user.mobileNo,
    'email': user.email,
    'role_id': user.roleId,
    'company_name': user.companyName,
    'isCheckedIn': user.isCheckedIn,
    'company_id': user.companyId,
    'region_id': user.regionId,
    'joining_date': user.joiningDate,
    'is_superadmin': user.isSuperadmin,
  };
  for (final e in values.entries) {
    // '' not "null": a missing email/date would otherwise show as "null".
    await TokenStorage.saveValue(e.key, e.value?.toString() ?? '');
  }
}

class AdminloginImpl implements AdminloginRepository {
  final ApiService apiService;
  final LogoutDao logout;

  AdminloginImpl(this.apiService, this.logout);

  /// Owner/admin editing their own profile (company fields: owner only).
  @override
  Future<dynamic> updateMyAdminDetails(AdminLogin admin) {
    return apiService.updateMyAdminDetails({
      'admin_name': admin.adminName,
      'email': admin.email,
      'company_name': admin.companyName,
      'gstin_no': admin.gstinNo,
      'address': admin.address,
    });
  }

  /// New company sign-up with the token from a verified OTP. The server signs
  /// the owner in at once (company verification never blocks), so the answer
  /// is a session like a verified OTP's.
  @override
  Future<AuthSession> register(String signupToken, AdminLogin admin) async {
    final res = await apiService.register('Bearer $signupToken', {
      'admin_name': admin.adminName,
      'company_name': admin.companyName,
      'email': admin.email,
      'address': admin.address,
      'gstin_no': admin.gstinNo,
    });
    return AuthSession.fromJson(Map<String, dynamic>.from(res as Map));
  }

  @override
  Future<List<AdminLogin>> fetchAdminDetails(String mobileNo) {
    return apiService.fetchAdminDetails();
  }

  @override
  Future<OtpResponse> sendOtp(OtpResponse payload) {
    return apiService.sendOtp(payload);
  }

  @override
  Future<AuthSession> verifyOtp(String mobileNo, String otp, {String? deviceDetails}) {
    return apiService.verifyOtp({'mobile_no': mobileNo, 'otp': otp, 'deviceDetails': deviceDetails});
  }

  @override
  Future<void> logoutUser(String refreshToken) async {
    try {
      await apiService.logOut(TokenResponse(refreshToken: refreshToken));
    } finally {
      // Local data goes even when the server is unreachable.
      await DeliveryReminders.off();
      await logout.logout();
    }
  }

  @override
  Future<dynamic> addUpdateAdmin(AdminLogin admin) {
    final body = {'admin_name': admin.adminName, 'mobile_no': admin.mobileNo, 'email': admin.email};
    final id = admin.adminId;
    return id != null && id > 0 ? apiService.updateAdmin(id, body) : apiService.addAdmin(body);
  }

  @override
  Future<List<AdminLogin>> fetchAdmins(String companyId) {
    return apiService.fetchAdmins();
  }

  @override
  Future<dynamic> deleteAdmin(int adminId) {
    return apiService.deleteAdmin(adminId);
  }
}
