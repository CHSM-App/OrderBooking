/// One punched-in employee on the admin's live map (GET api/attendance/live).
class LiveLocation {
  final int empId;
  final String name;
  final String? mobile;
  final int roleId; // 2 = SO, 3 = ASM
  final double latitude;
  final double longitude;
  final DateTime? checkedInAt;
  final DateTime? lastSeen;

  /// Where the position came from: 'tracking', 'visit' or 'check_in'.
  final String source;

  const LiveLocation({
    required this.empId,
    required this.name,
    this.mobile,
    required this.roleId,
    required this.latitude,
    required this.longitude,
    this.checkedInAt,
    this.lastSeen,
    required this.source,
  });

  // Server times are India wall-clock values sent with a "Z" (see
  // backend src/lib/dates.js): read the clock fields as-is, not as UTC.
  static DateTime? _wall(Object? v) {
    if (v is! String) return null;
    final d = DateTime.tryParse(v);
    return d == null ? null : DateTime(d.year, d.month, d.day, d.hour, d.minute, d.second);
  }

  factory LiveLocation.fromJson(Map<String, dynamic> json) => LiveLocation(
        empId: (json['emp_id'] as num).toInt(),
        name: (json['emp_name'] as String?) ?? '',
        mobile: json['emp_mobile'] as String?,
        roleId: (json['role_id'] as num?)?.toInt() ?? 0,
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        checkedInAt: _wall(json['checked_in_at']),
        lastSeen: _wall(json['last_seen']),
        source: (json['source'] as String?) ?? 'check_in',
      );
}
