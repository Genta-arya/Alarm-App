import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_options.dart';
import '../models/alarm_model.dart';
import '../models/ringtone_model.dart';
import '../utils/alarm_validation.dart';
import 'firebase_service.dart';
import 'ringtone_service.dart';
import 'shorebird_update_service.dart';

const String _audioStopPortName = 'genta_alarm_audio_stop_port';
const String _activeRingingKey = 'active_ringing_alarm_v1';
const String _foregroundSyncPrefKey = 'genta_foreground_sync_enabled_v1';
const int _periodicSyncId = 90912345;
const int _foregroundSyncNotifId = 90912346;
const int _appUpdateNotifId = 90912347;

Future<void> _showAppUpdateNotificationWith(
  FlutterLocalNotificationsPlugin notifications, {
  required String title,
  required String body,
}) async {
  const details = AndroidNotificationDetails(
    'genta_app_updates_ch',
    'Pembaruan Aplikasi',
    channelDescription: 'Notifikasi saat pembaruan aplikasi atau patch OTA tersedia',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.recommendation,
    autoCancel: true,
    playSound: true,
    enableVibration: true,
  );
  await notifications.show(
    _appUpdateNotifId,
    title,
    body,
    const NotificationDetails(android: details),
    payload: LocalAlarmService.appUpdateNotificationPayload,
  );
}

/// Computes next trigger time purely from an [AlarmModel].
DateTime computeNextTriggerTime(AlarmModel alarm, {DateTime? now}) {
  final current = now ?? DateTime.now();

  if (alarm.snoozedUntil != null && alarm.snoozedUntil!.isAfter(current)) {
    return alarm.snoozedUntil!;
  }

  var candidate = DateTime(
    current.year,
    current.month,
    current.day,
    alarm.hour,
    alarm.minute,
  );

  if (alarm.repeatDays.isEmpty) {
    if (!candidate.isAfter(current)) {
      candidate = candidate.add(const Duration(days: 1));
    }
    if (alarm.skipNextOnce) {
      candidate = candidate.add(const Duration(days: 1));
    }
    return candidate;
  }

  bool skippedFirst = false;
  for (int offset = 0; offset < 15; offset++) {
    final check = candidate.add(Duration(days: offset));
    if (alarm.repeatDays.contains(check.weekday) && check.isAfter(current)) {
      if (alarm.skipNextOnce && !skippedFirst) {
        skippedFirst = true;
        continue;
      }
      return check;
    }
  }
  return candidate.add(const Duration(days: 1));
}

/// Periodic background sync callback executed every 15m even when app is closed.
@pragma('vm:entry-point')
Future<void> backgroundSyncCallback() async {
  if (kIsWeb) return;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final firebase = FirebaseService();
    if (firebase.currentUser == null) return;

    final deviceId = await firebase.getOrCreateDeviceId();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    // Flush any pending global dismiss triggered from the native Home Screen Widget.
    final pendingDismissId = prefs.getString('genta_pending_widget_dismiss_id');
    if (pendingDismissId != null && pendingDismissId.isNotEmpty) {
      await firebase.dismissGlobalAlarm(pendingDismissId, deviceId);
      await prefs.remove('genta_pending_widget_dismiss_id');
    }

    // Sync device screen/charging state recorded by SleepActivityReceiver only when changed or stale.
    final isScreenOn = prefs.getBool('genta_is_screen_on') ?? false;
    final isCharging = prefs.getBool('genta_is_charging') ?? false;
    final lastActiveMs = prefs.getInt('genta_last_screen_active_ms');
    final prevScreenOn = prefs.getBool('genta_last_bg_power_screen_on');
    final prevCharging = prefs.getBool('genta_last_bg_power_charging');
    final prevSyncMs = prefs.getInt('genta_last_bg_power_sync_ms') ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final powerChanged =
        prevScreenOn != isScreenOn || prevCharging != isCharging;
    final powerStale = (nowMs - prevSyncMs) >= const Duration(minutes: 30).inMilliseconds;
    if (powerChanged || powerStale) {
      await firebase.updateDevicePowerState(
        isScreenOn: isScreenOn,
        isCharging: isCharging,
        lastActiveAt: lastActiveMs != null
            ? DateTime.fromMillisecondsSinceEpoch(lastActiveMs)
            : null,
      );
      await prefs.setBool('genta_last_bg_power_screen_on', isScreenOn);
      await prefs.setBool('genta_last_bg_power_charging', isCharging);
      await prefs.setInt('genta_last_bg_power_sync_ms', nowMs);
    }

    final alarms = await firebase.fetchAlarmsOnce();
    await LocalAlarmService.instance.syncAlarms(alarms, deviceId);
  } catch (e) {
    debugPrint('Background periodic sync skipped: $e');
  }

  try {
    final notifications = FlutterLocalNotificationsPlugin();
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    await notifications.initialize(
      const InitializationSettings(android: androidInit),
    );
    ShorebirdUpdateService.instance.notifyHandler = ({
      required String title,
      required String body,
    }) =>
        _showAppUpdateNotificationWith(
          notifications,
          title: title,
          body: body,
        );
    await ShorebirdUpdateService.instance.checkInBackgroundIfDue();
  } catch (e) {
    debugPrint('Background update check skipped: $e');
  }
}

/// Background notification button handler ('Matikan' / 'Tunda') that runs without opening the app UI.
@pragma('vm:entry-point')
Future<void> notificationBackgroundActionHandler(
  NotificationResponse response,
) async {
  if (kIsWeb) return;
  final notifications = FlutterLocalNotificationsPlugin();
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await notifications.initialize(
    const InitializationSettings(android: androidInit),
  );

  if (response.id != null) {
    await notifications.cancel(response.id!);
  }

  final port = IsolateNameServer.lookupPortByName(_audioStopPortName);
  port?.send('stop');

  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool('genta_widget_ringing', false);

  final rawAlarm = prefs.getString(_activeRingingKey);
  final alarmId = response.payload;
  AlarmModel? alarm;
  if (rawAlarm != null) {
    try {
      alarm = AlarmModel.fromMap(
        Map<String, dynamic>.from(jsonDecode(rawAlarm) as Map),
      );
    } catch (_) {}
  }

  if (response.actionId == 'snooze_alarm' && alarm != null) {
    final snoozeAt =
        DateTime.now().add(Duration(minutes: alarm.snoozeMinutes));
    await AndroidAlarmManager.initialize();
    final nid = alarm.id.hashCode & 0x7fffffff;
    final isSilent =
        alarm.isSilentReminder || alarm.id == 'sleep_bedtime_alarm';
    await AndroidAlarmManager.oneShotAt(
      snoozeAt,
      nid,
      alarmRingCallback,
      alarmClock: !isSilent,
      allowWhileIdle: true,
      exact: true,
      wakeup: true,
      rescheduleOnReboot: true,
      params: {
        'alarmJson': jsonEncode(alarm.toBackupJson()),
        'alarmId': alarm.id,
        'label': alarm.label,
        'time': alarm.formattedTime,
        'vibrate': alarm.vibrate,
        'soundName': alarm.soundName,
        'volume': alarm.volume,
        'fadeInSeconds': alarm.fadeInSeconds,
        'isGlobal': alarm.isGlobal,
        'isSilentReminder': isSilent,
      },
    );
  }

  await prefs.remove(_activeRingingKey);

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final firebase = FirebaseService();
    final deviceId = await firebase.getOrCreateDeviceId();
    if (response.actionId == 'dismiss_alarm' && alarm != null) {
      if (alarm.isGlobal) {
        await firebase.dismissGlobalAlarm(alarm.id, deviceId);
      }
      await firebase.logHistory(
        alarmId: alarm.id,
        label: alarm.label,
        scheduledTime: alarm.formattedTime,
        action: 'dismiss',
      );
      if (alarm.autoDelete && alarm.repeatDays.isEmpty) {
        await firebase.deleteAlarm(alarm.id);
      } else if (alarm.repeatDays.isEmpty && !alarm.autoDelete) {
        await firebase.toggleAlarm(alarm.id, false);
      }
    } else if (response.actionId == 'snooze_alarm' && alarm != null) {
      await firebase.snoozeAlarm(alarm);
      await firebase.logHistory(
        alarmId: alarm.id,
        label: alarm.label,
        scheduledTime: alarm.formattedTime,
        action: 'snooze',
      );
    } else if (response.actionId == 'dismiss_alarm' &&
        alarmId != null &&
        alarmId.isNotEmpty) {
      await firebase.dismissGlobalAlarm(alarmId, deviceId);
    }
  } catch (e) {
    debugPrint('Background Firestore sync skipped: $e');
  }
}

/// Top-level callback executed by AndroidAlarmManager in a background isolate when an alarm fires.
@pragma('vm:entry-point')
Future<void> alarmRingCallback(int id, Map<String, dynamic> params) async {
  if (kIsWeb) return;
  final notifications = FlutterLocalNotificationsPlugin();
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await notifications.initialize(
    const InitializationSettings(android: androidInit),
    onDidReceiveBackgroundNotificationResponse:
        notificationBackgroundActionHandler,
  );

  final alarmId = params['alarmId'] as String? ?? '';
  final label = params['label'] as String? ?? 'Alarm';
  final time = params['time'] as String? ?? '';
  final vibrate = params['vibrate'] as bool? ?? true;
  final soundId = params['soundName'] as String? ?? 'morning_chime';
  final volume = (params['volume'] as num?)?.toDouble() ?? 1.0;
  final fadeInSeconds = (params['fadeInSeconds'] as num?)?.toInt() ?? 0;
  final alarmJson = params['alarmJson'] as String?;
  final isPreAlarm = params['isPreAlarm'] as bool? ?? false;
  final isSilentReminder = params['isSilentReminder'] as bool? ??
      (alarmId == 'sleep_bedtime_alarm');

  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (!isPreAlarm && !isSilentReminder) {
    final isRinging = prefs.getBool('genta_widget_ringing') ?? false;
    final lastRingMs = prefs.getInt('genta_last_ring_epoch_ms') ?? 0;
    final activeNid = prefs.getInt('genta_widget_ringing_nid');
    if (isRinging &&
        (nowMs - lastRingMs).abs() < 15000 &&
        activeNid != null &&
        activeNid != id) {
      // Another main alarm already fired within 15s; skip duplicate notification/audio storm.
      return;
    }
    if (activeNid != null && activeNid != id) {
      await notifications.cancel(activeNid);
    }
    if (alarmJson != null) {
      await prefs.setString(_activeRingingKey, alarmJson);
    }
    await prefs.setBool('genta_widget_ringing', true);
    await prefs.setInt('genta_widget_ringing_nid', id);
    await prefs.setInt('genta_last_ring_epoch_ms', nowMs);
    await prefs.setString('genta_widget_time', time.isEmpty ? 'Alarm' : time);
    await prefs.setString(
      'genta_widget_label',
      label.isEmpty ? 'Alarm Berbunyi' : label,
    );
  }

  // Auto-reschedule next repeating occurrence in background so alarms continue reliably when app is closed!
  if (!isPreAlarm && alarmJson != null) {
    try {
      final parsed = AlarmModel.fromMap(
        Map<String, dynamic>.from(jsonDecode(alarmJson) as Map),
      );
      if (parsed.isEnabled && parsed.repeatDays.isNotEmpty) {
        final next = computeNextTriggerTime(
          parsed.copyWith(clearSnoozedUntil: true, skipNextOnce: false),
          now: DateTime.now().add(const Duration(minutes: 1)),
        );
        await AndroidAlarmManager.initialize();
        await AndroidAlarmManager.oneShotAt(
          next,
          id,
          alarmRingCallback,
          alarmClock: !isSilentReminder,
          allowWhileIdle: true,
          exact: true,
          wakeup: true,
          rescheduleOnReboot: true,
          params: params,
        );
      }
    } catch (e) {
      debugPrint('Auto-reschedule repeating warning: $e');
    }
  }

  if (isSilentReminder) {
    const silentDetails = AndroidNotificationDetails(
      'genta_bedtime_silent_ch',
      'Pengingat Tidur (Hening)',
      channelDescription: 'Notifikasi hening tanpa suara untuk waktu tidur',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      category: AndroidNotificationCategory.reminder,
      playSound: false,
      enableVibration: false,
      silent: true,
      fullScreenIntent: false,
      ongoing: false,
      autoCancel: true,
    );

    await notifications.show(
      id,
      'Waktunya Tidur${time.isEmpty ? "" : " • $time"}',
      'Letakkan HP Anda agar pelacakan tidur malam dimulai.',
      const NotificationDetails(android: silentDetails),
    );
    return;
  }

  // Play alarm audio directly via AudioPlayer over the Android Alarm stream for BOTH built-in & custom ringtones!
  if (!isPreAlarm) {
    final existing = IsolateNameServer.lookupPortByName(_audioStopPortName);
    existing?.send('stop');
    IsolateNameServer.removePortNameMapping(_audioStopPortName);

    final stopPort = ReceivePort();
    IsolateNameServer.registerPortWithName(stopPort.sendPort, _audioStopPortName);

    Timer? watchdog;
    Timer? autoStopTimer;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? remoteSub;
    bool stopped = false;

    Future<void> stopAll({bool cancelNotification = false}) async {
      if (stopped) return;
      stopped = true;
      watchdog?.cancel();
      autoStopTimer?.cancel();
      await remoteSub?.cancel();
      await RingtoneService.instance.stopAlarmLoop();
      if (cancelNotification) {
        await notifications.cancel(id);
        await prefs.setBool('genta_widget_ringing', false);
        await prefs.remove(_activeRingingKey);
      }
      stopPort.close();
      IsolateNameServer.removePortNameMapping(_audioStopPortName);
    }

    autoStopTimer = Timer(const Duration(minutes: 10), () {
      stopAll(cancelNotification: true);
    });

    stopPort.listen((msg) async {
      if (msg == 'stop') {
        await stopAll();
      }
    });

    // Also poll SharedPreferences every 1s so dismissing via native Kotlin Home Widget stops audio immediately!
    watchdog = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        await prefs.reload();
        if (prefs.getBool('genta_widget_ringing') == false) {
          await stopAll();
        }
      } catch (_) {}
    });

    // Listen directly to this alarm doc in Firestore while ringing so remote dismiss from another phone
    // stops both audio and notification IMMEDIATELY even when the app UI is closed!
    final isGlobal = params['isGlobal'] as bool? ?? true;
    if (isGlobal && alarmId.isNotEmpty) {
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
        final uid = FirebaseAuth.instance.currentUser?.uid;
        final deviceId = prefs.getString('sync_alarm_device_id') ?? '';
        if (uid != null) {
          DateTime? initialDismissedAt;
          if (alarmJson != null) {
            try {
              initialDismissedAt = AlarmModel.fromMap(
                Map<String, dynamic>.from(jsonDecode(alarmJson) as Map),
              ).lastDismissedAt;
            } catch (_) {}
          }

          remoteSub = FirebaseFirestore.instance
              .collection('users')
              .doc(uid)
              .collection('alarms')
              .doc(alarmId)
              .snapshots()
              .listen((doc) async {
            final data = doc.data();
            if (data == null) {
              await stopAll(cancelNotification: true);
              return;
            }
            final updated = AlarmModel.fromMap(data, docId: doc.id);
            final dismissedAt = updated.lastDismissedAt;
            final wasDismissedRemotely = dismissedAt != null &&
                updated.lastDismissedBy != deviceId &&
                (initialDismissedAt == null ||
                    dismissedAt.isAfter(initialDismissedAt)) &&
                DateTime.now().difference(dismissedAt).abs().inMinutes < 5;

            if (wasDismissedRemotely || !updated.isEnabled) {
              await stopAll(cancelNotification: true);
            }
          });
        }
      } catch (e) {
        debugPrint('Background remote dismiss listener skipped: $e');
      }
    }

    await RingtoneService.instance.playAlarmLoop(
      soundId,
      volume: volume,
      fadeInSeconds: fadeInSeconds,
    );
  }

  final effectiveSound = isPreAlarm ? 'morning_chime' : soundId;
  final builtIn = RingtoneItem.builtInRingtones
      .where((r) => r.id == effectiveSound)
      .firstOrNull;
  final rawName = builtIn?.rawResName ?? 'morning_chime';

  // For main alarms, audio is looped reliably via AudioPlayer on AndroidUsageType.alarm,
  // while pre-alarms play a single notification chime.
  final androidDetails = AndroidNotificationDetails(
    isPreAlarm ? 'sync_alarm_ch_$rawName' : 'genta_alarm_active_v2',
    isPreAlarm ? 'Pre-Alarm • ${builtIn?.name ?? "Default"}' : 'Alarm Berbunyi',
    channelDescription: 'Channel untuk Genta Alarm',
    importance: Importance.max,
    priority: Priority.max,
    fullScreenIntent: !isPreAlarm,
    category: AndroidNotificationCategory.alarm,
    audioAttributesUsage: AudioAttributesUsage.alarm,
    playSound: isPreAlarm,
    sound: isPreAlarm ? RawResourceAndroidNotificationSound(rawName) : null,
    enableVibration: vibrate,
    ongoing: !isPreAlarm,
    autoCancel: isPreAlarm,
    actions: isPreAlarm
        ? null
        : const [
            AndroidNotificationAction(
              'snooze_alarm',
              'Tunda',
              showsUserInterface: false,
              cancelNotification: true,
            ),
            AndroidNotificationAction(
              'dismiss_alarm',
              'Matikan',
              showsUserInterface: false,
              cancelNotification: true,
            ),
          ],
  );

  await notifications.show(
    id,
    isPreAlarm
        ? 'Pre-Alarm • ${label.isEmpty ? "Genta Alarm" : label}'
        : (label.isEmpty ? 'Genta Alarm' : label),
    isPreAlarm
        ? '10 menit lagi menuju alarm utama ($time)'
        : (time.isEmpty
            ? 'Ketuk Matikan atau Tunda'
            : 'Alarm $time • Matikan langsung atau Tunda'),
    NotificationDetails(android: androidDetails),
    payload: alarmId,
  );
}

class AlarmPermissionStatus {
  final bool notificationsEnabled;
  final bool exactAlarmsAllowed;

  const AlarmPermissionStatus({
    required this.notificationsEnabled,
    required this.exactAlarmsAllowed,
  });

  bool get allReady => notificationsEnabled && exactAlarmsAllowed;
}

class LocalBackupSnapshot {
  final List<AlarmModel> alarms;
  final DateTime? lastBackupAt;

  const LocalBackupSnapshot({
    required this.alarms,
    required this.lastBackupAt,
  });
}

/// Manages local Android scheduling, home widget updates, periodic background sync, and system shortcuts.
class LocalAlarmService {
  LocalAlarmService._();
  static final LocalAlarmService instance = LocalAlarmService._();

  static const _backupAlarmsKey = 'sync_alarm_backup_alarms_v1';
  static const _backupTimeKey = 'sync_alarm_last_backup_at_v1';
  static const _widgetChannel = MethodChannel('com.alarm/widget');
  static const _systemChannel = MethodChannel('com.alarm/system');
  static const String appUpdateNotificationPayload = 'genta_app_update';

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  final Set<int> _scheduledIds = {};
  final Map<int, String> _scheduledSignatures = {};
  String _lastWidgetSignature = '';
  final StreamController<String> _openedAlarmController =
      StreamController<String>.broadcast();
  final StreamController<String> _remoteDismissController =
      StreamController<String>.broadcast();
  final StreamController<void> _updateTapController =
      StreamController<void>.broadcast();

  Stream<String> get onAlarmNotificationTap => _openedAlarmController.stream;
  Stream<String> get onRemoteDismiss => _remoteDismissController.stream;
  Stream<void> get onUpdateNotificationTap => _updateTapController.stream;

  String? initialLaunchedAlarmId;
  AlarmModel? initialLaunchedAlarm;
  String? initialLaunchedDeviceId;
  bool initialLaunchedUpdateNotice = false;

  Future<void> showAppUpdateNotification({
    required String title,
    required String body,
  }) async {
    if (kIsWeb) return;
    try {
      await _showAppUpdateNotificationWith(
        _notifications,
        title: title,
        body: body,
      );
    } catch (e) {
      debugPrint('Show app update notification warning: $e');
    }
  }

  Future<void> init() async {
    if (kIsWeb) return;

    ShorebirdUpdateService.instance.notifyHandler = showAppUpdateNotification;

    _systemChannel.setMethodCallHandler((call) async {
      if (call.method == 'onScreenStateChanged') {
        final args = call.arguments;
        if (args is Map) {
          final isScreenOn = args['isScreenOn'] as bool? ?? false;
          final isCharging = args['isCharging'] as bool? ?? false;
          final lastMs = (args['lastScreenActiveMs'] as num?)?.toInt();
          try {
            final firebase = FirebaseService();
            if (firebase.currentUser != null) {
              await firebase.updateDevicePowerState(
                isScreenOn: isScreenOn,
                isCharging: isCharging,
                lastActiveAt: lastMs != null
                    ? DateTime.fromMillisecondsSinceEpoch(lastMs)
                    : DateTime.now(),
              );
            }
          } catch (_) {}
        }
      }
    });

    await AndroidAlarmManager.initialize();
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');

    await _notifications.initialize(
      const InitializationSettings(android: androidInit),
      onDidReceiveNotificationResponse: (response) {
        if (response.actionId == 'dismiss_alarm' ||
            response.actionId == 'snooze_alarm') {
          notificationBackgroundActionHandler(response);
          return;
        }
        final payload = response.payload;
        if (payload == appUpdateNotificationPayload) {
          _updateTapController.add(null);
          return;
        }
        if (payload != null && payload.isNotEmpty) {
          _openedAlarmController.add(payload);
        }
      },
      onDidReceiveBackgroundNotificationResponse:
          notificationBackgroundActionHandler,
    );

    // Schedule 30-minute non-wakeup background sync so Doze mode is respected
    // (individual alarms already use exact alarmClock wakeups at the OS level).
    try {
      await AndroidAlarmManager.periodic(
        const Duration(minutes: 30),
        _periodicSyncId,
        backgroundSyncCallback,
        rescheduleOnReboot: true,
        wakeup: false,
      );
    } catch (_) {}

    await syncForegroundServiceFromPrefs();

    final launchDetails =
        await _notifications.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp == true) {
      final resp = launchDetails?.notificationResponse;
      final payload = resp?.payload;
      if (resp?.actionId == 'dismiss_alarm' ||
          resp?.actionId == 'snooze_alarm') {
        await notificationBackgroundActionHandler(resp!);
        return;
      }
      if (payload == appUpdateNotificationPayload) {
        initialLaunchedUpdateNotice = true;
        return;
      }
      if (payload != null && payload.isNotEmpty) {
        initialLaunchedAlarmId = payload;
        initialLaunchedDeviceId = await FirebaseService().getOrCreateDeviceId();
        initialLaunchedAlarm = await _resolveAlarmByIdFromLocal(payload);
      }
    }
  }

  Future<AlarmModel?> _resolveAlarmByIdFromLocal(String alarmId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final rawActive = prefs.getString(_activeRingingKey);
    if (rawActive != null) {
      try {
        final a = AlarmModel.fromMap(
          Map<String, dynamic>.from(jsonDecode(rawActive) as Map),
        );
        if (a.id == alarmId) return a;
      } catch (_) {}
    }
    final backup = await loadLocalAlarmBackup();
    final fromBackup = backup.alarms.where((a) => a.id == alarmId).firstOrNull;
    if (fromBackup != null) return fromBackup;

    if (prefs.getBool('genta_widget_ringing') == true) {
      final rawTime = prefs.getString('genta_widget_time') ?? '';
      final parts = rawTime.split(':');
      final h = parts.length == 2 ? (int.tryParse(parts[0]) ?? 7) : 7;
      final m = parts.length == 2 ? (int.tryParse(parts[1]) ?? 0) : 0;
      return AlarmModel(
        id: alarmId,
        hour: h.clamp(0, 23),
        minute: m.clamp(0, 59),
        label: prefs.getString('genta_widget_label') ?? 'Alarm',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        updatedAt: DateTime.now(),
      );
    }
    return null;
  }

  Future<void> openBatteryOptimizationSettings() async {
    if (kIsWeb) return;
    try {
      await _systemChannel.invokeMethod('openBatteryOptimizationSettings');
    } catch (_) {}
  }

  Future<void> openMiuiAutostart() async {
    if (kIsWeb) return;
    try {
      await _systemChannel.invokeMethod('openMiuiAutostart');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getDevicePowerState() async {
    if (kIsWeb) {
      return {'isScreenOn': false, 'isCharging': false};
    }
    try {
      final res = await _systemChannel.invokeMapMethod<String, dynamic>(
        'getDevicePowerState',
      );
      return res ?? {'isScreenOn': true, 'isCharging': false};
    } catch (_) {
      return {'isScreenOn': true, 'isCharging': false};
    }
  }

  Future<DateTime> saveLocalAlarmBackup(List<AlarmModel> alarms) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(alarms.map((a) => a.toBackupJson()).toList());
    final now = DateTime.now();
    await prefs.setString(_backupAlarmsKey, encoded);
    await prefs.setString(_backupTimeKey, now.toIso8601String());
    return now;
  }

  Future<LocalBackupSnapshot> loadLocalAlarmBackup() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_backupAlarmsKey);
    final rawTime = prefs.getString(_backupTimeKey);
    final lastAt = rawTime != null ? DateTime.tryParse(rawTime) : null;

    if (raw == null || raw.isEmpty) {
      return LocalBackupSnapshot(alarms: const [], lastBackupAt: lastAt);
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final alarms = decoded
          .map((e) => AlarmModel.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      return LocalBackupSnapshot(alarms: alarms, lastBackupAt: lastAt);
    } catch (_) {
      return LocalBackupSnapshot(alarms: const [], lastBackupAt: lastAt);
    }
  }

  Future<void> updateHomeWidget(
    List<AlarmModel> alarms,
    String currentDeviceId,
  ) async {
    if (kIsWeb) return;
    try {
      final now = DateTime.now();
      AlarmModel? nextAlarm;
      DateTime? nextTime;
      for (final a in alarms) {
        if (!a.isEnabled || !a.appliesToDevice(currentDeviceId)) continue;
        final t = nextTriggerTime(a, now: now);
        if (nextTime == null || t.isBefore(nextTime)) {
          nextTime = t;
          nextAlarm = a;
        }
      }

      final remainingLabel = nextAlarm != null && nextTime != null
          ? '${formatRemaining(nextTime, now: now)} • ${nextAlarm.label}'
          : 'Tidak ada alarm aktif';
      final badge = nextAlarm != null
          ? (nextAlarm.isGlobal ? 'UMUM' : 'DEVICE')
          : 'SIAGA';
      final timeStr = nextAlarm?.formattedTime ?? '--:--';
      final widgetSig = '$timeStr|$remainingLabel|$badge';
      if (_lastWidgetSignature == widgetSig) return;
      _lastWidgetSignature = widgetSig;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('genta_widget_time', timeStr);
      await prefs.setString('genta_widget_label', remainingLabel);
      await prefs.setString('genta_widget_badge', badge);

      await _widgetChannel.invokeMethod('updateWidget');
    } catch (_) {}
  }

  Future<void> clearRingingWidgetState() async {
    if (kIsWeb) return;
    try {
      _lastWidgetSignature = '';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('genta_widget_ringing', false);
      await prefs.remove(_activeRingingKey);
      await _widgetChannel.invokeMethod('updateWidget');
    } catch (_) {}
  }

  Future<AlarmPermissionStatus> requestPermissions() async {
    if (kIsWeb) {
      return const AlarmPermissionStatus(
        notificationsEnabled: true,
        exactAlarmsAllowed: true,
      );
    }
    final androidPlugin = _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) {
      return const AlarmPermissionStatus(
        notificationsEnabled: true,
        exactAlarmsAllowed: true,
      );
    }

    await androidPlugin.requestNotificationsPermission();
    await androidPlugin.requestExactAlarmsPermission();
    await androidPlugin.requestFullScreenIntentPermission();

    return getPermissionStatus();
  }

  Future<AlarmPermissionStatus> getPermissionStatus() async {
    if (kIsWeb) {
      return const AlarmPermissionStatus(
        notificationsEnabled: true,
        exactAlarmsAllowed: true,
      );
    }
    final androidPlugin = _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) {
      return const AlarmPermissionStatus(
        notificationsEnabled: true,
        exactAlarmsAllowed: true,
      );
    }

    final notifOk = await androidPlugin.areNotificationsEnabled() ?? false;
    final exactOk = await androidPlugin.canScheduleExactNotifications() ?? true;
    return AlarmPermissionStatus(
      notificationsEnabled: notifOk,
      exactAlarmsAllowed: exactOk,
    );
  }

  int notificationIdFor(String alarmId) => alarmId.hashCode & 0x7fffffff;

  int preAlarmNotificationIdFor(String alarmId) =>
      ('${alarmId}_pre').hashCode & 0x7fffffff;

  DateTime nextTriggerTime(AlarmModel alarm, {DateTime? now}) =>
      computeNextTriggerTime(alarm, now: now);

  String formatRemaining(DateTime target, {DateTime? now}) {
    final diff = target.difference(now ?? DateTime.now());
    if (diff.isNegative) return 'Segera';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    if (days > 0) return '$days hari $hours jam';
    if (hours > 0) return '$hours jam $minutes mnt';
    if (minutes > 0) return '$minutes menit lagi';
    return 'Kurang dari 1 menit';
  }

  Future<bool> isForegroundSyncEnabled() async {
    if (kIsWeb) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_foregroundSyncPrefKey) ?? true;
  }

  Future<void> setForegroundSyncEnabled(bool enabled) async {
    if (kIsWeb) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_foregroundSyncPrefKey, enabled);
    await syncForegroundServiceFromPrefs();
  }

  /// Keeps Firestore real-time alarm & dismiss listeners alive in background across Tablet/HP.
  Future<void> syncForegroundServiceFromPrefs() async {
    if (kIsWeb) return;
    final enabled = await isForegroundSyncEnabled();
    final androidPlugin = _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return;

    if (!enabled) {
      try {
        await androidPlugin.stopForegroundService();
      } catch (_) {}
      return;
    }

    try {
      await androidPlugin.startForegroundService(
        _foregroundSyncNotifId,
        'Genta Alarm • Sinkron Aktif',
        'Menjaga sinkronisasi real-time antar Tablet & HP tetap aktif',
        notificationDetails: const AndroidNotificationDetails(
          'genta_realtime_sync_ch',
          'Sinkronisasi Real-Time',
          channelDescription: 'Notifikasi hening menjaga sinkron alarm antar HP/Tablet',
          importance: Importance.min,
          priority: Priority.min,
          silent: true,
          playSound: false,
          enableVibration: false,
          ongoing: true,
          autoCancel: false,
          showWhen: false,
        ),
        startType: AndroidServiceStartType.startSticky,
        foregroundServiceTypes: {
          AndroidServiceForegroundType.foregroundServiceTypeDataSync,
        },
      );
    } catch (e) {
      debugPrint('Foreground sync service start warning: $e');
    }
  }

  bool _isSyncing = false;
  List<AlarmModel>? _queuedAlarms;
  String? _queuedDeviceId;

  Future<void> syncAlarms(
    List<AlarmModel> alarms,
    String currentDeviceId, {
    bool saveBackup = true,
  }) async {
    if (_isSyncing) {
      _queuedAlarms = alarms;
      _queuedDeviceId = currentDeviceId;
      return;
    }
    _isSyncing = true;
    try {
      await _performSyncAlarms(alarms, currentDeviceId, saveBackup: saveBackup);
      while (_queuedAlarms != null && _queuedDeviceId != null) {
        final nextAlarms = _queuedAlarms!;
        final nextDevice = _queuedDeviceId!;
        _queuedAlarms = null;
        _queuedDeviceId = null;
        await _performSyncAlarms(nextAlarms, nextDevice, saveBackup: saveBackup);
      }
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _performSyncAlarms(
    List<AlarmModel> alarms,
    String currentDeviceId, {
    bool saveBackup = true,
  }) async {
    if (saveBackup) {
      await saveLocalAlarmBackup(alarms);
    }
    if (kIsWeb) return;

    final desiredIds = <int>{};
    final coalescedIds = AlarmValidation.coalesceAlarmsForScheduling(
      alarms,
      currentDeviceId,
    ).map((a) => a.id).toSet();

    for (final alarm in alarms) {
      final nid = notificationIdFor(alarm.id);
      final preNid = preAlarmNotificationIdFor(alarm.id);

      if (alarm.isGlobal && alarm.lastDismissedAt != null) {
        final diff = DateTime.now().difference(alarm.lastDismissedAt!);
        if (diff.abs().inMinutes < 3) {
          await _notifications.cancel(nid);
          await _notifications.cancel(preNid);
          final port = IsolateNameServer.lookupPortByName(_audioStopPortName);
          port?.send('stop');
          await clearRingingWidgetState();
          if (alarm.lastDismissedBy != currentDeviceId) {
            await RingtoneService.instance.stopAlarmLoop();
            _remoteDismissController.add(alarm.id);
          }
        }
      }

      if (alarm.isEnabled &&
          alarm.appliesToDevice(currentDeviceId) &&
          coalescedIds.contains(alarm.id)) {
        desiredIds.add(nid);
        final triggerAt = nextTriggerTime(alarm);
        final isSilent =
            alarm.isSilentReminder || alarm.id == 'sleep_bedtime_alarm';
        final mainSig =
            '${triggerAt.millisecondsSinceEpoch}:${alarm.label}:${alarm.vibrate}:${alarm.soundName}:${alarm.volume}:${alarm.fadeInSeconds}:${alarm.isGlobal}:$isSilent';
        if (_scheduledSignatures[nid] != mainSig) {
          final params = {
            'alarmJson': jsonEncode(alarm.toBackupJson()),
            'alarmId': alarm.id,
            'label': alarm.label,
            'time': alarm.formattedTime,
            'vibrate': alarm.vibrate,
            'soundName': alarm.soundName,
            'volume': alarm.volume,
            'fadeInSeconds': alarm.fadeInSeconds,
            'isGlobal': alarm.isGlobal,
            'isSilentReminder': isSilent,
          };
          await _scheduleOneShotWithFallback(
            triggerAt,
            nid,
            params,
            useAlarmClock: !isSilent,
          );
          _scheduledSignatures[nid] = mainSig;
        }

        if (alarm.preAlarmMinutes > 0) {
          final preTime =
              triggerAt.subtract(Duration(minutes: alarm.preAlarmMinutes));
          if (preTime.isAfter(DateTime.now())) {
            desiredIds.add(preNid);
            final preSig =
                '${preTime.millisecondsSinceEpoch}:${alarm.label}:${alarm.formattedTime}';
            if (_scheduledSignatures[preNid] != preSig) {
              await _scheduleOneShotWithFallback(
                preTime,
                preNid,
                {
                  'alarmId': alarm.id,
                  'label': alarm.label,
                  'time': alarm.formattedTime,
                  'vibrate': false,
                  'soundName': 'morning_chime',
                  'isPreAlarm': true,
                },
                useAlarmClock: true,
              );
              _scheduledSignatures[preNid] = preSig;
            }
          } else {
            if (_scheduledSignatures.remove(preNid) != null ||
                _scheduledIds.contains(preNid)) {
              await AndroidAlarmManager.cancel(preNid);
              await _notifications.cancel(preNid);
            }
          }
        } else {
          if (_scheduledSignatures.remove(preNid) != null ||
              _scheduledIds.contains(preNid)) {
            await AndroidAlarmManager.cancel(preNid);
            await _notifications.cancel(preNid);
          }
        }
      } else {
        if (_scheduledSignatures.remove(nid) != null ||
            _scheduledIds.contains(nid)) {
          await AndroidAlarmManager.cancel(nid);
          await _notifications.cancel(nid);
        }
        if (_scheduledSignatures.remove(preNid) != null ||
            _scheduledIds.contains(preNid)) {
          await AndroidAlarmManager.cancel(preNid);
          await _notifications.cancel(preNid);
        }
      }
    }

    for (final oldId in _scheduledIds.difference(desiredIds)) {
      _scheduledSignatures.remove(oldId);
      await AndroidAlarmManager.cancel(oldId);
      await _notifications.cancel(oldId);
    }

    _scheduledIds
      ..clear()
      ..addAll(desiredIds);

    await updateHomeWidget(alarms, currentDeviceId);
  }

  Future<void> _scheduleOneShotWithFallback(
    DateTime triggerAt,
    int nid,
    Map<String, dynamic> params, {
    required bool useAlarmClock,
  }) async {
    try {
      await AndroidAlarmManager.oneShotAt(
        triggerAt,
        nid,
        alarmRingCallback,
        alarmClock: useAlarmClock,
        allowWhileIdle: true,
        exact: true,
        wakeup: true,
        rescheduleOnReboot: true,
        params: params,
      );
    } catch (e) {
      debugPrint('Exact/AlarmClock schedule failed, falling back: $e');
      try {
        await AndroidAlarmManager.oneShotAt(
          triggerAt,
          nid,
          alarmRingCallback,
          alarmClock: false,
          allowWhileIdle: true,
          exact: false,
          wakeup: true,
          rescheduleOnReboot: true,
          params: params,
        );
      } catch (e2) {
        debugPrint('Schedule alarm warning: $e2');
      }
    }
  }

  Future<void> cancelLocalNotification(String alarmId) async {
    if (kIsWeb) return;
    await _notifications.cancel(notificationIdFor(alarmId));
    await _notifications.cancel(preAlarmNotificationIdFor(alarmId));
    final port = IsolateNameServer.lookupPortByName(_audioStopPortName);
    port?.send('stop');
    await clearRingingWidgetState();
  }
}
