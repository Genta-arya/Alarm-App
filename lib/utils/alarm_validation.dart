import '../models/alarm_model.dart';
import '../services/local_alarm_service.dart';

class AlarmValidationResult {
  final String? errorMessage;
  final AlarmModel? conflictingAlarm;

  const AlarmValidationResult._({
    this.errorMessage,
    this.conflictingAlarm,
  });

  const AlarmValidationResult.ok() : this._();

  const AlarmValidationResult.error(
    String message, {
    AlarmModel? conflictingAlarm,
  }) : this._(
          errorMessage: message,
          conflictingAlarm: conflictingAlarm,
        );

  bool get isValid => errorMessage == null;
}

/// Validation & scheduling coalescing rules to prevent same-minute alarm spam and UI crashes.
class AlarmValidation {
  const AlarmValidation._();

  static const int maxActiveAlarms = 30;

  static bool targetsOverlap(AlarmModel a, AlarmModel b) {
    if (a.isGlobal || b.isGlobal) return true;
    final bTargets = b.targetDeviceIds.toSet();
    return a.targetDeviceIds.any(bTargets.contains);
  }

  static bool schedulesOverlap(
    AlarmModel a,
    AlarmModel b, {
    DateTime? now,
  }) {
    if (a.hour != b.hour || a.minute != b.minute) return false;

    final aDays = a.repeatDays.toSet();
    final bDays = b.repeatDays.toSet();

    // Two one-time alarms at the exact same HH:mm fire on the exact same date.
    if (aDays.isEmpty && bDays.isEmpty) return true;

    // Two repeating alarms conflict if they share at least one weekday.
    if (aDays.isNotEmpty && bDays.isNotEmpty) {
      return aDays.any(bDays.contains);
    }

    // One-time vs repeating: check if the one-time alarm's next trigger day
    // falls on any weekday covered by the repeating alarm.
    final oneTime = aDays.isEmpty ? a : b;
    final repeatingDays = aDays.isEmpty ? bDays : aDays;
    final nextWeekday = computeNextTriggerTime(oneTime, now: now).weekday;
    return repeatingDays.contains(nextWeekday);
  }

  /// Returns the first active [AlarmModel] in [existingAlarms] that conflicts with [candidate].
  static AlarmModel? findConflictingAlarm(
    AlarmModel candidate,
    List<AlarmModel> existingAlarms, {
    DateTime? now,
  }) {
    if (!candidate.isEnabled) return null;
    for (final other in existingAlarms) {
      if (other.id == candidate.id) continue;
      if (!other.isEnabled) continue;
      if (!targetsOverlap(candidate, other)) continue;
      if (schedulesOverlap(candidate, other, now: now)) {
        return other;
      }
    }
    return null;
  }

  /// Validates saving or enabling [candidate] against [existingAlarms].
  static AlarmValidationResult validateAlarmSave(
    AlarmModel candidate,
    List<AlarmModel> existingAlarms, {
    DateTime? now,
  }) {
    if (!candidate.isGlobal && candidate.targetDeviceIds.isEmpty) {
      return const AlarmValidationResult.error(
        'Pilih minimal 1 device untuk alarm Per-Device.',
      );
    }

    if (!candidate.isEnabled) {
      return const AlarmValidationResult.ok();
    }

    final activeOtherCount = existingAlarms
        .where((a) => a.id != candidate.id && a.isEnabled)
        .length;
    if (activeOtherCount >= maxActiveAlarms) {
      return const AlarmValidationResult.error(
        'Maksimal $maxActiveAlarms alarm aktif tercapai. Matikan atau hapus alarm lain dulu.',
      );
    }

    final conflict = findConflictingAlarm(
      candidate,
      existingAlarms,
      now: now,
    );
    if (conflict != null) {
      final scope = conflict.isGlobal ? 'Semua Device' : 'Device yang sama';
      return AlarmValidationResult.error(
        'Sudah ada alarm aktif "${conflict.label}" di jam ${conflict.formattedTime} '
        '(${conflict.repeatSummary} • $scope). Ubah jam, hari, atau target device.',
        conflictingAlarm: conflict,
      );
    }

    return const AlarmValidationResult.ok();
  }

  /// Finds the nearest non-conflicting (hour, minute) slot starting from preferred offsets.
  static ({int hour, int minute})? findNextFreeSlot({
    required int baseHour,
    required int baseMinute,
    required List<int> repeatDays,
    required bool isGlobal,
    required List<String> targetDeviceIds,
    required List<AlarmModel> existingAlarms,
    String? excludeId,
    DateTime? now,
  }) {
    final preferredOffsets = <int>[
      5,
      10,
      15,
      20,
      30,
      45,
      60,
      for (int i = 1; i < 1440; i++) i,
    ];
    final seen = <int>{};
    final baseTotal = baseHour * 60 + baseMinute;

    for (final offset in preferredOffsets) {
      final modOffset = offset % 1440;
      if (modOffset == 0 || !seen.add(modOffset)) continue;
      final nextTotal = (baseTotal + modOffset) % 1440;
      final h = nextTotal ~/ 60;
      final m = nextTotal % 60;

      final probe = AlarmModel(
        id: excludeId ?? '__probe__',
        hour: h,
        minute: m,
        label: 'Probe',
        repeatDays: repeatDays,
        isEnabled: true,
        isGlobal: isGlobal,
        targetDeviceIds: targetDeviceIds,
        updatedAt: now ?? DateTime.now(),
      );

      if (findConflictingAlarm(probe, existingAlarms, now: now) == null) {
        return (hour: h, minute: m);
      }
    }
    return null;
  }

  /// Coalesces active alarms for [deviceId] so at most ONE loud alarm and ONE silent
  /// reminder can be scheduled per exact trigger minute (`YYYY-MM-DD HH:mm`).
  static List<AlarmModel> coalesceAlarmsForScheduling(
    List<AlarmModel> alarms,
    String deviceId, {
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final buckets = <String, AlarmModel>{};

    for (final alarm in alarms) {
      if (!alarm.isEnabled || !alarm.appliesToDevice(deviceId)) continue;
      final trigger = computeNextTriggerTime(alarm, now: current);
      final isSilent =
          alarm.isSilentReminder || alarm.id == 'sleep_bedtime_alarm';
      final bucketKey =
          '${trigger.year}-${trigger.month}-${trigger.day}-${trigger.hour}-${trigger.minute}|${isSilent ? "s" : "l"}';

      final existing = buckets[bucketKey];
      if (existing == null || _hasHigherPriority(alarm, existing)) {
        buckets[bucketKey] = alarm;
      }
    }

    final result = buckets.values.toList();
    result.sort(
      (a, b) => computeNextTriggerTime(a, now: current)
          .compareTo(computeNextTriggerTime(b, now: current)),
    );
    return result;
  }

  static bool _hasHigherPriority(AlarmModel candidate, AlarmModel current) {
    // Prefer Per-Device specific alarm over Global if both somehow target same minute.
    if (candidate.isGlobal != current.isGlobal) {
      return !candidate.isGlobal;
    }
    final timeCmp = candidate.updatedAt.compareTo(current.updatedAt);
    if (timeCmp != 0) return timeCmp > 0;
    return candidate.id.compareTo(current.id) < 0;
  }
}
