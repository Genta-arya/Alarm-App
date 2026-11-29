import 'package:cloud_firestore/cloud_firestore.dart';

/// User's synced Sleep Schedule configuration (Bedtime + Wake-up alarm pair).
class SleepGoalConfig {
  final int bedtimeHour;
  final int bedtimeMinute;
  final int wakeHour;
  final int wakeMinute;
  final int idleThresholdMinutes;
  final bool autoTrackEnabled;
  final String? bedtimeAlarmId;
  final String? wakeAlarmId;

  const SleepGoalConfig({
    this.bedtimeHour = 22,
    this.bedtimeMinute = 0,
    this.wakeHour = 5,
    this.wakeMinute = 30,
    this.idleThresholdMinutes = 20,
    this.autoTrackEnabled = true,
    this.bedtimeAlarmId,
    this.wakeAlarmId,
  });

  String get formattedBedtime =>
      '${bedtimeHour.toString().padLeft(2, '0')}:${bedtimeMinute.toString().padLeft(2, '0')}';

  String get formattedWakeTime =>
      '${wakeHour.toString().padLeft(2, '0')}:${wakeMinute.toString().padLeft(2, '0')}';

  int get targetDurationMinutes {
    final bed = bedtimeHour * 60 + bedtimeMinute;
    final wake = wakeHour * 60 + wakeMinute;
    var diff = wake - bed;
    if (diff <= 0) diff += 24 * 60;
    return diff;
  }

  Map<String, dynamic> toMap() => {
        'bedtimeHour': bedtimeHour,
        'bedtimeMinute': bedtimeMinute,
        'wakeHour': wakeHour,
        'wakeMinute': wakeMinute,
        'idleThresholdMinutes': idleThresholdMinutes,
        'autoTrackEnabled': autoTrackEnabled,
        'bedtimeAlarmId': bedtimeAlarmId,
        'wakeAlarmId': wakeAlarmId,
      };

  factory SleepGoalConfig.fromMap(Map<String, dynamic> map) {
    return SleepGoalConfig(
      bedtimeHour: (map['bedtimeHour'] as num?)?.toInt() ?? 22,
      bedtimeMinute: (map['bedtimeMinute'] as num?)?.toInt() ?? 0,
      wakeHour: (map['wakeHour'] as num?)?.toInt() ?? 5,
      wakeMinute: (map['wakeMinute'] as num?)?.toInt() ?? 30,
      idleThresholdMinutes:
          (map['idleThresholdMinutes'] as num?)?.toInt() ?? 20,
      autoTrackEnabled: map['autoTrackEnabled'] as bool? ?? true,
      bedtimeAlarmId: map['bedtimeAlarmId'] as String?,
      wakeAlarmId: map['wakeAlarmId'] as String?,
    );
  }

  SleepGoalConfig copyWith({
    int? bedtimeHour,
    int? bedtimeMinute,
    int? wakeHour,
    int? wakeMinute,
    int? idleThresholdMinutes,
    bool? autoTrackEnabled,
    String? bedtimeAlarmId,
    String? wakeAlarmId,
  }) {
    return SleepGoalConfig(
      bedtimeHour: bedtimeHour ?? this.bedtimeHour,
      bedtimeMinute: bedtimeMinute ?? this.bedtimeMinute,
      wakeHour: wakeHour ?? this.wakeHour,
      wakeMinute: wakeMinute ?? this.wakeMinute,
      idleThresholdMinutes: idleThresholdMinutes ?? this.idleThresholdMinutes,
      autoTrackEnabled: autoTrackEnabled ?? this.autoTrackEnabled,
      bedtimeAlarmId: bedtimeAlarmId ?? this.bedtimeAlarmId,
      wakeAlarmId: wakeAlarmId ?? this.wakeAlarmId,
    );
  }
}

/// Nightly sleep session detected across all connected devices.
class SleepLogModel {
  final String dateKey; // yyyy-MM-dd
  final DateTime targetBedtime;
  final DateTime targetWakeTime;
  final DateTime? actualFellAsleepAt;
  final DateTime? actualWokeUpAt;
  final int interruptionCount;
  final int awakeMinutes;
  final String? lastActiveDeviceName;
  final DateTime? lastActiveAt;
  final int sleepScore; // 0..100
  final double cyclesCompleted;
  final bool isOngoing;

  const SleepLogModel({
    required this.dateKey,
    required this.targetBedtime,
    required this.targetWakeTime,
    this.actualFellAsleepAt,
    this.actualWokeUpAt,
    this.interruptionCount = 0,
    this.awakeMinutes = 0,
    this.lastActiveDeviceName,
    this.lastActiveAt,
    this.sleepScore = 0,
    this.cyclesCompleted = 0.0,
    this.isOngoing = true,
  });

  int get actualDurationMinutes {
    if (actualFellAsleepAt == null) return 0;
    final end = actualWokeUpAt ?? DateTime.now();
    final mins = end.difference(actualFellAsleepAt!).inMinutes - awakeMinutes;
    return mins < 0 ? 0 : mins;
  }

  static int computeSleepScore({
    required int durationMinutes,
    required int targetDurationMinutes,
    required int latencyMinutes,
    required int interruptionCount,
  }) {
    if (durationMinutes <= 0) return 0;
    final ratio = (durationMinutes / targetDurationMinutes).clamp(0.0, 1.15);
    var score = (ratio >= 1.0 ? 75.0 : ratio * 75.0);

    // Consistency bonus for falling asleep within 30 mins of target bedtime.
    if (latencyMinutes <= 15) {
      score += 20;
    } else if (latencyMinutes <= 45) {
      score += 12;
    } else if (latencyMinutes <= 90) {
      score += 5;
    }

    // Continuity bonus minus interruptions.
    score += (5 - interruptionCount * 3).clamp(-15, 5);
    return score.round().clamp(0, 100);
  }

  static double computeCycles(int durationMinutes) {
    if (durationMinutes <= 0) return 0;
    return double.parse((durationMinutes / 90.0).toStringAsFixed(1));
  }

  Map<String, dynamic> toMap() => {
        'dateKey': dateKey,
        'targetBedtime': Timestamp.fromDate(targetBedtime),
        'targetWakeTime': Timestamp.fromDate(targetWakeTime),
        'actualFellAsleepAt': actualFellAsleepAt != null
            ? Timestamp.fromDate(actualFellAsleepAt!)
            : null,
        'actualWokeUpAt': actualWokeUpAt != null
            ? Timestamp.fromDate(actualWokeUpAt!)
            : null,
        'interruptionCount': interruptionCount,
        'awakeMinutes': awakeMinutes,
        'lastActiveDeviceName': lastActiveDeviceName,
        'lastActiveAt':
            lastActiveAt != null ? Timestamp.fromDate(lastActiveAt!) : null,
        'sleepScore': sleepScore,
        'cyclesCompleted': cyclesCompleted,
        'isOngoing': isOngoing,
      };

  static DateTime? _parseDate(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw);
    return null;
  }

  factory SleepLogModel.fromMap(Map<String, dynamic> map, {String? docId}) {
    return SleepLogModel(
      dateKey: docId ?? (map['dateKey'] as String? ?? ''),
      targetBedtime: _parseDate(map['targetBedtime']) ?? DateTime.now(),
      targetWakeTime: _parseDate(map['targetWakeTime']) ?? DateTime.now(),
      actualFellAsleepAt: _parseDate(map['actualFellAsleepAt']),
      actualWokeUpAt: _parseDate(map['actualWokeUpAt']),
      interruptionCount: (map['interruptionCount'] as num?)?.toInt() ?? 0,
      awakeMinutes: (map['awakeMinutes'] as num?)?.toInt() ?? 0,
      lastActiveDeviceName: map['lastActiveDeviceName'] as String?,
      lastActiveAt: _parseDate(map['lastActiveAt']),
      sleepScore: (map['sleepScore'] as num?)?.toInt() ?? 0,
      cyclesCompleted: (map['cyclesCompleted'] as num?)?.toDouble() ?? 0.0,
      isOngoing: map['isOngoing'] as bool? ?? false,
    );
  }
}
