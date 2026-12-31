import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:order_booking_app/main.dart' show navigatorKey;
import 'package:order_booking_app/screens/platform.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// A push that arrives while the app is closed (FirebaseMessaging.onBackgroundMessage
/// in main.dart): an update push is kept, so the next open shows its dialog even
/// when the notification was swiped away.
/// ponytail: Android only in practice; iOS runs this only for content-available
/// pushes, which the console doesn't send (there an ignored push waits for a tap).
@pragma('vm:entry-point')
Future<void> updatePushInBackground(RemoteMessage m) async {
  if (m.data['type'] != 'app_update') return;
  try {
    await Firebase.initializeApp();
    await rememberUpdatePush(m.data);
  } catch (e) {
    debugPrint('update push not kept: $e');
  }
}

/// The phone's 9 am "deliveries today" reminders for future orders: one
/// notification per delivery day, set from the orders this phone knows (an
/// SO's own, or the admin's from GET api/orders/delivery-days). Android and
/// iOS only. Each [reschedule] replaces all of them.
/// With push ([pushToken]) the server sends them instead, at 9 am, along with
/// every other inbox notification; these are the fallback for a build or a
/// server without Firebase.
class DeliveryReminders {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static bool _listening = false;
  // Pushes land here too (AndroidManifest: default_notification_channel_id).
  static const _inbox = AndroidNotificationChannel('inbox', 'Notifications',
      description: 'New orders, deliveries, payments and the 9 am deliveries today', importance: Importance.high);

  static bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<bool> _init() async {
    if (_ready) return true;
    if (!_supported) return false;
    tzdata.initializeTimeZones();
    // The business runs on India time, whatever the phone's zone.
    tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/orderbooking'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    _ready = true;
    return true;
  }

  /// [days]: 'YYYY-MM-DD' -> the shops to deliver to that day. Days past, and
  /// today after 9 am, get none.
  static Future<void> reschedule(Map<String, List<String>> days) async {
    try {
      if (!await _init()) return;
      await _plugin.cancelAll();
      final now = tz.TZDateTime.now(tz.local);
      for (final e in days.entries) {
        final d = DateTime.tryParse(e.key);
        if (d == null || e.value.isEmpty) continue;
        final at = tz.TZDateTime(tz.local, d.year, d.month, d.day, 9);
        if (!at.isAfter(now)) continue;
        final n = e.value.length;
        await _plugin.zonedSchedule(
          id: d.year * 10000 + d.month * 100 + d.day,
          scheduledDate: at,
          title: '$n deliver${n == 1 ? 'y' : 'ies'} today',
          body: e.value.toSet().join(', '),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('deliveries', 'Deliveries today',
                channelDescription: 'A 9 am reminder of the orders to deliver that day', importance: Importance.high),
            iOS: DarwinNotificationDetails(),
          ),
          // Inexact: lands in the 9-10 am window, needs no exact-alarm permission.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (e) {
      debugPrint('Delivery reminders not set: $e');
    }
  }

  /// This phone's FCM token, or null where push can't work: a build without
  /// google-services.json, iOS without APNs, desktop, an error.
  static Future<String?> pushToken() async {
    try {
      if (!await _init()) return null;
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      if (!_listening) {
        await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(_inbox);
        // An update push (Firebase console): the update dialog, not a notification.
        FirebaseMessaging.onMessageOpenedApp.listen(_onUpdatePush);
        // The system shows no push while the app is open: show it here.
        FirebaseMessaging.onMessage.listen((m) {
          if (m.data['type'] == 'app_update') {
            _onUpdatePush(m);
            return;
          }
          final n = m.notification;
          if (n == null) return;
          _plugin.show(id: m.hashCode, title: n.title, body: n.body,
              notificationDetails: NotificationDetails(
                android: AndroidNotificationDetails(_inbox.id, _inbox.name,
                    channelDescription: _inbox.description, importance: Importance.high),
                iOS: const DarwinNotificationDetails(),
              ));
        });
        _listening = true;
      }
      // ponytail: the classic FCM token (HTTP v1 message.token on the server);
      // move to register()/onRegistered (FID direct-send) when the backend does.
      // ignore: deprecated_member_use
      return await FirebaseMessaging.instance.getToken();
    } catch (e) {
      debugPrint('Push not available: $e');
      return null;
    }
  }

  static Future<void> _onUpdatePush(RemoteMessage m) async {
    await rememberUpdatePush(m.data);
    final context = navigatorKey.currentContext;
    if (context != null && context.mounted) await checkForUpdate(context);
  }

  /// Sign-out: this phone's reminders go, and its token, so the server's pushes stop.
  static Future<void> off() async {
    try {
      if (!await _init()) return;
      await _plugin.cancelAll();
      // ignore: deprecated_member_use
      if (Firebase.apps.isNotEmpty) await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('Push not turned off: $e');
    }
  }
}
