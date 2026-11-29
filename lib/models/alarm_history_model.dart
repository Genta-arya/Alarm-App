import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents an alarm trigger/dismiss/snooze history entry synced via Firestore.
class AlarmHistoryModel {
  final String id;
  final String alarmId;
  final String label;
  final String scheduledTime;
  final String action; // 'dismiss', 'snooze', 'ping'
  final String deviceId;
  final String deviceName;
  final DateTime createdAt;

  const AlarmHistoryModel({
    required this.id,
    required this.alarmId,
    required this.label,
    required this.scheduledTime,
    required this.action,
    required this.deviceId,
    required this.deviceName,
    required this.createdAt,
  });

  String get actionLabel {
    switch (action) {
      case 'snooze':
        return 'Ditunda';
      case 'ping':
        return 'Panggil Device';
      default:
        return 'Dimatikan';
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'alarmId': alarmId,
      'label': label,
      'scheduledTime': scheduledTime,
      'action': action,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }

  factory AlarmHistoryModel.fromMap(Map<String, dynamic> map, {String? docId}) {
    final rawCreated = map['createdAt'];
    DateTime dt = DateTime.now();
    if (rawCreated is Timestamp) {
      dt = rawCreated.toDate();
    } else if (rawCreated is String) {
      dt = DateTime.tryParse(rawCreated) ?? dt;
    }

    return AlarmHistoryModel(
      id: docId ?? (map['id'] as String? ?? ''),
      alarmId: map['alarmId'] as String? ?? '',
      label: map['label'] as String? ?? 'Alarm',
      scheduledTime: map['scheduledTime'] as String? ?? '--:--',
      action: map['action'] as String? ?? 'dismiss',
      deviceId: map['deviceId'] as String? ?? '',
      deviceName: map['deviceName'] as String? ?? 'Android Device',
      createdAt: dt,
    );
  }
}
