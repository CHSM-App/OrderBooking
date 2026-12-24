import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/domain/repository/price_list_repo.dart';

class PriceListUsecase {
  final PriceListRepository repository;
  PriceListUsecase(this.repository);

  Future<List<PriceList>> cached() => repository.cached();
  Future<List<PriceList>> fetch() => repository.fetch();
  Future<void> save(PriceList list) => repository.save(list);
  Future<void> delete(int priceListId) => repository.delete(priceListId);
}
