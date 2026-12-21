import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';
import 'package:order_booking_app/domain/repository/login_repo.dart';

class AdminloginUsecase {
  final AdminloginRepository adminloginRepository;

  AdminloginUsecase(this.adminloginRepository);

  Future<dynamic> updateMyAdminDetails(AdminLogin admin) => adminloginRepository.updateMyAdminDetails(admin);

  Future<AuthSession> register(String signupToken, AdminLogin admin) => adminloginRepository.register(signupToken, admin);

  Future<List<AdminLogin>> fetchAdminDetails(String mobileNo) => adminloginRepository.fetchAdminDetails(mobileNo);

  Future<void> logOut(String refreshToken) => adminloginRepository.logoutUser(refreshToken);

  Future<dynamic> addUpdateAdmin(AdminLogin admin) => adminloginRepository.addUpdateAdmin(admin);

  Future<List<AdminLogin>> fetchAdmins(String companyId) => adminloginRepository.fetchAdmins(companyId);

  Future<dynamic> deleteAdmin(int adminId) => adminloginRepository.deleteAdmin(adminId);

  Future<OtpResponse> sendOtp(OtpResponse payload) => adminloginRepository.sendOtp(payload);

  Future<AuthSession> verifyOtp(String mobileNo, String otp) => adminloginRepository.verifyOtp(mobileNo, otp);
}
