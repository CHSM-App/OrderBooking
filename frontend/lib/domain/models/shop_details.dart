import 'package:json_annotation/json_annotation.dart';

part 'shop_details.g.dart';

@JsonSerializable()
class ShopDetails {
  final String? localId;

  @JsonKey(name: 'shop_id')
  final int? shopId;

  @JsonKey(name: 'shop_name')
  final String? shopName;

  @JsonKey(name: 'owner_name')
  final String? ownerName;

  @JsonKey(name: 'address')
  final String? address;

  @JsonKey(name: 'mobile_no')
  final String? mobileNo;

  @JsonKey(name: 'email')
  final String? email;

  @JsonKey(name: 'region_id')
  final int? regionId;

  @JsonKey(name: 'created_by')
  final int? createdBy;

  @JsonKey(name: 'latitude')
  final double? latitude;

  @JsonKey(name: 'longitude')
  final double? longitude;

  @JsonKey(name: 'shop_selfie')
  final String? shopSelfie;

  @JsonKey(name: 'isSynced')
  final bool isSynced;

  @JsonKey(name: 'updatedAt')
  final DateTime? updatedAt;

  @JsonKey(name: 'company_id')
  final String companyId;

  @JsonKey(name: 'region_name')
  final String? regionName;

  @JsonKey(name : 'sync_Action')
  final String? syncAction;

  @JsonKey(name: 'is_deleted')
  final bool? isDeleted;

  /// This phone's copy only: why the server refused the queued shop.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? syncError;

  @JsonKey(name: 'type')
  final int? type;

  // Billing fields (backend migration 016). state_code comes from the GSTIN
  // on the server; credit limit and opening balance are set by the admin.
  @JsonKey(name: 'gstin')
  final String? gstin;

  @JsonKey(name: 'state_code', includeToJson: false)
  final String? stateCode;

  @JsonKey(name: 'pincode')
  final String? pincode;

  @JsonKey(name: 'credit_limit')
  final double? creditLimit;

  @JsonKey(name: 'opening_balance')
  final double? openingBalance;

  @JsonKey(name: 'opening_balance_date')
  final String? openingBalanceDate;

  /// The shop's price list (admin sets it); null = plain unit prices.
  @JsonKey(name: 'price_list_id')
  final int? priceListId;

  /// The distributor (a type-2 outlet) that supplies this shop (Phase 9).
  @JsonKey(name: 'distributor_id')
  final int? distributorId;

  // Optional (backend migration 038). whatsapp_no is apart from mobile_no,
  // the calling number.
  @JsonKey(name: 'whatsapp_no')
  final String? whatsappNo;

  @JsonKey(name: 'fssai_no')
  final String? fssaiNo;

  @JsonKey(name: 'licence_no')
  final String? licenceNo;

  ShopDetails({
    this.whatsappNo,
    this.fssaiNo,
    this.licenceNo,
    this.priceListId,
    this.distributorId,
    this.gstin,
    this.stateCode,
    this.pincode,
    this.creditLimit,
    this.openingBalance,
    this.openingBalanceDate,
    this.isDeleted,
    this.syncAction,
    this.syncError,
    this.localId,
    this.shopId,
    this.shopName,
    this.ownerName,
    this.address,
    this.mobileNo,
    this.email,
    this.regionId,
    this.regionName,
    this.createdBy,
    this.latitude,
    this.longitude,
    this.shopSelfie,
    this.isSynced = false,
    this.updatedAt,
    required this.companyId,
    this.type
  });

  /// FROM API JSON
  factory ShopDetails.fromJson(Map<String, dynamic> json) =>
      _$ShopDetailsFromJson(json);

  /// TO API JSON
  Map<String, dynamic> toJson() => _$ShopDetailsToJson(this);

  // 🔁 copyWith left exactly as requested
  ShopDetails copyWith({
    String? localId,
    int? shopId,
    String? shopName,
    String? ownerName,
    String? address,
    String? mobileNo,
    String? email,
    int? regionId,
    String? regionName,
    int? createdBy,
    int? type,
    double? latitude,
    double? longitude,
    String? shopSelfie,
    bool? isSynced,
    DateTime? updatedAt,
    String? syncAction,
    bool? isDeleted
  }) {
    return ShopDetails(
      syncAction: syncAction?? this.syncAction,
      isDeleted: isDeleted?? this.isDeleted,
      localId: localId ?? this.localId, 
      shopId: shopId ?? this.shopId,
      shopName: shopName ?? this.shopName,
      ownerName: ownerName ?? this.ownerName,
      address: address ?? this.address,
      mobileNo: mobileNo ?? this.mobileNo,
      email: email ?? this.email,
      regionId: regionId ?? this.regionId,
      regionName: regionName ?? this.regionName,
      createdBy: createdBy ?? this.createdBy,
          type: type ?? this.type,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      shopSelfie: shopSelfie ?? this.shopSelfie,
      isSynced: isSynced ?? this.isSynced,
      updatedAt: updatedAt ?? this.updatedAt,
      companyId: companyId,
      gstin: gstin,
      stateCode: stateCode,
      pincode: pincode,
      creditLimit: creditLimit,
      openingBalance: openingBalance,
      openingBalanceDate: openingBalanceDate,
      priceListId: priceListId,
      distributorId: distributorId,
      whatsappNo: whatsappNo,
      fssaiNo: fssaiNo,
      licenceNo: licenceNo,
    );
  }
}
