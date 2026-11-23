import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../models/document.dart';
import 'database_service.dart';

/// 到期提醒：本地通知，在到期前 30 天、7 天、1 天的上午 9 点提醒。
/// 全部在设备本地触发，不联网。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    tz.initializeTimeZones();
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (_) {
      // 取不到时区名时使用 UTC；通知仍可按本地时间换算后触发。
      tz.setLocalLocation(tz.UTC);
    }

    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const settings = InitializationSettings(iOS: iosSettings);
    await _plugin.initialize(settings: settings);
    await _plugin
        .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(alert: true, badge: true, sound: true);
    _initialized = true;
  }

  NotificationDetails get _details => const NotificationDetails(
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

  /// 为一条证件排期三条提醒（到期前 30 / 7 / 1 天，上午 9 点）。
  /// 只有提醒日仍在未来时才排期。
  Future<void> scheduleFor(DocumentRecord doc) async {
    await initialize();
    await cancelFor(doc.id);
    if (doc.expiryDate == null) return;
    final base = _stableId(doc.id);
    final reminders = <int, String>{
      30: '还有 30 天到期',
      7: '还有 7 天到期',
      1: '明天就到期了',
    };
    for (final entry in reminders.entries) {
      final daysBefore = entry.key;
      final expiryDay = DateTime(doc.expiryDate!.year,
          doc.expiryDate!.month, doc.expiryDate!.day);
      final day = expiryDay.subtract(Duration(days: daysBefore));
      final scheduled = DateTime(day.year, day.month, day.day, 9, 0);
      if (!scheduled.isAfter(DateTime.now())) continue;
      await _plugin.zonedSchedule(
        id: base + daysBefore,
        title: '证件即将到期',
        body: '${doc.label}${entry.value}，请及时办理。',
        scheduledDate: tz.TZDateTime.from(scheduled, tz.local),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: doc.id,
      );
    }
  }

  /// 取消某证件的全部到期提醒。
  Future<void> cancelFor(String documentId) async {
    await initialize();
    final base = _stableId(documentId);
    for (final daysBefore in [30, 7, 1]) {
      await _plugin.cancel(id: base + daysBefore);
    }
  }

  /// 取消全部到期提醒。
  Future<void> cancelAll() async {
    await initialize();
    await _plugin.cancelAll();
  }

  /// 应用启动时为全部有有效期的证件重新排期。
  Future<void> rescheduleAll() async {
    final docs = await DatabaseService.instance.getAllDocuments();
    for (final doc in docs) {
      await scheduleFor(doc);
    }
  }

  /// 由字符串 id 生成稳定的正整数通知 id（控制在 31 位以内，
  /// 末位留给 30 / 7 / 1 天三档提醒做偏移）。
  int _stableId(String id) {
    var hash = 7;
    for (final unit in id.codeUnits) {
      hash = (hash * 31 + unit) & 0x3fffffff;
    }
    return (hash % 100000000) * 10;
  }
}
