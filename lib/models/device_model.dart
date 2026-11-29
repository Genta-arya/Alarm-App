import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents a connected device with activity signals for sleep detection & remote ping.
class DeviceModel {
  final String deviceId;
  final String deviceName;
  final String? customAlias;
  final String platform; // 'android' | 'web'
  final DateTime lastSeen;
  final DateTime? lastActiveAt;
  final bool isScreenOn;
  final bool isCharging;
  final DateTime? pingAt;
  final String appVersion;

  const DeviceModel({
    required this.deviceId,
    required this.deviceName,
    this.customAlias,
    this.platform = 'android',
    required this.lastSeen,
    this.lastActiveAt,
    this.isScreenOn = false,
    this.isCharging = false,
    this.pingAt,
    this.appVersion = '',
  });

  /// Maximum age of [lastSeen] before a reported `isScreenOn == true` is
  /// considered stale (e.g., phone powered off, app killed, or lost network).
  static const Duration screenActiveStaleThreshold = Duration(minutes: 5);

  /// Age of [lastSeen] after which a device is considered offline / powered off.
  static const Duration offlineThreshold = Duration(minutes: 20);

  String get displayName =>
      (customAlias != null && customAlias!.trim().isNotEmpty)
          ? customAlias!.trim()
          : deviceName;

  /// True only if the device reported its screen ON *and* its heartbeat
  /// ([lastSeen]) is still fresh. Prevents powered-off or killed devices from
  /// staying stuck on "Layar Aktif" indefinitely.
  bool isEffectivelyScreenOn({DateTime? now}) {
    if (!isScreenOn) return false;
    final current = now ?? DateTime.now();
    final age = current.difference(lastSeen);
    return age <= screenActiveStaleThreshold;
  }

  /// True when the device has not reported any heartbeat beyond [offlineThreshold].
  bool isOffline({DateTime? now}) {
    final current = now ?? DateTime.now();
    return current.difference(lastSeen) > offlineThreshold;
  }

  /// Human-readable relative time since [lastSeen].
  String formatLastSeen({DateTime? now}) {
    final current = now ?? DateTime.now();
    final diff = current.difference(lastSeen);
    if (diff.inSeconds < 60) return 'baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} mnt lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    return '${diff.inDays} hari lalu';
  }

  /// User-facing status label for the device card.
  String screenStatusLabel({DateTime? now}) {
    if (isEffectivelyScreenOn(now: now)) return 'Layar Aktif';
    if (isOffline(now: now)) return 'Offline (${formatLastSeen(now: now)})';
    return 'Layar Mati';
  }

  Map<String, dynamic> toMap() {
    return {
      'deviceId': deviceId,
      'deviceName': deviceName,
      if (customAlias != null) 'customAlias': customAlias,
      'platform': platform,
      'lastSeen': Timestamp.fromDate(lastSeen),
      if (lastActiveAt != null) 'lastActiveAt': Timestamp.fromDate(lastActiveAt!),
      'isScreenOn': isScreenOn,
      'isCharging': isCharging,
      if (pingAt != null) 'pingAt': Timestamp.fromDate(pingAt!),
      if (appVersion.isNotEmpty) 'appVersion': appVersion,
    };
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw);
    return null;
  }

  factory DeviceModel.fromMap(Map<String, dynamic> map, {String? docId}) {
    return DeviceModel(
      deviceId: docId ?? (map['deviceId'] as String? ?? ''),
      deviceName: map['deviceName'] as String? ?? 'Android Device',
      customAlias: map['customAlias'] as String?,
      platform: map['platform'] as String? ?? 'android',
      lastSeen: _parseDate(map['lastSeen']) ?? DateTime.now(),
      lastActiveAt: _parseDate(map['lastActiveAt']),
      isScreenOn: map['isScreenOn'] as bool? ?? false,
      isCharging: map['isCharging'] as bool? ?? false,
      pingAt: _parseDate(map['pingAt']),
      appVersion: map['appVersion'] as String? ?? '',
    );
  }
}
