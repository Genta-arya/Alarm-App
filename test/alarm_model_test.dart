import 'package:flutter_test/flutter_test.dart';
import 'package:sync_alarm/models/alarm_history_model.dart';
import 'package:sync_alarm/models/alarm_model.dart';
import 'package:sync_alarm/models/device_model.dart';
import 'package:sync_alarm/models/ringtone_model.dart';
import 'package:sync_alarm/models/sleep_log_model.dart';
import 'package:sync_alarm/services/local_alarm_service.dart';
import 'package:sync_alarm/services/sleep_tracking_service.dart';

void main() {
  group('AlarmModel', () {
    test('appliesToDevice returns true for global alarms', () {
      final alarm = AlarmModel(
        id: 'a1',
        hour: 6,
        minute: 30,
        label: 'Bangun Pagi',
        repeatDays: const [1, 2, 3],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        updatedAt: DateTime(2026, 1, 1),
      );

      expect(alarm.appliesToDevice('device-1'), isTrue);
      expect(alarm.appliesToDevice('device-2'), isTrue);
      expect(alarm.formattedTime, '06:30');
    });

    test('appliesToDevice filters per-device alarms', () {
      final alarm = AlarmModel(
        id: 'a2',
        hour: 7,
        minute: 5,
        label: 'Meeting',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: false,
        targetDeviceIds: const ['device-2'],
        updatedAt: DateTime(2026, 1, 1),
      );

      expect(alarm.appliesToDevice('device-1'), isFalse);
      expect(alarm.appliesToDevice('device-2'), isTrue);
      expect(alarm.formattedTime, '07:05');
      expect(alarm.repeatSummary, 'Sekali saja');
    });

    test('repeatSummary handles weekdays and daily schedules', () {
      final weekdays = AlarmModel(
        id: 'a3',
        hour: 7,
        minute: 0,
        label: 'Kerja',
        repeatDays: const [1, 2, 3, 4, 5],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        updatedAt: DateTime(2026, 1, 1),
      );
      expect(weekdays.repeatSummary, 'Hari kerja');

      final daily = weekdays.copyWith(repeatDays: const [1, 2, 3, 4, 5, 6, 7]);
      expect(daily.repeatSummary, 'Setiap hari');
    });
  });

  group('LocalAlarmService', () {
    test('nextTriggerTime schedules for next day if time already passed', () {
      final alarm = AlarmModel(
        id: 'a4',
        hour: 6,
        minute: 0,
        label: 'Test',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        updatedAt: DateTime(2026, 1, 1),
      );

      final now = DateTime(2026, 1, 1, 8, 0);
      final next = LocalAlarmService.instance.nextTriggerTime(alarm, now: now);
      expect(next, DateTime(2026, 1, 2, 6, 0));
    });

    test('nextTriggerTime skips first occurrence when skipNextOnce is true', () {
      final alarm = AlarmModel(
        id: 'a5',
        hour: 9,
        minute: 0,
        label: 'Skip Test',
        repeatDays: const [1, 2, 3, 4, 5, 6, 7],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        skipNextOnce: true,
        updatedAt: DateTime(2026, 1, 1),
      );

      final now = DateTime(2026, 1, 1, 7, 0);
      final next = LocalAlarmService.instance.nextTriggerTime(alarm, now: now);
      expect(next, DateTime(2026, 1, 2, 9, 0));
    });

    test('nextTriggerTime prioritizes future snoozedUntil', () {
      final now = DateTime(2026, 1, 1, 7, 0);
      final snooze = DateTime(2026, 1, 1, 7, 10);
      final alarm = AlarmModel(
        id: 'a6',
        hour: 9,
        minute: 0,
        label: 'Snooze Test',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        snoozedUntil: snooze,
        updatedAt: now,
      );

      final next = LocalAlarmService.instance.nextTriggerTime(alarm, now: now);
      expect(next, snooze);
    });
  });

  group('RingtoneItem', () {
    test('builtInRingtones includes 10 items and resolves fallback safely', () {
      expect(RingtoneItem.builtInRingtones.length, 10);
      expect(RingtoneItem.findById('radar_alert').name, 'Radar Alert');
      expect(RingtoneItem.findById('unknown_id').id, 'morning_chime');
    });

    test('toCloudMap preserves Cloudinary URL and excludes local path', () {
      const item = RingtoneItem(
        id: 'custom_123',
        name: 'My Ringtone',
        subtitle: 'Cloudinary + Backup Lokal',
        category: 'Kustom',
        isCustom: true,
        localFilePath: '/data/user/0/app/custom_123.mp3',
        cloudUrl: 'https://res.cloudinary.com/ephsphyt/video/upload/custom_123.mp3',
        fileExtension: 'mp3',
      );
      final map = item.toCloudMap();
      expect(map['cloudUrl'], item.cloudUrl);
      expect(map.containsKey('localFilePath'), isFalse);
      final parsed = RingtoneItem.fromJson(map);
      expect(parsed.isSyncedToCloud, isTrue);
    });
  });

  group('AlarmModel local backup', () {
    test('toBackupJson round-trips via fromMap', () {
      final original = AlarmModel(
        id: 'b1',
        hour: 5,
        minute: 45,
        label: 'Subuh',
        repeatDays: const [1, 2, 3, 4, 5, 6, 7],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        soundName: 'morning_chime',
        dismissChallenge: 'math',
        isSilentReminder: true,
        updatedAt: DateTime(2026, 11, 28, 6, 0),
      );

      final restored = AlarmModel.fromMap(original.toBackupJson());
      expect(restored.id, original.id);
      expect(restored.formattedTime, '05:45');
      expect(restored.dismissChallenge, 'math');
      expect(restored.isSilentReminder, isTrue);
      expect(restored.repeatDays, original.repeatDays);
    });
  });

  group('SleepTrackingService & SleepLogModel', () {
    test('detects awake when any of 3 devices has screen on during night', () {
      const goal = SleepGoalConfig(
        bedtimeHour: 22,
        bedtimeMinute: 0,
        wakeHour: 5,
        wakeMinute: 30,
        idleThresholdMinutes: 20,
      );
      final now = DateTime(2026, 11, 28, 23, 15);
      final devices = [
        DeviceModel(
          deviceId: 'd1',
          deviceName: 'HP 1',
          lastSeen: now.subtract(const Duration(minutes: 40)),
          lastActiveAt: now.subtract(const Duration(minutes: 40)),
          isScreenOn: false,
        ),
        DeviceModel(
          deviceId: 'd2',
          deviceName: 'HP 2',
          lastSeen: now,
          lastActiveAt: now,
          isScreenOn: true,
        ),
      ];

      final res = SleepTrackingService.instance.evaluateDevices(
        goal: goal,
        devices: devices,
        now: now,
      );
      expect(res.status, SleepInferenceStatus.awakeDeviceActive);
    });

    test('detects likely asleep once all devices idle >= threshold', () {
      const goal = SleepGoalConfig(
        bedtimeHour: 22,
        bedtimeMinute: 0,
        wakeHour: 5,
        wakeMinute: 30,
        idleThresholdMinutes: 20,
      );
      final now = DateTime(2026, 11, 28, 23, 30);
      final devices = [
        DeviceModel(
          deviceId: 'd1',
          deviceName: 'HP 1',
          lastSeen: now.subtract(const Duration(minutes: 50)),
          lastActiveAt: now.subtract(const Duration(minutes: 50)),
          isScreenOn: false,
        ),
        DeviceModel(
          deviceId: 'd2',
          deviceName: 'HP 2',
          lastSeen: now.subtract(const Duration(minutes: 25)),
          lastActiveAt: now.subtract(const Duration(minutes: 25)),
          isScreenOn: false,
        ),
      ];

      final res = SleepTrackingService.instance.evaluateDevices(
        goal: goal,
        devices: devices,
        now: now,
      );
      expect(res.status, SleepInferenceStatus.likelyAsleep);
      expect(res.fellAsleepAt, now.subtract(const Duration(minutes: 25)));
    });

    test('treats stale isScreenOn=true device as screen off / offline', () {
      const goal = SleepGoalConfig(
        bedtimeHour: 22,
        bedtimeMinute: 0,
        wakeHour: 5,
        wakeMinute: 30,
        idleThresholdMinutes: 20,
      );
      final now = DateTime(2026, 11, 28, 23, 30);
      final stalePhone = DeviceModel(
        deviceId: 'd_dead',
        deviceName: 'HP Mati',
        lastSeen: now.subtract(const Duration(minutes: 30)),
        lastActiveAt: now.subtract(const Duration(minutes: 30)),
        isScreenOn: true, // Stuck true because phone powered off
      );

      expect(stalePhone.isEffectivelyScreenOn(now: now), isFalse);
      expect(stalePhone.isOffline(now: now), isTrue);
      expect(stalePhone.screenStatusLabel(now: now), contains('Offline'));

      final res = SleepTrackingService.instance.evaluateDevices(
        goal: goal,
        devices: [stalePhone],
        now: now,
      );
      expect(res.status, SleepInferenceStatus.likelyAsleep);
    });

    test('computeSleepScore and cycles calculate realistic metrics', () {
      final score = SleepLogModel.computeSleepScore(
        durationMinutes: 450,
        targetDurationMinutes: 450,
        latencyMinutes: 10,
        interruptionCount: 0,
      );
      expect(score, 100);
      expect(SleepLogModel.computeCycles(450), 5.0);
    });
  });

  group('AlarmHistoryModel', () {
    test('maps action labels cleanly', () {
      final h = AlarmHistoryModel(
        id: 'h1',
        alarmId: 'a1',
        label: 'Kerja',
        scheduledTime: '06:00',
        action: 'snooze',
        deviceId: 'd1',
        deviceName: 'HP Kamar',
        createdAt: DateTime(2026, 11, 28, 6, 5),
      );
      expect(h.actionLabel, 'Ditunda');
    });
  });
}
