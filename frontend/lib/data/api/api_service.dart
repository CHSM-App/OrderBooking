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
import 'package:order_booking_app/domain/models/invoice.dart';
import 'package:order_booking_app/domain/models/ledger.dart';
import 'package:order_booking_app/domain/models/live_location.dart';
import 'package:order_booking_app/domain/models/otp_response.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/domain/models/product.dart';
import 'package:order_booking_app/domain/models/product_response.dart';
import 'package:order_booking_app/domain/models/product_data.dart';
import 'package:order_booking_app/domain/models/region.dart';
import 'package:order_booking_app/domain/models/shop_details.dart';
import 'package:order_booking_app/domain/models/stock.dart';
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
    @Part(name: "whatsapp_no") String? whatsappNo,
    @Part(name: "fssai_no") String? fssaiNo,
    @Part(name: "licence_no") String? licenceNo,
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
  /// Query: delivered, stage (open | credit | completed), from, to, region, type, status, q, limit, offset (no limit: every order).
  Future<List<Order>> getOrderList(@Queries() Map<String, dynamic> query);

  @GET("api/orders/mine")
  Future<List<Order>> getOrders();

  /// Order.localOrderId makes an offline retry return the first order (200).
  @POST("api/orders")
  Future<dynamic> addOrder(@Body() Order order);

  /// Body: { reason }. Admins any order; employees their own.
  @POST("api/orders/{id}/cancel")
  Future<dynamic> cancelOrder(@Path("id") int orderId, @Body() Map<String, dynamic> body);

  /// Body: { delivery_date: 'YYYY-MM-DD' | null }. Admins any open order; employees their own.
  @POST("api/orders/{id}/delivery-date")
  Future<dynamic> setDeliveryDate(@Path("id") int orderId, @Body() Map<String, dynamic> body);

  /// Open orders to deliver from today: [{ delivery_date, orders, shops }] (admin: the company).
  @GET("api/orders/delivery-days")
  Future<dynamic> getDeliveryDays();

  // ── Invoices (FEATURE_PLAN Phase 2) ─────────────────────────────────────
  /// Query: from, to, shop_id, employee_id, region_id, status. Employees get their own.
  @GET("api/invoices")
  Future<List<Invoice>> getInvoices(@Queries() Map<String, dynamic> query);

  @GET("api/invoices/{id}")
  Future<Invoice> getInvoice(@Path("id") int invoiceId);

  /// Admin: invoice a booked order. Body: { order_id, lines?, supply_type?, charges? }.
  @POST("api/invoices")
  Future<dynamic> createInvoice(@Body() Map<String, dynamic> body);

  /// Van sale at the shop (offline safe on client_invoice_id).
  @POST("api/invoices/van")
  Future<dynamic> createVanInvoice(@Body() Map<String, dynamic> body);

  @POST("api/invoices/{id}/cancel")
  Future<dynamic> cancelInvoice(@Path("id") int invoiceId, @Body() Map<String, dynamic> body);

  @POST("api/invoices/{id}/printed")
  Future<dynamic> markInvoicePrinted(@Path("id") int invoiceId);

  /// { series, fy, last_seq }; binds the van series to this phone on first use.
  @GET("api/invoices/series")
  Future<dynamic> getVanSeries(@Query("device_id") String deviceId);

  /// Admin. Body: { employee_id }.
  @POST("api/invoices/series/release")
  Future<dynamic> releaseVanSeries(@Body() Map<String, dynamic> body);

  /// A field user moves their own series to this phone. Body: { device_id }.
  @POST("api/invoices/series/claim")
  Future<dynamic> claimVanSeries(@Body() Map<String, dynamic> body);

  // ── Shop accounts (FEATURE_PLAN Phase 4) ─────────────────────────────────
  /// Query: shop_id, employee_id, from, to, status. Employees get their own.
  @GET("api/receipts")
  Future<List<Receipt>> getReceipts(@Queries() Map<String, dynamic> query);

  @GET("api/receipts/{id}")
  Future<Receipt> getReceipt(@Path("id") int receiptId);

  /// Offline safe on client_receipt_id (field staff number it from the phone).
  @POST("api/receipts")
  Future<dynamic> createReceipt(@Body() Map<String, dynamic> body);

  @POST("api/receipts/{id}/cancel")
  Future<dynamic> cancelReceipt(@Path("id") int receiptId, @Body() Map<String, dynamic> body);

  /// Query: shop_id, invoice_id, from, to, status.
  @GET("api/credit-notes")
  Future<List<CreditNote>> getCreditNotes(@Queries() Map<String, dynamic> query);

  @GET("api/credit-notes/{id}")
  Future<CreditNote> getCreditNote(@Path("id") int cnId);

  @POST("api/credit-notes")
  Future<dynamic> createCreditNote(@Body() Map<String, dynamic> body);

  @POST("api/credit-notes/{id}/cancel")
  Future<dynamic> cancelCreditNote(@Path("id") int cnId, @Body() Map<String, dynamic> body);

  /// Query: from, to.
  @GET("api/shops/{id}/ledger")
  Future<ShopStatement> getShopLedger(@Path("id") int shopId, @Queries() Map<String, dynamic> query);

  /// Admin. Query: region_id, employee_id.
  @GET("api/outstanding")
  Future<List<OutstandingShop>> getOutstanding(@Queries() Map<String, dynamic> query);

  // ── Stock and purchases (FEATURE_PLAN Phase 5; admin) ────────────────────
  @GET("api/stock")
  Future<StockSummary> getStock();

  @GET("api/stock/low")
  Future<List<StockUnit>> getLowStock();

  /// Query: from, to, sub_item_id.
  @GET("api/stock/movements")
  Future<StockBook> getStockBook(@Queries() Map<String, dynamic> query);

  /// Query: sub_item_id, days.
  @GET("api/stock/batches")
  Future<List<StockBatch>> getBatches(@Queries() Map<String, dynamic> query);

  /// Body: { sub_item_id, mode: opening | count | damage, qty, batch_id?, note? }.
  @POST("api/stock/adjust")
  Future<dynamic> adjustStock(@Body() Map<String, dynamic> body);

  // ── Van stock (migration 039) ────────────────────────────────────────────
  /// Admin: every van ever loaded.
  @GET("api/van-stock")
  Future<dynamic> getVans();

  /// One van's day (admin, or the field user for their own). Query: date.
  @GET("api/van-stock/{empId}")
  Future<StockBook> getVanBook(@Path("empId") int empId, @Queries() Map<String, dynamic> query);

  /// Admin. Body: { mode: load | unload | count, lines: [{ sub_item_id, qty }], note? }.
  @POST("api/van-stock/{empId}")
  Future<dynamic> moveVanStock(@Path("empId") int empId, @Body() Map<String, dynamic> body);

  @GET("api/purchases")
  Future<List<Purchase>> getPurchases(@Queries() Map<String, dynamic> query);

  @GET("api/purchases/suppliers")
  Future<dynamic> getSuppliers();

  @GET("api/purchases/{id}")
  Future<Purchase> getPurchase(@Path("id") int purchaseId);

  @POST("api/purchases")
  Future<dynamic> createPurchase(@Body() Map<String, dynamic> body);

  @PUT("api/purchases/{id}")
  Future<dynamic> updatePurchase(@Path("id") int purchaseId, @Body() Map<String, dynamic> body);

  @DELETE("api/purchases/{id}")
  Future<dynamic> deletePurchase(@Path("id") int purchaseId);

  // ── Reports, GST, audit, expenses (FEATURE_PLAN Phase 6) ─────────────────
  @GET("api/reports/dashboard")
  Future<dynamic> getDashboard();

  /// Query: by, from, to.
  @GET("api/reports/sales")
  Future<dynamic> getSalesReport(@Queries() Map<String, dynamic> query);

  @GET("api/reports/collections")
  Future<dynamic> getCollectionsReport(@Queries() Map<String, dynamic> query);

  @GET("api/reports/profit")
  Future<dynamic> getProfitReport(@Queries() Map<String, dynamic> query);

  @GET("api/gst/pack")
  Future<dynamic> getGstPack(@Query("month") String month);

  /// Body: the GSTR-2B JSON as downloaded from the portal.
  @POST("api/gst/gstr2b")
  Future<dynamic> reconcileGstr2b(@Query("month") String month, @Body() Map<String, dynamic> portalJson);

  /// Query: entity, from, to.
  @GET("api/audit")
  Future<dynamic> getAudit(@Queries() Map<String, dynamic> query);

  /// Query: status, employee_id, from, to.
  @GET("api/expenses")
  Future<dynamic> getExpenses(@Queries() Map<String, dynamic> query);

  @GET("api/expenses/travel")
  Future<dynamic> getTravelAllowance(@Query("date") String date);

  @MultiPart()
  @POST("api/expenses")
  Future<dynamic> createExpense(
    @Part(name: "claim_date") String claimDate,
    @Part(name: "type") String type,
    @Part(name: "amount") String? amount,
    @Part(name: "description") String? description,
    @Part(name: "client_claim_id") String clientClaimId,
    @Part(name: "image") File? image,
  );

  /// Admin. Body: { status: approved | rejected, note? }.
  @POST("api/expenses/{id}/decide")
  Future<dynamic> decideExpense(@Path("id") int claimId, @Body() Map<String, dynamic> body);

  /// Daily expenses (migration 043). scope: mine (a field user's own, the
  /// owner in field mode too) | office (the owner's; lists the company's).
  /// Query: from, to. { expenses, titles }.
  @GET("api/daily-expenses/{scope}")
  Future<dynamic> getDailyExpenses(@Path("scope") String scope, @Queries() Map<String, dynamic> query);

  /// Body: { title, amount, client_id }.
  @POST("api/daily-expenses/{scope}")
  Future<dynamic> addDailyExpense(@Path("scope") String scope, @Body() Map<String, dynamic> body);

  // ── Platform (FEATURE_PLAN Phase 7) ──────────────────────────────────────
  /// Newest 100 for me. Query: unread=1.
  @GET("api/notifications")
  Future<dynamic> getNotifications(@Queries() Map<String, dynamic> query);

  /// Body: { ids? } (none = all).
  @POST("api/notifications/read")
  Future<dynamic> readNotifications(@Body() Map<String, dynamic> body);

  /// Body: { token } (this phone's FCM token). { push }: false = the server sends no pushes.
  @POST("api/notifications/token")
  Future<dynamic> savePushToken(@Body() Map<String, dynamic> body);

  /// { version, accepted, url }.
  @GET("api/account/terms")
  Future<dynamic> getTerms();

  @POST("api/account/terms/accept")
  Future<dynamic> acceptTerms(@Body() Map<String, dynamic> body);

  @GET("api/account/deletion")
  Future<dynamic> getDeletionRequest();

  /// Body: { reason?, confirm: 'DELETE' }. Owner only.
  @POST("api/account/deletion")
  Future<dynamic> requestDeletion(@Body() Map<String, dynamic> body);

  @POST("api/account/deletion/cancel")
  Future<dynamic> cancelDeletion(@Body() Map<String, dynamic> body);

  // ── Retailer ordering link and quotations (FEATURE_PLAN Phase 8) ────────
  /// { url (null when off), has_mobile } (admin).
  @GET("api/shops/{id}/portal-link")
  Future<dynamic> getPortalLink(@Path("id") int shopId);

  /// A new link: the old one stops working.
  @POST("api/shops/{id}/portal-link")
  Future<dynamic> newPortalLink(@Path("id") int shopId, @Body() Map<String, dynamic> body);

  @DELETE("api/shops/{id}/portal-link")
  Future<dynamic> deletePortalLink(@Path("id") int shopId);

  /// Query: status = pending | accepted | rejected | cancelled | all.
  @GET("api/portal-orders")
  Future<dynamic> getPortalOrders(@Queries() Map<String, dynamic> query);

  /// Body: { employee_id? }.
  @POST("api/portal-orders/{id}/accept")
  Future<dynamic> acceptPortalOrder(@Path("id") int id, @Body() Map<String, dynamic> body);

  /// Body: { reason? }.
  @POST("api/portal-orders/{id}/reject")
  Future<dynamic> rejectPortalOrder(@Path("id") int id, @Body() Map<String, dynamic> body);

  /// Query: status = open | converted | cancelled, shop_id.
  @GET("api/quotations")
  Future<dynamic> getQuotations(@Queries() Map<String, dynamic> query);

  /// Body: an order (as POST api/orders) plus valid_until.
  @POST("api/quotations")
  Future<dynamic> createQuotation(@Body() Map<String, dynamic> body);

  @POST("api/quotations/{id}/convert")
  Future<dynamic> convertQuotation(@Path("id") int id, @Body() Map<String, dynamic> body);

  @POST("api/quotations/{id}/cancel")
  Future<dynamic> cancelQuotation(@Path("id") int id, @Body() Map<String, dynamic> body);

  // ── Distribution (FEATURE_PLAN Phase 9) ─────────────────────────────────
  /// { schemes, units }: the live ones, for the order form.
  @GET("api/schemes/active")
  Future<dynamic> getActiveSchemes();

  @GET("api/schemes")
  Future<dynamic> getSchemes();

  @POST("api/schemes")
  Future<dynamic> saveScheme(@Body() Map<String, dynamic> body);

  @DELETE("api/schemes/{id}")
  Future<dynamic> deleteScheme(@Path("id") int id);

  @GET("api/beats")
  Future<dynamic> getBeats();

  @GET("api/beats/today")
  Future<dynamic> getTodayBeats();

  @POST("api/beats")
  Future<dynamic> saveBeat(@Body() Map<String, dynamic> body);

  @DELETE("api/beats/{id}")
  Future<dynamic> deleteBeat(@Path("id") int id);

  /// Query: from, to, employee_id.
  @GET("api/reports/beats")
  Future<dynamic> getBeatReport(@Queries() Map<String, dynamic> query);

  /// Query: month (YYYY-MM).
  @GET("api/targets")
  Future<dynamic> getTargets(@Queries() Map<String, dynamic> query);

  @GET("api/targets/mine")
  Future<dynamic> getMyTarget(@Queries() Map<String, dynamic> query);

  @PUT("api/targets")
  Future<dynamic> saveTarget(@Body() Map<String, dynamic> body);

  @DELETE("api/targets/{id}")
  Future<dynamic> deleteTarget(@Path("id") int id);

  // ── Staff without the app: the admin's attendance register ──────────────
  @POST("api/staff")
  Future<dynamic> addStaff(@Body() Map<String, dynamic> body);

  @PUT("api/staff/{id}")
  Future<dynamic> updateStaff(@Path("id") int id, @Body() Map<String, dynamic> body);

  /// Query: date (YYYY-MM-DD).
  @GET("api/staff/attendance")
  Future<dynamic> getStaffAttendance(@Queries() Map<String, dynamic> query);

  @PUT("api/staff/attendance")
  Future<dynamic> saveStaffAttendance(@Body() Map<String, dynamic> body);

  /// Query: month (YYYY-MM).
  @GET("api/staff/attendance/report")
  Future<dynamic> getStaffAttendanceReport(@Queries() Map<String, dynamic> query);

  @POST("api/orders/{id}/approve")
  Future<dynamic> approveOrder(@Path("id") int id, @Body() Map<String, dynamic> body);

  @POST("api/orders/{id}/reject")
  Future<dynamic> rejectOrder(@Path("id") int id, @Body() Map<String, dynamic> body);

  /// Query: from, to.
  @GET("api/reports/distributors")
  Future<dynamic> getDistributorReport(@Queries() Map<String, dynamic> query);

  /// Query: from, to. Admin all; field users the ones they deliver.
  @GET("api/dispatches")
  Future<dynamic> getDispatches(@Queries() Map<String, dynamic> query);

  @GET("api/dispatches/ready")
  Future<dynamic> getDispatchReady();

  @POST("api/dispatches")
  Future<dynamic> createDispatch(@Body() Map<String, dynamic> body);

  @GET("api/dispatches/{id}")
  Future<dynamic> getDispatch(@Path("id") int id);

  @POST("api/dispatches/{id}/invoices/{invoiceId}/deliver")
  Future<dynamic> deliverDispatchInvoice(@Path("id") int id, @Path("invoiceId") int invoiceId, @Body() Map<String, dynamic> body);

  @POST("api/dispatches/{id}/invoices/{invoiceId}/pod")
  @MultiPart()
  Future<dynamic> uploadPod(@Path("id") int id, @Path("invoiceId") int invoiceId, @Part(name: "image") File image);

  @DELETE("api/dispatches/{id}/invoices/{invoiceId}")
  Future<dynamic> removeDispatchInvoice(@Path("id") int id, @Path("invoiceId") int invoiceId);

  @POST("api/dispatches/{id}/close")
  Future<dynamic> closeDispatch(@Path("id") int id, @Body() Map<String, dynamic> body);

  // ── Price lists (FEATURE_PLAN Phase 1) ──────────────────────────────────
  @GET("api/price-lists")
  Future<List<PriceList>> getPriceLists();

  @POST("api/price-lists")
  Future<dynamic> addPriceList(@Body() Map<String, dynamic> body);

  @PUT("api/price-lists/{id}")
  Future<dynamic> updatePriceList(@Path("id") int priceListId, @Body() Map<String, dynamic> body);

  @DELETE("api/price-lists/{id}")
  Future<dynamic> deletePriceList(@Path("id") int priceListId);

  @POST("api/orders/deliver")
  Future<dynamic> markDelivered(@Body() dynamic payload); // [{order_id, delivered_on}]
}
