import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/reminder_plan.dart';

/// Notifications: reminders, and the one that keeps a recording alive while
/// the screen is off. Replaceable, so tests need no phone.
abstract class Notifier {
  Future<bool> askPermission();
  Future<void> sync(List<PendingReminder> wanted);
  Future<void> showRecording();
  Future<void> hideRecording();
  void Function(String payload)? onOpen;
  Future<String?> launchedFrom();
}

/// For the moments when Dart runs without the app: it has not read the vault,
/// so it must not touch the reminders already set.
class SilentNotifier extends Notifier {
  @override
  Future<bool> askPermission() async => false;
  @override
  Future<void> sync(List<PendingReminder> wanted) async {}
  @override
  Future<void> showRecording() async {}
  @override
  Future<void> hideRecording() async {}
  @override
  Future<String?> launchedFrom() async => null;
}

class PlatformNotifier extends Notifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= () async {
        tzdata.initializeTimeZones();
        await _plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_stat_note'),
            windows: WindowsInitializationSettings(
                appName: 'Chitragupta', appUserModelId: 'app.chitragupta.chitragupta', guid: '7b1f4c52-3e0a-4a58-9d1c-52c8e6a4f3b7'),
          ),
          onDidReceiveNotificationResponse: (r) => onOpen?.call(_answer(r)),
        );
      }();

  /// `join:` and the stem when the button was pressed. Windows gives the button's own
  /// words as the payload; Android gives its id beside it.
  static String _answer(NotificationResponse? r) {
    final payload = r?.payload ?? '';
    return r?.actionId == 'join' ? 'join:${payload.split(':').skip(1).join(':')}' : payload;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> askPermission() async {
    await _init();
    return await _android?.requestNotificationsPermission() ?? true;
  }

  @override
  Future<String?> launchedFrom() async {
    await _init();
    final d = await _plugin.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp ?? false ? _answer(d?.notificationResponse) : null;
  }

  String? _last;

  @override
  Future<void> sync(List<PendingReminder> wanted) async {
    final signature = wanted.map((r) => '${r.id}|${r.title}|${r.body}|${r.at}|${r.button}').join('\n');
    if (signature == _last) return;
    try {
      await _init();
      final keep = {for (final r in wanted) r.id};
      for (final old in await _plugin.pendingNotificationRequests()) {
        if (!keep.contains(old.id)) await _plugin.cancel(id: old.id);
      }
      final exact = await _android?.canScheduleExactNotifications() ?? false;
      for (final r in wanted) {
        final habit = r.payload.startsWith('habit:'), join = 'join:${r.payload.split(':').skip(1).join(':')}';
        await _plugin.zonedSchedule(
          id: r.id,
          title: r.title,
          body: r.body,
          payload: r.payload,
          // The instant is what matters, so UTC serves every time zone.
          scheduledDate: tz.TZDateTime.from(r.at.toUtc(), tz.UTC),
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(habit ? 'habits' : 'reminders', habit ? 'Habits' : 'Reminders',
                importance: Importance.high,
                priority: Priority.high,
                actions: [if (r.button case final b?) AndroidNotificationAction('join', b, showsUserInterface: true)]),
            windows: WindowsNotificationDetails(actions: [if (r.button case final b?) WindowsAction(content: b, arguments: join)]),
          ),
          androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
      _last = signature;
    } catch (e) {
      debugPrint('Reminders could not be scheduled: $e');
    }
  }

  @override
  Future<void> showRecording() async {
    await _init();
    await _android?.startForegroundService(
      id: 1,
      title: 'Recording a voice note',
      body: 'Tap to return',
      startType: AndroidServiceStartType.startNotSticky,
      foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeMicrophone},
      notificationDetails: AndroidNotificationDetails('recording', 'Recording',
          importance: Importance.low, priority: Priority.low, ongoing: true, when: DateTime.now().millisecondsSinceEpoch, usesChronometer: true),
    );
  }

  @override
  Future<void> hideRecording() async => _android?.stopForegroundService();
}
