import 'dart:io';

import 'package:dio/dio.dart';
import 'package:order_booking_app/core/constant.dart';
import 'package:order_booking_app/domain/models/attendance.dart';
import 'package:order_booking_app/domain/models/auth_session.dart';
import 'package:order_booking_app/domain/models/checkin_status.dart';
import 'package:order_booking_app/domain/models/company_settings.dart';
import 'package:order_booking_app/domain/models/employee.dart';
import 'package:order_booking_app/domain/models/employeeMap.dart';
import 'package:order_booking_app/domain/models/login_details.dart';
import 'package:order_booking_app/domain/models/login_info.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/domain/models/employee_visit.dart';
import 'package:order_booking_app/domain/models/live_location.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/product_response.dart';
import 'package:order_booking_app/domain/models/product_data.dart';
import 'package:order_booking_app/domain/models/region.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/models/token_response.dart';
import 'package:order_booking_app/domain/models/visite.dart';
import 'package:retrofit/retrofit.dart';
part 'api_service.g.dart';

/// The RetailPulse API (backend/src/routes). The company and the signed-in
/// user always come from the access token, so no endpoint takes a company id.
@RestApi(baseUrl: baseUrl)
abstract class ApiService {
  factory ApiService(Dio dio, {String baseUrl}) = _ApiService;

  @GET("api/health")
  Future<HttpResponse> checkHealth();

  // ── Auth ────────────────────────────────────────────────────────────────
  @POST("api/auth/otp/send")
  Future<OtpResponse> sendOtp(@Body() OtpResponse otpRequest);

  @POST("api/auth/otp/verify")
  Future<AuthSession> verifyOtp(@Body() Map<String, dynamic> body);

  /// [authorization] is "Bearer <signupToken>" from verifyOtp.
  @POST("api/auth/register")
  Future<dynamic> register(@Header("Authorization") String authorization, @Body() Map<String, dynamic> body);

  @POST("api/auth/refresh")
  Future<TokenResponse> refreshAccessToken(@Body() TokenResponse tokenResponse);

  @POST("api/auth/logout")
  Future<dynamic> logOut(@Body() TokenResponse tokenResponse);

  @GET("api/auth/me")
  Future<LoginInfo> me();

  // ── Admins ──────────────────────────────────────────────────────────────
  @GET("api/admins/me")
  Future<List<AdminLogin>> fetchAdminDetails();

  @PUT("api/admins/me")
  Future<dynamic> updateMyAdminDetails(@Body() Map<String, dynamic> body);

  @GET("api/admins")
  Future<List<AdminLogin>> fetchAdmins();

  @POST("api/admins")
  Future<dynamic> addAdmin(@Body() Map<String, dynamic> body);

  @PUT("api/admins/{id}")
  Future<dynamic> updateAdmin(@Path("id") int adminId, @Body() Map<String, dynamic> body);

  @DELETE("api/admins/{id}")
  Future<dynamic> deleteAdmin(@Path("id") int adminId);

  // ── Employees ───────────────────────────────────────────────────────────
  @GET("api/employees")
  Future<List<EmployeeLogin>> getEmployeeList();

  @GET("api/employees/me")
  Future<List<EmployeeLogin>> fetchMyEmployeeInfo();

  @GET("api/employees/mobile-check")
  Future<dynamic> checkMobileExists(@Query("mobile") String mobile, @Query("exclude_emp_id") int excludeEmpId);

  @GET("api/employees/{id}")
  Future<List<EmployeeLogin>> fetchEmployeeDetails(@Path("id") int empId);

  @POST("api/employees")
  Future<dynamic> addEmployee(@Body() EmployeeLogin employeeLogin);

  @PUT("api/employees/{id}")
  Future<dynamic> updateEmployee(@Path("id") int empId, @Body() EmployeeLogin employeeLogin);

  /// Deactivates an active employee, re-activates a deactivated one.
  @POST("api/employees/{id}/toggle-active")
  Future<dynamic> toggleEmployeeActive(@Path("id") int empId);

  @MultiPart()
  @POST("api/employees/{id}/id-proof")
  Future<dynamic> uploadEmployeeIdProof(@Path("id") int empId, @Part(name: "image") File image);

  @GET("api/employees/{id}/attendance")
  Future<List<CheckInStatusRequest>> getAttendance(@Path("id") int empId);

  @GET("api/employees/{id}/visits")
  Future<List<EmployeeMap>> getEmployeeVisit(@Path("id") int empId);

  @GET("api/employees/{id}/visit-points")
  Future<List<EmployeeVisit>> getEmployeeVisits(@Path("id") int empId);

  @GET("api/employees/{id}/visit-orders")
  Future<List<EmployeeVisit>> getEmployeeVisitLocation(@Path("id") int empId);

  // ── Attendance ──────────────────────────────────────────────────────────
  @POST("api/attendance/check-in")
  Future<CheckInStatusRequest> checkIn(@Body() Map<String, dynamic> body);

  @POST("api/attendance/check-out")
  Future<CheckInStatusRequest> checkOut(@Body() Map<String, dynamic> body);

  @GET("api/attendance/today")
  Future<List<CheckInStatusRequest>> fetchTodayAttendance();

  @GET("api/attendance/report")
  Future<List<AttendanceReport>> getAttendanceReport();

  /// Background location while punched in: {"points": [{latitude, longitude,
  /// accuracy, recorded_at}]}. Answers {tracking, accepted}; tracking=false
  /// means the server has no open check-in, so the tracker should stop.
  @POST("api/attendance/track")
  Future<dynamic> trackLocation(@Body() Map<String, dynamic> body);

  /// Admin live map: everyone punched in at their latest position.
  @GET("api/attendance/live")
  Future<List<LiveLocation>> liveLocations();

  // ── Visits ──────────────────────────────────────────────────────────────
  @POST("api/visits")
  Future<dynamic> addLocation(@Body() VisitPayload visit);

  // ── Regions ─────────────────────────────────────────────────────────────
  @GET("api/regions")
  Future<List<Region>> fetchRegionList();

  @POST("api/regions")
  Future<dynamic> addRegion(@Body() Region region);

  @PUT("api/regions/{id}")
  Future<dynamic> updateRegion(@Path("id") int regionId, @Body() Region region);

  @DELETE("api/regions/{id}")
  Future<dynamic> deleteRegion(@Path("id") int regionId);

  // ── Shops ───────────────────────────────────────────────────────────────
  @GET("api/shops")
  Future<List<ShopDetails>> getShopList();

  @GET("api/shops/by-region")
  Future<List<ShopDetails>> getEmpShopList(@Query("region_id") int regionId, @Query("type") int type);

  /// [localId] makes an offline retry return the shop created the first time.
  @MultiPart()
  @POST("api/shops")
  Future<dynamic> addShopDetails(
    @Part(name: "localId") String? localId,
    @Part(name: "shop_name") String? shopName,
    @Part(name: "owner_name") String? ownerName,
    @Part(name: "address") String? address,
    @Part(name: "mobile_no") String? mobileNo,
    @Part(name: "email") String? email,
    @Part(name: "region_id") int? regionId,
    @Part(name: "latitude") double? latitude,
    @Part(name: "longitude") double? longitude,
    @Part(name: "type") int? type,
    @Part(name: "gstin") String? gstin,
    @Part(name: "pincode") String? pincode,
    @Part(name: "image") File? image,
  );

  /// Admin edit of a shop's details and billing fields (replaces the set; blank clears).
  @PUT("api/shops/{id}")
  Future<dynamic> updateShop(@Path("id") int shopId, @Body() Map<String, dynamic> body);

  @MultiPart()
  @POST("api/shops/{id}/image")
  Future<dynamic> uploadShopImage(@Path("id") int shopId, @Part(name: "image") File image);

  @DELETE("api/shops/{id}")
  Future<dynamic> deleteShop(@Path("id") int shopId);

  // ── Products ────────────────────────────────────────────────────────────
  @GET("api/products")
  Future<List<Product>> fetchProductList();

  @POST("api/products")
  Future<ProductResponse> addOrUpdateProduct(@Body() Product product);

  @DELETE("api/products/subtypes")
  Future<ProductResponse> deleteProductSubType(@Body() List<int> subItemIds);

  @GET("api/products/report")
  Future<List<ProductData>> productReport();

  // ── Company settings (FEATURE_PLAN Phase 0) ─────────────────────────────
  @GET("api/settings")
  Future<CompanySettings> getSettings();

  /// Company owner only. Returns the saved settings.
  @PUT("api/settings")
  Future<CompanySettings> updateSettings(@Body() Map<String, dynamic> body);

  @MultiPart()
  @PUT("api/settings/logo")
  Future<dynamic> uploadLogo(@Part(name: "image") File image);

  // ── Orders ──────────────────────────────────────────────────────────────
  @GET("api/orders")
  Future<List<Order>> getOrderList();

  @GET("api/orders/mine")
  Future<List<Order>> getOrders();

  /// Order.localOrderId makes an offline retry return the first order (200).
  @POST("api/orders")
  Future<dynamic> addOrder(@Body() Order order);

  @POST("api/orders/deliver")
  Future<dynamic> markDelivered(@Body() dynamic payload); // [{order_id, delivered_on}]
}
