// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'shop_details.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ShopDetails _$ShopDetailsFromJson(Map<String, dynamic> json) => ShopDetails(
  whatsappNo: json['whatsapp_no'] as String?,
  fssaiNo: json['fssai_no'] as String?,
  licenceNo: json['licence_no'] as String?,
  priceListId: (json['price_list_id'] as num?)?.toInt(),
  distributorId: (json['distributor_id'] as num?)?.toInt(),
  gstin: json['gstin'] as String?,
  stateCode: json['state_code'] as String?,
  pincode: json['pincode'] as String?,
  creditLimit: (json['credit_limit'] as num?)?.toDouble(),
  openingBalance: (json['opening_balance'] as num?)?.toDouble(),
  openingBalanceDate: json['opening_balance_date'] as String?,
  isDeleted: json['is_deleted'] as bool?,
  syncAction: json['sync_Action'] as String?,
  localId: json['localId'] as String?,
  shopId: (json['shop_id'] as num?)?.toInt(),
  shopName: json['shop_name'] as String?,
  ownerName: json['owner_name'] as String?,
  address: json['address'] as String?,
  mobileNo: json['mobile_no'] as String?,
  email: json['email'] as String?,
  regionId: (json['region_id'] as num?)?.toInt(),
  regionName: json['region_name'] as String?,
  createdBy: (json['created_by'] as num?)?.toInt(),
  latitude: (json['latitude'] as num?)?.toDouble(),
  longitude: (json['longitude'] as num?)?.toDouble(),
  shopSelfie: json['shop_selfie'] as String?,
  isSynced: json['isSynced'] as bool? ?? false,
  updatedAt: json['updatedAt'] == null
      ? null
      : DateTime.parse(json['updatedAt'] as String),
  companyId: json['company_id'] as String,
  type: (json['type'] as num?)?.toInt(),
);

Map<String, dynamic> _$ShopDetailsToJson(ShopDetails instance) =>
    <String, dynamic>{
      'localId': instance.localId,
      'shop_id': instance.shopId,
      'shop_name': instance.shopName,
      'owner_name': instance.ownerName,
      'address': instance.address,
      'mobile_no': instance.mobileNo,
      'email': instance.email,
      'region_id': instance.regionId,
      'created_by': instance.createdBy,
      'latitude': instance.latitude,
      'longitude': instance.longitude,
      'shop_selfie': instance.shopSelfie,
      'isSynced': instance.isSynced,
      'updatedAt': instance.updatedAt?.toIso8601String(),
      'company_id': instance.companyId,
      'region_name': instance.regionName,
      'sync_Action': instance.syncAction,
      'is_deleted': instance.isDeleted,
      'type': instance.type,
      'gstin': instance.gstin,
      'pincode': instance.pincode,
      'credit_limit': instance.creditLimit,
      'opening_balance': instance.openingBalance,
      'opening_balance_date': instance.openingBalanceDate,
      'price_list_id': instance.priceListId,
      'distributor_id': instance.distributorId,
      'whatsapp_no': instance.whatsappNo,
      'fssai_no': instance.fssaiNo,
      'licence_no': instance.licenceNo,
    };
