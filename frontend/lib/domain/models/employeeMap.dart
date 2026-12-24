import 'package:json_annotation/json_annotation.dart';

part 'employeeMap.g.dart';

@JsonSerializable()
class EmployeeMap {
  final String polyline;
  final int empId;
  final String checkIn;
  final String checkout;
  final double total_distance_km;
  final DateTime checkInDate;
  final DateTime checkOutDate;
  final List<Shop> shops;

  EmployeeMap({
    required this.polyline,
    required this.empId,
    required this.checkIn,
    required this.checkout,
    required this.checkInDate,
    required this.checkOutDate,
    required this.shops,
    required this.total_distance_km,
  });

  factory EmployeeMap.fromJson(Map<String, dynamic> json) {
    return EmployeeMap(
      polyline: json['polyline'] ?? '',
      empId: json['emp_id'] ?? 0,
      checkIn: json['checkIn'] ?? '',
      checkout: json['checkout'] ?? '',
      total_distance_km: (json['total_distance_km'] as num?)?.toDouble() ?? 0,
      checkInDate: DateTime.parse(json['checkInDate']),
      checkOutDate: DateTime.parse(json['checkOutDate']),
      shops: (json['shops'] as List<dynamic>? ?? [])
          .map((e) => Shop.fromJson(e))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'polyline': polyline,
      'emp_id': empId,
      'checkIn': checkIn,
      'checkout': checkout,
      'checkInDate': checkInDate.toIso8601String(),
      'checkOutDate': checkOutDate.toIso8601String(),
      'shops': shops.map((e) => e.toJson()).toList(),
    };
  }

  /// "lat,lng" -> [lat, lng]; [] when there is no point (an automatic
  /// check-out stores none). Callers skip anything that isn't 2 numbers.
  List<double> get checkInLatLng => _latLng(checkIn);

  List<double> get checkOutLatLng => _latLng(checkout);

  static List<double> _latLng(String pair) =>
      pair.isEmpty ? const [] : pair.split(',').map(double.parse).toList();
}

class Shop {
  final String shopName;
  final String address;
  final String ownerName;
  final String mobileNo;
  final double latitude;
  final double longitude;
  final String punchIn;   // ADD
  final String punchOut;  // ADD

  Shop({
    required this.shopName,
    required this.address,
    required this.ownerName,
    required this.mobileNo,
    required this.latitude,
    required this.longitude,
    required this.punchIn,
    required this.punchOut,
  });

  factory Shop.fromJson(Map<String, dynamic> json) {
    return Shop(
      shopName: json['shop_name'] ?? '',
      address: json['address'] ?? '',
      ownerName: json['owner_name'] ?? '',
      mobileNo: json['mobile_no'] ?? '',
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      punchIn: json['punchIn'] ?? '',
      punchOut: json['punchOut'] ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'shop_name': shopName,
      'address': address,
      'owner_name': ownerName,
      'mobile_no': mobileNo,
      'latitude': latitude,
      'longitude': longitude,
      'punchIn': punchIn,
      'punchOut': punchOut,
    };
  }
}
