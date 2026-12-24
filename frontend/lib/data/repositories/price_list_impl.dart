import 'dart:convert';

import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/domain/repository/price_list_repo.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// api/price-lists, with the last copy in shared_preferences so the order
/// form can price a shop's lines offline.
class PriceListImpl implements PriceListRepository {
  static const _key = 'price_lists';

  final ApiService api;
  PriceListImpl(this.api);

  @override
  Future<List<PriceList>> cached() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return [];
      return [for (final j in jsonDecode(raw) as List) PriceList.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return []; // unreadable copy: treat as none
    }
  }

  @override
  Future<List<PriceList>> fetch() async {
    final lists = await api.getPriceLists();
    // toJson leaves out the id (it is not sent on save); the copy needs it.
    final json = [for (final l in lists) l.toJson()..['price_list_id'] = l.priceListId];
    (await SharedPreferences.getInstance()).setString(_key, jsonEncode(json));
    return lists;
  }

  @override
  Future<void> save(PriceList list) async {
    final id = list.priceListId;
    if (id == null) {
      await api.addPriceList(list.toJson());
    } else {
      await api.updatePriceList(id, list.toJson());
    }
  }

  @override
  Future<void> delete(int priceListId) => api.deletePriceList(priceListId);
}
