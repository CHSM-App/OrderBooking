import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// A future order's delivery day: today to 90 days on. 'YYYY-MM-DD', or
/// null when dismissed.
Future<String?> pickDeliveryDate(BuildContext context, String? current) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final initial = DateTime.tryParse(current ?? '');
  final picked = await showDatePicker(
    context: context,
    initialDate: initial == null || initial.isBefore(today) ? today : initial,
    firstDate: today,
    lastDate: today.add(const Duration(days: 90)),
    helpText: 'Deliver on',
  );
  return picked == null ? null : DateFormat('yyyy-MM-dd').format(picked);
}

/// 'YYYY-MM-DD' -> "Today", "Tomorrow" or "Sat, 2 Jan".
String deliveryDateLabel(String date) {
  final d = DateTime.tryParse(date);
  if (d == null) return date;
  final now = DateTime.now();
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  return days == 0 ? 'Today' : days == 1 ? 'Tomorrow' : DateFormat('EEE, d MMM').format(d);
}
