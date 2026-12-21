import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';

abstract class AdminloginRepository {
  Future<dynamic> updateMyAdminDetails(AdminLogin admin);
  Future<AuthSession> register(String signupToken, AdminLogin admin);
  Future<List<AdminLogin>> fetchAdminDetails(String mobileNo);
  Future<void> logoutUser(String refreshToken);
  Future<dynamic> addUpdateAdmin(AdminLogin admin);
  Future<List<AdminLogin>> fetchAdmins(String companyId);
  Future<dynamic> deleteAdmin(int adminId);
  Future<OtpResponse> sendOtp(OtpResponse payload);
  Future<AuthSession> verifyOtp(String mobileNo, String otp, {String? deviceDetails});
}
