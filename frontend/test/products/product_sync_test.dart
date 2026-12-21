import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/data/api/api_service.dart';
import 'package:order_booking_app/data/local/product_dao.dart';
import 'package:order_booking_app/data/repositories/product_impl.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Answers every request with [body] as JSON.
class _JsonAdapter implements HttpClientAdapter {
  final Object body;
  _JsonAdapter(this.body);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('admin catalog: products from GET api/products reach the list', () async {
    // Exactly what the server returned for retail_dev_db.
    final serverJson = [
      {'product_id': 1, 'product_name': 'Probe Tea', 'product_type': null, 'created_by': 1, 'quantity_per_box': 12, 'subtypes': []},
    ];
    final dio = Dio(BaseOptions(baseUrl: 'http://test/'))..httpClientAdapter = _JsonAdapter(serverJson);
    final repo = ProductImpl(ApiService(dio, baseUrl: 'http://test/'), ProductDao());

    final products = await repo.getAllProducts('C00001');

    expect(products.map((p) => p.productName), contains('Probe Tea'));
  });
}
