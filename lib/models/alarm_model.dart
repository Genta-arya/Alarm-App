import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents a synced alarm stored in Cloud Firestore with rich alarm, pre-alarm, and group options.
class AlarmModel {
  final String id;
  final int hour;
  final int minute;
  final String label;
  final List<int> repeatDays; // 1 = Monday .. 7 = Sunday; empty = one-time
  final bool isEnabled;
  final bool isGlobal; // true = Umum (all devices), false = Per-Device
  final List<String> targetDeviceIds;
  final int snoozeMinutes;
  final int maxSnoozeCount;
  final bool vibrate;
  final String soundName; // RingtoneItem.id
  final String? customSoundLabel;
  final double volume; // 0.2 .. 1.0
  final int fadeInSeconds; // 0, 10, 20, 30
  final int preAlarmMinutes; // 0 or 10 gentle chime before main alarm
  final String groupTag; // 'Umum', 'Kerja', 'Tidur', 'Pribadi'
  final String dismissChallenge; // 'none', 'math', 'typing'
  final bool skipNextOnce;
  final bool autoDelete;
  final bool isSilentReminder;
  final DateTime? snoozedUntil;
  final DateTime? lastDismissedAt;
  final String? lastDismissedBy;
  final DateTime updatedAt;

  const AlarmModel({
    required this.id,
    required this.hour,
    required this.minute,
    required this.label,
    required this.repeatDays,
    required this.isEnabled,
    required this.isGlobal,
    required this.targetDeviceIds,
    this.snoozeMinutes = 5,
    this.maxSnoozeCount = 3,
    this.vibrate = true,
    this.soundName = 'morning_chime',
    this.customSoundLabel,
    this.volume = 1.0,
    this.fadeInSeconds = 10,
    this.preAlarmMinutes = 0,
    this.groupTag = 'Umum',
    this.dismissChallenge = 'none',
    this.skipNextOnce = false,
    this.autoDelete = false,
    this.isSilentReminder = false,
    this.snoozedUntil,
    this.lastDismissedAt,
    this.lastDismissedBy,
    required this.updatedAt,
  });

  bool appliesToDevice(String deviceId) {
    if (isGlobal) return true;
    return targetDeviceIds.contains(deviceId);
  }

  String get formattedTime {
    final h = hour.toString().padLeft(2, '0');
    final m = minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get repeatSummary {
    if (repeatDays.isEmpty) return 'Sekali saja';
    if (repeatDays.length == 7) return 'Setiap hari';
    if (repeatDays.length == 5 &&
        repeatDays.every((d) => d >= 1 && d <= 5)) {
      return 'Hari kerja';
    }
    if (repeatDays.length == 2 &&
        repeatDays.contains(6) &&
        repeatDays.contains(7)) {
      return 'Akhir pekan';
    }
    const names = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
    return repeatDays.map((d) => names[(d - 1).clamp(0, 6)]).join(', ');
  }

  String get challengeLabel {
    switch (dismissChallenge) {
      case 'math':
        return 'Matematika';
      case 'typing':
        return 'Ketik Kode';
      default:
        return 'Normal';
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'hour': hour,
      'minute': minute,
      'label': label,
      'repeatDays': repeatDays,
      'isEnabled': isEnabled,
      'isGlobal': isGlobal,
      'targetDeviceIds': targetDeviceIds,
      'snoozeMinutes': snoozeMinutes,
      'maxSnoozeCount': maxSnoozeCount,
      'vibrate': vibrate,
      'soundName': soundName,
      'customSoundLabel': customSoundLabel,
      'volume': volume,
      'fadeInSeconds': fadeInSeconds,
      'preAlarmMinutes': preAlarmMinutes,
      'groupTag': groupTag,
      'dismissChallenge': dismissChallenge,
      'skipNextOnce': skipNextOnce,
      'autoDelete': autoDelete,
      'isSilentReminder': isSilentReminder,
      'snoozedUntil':
          snoozedUntil != null ? Timestamp.fromDate(snoozedUntil!) : null,
      'lastDismissedAt': lastDismissedAt != null
          ? Timestamp.fromDate(lastDismissedAt!)
          : null,
      'lastDismissedBy': lastDismissedBy,
      'updatedAt': Timestamp.fromDate(updatedAt),
    };
  }

  /// Plain JSON map for SharedPreferences offline local backup.
  Map<String, dynamic> toBackupJson() {
    return {
      'id': id,
      'hour': hour,
      'minute': minute,
      'label': label,
      'repeatDays': repeatDays,
      'isEnabled': isEnabled,
      'isGlobal': isGlobal,
      'targetDeviceIds': targetDeviceIds,
      'snoozeMinutes': snoozeMinutes,
      'maxSnoozeCount': maxSnoozeCount,
      'vibrate': vibrate,
      'soundName': soundName,
      'customSoundLabel': customSoundLabel,
      'volume': volume,
      'fadeInSeconds': fadeInSeconds,
      'preAlarmMinutes': preAlarmMinutes,
      'groupTag': groupTag,
      'dismissChallenge': dismissChallenge,
      'skipNextOnce': skipNextOnce,
      'autoDelete': autoDelete,
      'isSilentReminder': isSilentReminder,
      'snoozedUntil': snoozedUntil?.toIso8601String(),
      'lastDismissedAt': lastDismissedAt?.toIso8601String(),
      'lastDismissedBy': lastDismissedBy,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw);
    return null;
  }

  factory AlarmModel.fromMap(Map<String, dynamic> map, {String? docId}) {
    final rawSound = map['soundName'] as String? ?? 'morning_chime';
    final normalizedSound = rawSound == 'default' ? 'morning_chime' : rawSound;
    final parsedDays = (map['repeatDays'] as List<dynamic>?)
            ?.map((e) => (e as num).toInt())
            .where((d) => d >= 1 && d <= 7)
            .toSet()
            .toList() ??
        <int>[];
    parsedDays.sort();

    return AlarmModel(
      id: docId ?? (map['id'] as String? ?? ''),
      hour: ((map['hour'] as num?)?.toInt() ?? 7).clamp(0, 23),
      minute: ((map['minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      label: map['label'] as String? ?? 'Alarm',
      repeatDays: parsedDays,
      isEnabled: map['isEnabled'] as bool? ?? true,
      isGlobal: map['isGlobal'] as bool? ?? true,
      targetDeviceIds: (map['targetDeviceIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      snoozeMinutes: ((map['snoozeMinutes'] as num?)?.toInt() ?? 5).clamp(1, 60),
      maxSnoozeCount:
          ((map['maxSnoozeCount'] as num?)?.toInt() ?? 3).clamp(1, 10),
      vibrate: map['vibrate'] as bool? ?? true,
      soundName: normalizedSound,
      customSoundLabel: map['customSoundLabel'] as String?,
      volume: ((map['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      fadeInSeconds:
          ((map['fadeInSeconds'] as num?)?.toInt() ?? 10).clamp(0, 60),
      preAlarmMinutes:
          ((map['preAlarmMinutes'] as num?)?.toInt() ?? 0).clamp(0, 30),
      groupTag: map['groupTag'] as String? ?? 'Umum',
      dismissChallenge: map['dismissChallenge'] as String? ?? 'none',
      skipNextOnce: map['skipNextOnce'] as bool? ?? false,
      autoDelete: map['autoDelete'] as bool? ?? false,
      isSilentReminder: map['isSilentReminder'] as bool? ?? false,
      snoozedUntil: _parseDate(map['snoozedUntil']),
      lastDismissedAt: _parseDate(map['lastDismissedAt']),
      lastDismissedBy: map['lastDismissedBy'] as String?,
      updatedAt: _parseDate(map['updatedAt']) ?? DateTime.now(),
    );
  }

  AlarmModel copyWith({
    String? id,
    int? hour,
    int? minute,
    String? label,
    List<int>? repeatDays,
    bool? isEnabled,
    bool? isGlobal,
    List<String>? targetDeviceIds,
    int? snoozeMinutes,
    int? maxSnoozeCount,
    bool? vibrate,
    String? soundName,
    String? customSoundLabel,
    double? volume,
    int? fadeInSeconds,
    int? preAlarmMinutes,
    String? groupTag,
    String? dismissChallenge,
    bool? skipNextOnce,
    bool? autoDelete,
    bool? isSilentReminder,
    DateTime? snoozedUntil,
    bool clearSnoozedUntil = false,
    DateTime? lastDismissedAt,
    String? lastDismissedBy,
    DateTime? updatedAt,
  }) {
    return AlarmModel(
      id: id ?? this.id,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      label: label ?? this.label,
      repeatDays: repeatDays ?? this.repeatDays,
      isEnabled: isEnabled ?? this.isEnabled,
      isGlobal: isGlobal ?? this.isGlobal,
      targetDeviceIds: targetDeviceIds ?? this.targetDeviceIds,
      snoozeMinutes: snoozeMinutes ?? this.snoozeMinutes,
      maxSnoozeCount: maxSnoozeCount ?? this.maxSnoozeCount,
      vibrate: vibrate ?? this.vibrate,
      soundName: soundName ?? this.soundName,
      customSoundLabel: customSoundLabel ?? this.customSoundLabel,
      volume: volume ?? this.volume,
      fadeInSeconds: fadeInSeconds ?? this.fadeInSeconds,
      preAlarmMinutes: preAlarmMinutes ?? this.preAlarmMinutes,
      groupTag: groupTag ?? this.groupTag,
      dismissChallenge: dismissChallenge ?? this.dismissChallenge,
      skipNextOnce: skipNextOnce ?? this.skipNextOnce,
      autoDelete: autoDelete ?? this.autoDelete,
      isSilentReminder: isSilentReminder ?? this.isSilentReminder,
      snoozedUntil:
          clearSnoozedUntil ? null : (snoozedUntil ?? this.snoozedUntil),
      lastDismissedAt: lastDismissedAt ?? this.lastDismissedAt,
      lastDismissedBy: lastDismissedBy ?? this.lastDismissedBy,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
