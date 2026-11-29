import '../models/alarm_model.dart';
import '../models/device_model.dart';
import '../models/sleep_log_model.dart';
import 'firebase_service.dart';

enum SleepInferenceStatus {
  outsideWindow,
  awakeDeviceActive,
  idleWaitingThreshold,
  likelyAsleep,
}

class SleepEvaluationResult {
  final SleepInferenceStatus status;
  final String headline;
  final String detail;
  final DeviceModel? lastActiveDevice;
  final DateTime? lastActiveAt;
  final DateTime? fellAsleepAt;

  const SleepEvaluationResult({
    required this.status,
    required this.headline,
    required this.detail,
    this.lastActiveDevice,
    this.lastActiveAt,
    this.fellAsleepAt,
  });
}

/// Evaluates cross-device screen/unlock activity to infer sleep state and record sleep analytics.
class SleepTrackingService {
  SleepTrackingService._();
  static final SleepTrackingService instance = SleepTrackingService._();

  FirebaseService get _firebase => FirebaseService();

  /// Computes today's sleep log key (`yyyy-MM-dd` representing the wake-up morning date).
  String sessionDateKeyFor(SleepGoalConfig goal, DateTime now) {
    final bedtimeToday = DateTime(
      now.year,
      now.month,
      now.day,
      goal.bedtimeHour,
      goal.bedtimeMinute,
    );
    // If current time is at or after bedtime - 1h, attribute to tomorrow's wake morning.
    final anchor = now.isAfter(bedtimeToday.subtract(const Duration(hours: 1)))
        ? now.add(const Duration(days: 1))
        : now;
    final m = anchor.month.toString().padLeft(2, '0');
    final d = anchor.day.toString().padLeft(2, '0');
    return '${anchor.year}-$m-$d';
  }

  /// Evaluates all Android devices to determine if the user is awake or asleep.
  SleepEvaluationResult evaluateDevices({
    required SleepGoalConfig goal,
    required List<DeviceModel> devices,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final androidDevices =
        devices.where((d) => d.platform == 'android').toList();

    DeviceModel? latestDev;
    DateTime? latestActive;
    bool anyScreenOn = false;

    for (final dev in androidDevices) {
      if (dev.isEffectivelyScreenOn(now: current)) anyScreenOn = true;
      final t = dev.lastActiveAt ?? dev.lastSeen;
      if (latestActive == null || t.isAfter(latestActive)) {
        latestActive = t;
        latestDev = dev;
      }
    }

    var targetBedtime = DateTime(
      current.year,
      current.month,
      current.day,
      goal.bedtimeHour,
      goal.bedtimeMinute,
    );
    // If after midnight and before noon, targetBedtime was last night.
    if (current.hour < 12 && goal.bedtimeHour >= 12) {
      targetBedtime = targetBedtime.subtract(const Duration(days: 1));
    }

    final windowStart = targetBedtime.subtract(const Duration(minutes: 30));
    final windowEnd = targetBedtime.add(
      Duration(minutes: goal.targetDurationMinutes + 120),
    );

    if (current.isBefore(windowStart) || current.isAfter(windowEnd)) {
      return SleepEvaluationResult(
        status: SleepInferenceStatus.outsideWindow,
        headline: 'Menunggu Jam Tidur (${goal.formattedBedtime})',
        detail: androidDevices.isEmpty
            ? 'Belum ada device Android terpantau.'
            : 'Memantau ${androidDevices.length} HP secara otomatis saat memasuki jam tidur.',
        lastActiveDevice: latestDev,
        lastActiveAt: latestActive,
      );
    }

    if (anyScreenOn) {
      final activeDev = androidDevices
              .where((d) => d.isEffectivelyScreenOn(now: current))
              .firstOrNull ??
          latestDev;
      return SleepEvaluationResult(
        status: SleepInferenceStatus.awakeDeviceActive,
        headline: 'Masih Terjaga',
        detail:
            '${activeDev?.displayName ?? "Device"} sedang menyala / digunakan.',
        lastActiveDevice: activeDev,
        lastActiveAt: current,
      );
    }

    if (latestActive == null) {
      return const SleepEvaluationResult(
        status: SleepInferenceStatus.idleWaitingThreshold,
        headline: 'Menunggu Sinyal Device',
        detail: 'Belum ada data keaktifan layar malam ini.',
      );
    }

    final idleMins = current.difference(latestActive).inMinutes;
    if (idleMins >= goal.idleThresholdMinutes) {
      return SleepEvaluationResult(
        status: SleepInferenceStatus.likelyAsleep,
        headline: 'Terdeteksi Sudah Tidur',
        detail:
            'Semua ${androidDevices.length} HP diam $idleMins mnt (terakhir: ${latestDev?.displayName ?? "-"})',
        lastActiveDevice: latestDev,
        lastActiveAt: latestActive,
        fellAsleepAt: latestActive,
      );
    }

    final remain = goal.idleThresholdMinutes - idleMins;
    return SleepEvaluationResult(
      status: SleepInferenceStatus.idleWaitingThreshold,
      headline: 'Layar Mati ($idleMins mnt)',
      detail:
          'Menunggu $remain mnt lagi tanpa aktivitas di ${androidDevices.length} HP untuk konfirmasi tidur.',
      lastActiveDevice: latestDev,
      lastActiveAt: latestActive,
    );
  }

  /// Creates/updates tonight's SleepLogModel in Firestore based on cross-device inference.
  Future<void> syncNightlyLog({
    required SleepGoalConfig goal,
    required List<DeviceModel> devices,
    SleepLogModel? existingToday,
  }) async {
    if (!goal.autoTrackEnabled) return;
    final now = DateTime.now();
    final eval = evaluateDevices(goal: goal, devices: devices, now: now);
    if (eval.status == SleepInferenceStatus.outsideWindow) return;

    final key = sessionDateKeyFor(goal, now);
    var targetBed = DateTime(
      now.year,
      now.month,
      now.day,
      goal.bedtimeHour,
      goal.bedtimeMinute,
    );
    if (now.hour < 12 && goal.bedtimeHour >= 12) {
      targetBed = targetBed.subtract(const Duration(days: 1));
    }
    final targetWake = targetBed.add(Duration(minutes: goal.targetDurationMinutes));

    int interruptions = existingToday?.interruptionCount ?? 0;
    int awakeMins = existingToday?.awakeMinutes ?? 0;

    DateTime? fellAsleep = existingToday?.actualFellAsleepAt;
    if (eval.status == SleepInferenceStatus.likelyAsleep) {
      fellAsleep ??= eval.fellAsleepAt;
    } else if (eval.status == SleepInferenceStatus.awakeDeviceActive &&
        fellAsleep != null) {
      // User unlocked phone after falling asleep -> record interruption.
      if (existingToday?.lastActiveAt == null ||
          now.difference(existingToday!.lastActiveAt!).inMinutes >= 5) {
        interruptions++;
        awakeMins += 5;
      }
    }

    final durMins = fellAsleep != null
        ? (now.difference(fellAsleep).inMinutes - awakeMins).clamp(0, 960)
        : 0;
    final latency = fellAsleep != null
        ? fellAsleep.difference(targetBed).inMinutes.abs()
        : 0;

    final log = SleepLogModel(
      dateKey: key,
      targetBedtime: targetBed,
      targetWakeTime: targetWake,
      actualFellAsleepAt: fellAsleep,
      actualWokeUpAt: existingToday?.actualWokeUpAt,
      interruptionCount: interruptions,
      awakeMinutes: awakeMins,
      lastActiveDeviceName: eval.lastActiveDevice?.displayName,
      lastActiveAt: eval.lastActiveAt ?? now,
      sleepScore: SleepLogModel.computeSleepScore(
        durationMinutes: durMins,
        targetDurationMinutes: goal.targetDurationMinutes,
        latencyMinutes: latency,
        interruptionCount: interruptions,
      ),
      cyclesCompleted: SleepLogModel.computeCycles(durMins),
      isOngoing: existingToday?.actualWokeUpAt == null,
    );

    await _firebase.saveSleepLog(log);
  }

  /// Finalizes tonight's sleep log when the morning Wake-Up alarm is dismissed.
  Future<void> completeWakeUpSession({
    required SleepGoalConfig goal,
    required List<DeviceModel> devices,
    SleepLogModel? currentLog,
  }) async {
    final now = DateTime.now();
    final key = sessionDateKeyFor(goal, now);
    final targetBed = currentLog?.targetBedtime ??
        DateTime(now.year, now.month, now.day, goal.bedtimeHour, goal.bedtimeMinute)
            .subtract(Duration(days: now.hour < 12 && goal.bedtimeHour >= 12 ? 1 : 0));
    final eval = evaluateDevices(goal: goal, devices: devices, now: now);
    final fellAsleep =
        currentLog?.actualFellAsleepAt ?? eval.fellAsleepAt ?? targetBed;

    final awakeMins = currentLog?.awakeMinutes ?? 0;
    final interruptions = currentLog?.interruptionCount ?? 0;
    final durMins =
        (now.difference(fellAsleep).inMinutes - awakeMins).clamp(0, 960);
    final latency = fellAsleep.difference(targetBed).inMinutes.abs();

    final finalized = SleepLogModel(
      dateKey: key,
      targetBedtime: targetBed,
      targetWakeTime: now,
      actualFellAsleepAt: fellAsleep,
      actualWokeUpAt: now,
      interruptionCount: interruptions,
      awakeMinutes: awakeMins,
      lastActiveDeviceName:
          currentLog?.lastActiveDeviceName ?? eval.lastActiveDevice?.displayName,
      lastActiveAt: currentLog?.lastActiveAt ?? eval.lastActiveAt,
      sleepScore: SleepLogModel.computeSleepScore(
        durationMinutes: durMins,
        targetDurationMinutes: goal.targetDurationMinutes,
        latencyMinutes: latency,
        interruptionCount: interruptions,
      ),
      cyclesCompleted: SleepLogModel.computeCycles(durMins),
      isOngoing: false,
    );

    await _firebase.saveSleepLog(finalized);
  }

  /// Saves a paired Bedtime Reminder + Morning Wake-Up Alarm synced across all devices.
  Future<SleepGoalConfig> savePairedSleepSchedule({
    required SleepGoalConfig config,
    required String soundName,
  }) async {
    final bedId = config.bedtimeAlarmId ?? 'sleep_bedtime_alarm';
    final wakeId = config.wakeAlarmId ?? 'sleep_wakeup_alarm';

    final bedtimeAlarm = AlarmModel(
      id: bedId,
      hour: config.bedtimeHour,
      minute: config.bedtimeMinute,
      label: 'Waktunya Tidur',
      repeatDays: const [1, 2, 3, 4, 5, 6, 7],
      isEnabled: true,
      isGlobal: true,
      targetDeviceIds: const [],
      vibrate: false,
      soundName: 'zen_marimba',
      fadeInSeconds: 0,
      groupTag: 'Tidur',
      isSilentReminder: true,
      updatedAt: DateTime.now(),
    );

    final wakeAlarm = AlarmModel(
      id: wakeId,
      hour: config.wakeHour,
      minute: config.wakeMinute,
      label: 'Bangun Tidur',
      repeatDays: const [1, 2, 3, 4, 5, 6, 7],
      isEnabled: true,
      isGlobal: true,
      targetDeviceIds: const [],
      soundName: soundName,
      fadeInSeconds: 20,
      preAlarmMinutes: 10,
      groupTag: 'Tidur',
      updatedAt: DateTime.now(),
    );

    final updated = config.copyWith(
      bedtimeAlarmId: bedId,
      wakeAlarmId: wakeId,
    );

    await _firebase.saveAlarm(bedtimeAlarm);
    await _firebase.saveAlarm(wakeAlarm);
    await _firebase.saveSleepGoal(updated);
    return updated;
  }
}
