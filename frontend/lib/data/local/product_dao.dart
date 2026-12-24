import 'package:order_booking_app/data/DB/app_database.dart';
import 'package:order_booking_app/domain/models/product.dart';

/// The device copy of the catalogue: products and their units (pack sizes),
/// for offline ordering. The server owns the catalogue (products are only
/// created online), so each sync replaces the copy as a whole.
class ProductDao {
  /// Replaces the whole catalogue in one transaction.
  Future<void> replaceAll(List<Product> products) async {
    final db = await AppDatabase.database;
    await db.transaction((txn) async {
      await txn.delete('product_subtypes');
      await txn.delete('products');
      final batch = txn.batch();
      for (final p in products) {
        batch.insert('products', {
          'local_id': 'server-${p.productId}',
          'product_id': p.productId,
          'product_name': p.productName,
          'quantity_per_box': p.quantityPerBox,
          'created_by': p.createdBy,
          'company_id': p.companyId,
          'hsn_code': p.hsnCode,
          'tax_rate': p.taxRate,
          'price_inclusive_tax': p.priceInclusiveTax ? 1 : 0,
          'is_synced': 1,
          'updated_at': DateTime.now().toIso8601String(),
        });
        for (final u in p.subtypes) {
          batch.insert('product_subtypes', {
            'local_id': 'server-${u.subItemId}',
            'product_local_id': 'server-${p.productId}',
            'server_product_id': p.productId,
            'server_sub_item_id': u.subItemId,
            'measuring_unit': u.measuringUnit,
            'available_unit': u.availableUnit,
            'price': u.price,
            'quantity_per_box': u.quantityPerBox,
            'mrp': u.mrp,
            'barcode': u.barcode,
            'stock_qty': u.stockQty,
            'low_stock_threshold': u.lowStockThreshold,
            'is_synced': 1,
          });
        }
      }
      await batch.commit(noResult: true);
    });
  }

  /// Every product, by name, with its units.
  Future<List<Product>> getAllProducts() async {
    final db = await AppDatabase.database;
    final rows = await db.query('products', orderBy: 'product_name ASC');
    final unitRows = await db.query('product_subtypes', where: 'is_deleted = 0', orderBy: 'server_sub_item_id');
    final unitsOf = <int, List<ProductSubType>>{};
    for (final u in unitRows) {
      final pid = u['server_product_id'] as int?;
      if (pid == null) continue;
      (unitsOf[pid] ??= []).add(ProductSubType(
        subItemId: u['server_sub_item_id'] as int?,
        measuringUnit: u['measuring_unit'] as String?,
        availableUnit: (u['available_unit'] as num?)?.toDouble(),
        price: (u['price'] as num?)?.toDouble(),
        quantityPerBox: u['quantity_per_box'] as int?,
        mrp: (u['mrp'] as num?)?.toDouble(),
        barcode: u['barcode'] as String?,
        stockQty: (u['stock_qty'] as num?)?.toDouble(),
        lowStockThreshold: (u['low_stock_threshold'] as num?)?.toDouble(),
        isSynced: true,
      ));
    }
    return [
      for (final row in rows)
        Product(
          productId: row['product_id'] as int?,
          productName: row['product_name'] as String?,
          quantityPerBox: row['quantity_per_box'] as int?,
          createdBy: row['created_by'] as int?,
          companyId: row['company_id'] as String?,
          hsnCode: row['hsn_code'] as String?,
          taxRate: (row['tax_rate'] as num?)?.toDouble(),
          priceInclusiveTax: row['price_inclusive_tax'] == 1,
          subtypes: unitsOf[row['product_id']] ?? const [],
          localId: row['local_id'] as String?,
          isSynced: true,
          updatedAt: row['updated_at'] != null ? DateTime.parse(row['updated_at'] as String) : null,
        ),
    ];
  }
}
