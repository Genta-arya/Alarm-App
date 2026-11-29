import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/app_version.dart';
import '../models/alarm_history_model.dart';
import '../models/alarm_model.dart';
import '../models/device_model.dart';
import '../models/ringtone_model.dart';
import '../models/sleep_log_model.dart';
import '../utils/alarm_validation.dart';

/// Handles Firebase Auth, device sync, alarms, history logs, remote pings, and sleep logs.
class FirebaseService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  static const _deviceIdKey = 'sync_alarm_device_id';
  static const _deviceAliasKey = 'sync_alarm_device_alias';

  User? get currentUser => _auth.currentUser;
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  Future<UserCredential> signIn(String email, String password) {
    return _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<UserCredential> signUp(String email, String password) {
    return _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> signOut() => _auth.signOut();

  Future<String> getOrCreateDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;

    final newId = const Uuid().v4();
    await prefs.setString(_deviceIdKey, newId);
    return newId;
  }

  Future<String> getDeviceName() async {
    if (kIsWeb) return 'Web Control Panel';
    final info = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final android = await info.androidInfo;
      return '${android.brand.toUpperCase()} ${android.model}';
    }
    return Platform.operatingSystem;
  }

  Future<void> registerCurrentDevice({
    bool isScreenOn = true,
    bool isCharging = false,
  }) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    final deviceId = await getOrCreateDeviceId();
    final deviceName = await getDeviceName();
    final prefs = await SharedPreferences.getInstance();
    final localAlias = prefs.getString(_deviceAliasKey);
    final now = DateTime.now();

    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(deviceId)
        .set(
          DeviceModel(
            deviceId: deviceId,
            deviceName: deviceName,
            customAlias: localAlias,
            platform: kIsWeb ? 'web' : 'android',
            lastSeen: now,
            lastActiveAt: kIsWeb ? null : now,
            isScreenOn: isScreenOn,
            isCharging: isCharging,
            appVersion: AppVersion.full,
          ).toMap(),
          SetOptions(merge: true),
        );
  }

  Future<void> updateDevicePowerState({
    required bool isScreenOn,
    required bool isCharging,
    DateTime? lastActiveAt,
  }) async {
    final uid = currentUser?.uid;
    if (uid == null || kIsWeb) return;
    final deviceId = await getOrCreateDeviceId();
    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(deviceId)
        .set({
      'lastSeen': Timestamp.fromDate(DateTime.now()),
      'isScreenOn': isScreenOn,
      'isCharging': isCharging,
      if (lastActiveAt != null) 'lastActiveAt': Timestamp.fromDate(lastActiveAt),
    }, SetOptions(merge: true));
  }

  Future<void> renameDevice(String deviceId, String alias) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    final currentId = await getOrCreateDeviceId();
    if (deviceId == currentId) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_deviceAliasKey, alias.trim());
    }

    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(deviceId)
        .set(
      {'customAlias': alias.trim()},
      SetOptions(merge: true),
    );
  }

  Future<void> removeDevice(String deviceId) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(deviceId)
        .delete();
  }

  /// Sends a remote ring ping to help find or wake up another device.
  Future<void> pingDevice(String targetDeviceId) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(targetDeviceId)
        .set({'pingAt': Timestamp.fromDate(DateTime.now())},
            SetOptions(merge: true));
  }

  Future<void> clearDevicePing(String deviceId) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(deviceId)
        .set({'pingAt': null}, SetOptions(merge: true));
  }

  Stream<List<DeviceModel>> watchDevices() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();

    return _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => DeviceModel.fromMap(d.data(), docId: d.id))
          .toList();
      list.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
      return list;
    });
  }

  Future<List<AlarmModel>> fetchAlarmsOnce() async {
    final uid = currentUser?.uid;
    if (uid == null) return const [];
    final snap =
        await _db.collection('users').doc(uid).collection('alarms').get();
    final list = snap.docs
        .map((d) => AlarmModel.fromMap(d.data(), docId: d.id))
        .toList();
    list.sort((a, b) {
      final hCmp = a.hour.compareTo(b.hour);
      return hCmp != 0 ? hCmp : a.minute.compareTo(b.minute);
    });
    return list;
  }

  Stream<List<AlarmModel>> watchAlarms() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();

    return _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => AlarmModel.fromMap(d.data(), docId: d.id))
          .toList();
      list.sort((a, b) {
        final hCmp = a.hour.compareTo(b.hour);
        return hCmp != 0 ? hCmp : a.minute.compareTo(b.minute);
      });
      return list;
    });
  }

  Future<void> saveAlarm(AlarmModel alarm) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarm.id)
        .set(alarm.toMap(), SetOptions(merge: true));
  }

  Future<void> toggleAlarm(String alarmId, bool isEnabled) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarmId)
        .update({
      'isEnabled': isEnabled,
      'skipNextOnce': false,
      'snoozedUntil': null,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<int> setHolidayMode(bool isHoliday, List<AlarmModel> alarms) async {
    final uid = currentUser?.uid;
    if (uid == null) return 0;

    final batch = _db.batch();
    var skipped = 0;
    final simulatedPool = alarms.toList();

    for (var i = 0; i < alarms.length; i++) {
      final a = alarms[i];
      if (a.groupTag != 'Kerja') continue;

      if (!isHoliday) {
        final candidate = a.copyWith(isEnabled: true);
        final res = AlarmValidation.validateAlarmSave(candidate, simulatedPool);
        if (!res.isValid) {
          skipped++;
          continue;
        }
        simulatedPool[i] = candidate;
      }

      final ref =
          _db.collection('users').doc(uid).collection('alarms').doc(a.id);
      batch.update(ref, {
        'isEnabled': !isHoliday,
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      });
    }
    await batch.commit();
    return skipped;
  }

  Future<void> toggleSkipNext(String alarmId, bool skip) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarmId)
        .update({
      'skipNextOnce': skip,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> deleteAlarm(String alarmId) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarmId)
        .delete();
  }

  Future<void> deleteAlarmsBatch(List<String> alarmIds) async {
    final uid = currentUser?.uid;
    if (uid == null || alarmIds.isEmpty) return;

    const chunkSize = 450;
    for (var i = 0; i < alarmIds.length; i += chunkSize) {
      final chunk = alarmIds.sublist(
        i,
        (i + chunkSize > alarmIds.length) ? alarmIds.length : i + chunkSize,
      );
      final batch = _db.batch();
      for (final id in chunk) {
        final ref =
            _db.collection('users').doc(uid).collection('alarms').doc(id);
        batch.delete(ref);
      }
      await batch.commit();
    }
  }

  Future<void> dismissGlobalAlarm(String alarmId, String deviceId) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarmId)
        .update({
      'lastDismissedAt': FieldValue.serverTimestamp(),
      'lastDismissedBy': deviceId,
      'snoozedUntil': null,
    });
  }

  Future<void> snoozeAlarm(AlarmModel alarm) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    final nextRing = DateTime.now().add(Duration(minutes: alarm.snoozeMinutes));
    await _db
        .collection('users')
        .doc(uid)
        .collection('alarms')
        .doc(alarm.id)
        .update({
      'snoozedUntil': Timestamp.fromDate(nextRing),
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> logHistory({
    required String alarmId,
    required String label,
    required String scheduledTime,
    required String action,
  }) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    final deviceId = await getOrCreateDeviceId();
    final prefs = await SharedPreferences.getInstance();
    final alias = prefs.getString(_deviceAliasKey);
    final devName = (alias != null && alias.isNotEmpty)
        ? alias
        : await getDeviceName();

    final id = const Uuid().v4();
    final entry = AlarmHistoryModel(
      id: id,
      alarmId: alarmId,
      label: label,
      scheduledTime: scheduledTime,
      action: action,
      deviceId: deviceId,
      deviceName: devName,
      createdAt: DateTime.now(),
    );

    await _db
        .collection('users')
        .doc(uid)
        .collection('history')
        .doc(id)
        .set(entry.toMap());
  }

  Stream<List<AlarmHistoryModel>> watchHistory() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();

    return _db
        .collection('users')
        .doc(uid)
        .collection('history')
        .orderBy('createdAt', descending: true)
        .limit(40)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => AlarmHistoryModel.fromMap(d.data(), docId: d.id))
            .toList());
  }

  Future<void> saveCustomRingtone(RingtoneItem item) async {
    final uid = currentUser?.uid;
    if (uid == null || !item.isSyncedToCloud) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('ringtones')
        .doc(item.id)
        .set(item.toCloudMap(), SetOptions(merge: true));
  }

  Future<void> deleteCustomRingtone(String id) async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    await _db
        .collection('users')
        .doc(uid)
        .collection('ringtones')
        .doc(id)
        .delete();
  }

  Stream<List<RingtoneItem>> watchCustomRingtones() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();

    return _db
        .collection('users')
        .doc(uid)
        .collection('ringtones')
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => RingtoneItem.fromJson(d.data()))
            .toList());
  }

  // --- Sleep Goal & Sleep Logs ---

  Future<void> saveSleepGoal(SleepGoalConfig config) async {
    final uid = currentUser?.uid;
    if (uid == null) return;
    await _db
        .collection('users')
        .doc(uid)
        .collection('sleep_config')
        .doc('default')
        .set(config.toMap(), SetOptions(merge: true));
  }

  Stream<SleepGoalConfig> watchSleepGoal() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();
    return _db
        .collection('users')
        .doc(uid)
        .collection('sleep_config')
        .doc('default')
        .snapshots()
        .map((snap) {
      final data = snap.data();
      if (data == null) return const SleepGoalConfig();
      return SleepGoalConfig.fromMap(data);
    });
  }

  Future<void> saveSleepLog(SleepLogModel log) async {
    final uid = currentUser?.uid;
    if (uid == null) return;
    await _db
        .collection('users')
        .doc(uid)
        .collection('sleep_logs')
        .doc(log.dateKey)
        .set(log.toMap(), SetOptions(merge: true));
  }

  Stream<List<SleepLogModel>> watchSleepLogs() {
    final uid = currentUser?.uid;
    if (uid == null) return const Stream.empty();
    return _db
        .collection('users')
        .doc(uid)
        .collection('sleep_logs')
        .orderBy('targetBedtime', descending: true)
        .limit(14)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => SleepLogModel.fromMap(d.data(), docId: d.id))
            .toList());
  }
}
