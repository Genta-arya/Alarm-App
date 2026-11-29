import 'package:flutter_test/flutter_test.dart';
import 'package:sync_alarm/models/alarm_model.dart';
import 'package:sync_alarm/utils/alarm_validation.dart';

AlarmModel _makeAlarm({
  required String id,
  int hour = 7,
  int minute = 0,
  String label = 'Alarm',
  List<int> repeatDays = const [],
  bool isEnabled = true,
  bool isGlobal = true,
  List<String> targetDeviceIds = const [],
  bool isSilentReminder = false,
  DateTime? updatedAt,
}) {
  return AlarmModel(
    id: id,
    hour: hour,
    minute: minute,
    label: label,
    repeatDays: repeatDays,
    isEnabled: isEnabled,
    isGlobal: isGlobal,
    targetDeviceIds: targetDeviceIds,
    isSilentReminder: isSilentReminder,
    updatedAt: updatedAt ?? DateTime(2026, 11, 28, 8, 0),
  );
}

void main() {
  group('AlarmValidation', () {
    final mondayMorning = DateTime(2026, 11, 30, 5, 0); // Monday

    test('blocks duplicate active global alarm at exact same hour & minute', () {
      final existing = [_makeAlarm(id: 'a1', hour: 6, minute: 30, label: 'Pagi')];
      final candidate = _makeAlarm(id: 'a2', hour: 6, minute: 30, label: 'Duplikat');

      final res = AlarmValidation.validateAlarmSave(
        candidate,
        existing,
        now: mondayMorning,
      );
      expect(res.isValid, isFalse);
      expect(res.conflictingAlarm?.id, 'a1');
    });

    test('allows same time when repeat days do not overlap', () {
      final existing = [
        _makeAlarm(
          id: 'a1',
          hour: 6,
          minute: 30,
          repeatDays: const [1, 2, 3, 4, 5],
        ),
      ];
      final weekend = _makeAlarm(
        id: 'a2',
        hour: 6,
        minute: 30,
        repeatDays: const [6, 7],
      );

      final res = AlarmValidation.validateAlarmSave(
        weekend,
        existing,
        now: mondayMorning,
      );
      expect(res.isValid, isTrue);
    });

    test('allows same time for disjoint Per-Device targets', () {
      final existing = [
        _makeAlarm(
          id: 'a1',
          hour: 7,
          minute: 0,
          isGlobal: false,
          targetDeviceIds: const ['hp-1'],
        ),
      ];
      final otherDevice = _makeAlarm(
        id: 'a2',
        hour: 7,
        minute: 0,
        isGlobal: false,
        targetDeviceIds: const ['tablet-1'],
      );

      final res = AlarmValidation.validateAlarmSave(
        otherDevice,
        existing,
        now: mondayMorning,
      );
      expect(res.isValid, isTrue);
    });

    test('detects conflict between one-time alarm and repeating weekday alarm', () {
      // mondayMorning is Monday (weekday == 1), 05:00 -> next 07:00 fires Monday
      final existing = [
        _makeAlarm(
          id: 'a1',
          hour: 7,
          minute: 0,
          repeatDays: const [1, 3, 5],
        ),
      ];
      final oneTimeToday = _makeAlarm(
        id: 'a2',
        hour: 7,
        minute: 0,
        repeatDays: const [],
      );

      final res = AlarmValidation.validateAlarmSave(
        oneTimeToday,
        existing,
        now: mondayMorning,
      );
      expect(res.isValid, isFalse);
    });

    test('enforces maxActiveAlarms cap', () {
      final existing = List.generate(
        AlarmValidation.maxActiveAlarms,
        (i) => _makeAlarm(
          id: 'a$i',
          hour: i ~/ 60,
          minute: i % 60,
        ),
      );
      final extra = _makeAlarm(id: 'extra', hour: 23, minute: 55);

      final res = AlarmValidation.validateAlarmSave(
        extra,
        existing,
        now: mondayMorning,
      );
      expect(res.isValid, isFalse);
      expect(res.errorMessage, contains('${AlarmValidation.maxActiveAlarms}'));
    });

    test('findNextFreeSlot shifts to next free minute (+5m)', () {
      final existing = [
        _makeAlarm(id: 'a1', hour: 6, minute: 0),
      ];
      final slot = AlarmValidation.findNextFreeSlot(
        baseHour: 6,
        baseMinute: 0,
        repeatDays: const [],
        isGlobal: true,
        targetDeviceIds: const [],
        existingAlarms: existing,
        now: mondayMorning,
      );

      expect(slot, isNotNull);
      expect(slot!.hour, 6);
      expect(slot.minute, 5);
    });

    test('coalesceAlarmsForScheduling collapses 10 same-minute alarms to 1', () {
      final spamAlarms = List.generate(
        10,
        (i) => _makeAlarm(
          id: 'spam_$i',
          hour: 7,
          minute: 15,
          label: 'Spam $i',
          updatedAt: DateTime(2026, 11, 28, 7, i),
        ),
      );

      final coalesced = AlarmValidation.coalesceAlarmsForScheduling(
        spamAlarms,
        'dev-1',
        now: mondayMorning,
      );

      expect(coalesced.length, 1);
      expect(coalesced.first.id, 'spam_9');
    });
  });

  group('AlarmModel.fromMap safety', () {
    test('clamps out-of-range hour, minute, volume, snooze, and weekdays', () {
      final parsed = AlarmModel.fromMap({
        'id': 'corrupt',
        'hour': 99,
        'minute': -5,
        'repeatDays': [0, 1, 1, 8, 5],
        'volume': 9.5,
        'snoozeMinutes': 0,
      });

      expect(parsed.hour, 23);
      expect(parsed.minute, 0);
      expect(parsed.repeatDays, [1, 5]);
      expect(parsed.volume, 1.0);
      expect(parsed.snoozeMinutes, 1);
    });
  });
}
