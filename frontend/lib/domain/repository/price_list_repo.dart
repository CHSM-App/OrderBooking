import 'package:order_booking_app/domain/models/price_list.dart';

abstract class PriceListRepository {
  /// The last lists saved on this device (for pricing orders offline).
  Future<List<PriceList>> cached();

  /// From the server; also refreshes the device copy.
  Future<List<PriceList>> fetch();

  /// Admin. Adds when [list] has no id, else replaces it.
  Future<void> save(PriceList list);

  /// Admin. Its shops go back to plain unit prices.
  Future<void> delete(int priceListId);
}
