// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'price_list.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PriceList _$PriceListFromJson(Map<String, dynamic> json) => PriceList(
  priceListId: (json['price_list_id'] as num?)?.toInt(),
  name: json['name'] as String,
  adjustPct: (json['adjust_pct'] as num?)?.toDouble(),
  items:
      (json['items'] as List<dynamic>?)
          ?.map((e) => PriceListItem.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

Map<String, dynamic> _$PriceListToJson(PriceList instance) => <String, dynamic>{
  'name': instance.name,
  'adjust_pct': instance.adjustPct,
  'items': instance.items.map((e) => e.toJson()).toList(),
};

PriceListItem _$PriceListItemFromJson(Map<String, dynamic> json) =>
    PriceListItem(
      subItemId: (json['sub_item_id'] as num).toInt(),
      price: (json['price'] as num).toDouble(),
    );

Map<String, dynamic> _$PriceListItemToJson(PriceListItem instance) =>
    <String, dynamic>{
      'sub_item_id': instance.subItemId,
      'price': instance.price,
    };
