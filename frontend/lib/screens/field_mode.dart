import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/network/api_exception.dart';
import 'package:order_booking_app/core/network/dio_provider.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/admin_screen/admin_bottom_nav.dart';
import 'package:order_booking_app/screens/employee_screen/main_navigation_screen.dart';

// Field mode: an admin takes orders, delivers and checks in at shops through
// the SO/ASM screens, under their own name. The server maps the admin's token
// to their field account (requireField); the app stands in the chosen role and
// region for an employee's (TokenNotifier.loadTokens, loadFromStorage).

Future<void> _reload(WidgetRef ref) async {
  await ref.read(tokenProvider.notifier).loadTokens();
  await ref.read(adminloginViewModelProvider.notifier).loadFromStorage();
}

void _goTo(BuildContext context, Widget screen) => Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => screen),
      (route) => false,
    );

/// Asks for the role (SO: shops, ASM: distributors) and region, then opens the SO/ASM screens.
Future<void> startFieldWork(BuildContext context, WidgetRef ref) async {
  final companyId = ref.read(adminloginViewModelProvider).companyId ?? '';
  await ref.read(regionofflineViewModelProvider.notifier).fetchRegionList(companyId);
  if (!context.mounted) return;
  final regions = ref.read(regionofflineViewModelProvider).regionList.valueOrNull ?? [];
  var roleId = 2;
  int? regionId = regions.isNotEmpty ? regions.first.regionId : null;

  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Field work'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Orders, shop visits and attendance are recorded under your name.'),
            const SizedBox(height: 16),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 2, label: Text('Shops')),
                ButtonSegment(value: 3, label: Text('Distributors')),
              ],
              selected: {roleId},
              onSelectionChanged: (s) => setState(() => roleId = s.first),
            ),
            const SizedBox(height: 16),
            if (regions.isEmpty)
              const Text('Add a region first.')
            else
              DropdownButtonFormField<int>(
                initialValue: regionId,
                decoration: const InputDecoration(labelText: 'Region'),
                items: [
                  for (final r in regions) DropdownMenuItem(value: r.regionId, child: Text(r.regionName ?? '')),
                ],
                onChanged: (v) => setState(() => regionId = v),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: regionId == null ? null : () => Navigator.pop(context, true),
            child: const Text('Start'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || regionId == null) return;

  try {
    // Creates the admin's field account on first use.
    final me = await ref.read(apiServiceProvider).fetchMyEmployeeInfo();
    await TokenStorage.saveValue(TokenStorage.fieldEmpKey, '${me.first.empId}');
    await TokenStorage.saveValue(TokenStorage.fieldRegionKey, '$regionId');
    await TokenStorage.saveValue(TokenStorage.fieldRoleKey, '$roleId'); // last: this one switches the mode on
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e)), backgroundColor: Colors.red));
    }
    return;
  }
  await _reload(ref);
  if (context.mounted) _goTo(context, const MainNavigationScreen());
}

/// Back to the admin screens. Checked-in admins check out first (asked here),
/// or they would stay on the live map with no one tracking them.
Future<void> endFieldWork(BuildContext context, WidgetRef ref) async {
  if (ref.read(checkInViewModelProvider).isCheckedIn) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Check out?'),
        content: const Text("You're checked in. Check out now to go back to the owner screens."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Check out')),
        ],
      ),
    );
    if (ok != true || !context.mounted || !await MainNavigationScreen.checkOut(context)) return;
  }
  await TokenStorage.remove(TokenStorage.fieldRoleKey);
  await TokenStorage.remove(TokenStorage.fieldRegionKey);
  await TokenStorage.remove(TokenStorage.fieldEmpKey);
  await _reload(ref);
  if (context.mounted) _goTo(context, const AdminDashboardScreen());
}
