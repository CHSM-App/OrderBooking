import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/domain/models/price_list.dart';
import 'package:order_booking_app/domain/usecase/price_list_usecase.dart';

/// The company's price lists: the device copy first (works offline), then the
/// server's. Empty until loaded.
class PriceListViewModel extends StateNotifier<List<PriceList>> {
  final PriceListUsecase usecase;
  PriceListViewModel(this.usecase) : super(const []);

  Future<void> load() async {
    final cached = await usecase.cached();
    if (cached.isNotEmpty && mounted) state = cached;
    try {
      final fresh = await usecase.fetch();
      if (mounted) state = fresh;
    } catch (_) {}
  }

  /// The list with [id], or null (also for a deleted list).
  PriceList? byId(int? id) => id == null ? null : state.where((l) => l.priceListId == id).firstOrNull;

  /// Throws with the server's reason (e.g. a name already in use).
  Future<void> save(PriceList list) async {
    await usecase.save(list);
    state = await usecase.fetch();
  }

  Future<void> delete(int priceListId) async {
    await usecase.delete(priceListId);
    state = await usecase.fetch();
  }
}
