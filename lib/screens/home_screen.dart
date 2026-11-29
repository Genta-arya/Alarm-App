import '../config/midnight_theme.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../config/app_version.dart';
import '../models/alarm_model.dart';
import '../models/device_model.dart';
import '../models/ringtone_model.dart';
import '../models/sleep_log_model.dart';
import '../services/firebase_service.dart';
import '../services/local_alarm_service.dart';
import '../services/ringtone_service.dart';
import '../services/shorebird_update_service.dart';
import '../services/sleep_tracking_service.dart';
import '../utils/alarm_validation.dart';
import '../utils/app_animations.dart';
import '../utils/app_modals.dart';
import '../utils/app_toast.dart';
import 'alarm_editor_screen.dart';
import 'alarm_history_sheet.dart';
import 'alarm_ring_screen.dart';
import 'onboarding_screen.dart';
import 'ringtone_picker_screen.dart';
import 'sleep_analytics_screen.dart';
import 'sleep_calculator_sheet.dart';

/// Adaptive multi-tab control panel (Phone bottom bar + Tablet/Desktop NavigationRail & multi-column grids).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _firebase = FirebaseService();
  final _localAlarms = LocalAlarmService.instance;
  final _ringtones = RingtoneService.instance;
  final _sleepTracking = SleepTrackingService.instance;

  int _tabIndex = 0;
  int _prevTabIndex = 0;
  String _filter = 'Semua'; // Semua, Umum, Device Ini
  String? _currentDeviceId;
  List<DeviceModel> _devices = const [];
  List<AlarmModel> _latestAlarms = const [];
  List<AlarmModel> _backupAlarms = const [];
  SleepGoalConfig _sleepGoal = const SleepGoalConfig();
  List<SleepLogModel> _sleepLogs = const [];
  DateTime? _lastBackupAt;
  DateTime? _lastHandledPingAt;
  int _backedUpAudioCount = 0;
  bool _foregroundSyncEnabled = true;
  bool _alarmsLoaded = false;
  AlarmPermissionStatus? _permissions;
  final Set<String> _selectedAlarmIds = <String>{};
  bool _isDeletingSelected = false;

  bool get _isSelectionMode => _selectedAlarmIds.isNotEmpty;

  Timer? _clockTimer;
  Timer? _sleepHeartbeatTimer;
  DateTime _now = DateTime.now();
  late final ValueNotifier<DateTime> _clockNotifier =
      ValueNotifier<DateTime>(_now);
  bool? _lastSyncedScreenOn;
  bool? _lastSyncedCharging;
  DateTime? _lastPowerSyncAt;
  DateTime? _lastResumeFetchAt;

  StreamSubscription<List<AlarmModel>>? _alarmsSub;
  StreamSubscription<List<DeviceModel>>? _devicesSub;
  StreamSubscription<List<RingtoneItem>>? _ringtoneSyncSub;
  StreamSubscription<String>? _notifTapSub;
  StreamSubscription<void>? _updateTapSub;
  StreamSubscription<SleepGoalConfig>? _sleepGoalSub;
  StreamSubscription<List<SleepLogModel>>? _sleepLogsSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initSetup();
    _startActiveTimers();
  }

  void _startActiveTimers() {
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final nextNow = DateTime.now();
      _clockNotifier.value = nextNow;
      if (nextNow.minute != _now.minute ||
          nextNow.hour != _now.hour ||
          nextNow.day != _now.day) {
        setState(() => _now = nextNow);
      } else {
        _now = nextNow;
      }
    });
    _sleepHeartbeatTimer?.cancel();
    _sleepHeartbeatTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => _syncSleepHeartbeat(),
    );
  }

  void _stopActiveTimers() {
    _clockTimer?.cancel();
    _clockTimer = null;
    _sleepHeartbeatTimer?.cancel();
    _sleepHeartbeatTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final resumedNow = DateTime.now();
      _clockNotifier.value = resumedNow;
      _startActiveTimers();
      if (mounted) {
        setState(() => _now = resumedNow);
      }
      if (_currentDeviceId != null) {
        final shouldFetch = _lastResumeFetchAt == null ||
            resumedNow.difference(_lastResumeFetchAt!).inSeconds >= 15;
        if (shouldFetch) {
          _lastResumeFetchAt = resumedNow;
          _firebase.fetchAlarmsOnce().then((alarms) async {
            if (!mounted || _currentDeviceId == null) return;
            await _localAlarms.syncAlarms(alarms, _currentDeviceId!);
            final audioCount = await _ringtones.countLocalBackedUpRingtones();
            if (!mounted) return;
            setState(() {
              _latestAlarms = alarms;
              _alarmsLoaded = true;
              _lastBackupAt = DateTime.now();
              _backedUpAudioCount = audioCount;
            });
          });
        }
        _syncSleepHeartbeat();
        unawaited(ShorebirdUpdateService.instance.checkIfStale());
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // Stop all UI timers immediately when backgrounded or screen off so the
      // Flutter isolate consumes zero CPU while idle.
      _stopActiveTimers();
      if ((state == AppLifecycleState.paused ||
              state == AppLifecycleState.detached) &&
          _currentDeviceId != null &&
          !kIsWeb) {
        // Wait briefly so PowerManager.isInteractive settles when user presses
        // the power button to turn off the screen, then sync if state changed.
        Future.delayed(const Duration(milliseconds: 350), () async {
          try {
            final power = await _localAlarms.getDevicePowerState();
            final isOn = state == AppLifecycleState.detached
                ? false
                : (power['isScreenOn'] as bool? ?? false);
            final isCharging = power['isCharging'] as bool? ?? false;
            if (_lastSyncedScreenOn != isOn ||
                _lastSyncedCharging != isCharging) {
              _lastSyncedScreenOn = isOn;
              _lastSyncedCharging = isCharging;
              _lastPowerSyncAt = DateTime.now();
              await _firebase.updateDevicePowerState(
                isScreenOn: isOn,
                isCharging: isCharging,
                lastActiveAt: DateTime.now(),
              );
            }
          } catch (_) {}
        });
      }
    }
  }

  Future<void> _initSetup() async {
    await _ringtones.init();
    final backup = await _localAlarms.loadLocalAlarmBackup();
    final audioCount = await _ringtones.countLocalBackedUpRingtones();
    final fgEnabled = await _localAlarms.isForegroundSyncEnabled();
    final id = await _firebase.getOrCreateDeviceId();

    if (mounted) {
      setState(() {
        _currentDeviceId = id;
        _backupAlarms = backup.alarms;
        _lastBackupAt = backup.lastBackupAt;
        _backedUpAudioCount = audioCount;
        _foregroundSyncEnabled = fgEnabled;
      });
    }

    if (backup.alarms.isNotEmpty) {
      await _localAlarms.syncAlarms(backup.alarms, id, saveBackup: false);
    }

    // Direct stream listeners attached immediately so Firestore cache, local
    // alarm schedule, and offline backup stay synced automatically.
    _alarmsSub = _firebase.watchAlarms().listen(
      (alarms) {
        _localAlarms.syncAlarms(alarms, id);
        if (mounted) {
          final validIds = alarms.map((a) => a.id).toSet();
          setState(() {
            _latestAlarms = alarms;
            _alarmsLoaded = true;
            _lastBackupAt = DateTime.now();
            _selectedAlarmIds.removeWhere((aid) => !validIds.contains(aid));
          });
        }
      },
      onError: (_) {
        if (mounted && !_alarmsLoaded) {
          setState(() => _alarmsLoaded = true);
        }
      },
    );

    _devicesSub = _firebase.watchDevices().listen(
      (devices) {
        _checkIncomingPing(devices);
        if (mounted) setState(() => _devices = devices);
      },
      onError: (_) {},
    );

    _ringtoneSyncSub = _firebase.watchCustomRingtones().listen(
      (remote) async {
        await _ringtones.syncRemoteCustomRingtones(remote);
        final count = await _ringtones.countLocalBackedUpRingtones();
        if (mounted) setState(() => _backedUpAudioCount = count);
      },
      onError: (_) {},
    );

    _sleepGoalSub = _firebase.watchSleepGoal().listen(
      (goal) {
        if (mounted) setState(() => _sleepGoal = goal);
      },
      onError: (_) {},
    );

    _sleepLogsSub = _firebase.watchSleepLogs().listen(
      (logs) {
        if (mounted) setState(() => _sleepLogs = logs);
      },
      onError: (_) {},
    );

    _notifTapSub = _localAlarms.onAlarmNotificationTap.listen((alarmId) {
      _openRingScreenById(alarmId);
    });

    _updateTapSub = _localAlarms.onUpdateNotificationTap.listen((_) {
      _handleUpdateNotificationTap();
    });

    // Do not block UI/streams if Firestore is offline or DNS is unreachable.
    unawaited(
      _localAlarms.getDevicePowerState().then((power) {
        return _firebase.registerCurrentDevice(
          isScreenOn: power['isScreenOn'] as bool? ?? true,
          isCharging: power['isCharging'] as bool? ?? false,
        );
      }).catchError((_) {}),
    );

    final perms = await _localAlarms.requestPermissions();
    if (mounted) {
      setState(() => _permissions = perms);

      final pendingId = _localAlarms.initialLaunchedAlarmId;
      if (pendingId != null) {
        _localAlarms.initialLaunchedAlarmId = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _openRingScreenById(pendingId);
        });
      } else if (_localAlarms.initialLaunchedUpdateNotice) {
        _localAlarms.initialLaunchedUpdateNotice = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleUpdateNotificationTap();
        });
      }
    }

    unawaited(ShorebirdUpdateService.instance.init());

    // Fallback: never spin endlessly if Firestore has no cache & is offline.
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted && !_alarmsLoaded) {
        setState(() {
          if (_latestAlarms.isEmpty && _backupAlarms.isNotEmpty) {
            _latestAlarms = _backupAlarms;
          }
          _alarmsLoaded = true;
        });
      }
    });
  }

  Future<void> _syncSleepHeartbeat({bool force = false}) async {
    if (!mounted) return;
    if (!kIsWeb) {
      final power = await _localAlarms.getDevicePowerState();
      final isOn = power['isScreenOn'] as bool? ?? true;
      final isCharging = power['isCharging'] as bool? ?? false;
      final now = DateTime.now();
      final powerChanged =
          _lastSyncedScreenOn != isOn || _lastSyncedCharging != isCharging;
      final powerStale = _lastPowerSyncAt == null ||
          now.difference(_lastPowerSyncAt!).inMinutes >= 10;
      if (force || powerChanged || powerStale) {
        _lastSyncedScreenOn = isOn;
        _lastSyncedCharging = isCharging;
        _lastPowerSyncAt = now;
        await _firebase.updateDevicePowerState(
          isScreenOn: isOn,
          isCharging: isCharging,
          lastActiveAt: isOn ? now : null,
        );
      }
    }
    final key = _sleepTracking.sessionDateKeyFor(_sleepGoal, DateTime.now());
    final todayLog = _sleepLogs.where((l) => l.dateKey == key).firstOrNull;
    await _sleepTracking.syncNightlyLog(
      goal: _sleepGoal,
      devices: _devices,
      existingToday: todayLog,
    );
  }

  void _checkIncomingPing(List<DeviceModel> devices) {
    if (_currentDeviceId == null || kIsWeb) return;
    final me = devices.where((d) => d.deviceId == _currentDeviceId).firstOrNull;
    final pingAt = me?.pingAt;
    if (pingAt == null) return;
    if (_lastHandledPingAt != null && !pingAt.isAfter(_lastHandledPingAt!)) {
      return;
    }
    if (DateTime.now().difference(pingAt).inSeconds > 45) return;

    _lastHandledPingAt = pingAt;
    _firebase.clearDevicePing(_currentDeviceId!);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || AlarmRingScreen.isActiveRouteOpen) return;
      final finderAlarm = AlarmModel(
        id: 'remote_ping_${pingAt.millisecondsSinceEpoch}',
        hour: DateTime.now().hour,
        minute: DateTime.now().minute,
        label: 'Panggilan Cari HP',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: false,
        targetDeviceIds: [_currentDeviceId!],
        soundName: 'radar_alert',
        fadeInSeconds: 0,
        updatedAt: DateTime.now(),
      );
      Navigator.push(
        context,
        SmoothPageRoute(
          builder: (_) => AlarmRingScreen(
            alarm: finderAlarm,
            currentDeviceId: _currentDeviceId!,
            isTestMode: true,
          ),
        ),
      );
    });
  }

  void _openRingScreenById(String alarmId, {bool isTest = false}) {
    if (_currentDeviceId == null || !mounted) return;
    if (AlarmRingScreen.isActiveRouteOpen) return;
    final pool = _latestAlarms.isNotEmpty ? _latestAlarms : _backupAlarms;
    final alarm = pool.where((a) => a.id == alarmId).firstOrNull;
    if (alarm == null) return;
    Navigator.push(
      context,
      SmoothPageRoute(
        builder: (_) => AlarmRingScreen(
          alarm: alarm,
          currentDeviceId: _currentDeviceId!,
          isTestMode: isTest,
        ),
      ),
    );
  }

  List<AlarmModel> get _activeValidationPool =>
      _alarmsLoaded ? _latestAlarms : _backupAlarms;

  Future<bool> _safeToggleAlarm(AlarmModel alarm, bool enable) async {
    if (enable) {
      final check = AlarmValidation.validateAlarmSave(
        alarm.copyWith(isEnabled: true),
        _activeValidationPool,
      );
      if (!check.isValid) {
        if (mounted) AppToast.warning(context, check.errorMessage!);
        return false;
      }
    }
    await _firebase.toggleAlarm(alarm.id, enable);
    return true;
  }

  Future<void> _createQuickAlarm(int offsetMinutes, {String? label}) async {
    try {
      final target = DateTime.now().add(Duration(minutes: offsetMinutes));
      final alarm = AlarmModel(
        id: const Uuid().v4(),
        hour: target.hour,
        minute: target.minute,
        label: label ?? 'Quick +$offsetMinutes mnt',
        repeatDays: const [],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        autoDelete: true,
        updatedAt: DateTime.now(),
      );
      final check = AlarmValidation.validateAlarmSave(
        alarm,
        _activeValidationPool,
      );
      if (!check.isValid) {
        if (mounted) AppToast.warning(context, check.errorMessage!);
        return;
      }
      await _firebase.saveAlarm(alarm);
      if (mounted) {
        AppToast.success(
          context,
          'Alarm Umum ${alarm.formattedTime} (${alarm.label}) aktif di semua device',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal membuat alarm cepat: $e');
      }
    }
  }

  Future<void> _createPresetTime(int hour, int minute, String label) async {
    try {
      final alarm = AlarmModel(
        id: const Uuid().v4(),
        hour: hour,
        minute: minute,
        label: label,
        repeatDays: const [1, 2, 3, 4, 5, 6, 7],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        updatedAt: DateTime.now(),
      );
      final check = AlarmValidation.validateAlarmSave(
        alarm,
        _activeValidationPool,
      );
      if (!check.isValid) {
        if (mounted) AppToast.warning(context, check.errorMessage!);
        return;
      }
      await _firebase.saveAlarm(alarm);
      if (mounted) {
        AppToast.success(
          context,
          'Alarm $label (${alarm.formattedTime}) ditambahkan',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal menyimpan: $e');
      }
    }
  }

  Future<void> _duplicateAlarm(AlarmModel source) async {
    try {
      var clone = source.copyWith(
        id: const Uuid().v4(),
        label: '${source.label} (Salinan)',
        updatedAt: DateTime.now(),
      );
      var shifted = false;
      if (clone.isEnabled) {
        final pool = _activeValidationPool;
        final initialCheck = AlarmValidation.validateAlarmSave(clone, pool);
        if (!initialCheck.isValid) {
          if (initialCheck.conflictingAlarm == null) {
            if (mounted) AppToast.warning(context, initialCheck.errorMessage!);
            return;
          }
          final slot = AlarmValidation.findNextFreeSlot(
            baseHour: clone.hour,
            baseMinute: clone.minute,
            repeatDays: clone.repeatDays,
            isGlobal: clone.isGlobal,
            targetDeviceIds: clone.targetDeviceIds,
            existingAlarms: pool,
          );
          if (slot == null) {
            if (mounted) {
              AppToast.warning(
                context,
                'Tidak ada slot jam kosong tersisa untuk menduplikasi alarm.',
              );
            }
            return;
          }
          clone = clone.copyWith(hour: slot.hour, minute: slot.minute);
          shifted = true;
        }
      }
      await _firebase.saveAlarm(clone);
      if (mounted) {
        AppToast.success(
          context,
          shifted
              ? 'Alarm diduplikasi ke ${clone.formattedTime} agar tidak bentrok'
              : 'Alarm "${source.label}" diduplikasi',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal menduplikasi: $e');
      }
    }
  }

  Future<void> _dismissAlarm(AlarmModel alarm) async {
    await _localAlarms.cancelLocalNotification(alarm.id);
    if (alarm.isGlobal && _currentDeviceId != null) {
      await _firebase.dismissGlobalAlarm(alarm.id, _currentDeviceId!);
    }
    await _firebase.logHistory(
      alarmId: alarm.id,
      label: alarm.label,
      scheduledTime: alarm.formattedTime,
      action: 'dismiss',
    );
    if (mounted) {
      AppToast.info(
        context,
        alarm.isGlobal
            ? 'Alarm Umum dimatikan di semua device'
            : 'Alarm dimatikan di device ini',
      );
    }
  }

  List<AlarmModel> _filteredAlarmsFor(List<AlarmModel> alarms) {
    return alarms.where((a) {
      if (_filter == 'Umum') return a.isGlobal;
      if (_filter == 'Device Ini') {
        return _currentDeviceId != null && a.appliesToDevice(_currentDeviceId!);
      }
      return true;
    }).toList();
  }

  List<AlarmModel> _selectableAlarmsFor(List<AlarmModel> alarms) {
    final filtered = _filteredAlarmsFor(alarms);
    final bedId = _sleepGoal.bedtimeAlarmId ?? 'sleep_bedtime_alarm';
    final wakeId = _sleepGoal.wakeAlarmId ?? 'sleep_wakeup_alarm';
    final hasBed = filtered.any((a) => a.id == bedId);
    final hasWake = filtered.any((a) => a.id == wakeId);
    if (hasBed && hasWake) {
      return filtered.where((a) => a.id != bedId && a.id != wakeId).toList();
    }
    return filtered;
  }

  void _enterSelectionWith(String alarmId) {
    HapticFeedback.mediumImpact();
    setState(() => _selectedAlarmIds.add(alarmId));
  }

  void _toggleAlarmSelection(String alarmId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedAlarmIds.remove(alarmId)) {
        _selectedAlarmIds.add(alarmId);
      }
    });
  }

  void _clearSelection() {
    if (_selectedAlarmIds.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedAlarmIds.clear());
  }

  void _toggleSelectAll(List<AlarmModel> visibleAlarms) {
    final ids = visibleAlarms.map((a) => a.id).toList();
    if (ids.isEmpty) return;
    final allSelected = ids.every(_selectedAlarmIds.contains);
    HapticFeedback.selectionClick();
    setState(() {
      if (allSelected) {
        _selectedAlarmIds.removeAll(ids);
      } else {
        _selectedAlarmIds.addAll(ids);
      }
    });
  }

  Future<void> _confirmAndDeleteSelected() async {
    if (_selectedAlarmIds.isEmpty || _isDeletingSelected) return;
    final idsToDelete = _selectedAlarmIds.toList();
    final count = idsToDelete.length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Midnight.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: Midnight.rose.withOpacity(0.35)),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Midnight.rose.withOpacity(0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.delete_outline_rounded,
                color: Midnight.rose,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Hapus $count Alarm?',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          '$count alarm yang dipilih akan dihapus permanen dan dihentikan jadwalnya di semua device yang tersinkron.',
          style: const TextStyle(
            fontSize: 13.5,
            color: Midnight.secondaryText,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Midnight.rose,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text('Hapus ($count)'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isDeletingSelected = true);
    try {
      for (final id in idsToDelete) {
        await _localAlarms.cancelLocalNotification(id);
      }
      await _firebase.deleteAlarmsBatch(idsToDelete);
      if (!mounted) return;
      setState(() => _selectedAlarmIds.clear());
      AppToast.success(context, '$count alarm berhasil dihapus');
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal menghapus alarm terpilih: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isDeletingSelected = false);
      }
    }
  }

  Future<void> _handleUpdateNotificationTap() async {
    if (!mounted) return;
    setState(() {
      _prevTabIndex = _tabIndex;
      _tabIndex = 3;
    });
    final ota = ShorebirdUpdateService.instance.state.value;
    if (ota.phase == ShorebirdUpdatePhase.restartRequired) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pembaruan Siap Diterapkan'),
          content: Text(
            'Patch #${ota.nextPatchNumber ?? ""} sudah selesai diunduh. Muat ulang Genta Alarm sekarang untuk mengaktifkan pembaruan?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Nanti'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Muat Ulang'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await ShorebirdUpdateService.instance.restartApp();
      }
    } else if (ota.hasBaseReleaseUpdate) {
      _showVersionHistorySheet();
    }
  }

  Future<void> _handleShorebirdTileTap(ShorebirdUpdateState ota) async {
    final service = ShorebirdUpdateService.instance;
    if (ota.phase == ShorebirdUpdatePhase.restartRequired) {
      final restarted = await service.restartApp();
      if (!restarted && mounted) {
        AppToast.info(
          context,
          'Tutup lalu buka kembali aplikasi untuk menerapkan pembaruan.',
        );
      }
      return;
    }
    if (!ota.isAvailable) {
      if (ota.hasBaseReleaseUpdate) {
        _showVersionHistorySheet();
      }
      return;
    }
    if (ota.isBusy) return;

    final result = await service.checkAndDownload(userInitiated: true);
    if (!mounted) return;
    switch (result.phase) {
      case ShorebirdUpdatePhase.restartRequired:
        AppToast.success(
          context,
          'Patch #${result.nextPatchNumber ?? ""} selesai diunduh! Tekan Muat Ulang untuk menerapkan.',
        );
      case ShorebirdUpdatePhase.upToDate:
        if (result.hasBaseReleaseUpdate) {
          AppToast.info(
            context,
            'Versi baru v${result.latestRemoteVersion} tersedia! Silakan perbarui APK.',
          );
          _showVersionHistorySheet();
        } else {
          AppToast.info(
            context,
            'Aplikasi sudah menggunakan versi & patch terbaru.',
          );
        }
      case ShorebirdUpdatePhase.error:
        AppToast.error(
          context,
          result.errorMessage ?? 'Gagal memeriksa pembaruan OTA.',
        );
      default:
        break;
    }
  }

  void _openSleepCalculator() {
    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 900,
      barrierLabel: 'Kalkulator Siklus Tidur',
      builder: (_, isTablet) => SleepCalculatorSheet(
        isTablet: isTablet,
        existingAlarms: _activeValidationPool,
      ),
    );
  }

  void _openHistorySheet() {
    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 900,
      barrierLabel: 'Riwayat Aktivitas Alarm',
      builder: (_, isTablet) => AlarmHistorySheet(isTablet: isTablet),
    );
  }

  Future<void> _renameDeviceDialog(DeviceModel device) async {
    final ctrl = TextEditingController(text: device.displayName);
    const presets = ['HP Utama', 'HP Kamar', 'Tablet', 'HP Kerja'];
    final newName = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Ubah Nama Perangkat',
      barrierColor: Colors.black.withOpacity(0.68),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (ctx, _, __) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final canSave = ctrl.text.trim().isNotEmpty;
            return Center(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 24,
                  bottom: MediaQuery.viewInsetsOf(ctx).bottom + 24,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(ctx).width >= 680 ? 500 : 440,
                    ),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(Midnight.surface, Midnight.accent, 0.10)!,
                            Midnight.surface,
                            Midnight.background,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: Midnight.accent.withOpacity(0.35),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Midnight.accent.withOpacity(0.18),
                            blurRadius: 32,
                            offset: const Offset(0, 12),
                          ),
                          BoxShadow(
                            color: Colors.black.withOpacity(0.55),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Midnight.accent.withOpacity(0.30),
                                        Midnight.blue.withOpacity(0.16),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: Midnight.accent.withOpacity(0.40),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.edit_rounded,
                                    color: Midnight.lavender,
                                    size: 21,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Ubah Nama Perangkat',
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.3,
                                          color: Midnight.ink,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Model: ${device.deviceName}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Midnight.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: Midnight.muted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              'Nama Panggilan',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Midnight.secondaryText,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: ctrl,
                              autofocus: true,
                              textCapitalization: TextCapitalization.words,
                              onChanged: (_) => setModalState(() {}),
                              onSubmitted: (v) {
                                if (v.trim().isNotEmpty) {
                                  Navigator.pop(ctx, v);
                                }
                              },
                              decoration: InputDecoration(
                                hintText: 'Misal: HP Kamar, Tablet, HP Kerja',
                                hintStyle: const TextStyle(
                                  fontSize: 13.5,
                                  color: Midnight.muted,
                                ),
                                prefixIcon: const Icon(
                                  Icons.smartphone_rounded,
                                  size: 20,
                                  color: Midnight.lavender,
                                ),
                                suffixIcon: ctrl.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: Midnight.muted,
                                        ),
                                        onPressed: () {
                                          ctrl.clear();
                                          setModalState(() {});
                                        },
                                      )
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: presets.map((preset) {
                                final active =
                                    ctrl.text.trim().toLowerCase() ==
                                        preset.toLowerCase();
                                return BouncyTap(
                                  pressedScale: 0.94,
                                  onTap: () {
                                    ctrl.text = preset;
                                    ctrl.selection = TextSelection.collapsed(
                                      offset: preset.length,
                                    );
                                    setModalState(() {});
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? Midnight.accent.withOpacity(0.24)
                                          : Midnight.raised.withOpacity(0.8),
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: active
                                            ? Midnight.accent.withOpacity(0.55)
                                            : Colors.white10,
                                      ),
                                    ),
                                    child: Text(
                                      preset,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: active
                                            ? Colors.white
                                            : Midnight.secondaryText,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 22),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 13,
                                      ),
                                    ),
                                    child: const Text('Batal'),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: canSave
                                        ? () => Navigator.pop(ctx, ctrl.text)
                                        : null,
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 13,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Simpan'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    ctrl.dispose();
    if (newName != null && newName.trim().isNotEmpty) {
      await _firebase.renameDevice(device.deviceId, newName.trim());
      if (mounted) {
        AppToast.success(
          context,
          'Nama device diperbarui menjadi "${newName.trim()}"',
        );
      }
    }
  }

  String _formatDateIndo(DateTime dt) {
    const days = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    return '${days[dt.weekday - 1]}, ${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  AlarmModel? _findNextAlarm(List<AlarmModel> alarms) {
    if (_currentDeviceId == null) return null;
    AlarmModel? best;
    DateTime? bestTime;
    for (final a in alarms) {
      if (!a.isEnabled || !a.appliesToDevice(_currentDeviceId!)) continue;
      final t = _localAlarms.nextTriggerTime(a, now: _now);
      if (bestTime == null || t.isBefore(bestTime)) {
        bestTime = t;
        best = a;
      }
    }
    return best;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopActiveTimers();
    _clockNotifier.dispose();
    _alarmsSub?.cancel();
    _devicesSub?.cancel();
    _ringtoneSyncSub?.cancel();
    _notifTapSub?.cancel();
    _updateTapSub?.cancel();
    _sleepGoalSub?.cancel();
    _sleepLogsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final alarms = _alarmsLoaded ? _latestAlarms : _backupAlarms;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final useRail = screenWidth >= 720;

    final pages = [
      _buildAlarmTab(alarms),
      SleepAnalyticsScreen(
        devices: _devices,
        goal: _sleepGoal,
        logs: _sleepLogs,
      ),
      const RingtonePickerScreen(selectionMode: false),
      _buildSettingsTab(),
    ];

    final isForward = _tabIndex >= _prevTabIndex;
    const tabMeta = [
      (title: 'Genta Alarm', icon: Icons.alarm_rounded, color: Midnight.accent),
      (title: 'Analisis Tidur', icon: Icons.bedtime_rounded, color: Midnight.blue),
      (title: 'Nada Dering', icon: Icons.music_note_rounded, color: Midnight.pink),
      (title: 'Pengaturan', icon: Icons.settings_rounded, color: Midnight.green),
    ];
    final activeMeta = tabMeta[_tabIndex];

    void selectTab(int idx) {
      if (idx == _tabIndex) return;
      if (idx != 2) _ringtones.stopPreview();
      if (idx != 0 && _selectedAlarmIds.isNotEmpty) {
        _selectedAlarmIds.clear();
      }
      HapticFeedback.selectionClick();
      setState(() {
        _prevTabIndex = _tabIndex;
        _tabIndex = idx;
      });
    }

    final selectableAlarms = _selectableAlarmsFor(alarms);
    final inAlarmSelection = _tabIndex == 0 && _isSelectionMode;
    final allVisibleSelected = selectableAlarms.isNotEmpty &&
        selectableAlarms.every((a) => _selectedAlarmIds.contains(a.id));

    final tabSwitcher = AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, anim) {
        final isIncoming = child.key == ValueKey(_tabIndex);
        final slideBegin = isIncoming
            ? Offset(isForward ? 0.05 : -0.05, 0)
            : Offset(isForward ? -0.04 : 0.04, 0);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: slideBegin,
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(_tabIndex),
        child: pages[_tabIndex],
      ),
    );

    final mainBody = Column(
      children: [
        _ShorebirdUpdateBanner(
          onRestart: () => ShorebirdUpdateService.instance.restartApp(),
          onDismiss: () => ShorebirdUpdateService.instance.dismissBanner(),
          onOpenReleaseInfo: _showVersionHistorySheet,
        ),
        Expanded(child: tabSwitcher),
      ],
    );

    return PopScope(
      canPop: !inAlarmSelection,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inAlarmSelection) {
          _clearSelection();
        }
      },
      child: Scaffold(
        extendBody: !useRail,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(68),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            decoration: BoxDecoration(
              color: inAlarmSelection
                  ? Color.lerp(Midnight.background, Midnight.accent, 0.14)
                  : Midnight.background.withOpacity(0.92),
              border: Border(
                bottom: BorderSide(
                  color: (inAlarmSelection ? Midnight.accent : activeMeta.color)
                      .withOpacity(inAlarmSelection ? 0.42 : 0.18),
                  width: 1,
                ),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: inAlarmSelection
                    ? Row(
                        children: [
                          _GlassNavAction(
                            icon: Icons.close_rounded,
                            tooltip: 'Batal Pilih',
                            onTap: _clearSelection,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '${_selectedAlarmIds.length} alarm dipilih',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w800,
                                    color: Midnight.ink,
                                  ),
                                ),
                                const Text(
                                  'Ketuk kartu lain untuk memilih',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Midnight.lavender,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _GlassNavPill(
                            icon: Icons.check_circle_rounded,
                            label: allVisibleSelected
                                ? 'Batal Semua'
                                : 'Pilih Semua',
                            tooltip: allVisibleSelected
                                ? 'Batal pilih semua'
                                : 'Pilih semua alarm di filter ini',
                            accentColor: Midnight.accent,
                            onTap: () => _toggleSelectAll(selectableAlarms),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: _isDeletingSelected
                                ? null
                                : _confirmAndDeleteSelected,
                            style: FilledButton.styleFrom(
                              backgroundColor: Midnight.rose,
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.symmetric(
                                horizontal: screenWidth >= 600 ? 14 : 12,
                                vertical: 9,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: _isDeletingSelected
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                  ),
                            label: Text(
                              screenWidth >= 420
                                  ? 'Hapus (${_selectedAlarmIds.length})'
                                  : 'Hapus',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.all(2.2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      gradient: LinearGradient(
                        colors: [
                          activeMeta.color.withOpacity(0.75),
                          Midnight.accent.withOpacity(0.35),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: activeMeta.color.withOpacity(0.28),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.asset(
                        'assets/images/genta_logo.png',
                        width: 34,
                        height: 34,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          switchInCurve: Curves.easeOutCubic,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.28),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: Align(
                            key: ValueKey(activeMeta.title),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              activeMeta.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                                color: Midnight.ink,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 300),
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: activeMeta.color,
                                boxShadow: [
                                  BoxShadow(
                                    color: activeMeta.color.withOpacity(0.75),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${_devices.length} Device Sinkron',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Midnight.mint,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (screenWidth >= 880) ...[
                    _GlassNavPill(
                      icon: Icons.history_rounded,
                      label: 'Riwayat',
                      tooltip: 'Riwayat Alarm',
                      onTap: _openHistorySheet,
                    ),
                    const SizedBox(width: 8),
                    _GlassNavPill(
                      icon: Icons.bedtime_outlined,
                      label: 'Siklus Tidur',
                      tooltip: 'Kalkulator Siklus Tidur',
                      accentColor: Midnight.blue,
                      onTap: _openSleepCalculator,
                    ),
                  ] else ...[
                    _GlassNavAction(
                      icon: Icons.history_rounded,
                      tooltip: 'Riwayat Alarm',
                      onTap: _openHistorySheet,
                    ),
                    const SizedBox(width: 8),
                    _GlassNavAction(
                      icon: Icons.bedtime_outlined,
                      tooltip: 'Kalkulator Siklus Tidur',
                      onTap: _openSleepCalculator,
                    ),
                  ],
                  if (!kIsWeb &&
                      _permissions != null &&
                      !_permissions!.allReady) ...[
                    const SizedBox(width: 8),
                    BreathingFloat(
                      floatDistance: 1.5,
                      scaleDelta: 0.05,
                      duration: const Duration(milliseconds: 1600),
                      child: screenWidth >= 880
                          ? _GlassNavPill(
                              icon: Icons.warning_amber_rounded,
                              label: 'Izin Alarm',
                              tooltip: 'Aktifkan Izin Alarm',
                              accentColor: Midnight.amber,
                              onTap: () async {
                                final res =
                                    await _localAlarms.requestPermissions();
                                if (mounted) setState(() => _permissions = res);
                                if (!context.mounted) return;
                                AppToast.info(
                                  context,
                                  res.allReady
                                      ? 'Semua izin alarm aktif!'
                                      : 'Pastikan izin notifikasi & exact alarm diizinkan.',
                                );
                              },
                            )
                          : _GlassNavAction(
                              icon: Icons.warning_amber_rounded,
                              color: Midnight.amber,
                              tooltip: 'Aktifkan Izin Alarm',
                              onTap: () async {
                                final res =
                                    await _localAlarms.requestPermissions();
                                if (mounted) setState(() => _permissions = res);
                                if (!context.mounted) return;
                                AppToast.info(
                                  context,
                                  res.allReady
                                      ? 'Semua izin alarm aktif!'
                                      : 'Pastikan izin notifikasi & exact alarm diizinkan.',
                                );
                              },
                            ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  _GlassNavAction(
                    icon: Icons.logout_rounded,
                    tooltip: 'Keluar',
                    onTap: _firebase.signOut,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: useRail
          ? Row(
              children: [
                _TabletSideRail(
                  selectedIndex: _tabIndex,
                  extended: screenWidth >= 1040,
                  now: _now,
                  deviceCount: _devices.length,
                  activeDeviceCount: _devices
                      .where((d) => d.isEffectivelyScreenOn(now: _now))
                      .length,
                  onDestinationSelected: selectTab,
                  onCreateAlarm: () {
                    HapticFeedback.lightImpact();
                    Navigator.push(
                      context,
                      SmoothPageRoute(
                        builder: (_) => AlarmEditorScreen(
                          devices: _devices,
                          existingAlarms: _activeValidationPool,
                        ),
                      ),
                    );
                  },
                  destinations: const [
                    CurvedNavDestination(
                      icon: Icons.alarm_outlined,
                      selectedIcon: Icons.alarm_rounded,
                      label: 'Alarm',
                      accentColor: Midnight.accent,
                    ),
                    CurvedNavDestination(
                      icon: Icons.bedtime_outlined,
                      selectedIcon: Icons.bedtime_rounded,
                      label: 'Tidur',
                      accentColor: Midnight.blue,
                    ),
                    CurvedNavDestination(
                      icon: Icons.music_note_outlined,
                      selectedIcon: Icons.music_note_rounded,
                      label: 'Nada Dering',
                      accentColor: Midnight.pink,
                    ),
                    CurvedNavDestination(
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings_rounded,
                      label: 'Pengaturan',
                      accentColor: Midnight.green,
                    ),
                  ],
                ),
                Expanded(child: mainBody),
              ],
            )
          : mainBody,
      floatingActionButton: AnimatedScale(
        scale: (_tabIndex == 0 && !inAlarmSelection) ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 280),
        curve: (_tabIndex == 0 && !inAlarmSelection)
            ? Curves.easeOutBack
            : Curves.easeInCubic,
        child: AnimatedOpacity(
          opacity: (_tabIndex == 0 && !inAlarmSelection) ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: _tabIndex != 0 || inAlarmSelection,
            child: FloatingActionButton(
              tooltip: 'Alarm Baru',
              shape: const CircleBorder(),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.push(
                  context,
                  SmoothPageRoute(
                    builder: (_) => AlarmEditorScreen(
                      devices: _devices,
                      existingAlarms: _activeValidationPool,
                    ),
                  ),
                );
              },
              child: const Icon(Icons.add_rounded, size: 28),
            ),
          ),
        ),
      ),
      bottomNavigationBar: useRail
          ? null
          : FloatingCurvedNavBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: selectTab,
              destinations: const [
                CurvedNavDestination(
                  icon: Icons.alarm_outlined,
                  selectedIcon: Icons.alarm_rounded,
                  label: 'Alarm',
                  accentColor: Midnight.accent,
                ),
                CurvedNavDestination(
                  icon: Icons.bedtime_outlined,
                  selectedIcon: Icons.bedtime_rounded,
                  label: 'Tidur',
                  accentColor: Midnight.blue,
                ),
                CurvedNavDestination(
                  icon: Icons.music_note_outlined,
                  selectedIcon: Icons.music_note_rounded,
                  label: 'Nada Dering',
                  accentColor: Midnight.pink,
                ),
                CurvedNavDestination(
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings_rounded,
                  label: 'Pengaturan',
                  accentColor: Midnight.green,
                ),
              ],
            ),
      ),
    );
  }

  ({String greeting, IconData icon, Color aura, Color secondary})
      _timeOfDayAtmosphere(int hour) {
    if (hour >= 5 && hour < 11) {
      return (
        greeting: 'Selamat Pagi',
        icon: Icons.wb_sunny_rounded,
        aura: Midnight.amber,
        secondary: Midnight.blue,
      );
    }
    if (hour >= 11 && hour < 15) {
      return (
        greeting: 'Selamat Siang',
        icon: Icons.light_mode_rounded,
        aura: Midnight.blue,
        secondary: Midnight.accent,
      );
    }
    if (hour >= 15 && hour < 18) {
      return (
        greeting: 'Selamat Sore',
        icon: Icons.wb_twilight_rounded,
        aura: Midnight.rose,
        secondary: Midnight.amber,
      );
    }
    return (
      greeting: 'Selamat Malam',
      icon: Icons.nightlight_round,
      aura: Midnight.accent,
      secondary: Midnight.blue,
    );
  }

  Widget _buildAlarmTab(List<AlarmModel> alarms) {
    final accent = Theme.of(context).colorScheme.primary;
    final nextAlarm = _findNextAlarm(alarms);
    final atmo = _timeOfDayAtmosphere(_now.hour);

    final workAlarms = alarms.where((a) => a.groupTag == 'Kerja').toList();
    final isHolidayActive =
        workAlarms.isNotEmpty && workAlarms.every((a) => !a.isEnabled);

    final umumCount = alarms.where((a) => a.isGlobal).length;
    final thisDeviceCount = _currentDeviceId == null
        ? 0
        : alarms.where((a) => a.appliesToDevice(_currentDeviceId!)).length;

    final filtered = _filteredAlarmsFor(alarms);

    final activeCount = alarms.where((a) => a.isEnabled).length;

    final heroClockCard = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(const Color(0xFF282247), atmo.aura, 0.16)!,
            const Color(0xFF171D2E),
            Midnight.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: atmo.aura.withOpacity(0.28),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: atmo.aura.withOpacity(0.14),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: Colors.black.withOpacity(0.32),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            // Ambient aura glow top-right
            Positioned(
              right: -36,
              top: -36,
              child: IgnorePointer(
                child: Container(
                  width: 170,
                  height: 170,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        atmo.aura.withOpacity(0.26),
                        atmo.secondary.withOpacity(0.06),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Live subtle orbital seconds arc isolated via ValueListenableBuilder
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder<DateTime>(
                  valueListenable: _clockNotifier,
                  builder: (context, clockNow, _) => CustomPaint(
                    painter: _HeroClockArcPainter(
                      progress: clockNow.second / 60.0,
                      color: atmo.aura,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              atmo.greeting,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                                color: Color.lerp(atmo.aura, Colors.white, 0.35),
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              _formatDateIndo(_now),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Midnight.secondaryText,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: (activeCount > 0
                                  ? Midnight.green
                                  : Midnight.muted)
                              .withOpacity(0.14),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: (activeCount > 0
                                    ? Midnight.green
                                    : Midnight.muted)
                                .withOpacity(0.32),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: activeCount > 0
                                    ? Midnight.green
                                    : Midnight.muted,
                                boxShadow: activeCount > 0
                                    ? [
                                        BoxShadow(
                                          color:
                                              Midnight.green.withOpacity(0.75),
                                          blurRadius: 6,
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '$activeCount Aktif',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: activeCount > 0
                                    ? Midnight.mint
                                    : Midnight.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: ValueListenableBuilder<DateTime>(
                            valueListenable: _clockNotifier,
                            builder: (context, clockNow, _) {
                              final hh =
                                  clockNow.hour.toString().padLeft(2, '0');
                              final mm =
                                  clockNow.minute.toString().padLeft(2, '0');
                              final ss =
                                  clockNow.second.toString().padLeft(2, '0');
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '$hh:$mm',
                                    style: const TextStyle(
                                      fontSize: 60,
                                      fontFeatures: Midnight.digits,
                                      fontWeight: FontWeight.w700,
                                      height: 1.0,
                                      letterSpacing: -2.8,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: atmo.aura.withOpacity(0.18),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: atmo.aura.withOpacity(0.35),
                                      ),
                                    ),
                                    child: Text(
                                      ss,
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: Midnight.digits,
                                        color: Color.lerp(
                                            atmo.aura, Colors.white, 0.45),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ExcludeSemantics(
                        child: BreathingFloat(
                          floatDistance: 4.5,
                          scaleDelta: 0.05,
                          child: Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  atmo.aura.withOpacity(0.35),
                                  atmo.aura.withOpacity(0.08),
                                ],
                              ),
                              border: Border.all(
                                color: atmo.aura.withOpacity(0.42),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: atmo.aura.withOpacity(0.32),
                                  blurRadius: 16,
                                ),
                              ],
                            ),
                            child: Icon(
                              atmo.icon,
                              size: 28,
                              color: Color.lerp(atmo.aura, Colors.white, 0.35),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: BouncyTap(
                      key: ValueKey(nextAlarm?.id ?? 'none'),
                      pressedScale: 0.985,
                      onTap: nextAlarm == null
                          ? null
                          : () => Navigator.push(
                                context,
                                SmoothPageRoute(
                                  builder: (_) => AlarmEditorScreen(
                                    existing: nextAlarm,
                                    devices: _devices,
                                    existingAlarms: _activeValidationPool,
                                  ),
                                ),
                              ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Midnight.background.withOpacity(0.68),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: (nextAlarm != null
                                    ? atmo.aura
                                    : Colors.white)
                                .withOpacity(nextAlarm != null ? 0.28 : 0.08),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: (nextAlarm != null
                                        ? accent
                                        : Midnight.muted)
                                    .withOpacity(0.18),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                nextAlarm != null
                                    ? Icons.notifications_active_rounded
                                    : Icons.bedtime_rounded,
                                size: 15,
                                color: nextAlarm != null
                                    ? Midnight.lavender
                                    : Midnight.muted,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: nextAlarm != null
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              'Berikutnya ${nextAlarm.formattedTime}',
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: Midnight.digits,
                                                color: Midnight.ink,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                '• ${_localAlarms.formatRemaining(_localAlarms.nextTriggerTime(nextAlarm, now: _now), now: _now)}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: Midnight.blue,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (nextAlarm.label.isNotEmpty)
                                          Text(
                                            nextAlarm.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Midnight.muted,
                                            ),
                                          ),
                                      ],
                                    )
                                  : const Text(
                                      'Tidak ada alarm aktif di device ini',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Midnight.secondaryText,
                                      ),
                                    ),
                            ),
                            if (nextAlarm != null)
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: Midnight.muted,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final quickChipsBar = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          if (workAlarms.isNotEmpty) ...[
            _QuickActionPill(
              icon: Icons.beach_access_rounded,
              label: isHolidayActive ? 'Mode Libur Aktif' : 'Mode Libur',
              color: Midnight.amber,
              highlighted: isHolidayActive,
              onTap: () async {
                final val = !isHolidayActive;
                final skipped = await _firebase.setHolidayMode(val, alarms);
                if (mounted) {
                  AppToast.info(
                    context,
                    val
                        ? 'Mode Libur aktif — alarm Kerja dijeda'
                        : (skipped > 0
                            ? 'Alarm Kerja diaktifkan ($skipped dilewati karena bentrok)'
                            : 'Alarm Kerja diaktifkan kembali'),
                  );
                }
              },
            ),
            const SizedBox(width: 8),
          ],
          _QuickActionPill(
            icon: Icons.bedtime_rounded,
            label: 'Siklus Tidur',
            color: Midnight.blue,
            onTap: _openSleepCalculator,
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.bolt_rounded,
            label: 'Power Nap 20m',
            color: Midnight.accent,
            onTap: () => _createQuickAlarm(20, label: 'Power Nap'),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.timer_rounded,
            label: 'Fokus 45m',
            color: Midnight.pink,
            onTap: () => _createQuickAlarm(45, label: 'Sesi Fokus'),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.add_alarm_rounded,
            label: '+5 mnt',
            color: Midnight.green,
            onTap: () => _createQuickAlarm(5),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.wb_twilight_rounded,
            label: 'Subuh 04:45',
            color: Midnight.amber,
            onTap: () => _createPresetTime(4, 45, 'Subuh'),
          ),
        ],
      ),
    );

    final filterSpecs = [
      (label: 'Semua', count: alarms.length),
      (label: 'Umum', count: umumCount),
      (label: 'Device Ini', count: thisDeviceCount),
    ];

    final filterRow = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Midnight.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Midnight.outline.withOpacity(0.75)),
      ),
      child: Row(
        children: filterSpecs.map((item) {
          final selected = _filter == item.label;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_filter == item.label) return;
                HapticFeedback.selectionClick();
                setState(() => _filter = item.label);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                padding:
                    const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                decoration: BoxDecoration(
                  gradient: selected
                      ? LinearGradient(
                          colors: [
                            Midnight.accent.withOpacity(0.95),
                            Midnight.action,
                          ],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: Midnight.accent.withOpacity(0.35),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? Colors.white
                              : Midnight.secondaryText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? Colors.white.withOpacity(0.22)
                            : Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${item.count}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: Midnight.digits,
                          color: selected ? Colors.white : Midnight.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );

    final bedId = _sleepGoal.bedtimeAlarmId ?? 'sleep_bedtime_alarm';
    final wakeId = _sleepGoal.wakeAlarmId ?? 'sleep_wakeup_alarm';
    final bedAlarm = filtered.where((a) => a.id == bedId).firstOrNull;
    final wakeAlarm = filtered.where((a) => a.id == wakeId).firstOrNull;
    final hasPairedSleep = bedAlarm != null && wakeAlarm != null;
    final regularAlarms = hasPairedSleep
        ? filtered.where((a) => a.id != bedId && a.id != wakeId).toList()
        : filtered;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isTablet = width >= 660;
        final cols = width >= 1080 ? 3 : (isTablet ? 2 : 1);
        final activeDeviceCount =
            _devices.where((d) => d.isEffectivelyScreenOn(now: _now)).length;

        final tabletOverviewCard = _TabletAlarmOverviewCard(
          activeCount: activeCount,
          totalCount: alarms.length,
          umumCount: umumCount,
          thisDeviceCount: thisDeviceCount,
          deviceCount: _devices.length,
          activeDeviceCount: activeDeviceCount,
          isHolidayActive: isHolidayActive,
          accent: atmo.aura,
          onCreateAlarm: () => Navigator.push(
            context,
            SmoothPageRoute(
              builder: (_) => AlarmEditorScreen(
                devices: _devices,
                existingAlarms: _activeValidationPool,
              ),
            ),
          ),
          onOpenDevices: _showConnectedDevicesSheet,
          onOpenCalculator: _openSleepCalculator,
        );

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1320),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                isTablet ? 24 : 16,
                isTablet ? 14 : 10,
                isTablet ? 24 : 16,
                isTablet ? 104 : 150,
              ),
              children: [
                if (isTablet)
                  SceneEntrance(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: hasPairedSleep ? 5 : 6,
                          child: heroClockCard,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: hasPairedSleep ? 6 : 5,
                          child: hasPairedSleep
                              ? _buildPairedSleepCard(
                                  bedAlarm,
                                  wakeAlarm,
                                  bottomMargin: 0,
                                )
                              : tabletOverviewCard,
                        ),
                      ],
                    ),
                  )
                else ...[
                  SceneEntrance(child: heroClockCard),
                  if (hasPairedSleep) ...[
                    const SizedBox(height: 14),
                    SceneEntrance(
                      delay: const Duration(milliseconds: 60),
                      child: _buildPairedSleepCard(bedAlarm, wakeAlarm),
                    ),
                  ],
                ],
                SizedBox(height: isTablet ? 16 : 14),
                if (isTablet)
                  SceneEntrance(
                    delay: const Duration(milliseconds: 90),
                    offsetY: 10,
                    child: Row(
                      children: [
                        Expanded(child: quickChipsBar),
                        const SizedBox(width: 14),
                        SizedBox(width: 336, child: filterRow),
                      ],
                    ),
                  )
                else ...[
                  SceneEntrance(
                    delay: const Duration(milliseconds: 90),
                    offsetY: 12,
                    child: quickChipsBar,
                  ),
                  const SizedBox(height: 12),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 120),
                    offsetY: 10,
                    child: filterRow,
                  ),
                ],
                const SizedBox(height: 16),
                if (!_alarmsLoaded && alarms.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (regularAlarms.isEmpty && !hasPairedSleep)
                  SceneEntrance(
                    delay: const Duration(milliseconds: 140),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 34,
                      ),
                      decoration: BoxDecoration(
                        color: Midnight.surface.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Midnight.outline.withOpacity(0.7),
                        ),
                      ),
                      child: Column(
                        children: [
                          BreathingFloat(
                            floatDistance: 4,
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    Midnight.accent.withOpacity(0.28),
                                    Midnight.accent.withOpacity(0.06),
                                  ],
                                ),
                                border: Border.all(
                                  color: Midnight.accent.withOpacity(0.35),
                                ),
                              ),
                              child: const Icon(
                                Icons.alarm_add_rounded,
                                size: 32,
                                color: Midnight.lavender,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Belum ada alarm di filter ini',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Midnight.ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Tekan tombol + di kanan bawah atau buat cepat lewat tombol di bawah.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Midnight.muted,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => Navigator.push(
                              context,
                              SmoothPageRoute(
                                builder: (_) => AlarmEditorScreen(
                                  devices: _devices,
                                  existingAlarms: _activeValidationPool,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Buat Alarm'),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (cols == 1)
                  ...List.generate(regularAlarms.length, (i) {
                    final alarm = regularAlarms[i];
                    return TweenAnimationBuilder<double>(
                      key: ValueKey(alarm.id),
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration:
                          Duration(milliseconds: 220 + (i * 40).clamp(0, 260)),
                      curve: Curves.easeOutCubic,
                      builder: (_, val, child) => Opacity(
                        opacity: val,
                        child: Transform.translate(
                          offset: Offset(0, 14 * (1 - val)),
                          child: child,
                        ),
                      ),
                      child: _buildAlarmCard(alarm),
                    );
                  })
                else
                  _ResponsiveGrid(
                    columns: cols,
                    spacing: 16,
                    children: List.generate(regularAlarms.length, (i) {
                      final alarm = regularAlarms[i];
                      return TweenAnimationBuilder<double>(
                        key: ValueKey(alarm.id),
                        tween: Tween(begin: 0.0, end: 1.0),
                        duration: Duration(
                            milliseconds: 220 + (i * 40).clamp(0, 260)),
                        curve: Curves.easeOutCubic,
                        builder: (_, val, child) => Opacity(
                          opacity: val,
                          child: Transform.translate(
                            offset: Offset(0, 14 * (1 - val)),
                            child: child,
                          ),
                        ),
                        child: _buildAlarmCard(alarm, bottomMargin: 0),
                      );
                    }),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPairedSleepCard(
    AlarmModel bedAlarm,
    AlarmModel wakeAlarm, {
    double bottomMargin = 12,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;
    final bothActive = bedAlarm.isEnabled || wakeAlarm.isEnabled;

    final bedMins = bedAlarm.hour * 60 + bedAlarm.minute;
    final wakeMins = wakeAlarm.hour * 60 + wakeAlarm.minute;
    var durMins = wakeMins - bedMins;
    if (durMins <= 0) durMins += 24 * 60;
    final durHrs = (durMins / 60).toStringAsFixed(1);
    final cycles = (durMins / 90).toStringAsFixed(1);

    final bedRemaining = bedAlarm.isEnabled
        ? _localAlarms.formatRemaining(
            _localAlarms.nextTriggerTime(bedAlarm, now: _now),
            now: _now,
          )
        : 'Nonaktif';
    final wakeRemaining = wakeAlarm.isEnabled
        ? _localAlarms.formatRemaining(
            _localAlarms.nextTriggerTime(wakeAlarm, now: _now),
            now: _now,
          )
        : 'Nonaktif';

    return Padding(
      padding: EdgeInsets.only(bottom: bottomMargin),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: bothActive
                ? [
                    const Color(0xFF1F1D3A),
                    const Color(0xFF151E30),
                    Midnight.surface,
                  ]
                : [Midnight.surface, Midnight.surface],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: bothActive
                ? Midnight.blue.withOpacity(0.36)
                : Midnight.outline.withOpacity(0.75),
            width: 1.1,
          ),
          boxShadow: [
            if (bothActive)
              BoxShadow(
                color: Midnight.blue.withOpacity(0.10),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: () => setState(() {
              _prevTabIndex = _tabIndex;
              _tabIndex = 1;
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _PillBadge(
                              label: 'Jadwal Tidur • $cycles siklus',
                              color: Midnight.green,
                              icon: Icons.bedtime_rounded,
                            ),
                            _PillBadge(
                              label: wakeAlarm.isGlobal ? 'Umum' : 'Per-Device',
                              color: accent,
                              icon: Icons.public_rounded,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Switch(
                        value: bothActive,
                        onChanged: (val) async {
                          HapticFeedback.selectionClick();
                          final okBed = await _safeToggleAlarm(bedAlarm, val);
                          if (!okBed && val) return;
                          await _safeToggleAlarm(wakeAlarm, val);
                        },
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          color: Midnight.muted,
                        ),
                        onSelected: (action) async {
                          if (action == 'edit_sleep') {
                            setState(() {
                              _prevTabIndex = _tabIndex;
                              _tabIndex = 1;
                            });
                          } else if (action == 'test_wake') {
                            _openRingScreenById(wakeAlarm.id, isTest: true);
                          } else if (action == 'delete_pair') {
                            await _firebase.deleteAlarm(bedAlarm.id);
                            await _firebase.deleteAlarm(wakeAlarm.id);
                            if (mounted) {
                              AppToast.info(
                                context,
                                'Jadwal Tidur & Bangun dihapus',
                              );
                            }
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit_sleep',
                            child: Text('Atur di Tab Tidur'),
                          ),
                          PopupMenuItem(
                            value: 'test_wake',
                            child: Text('Test Bunyikan Bangun'),
                          ),
                          PopupMenuItem(
                            value: 'delete_pair',
                            child: Text(
                              'Hapus Jadwal Tidur',
                              style: TextStyle(color: Midnight.rose),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: BouncyTap(
                            pressedScale: 0.97,
                            onTap: () => Navigator.push(
                              context,
                              SmoothPageRoute(
                                builder: (_) => AlarmEditorScreen(
                                  existing: bedAlarm,
                                  devices: _devices,
                                  existingAlarms: _activeValidationPool,
                                ),
                              ),
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Midnight.accent.withOpacity(
                                  bedAlarm.isEnabled ? 0.12 : 0.04,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: bedAlarm.isEnabled
                                      ? accent.withOpacity(0.30)
                                      : Colors.white.withOpacity(0.06),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.nights_stay_rounded,
                                          size: 14, color: accent),
                                      const SizedBox(width: 5),
                                      const Text(
                                        'Tidur',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Midnight.secondaryText,
                                        ),
                                      ),
                                      const Spacer(),
                                      GestureDetector(
                                        onTap: () => _safeToggleAlarm(
                                          bedAlarm,
                                          !bedAlarm.isEnabled,
                                        ),
                                        child: Icon(
                                          bedAlarm.isEnabled
                                              ? Icons
                                                  .notifications_active_rounded
                                              : Icons
                                                  .notifications_off_outlined,
                                          size: 16,
                                          color: bedAlarm.isEnabled
                                              ? accent
                                              : Midnight.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    bedAlarm.formattedTime,
                                    style: TextStyle(
                                      fontFeatures: Midnight.digits,
                                      fontSize: 28,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -1,
                                      color: bedAlarm.isEnabled
                                          ? Colors.white
                                          : Midnight.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    bedAlarm.isEnabled
                                        ? '$bedRemaining • Hening'
                                        : bedRemaining,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: bedAlarm.isEnabled
                                          ? Midnight.lavender
                                          : Midnight.muted,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Glowing duration bridge pill
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  accent.withOpacity(0.24),
                                  secondary.withOpacity(0.24),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: Colors.white.withOpacity(0.12),
                              ),
                            ),
                            child: Text(
                              '${durHrs}j',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                fontFeatures: Midnight.digits,
                                color: Midnight.ink,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: BouncyTap(
                            pressedScale: 0.97,
                            onTap: () => Navigator.push(
                              context,
                              SmoothPageRoute(
                                builder: (_) => AlarmEditorScreen(
                                  existing: wakeAlarm,
                                  devices: _devices,
                                  existingAlarms: _activeValidationPool,
                                ),
                              ),
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Midnight.blue.withOpacity(
                                  wakeAlarm.isEnabled ? 0.12 : 0.04,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: wakeAlarm.isEnabled
                                      ? secondary.withOpacity(0.32)
                                      : Colors.white.withOpacity(0.06),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.wb_sunny_rounded,
                                          size: 14, color: secondary),
                                      const SizedBox(width: 5),
                                      const Text(
                                        'Bangun',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Midnight.secondaryText,
                                        ),
                                      ),
                                      const Spacer(),
                                      GestureDetector(
                                        onTap: () => _safeToggleAlarm(
                                          wakeAlarm,
                                          !wakeAlarm.isEnabled,
                                        ),
                                        child: Icon(
                                          wakeAlarm.isEnabled
                                              ? Icons
                                                  .notifications_active_rounded
                                              : Icons
                                                  .notifications_off_outlined,
                                          size: 16,
                                          color: wakeAlarm.isEnabled
                                              ? secondary
                                              : Midnight.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    wakeAlarm.formattedTime,
                                    style: TextStyle(
                                      fontFeatures: Midnight.digits,
                                      fontSize: 28,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -1,
                                      color: wakeAlarm.isEnabled
                                          ? Colors.white
                                          : Midnight.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    wakeAlarm.preAlarmMinutes > 0
                                        ? '$wakeRemaining • Pre -${wakeAlarm.preAlarmMinutes}m'
                                        : wakeRemaining,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: wakeAlarm.isEnabled
                                          ? secondary
                                          : Midnight.muted,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAlarmCard(AlarmModel alarm, {double bottomMargin = 12}) {
    final accent = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;
    final active = alarm.isEnabled;
    final stripColor = alarm.isGlobal ? accent : secondary;
    final ringtone = _ringtones.resolveRingtone(alarm.soundName);
    final isSelected = _selectedAlarmIds.contains(alarm.id);
    final selectionMode = _isSelectionMode;
    final remaining = active
        ? _localAlarms.formatRemaining(
            _localAlarms.nextTriggerTime(alarm, now: _now),
            now: _now,
          )
        : 'Nonaktif';

    return Padding(
      padding: EdgeInsets.only(bottom: bottomMargin),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isSelected
                ? [
                    Color.lerp(Midnight.surface, Midnight.accent, 0.24)!,
                    Color.lerp(Midnight.surface, Midnight.accent, 0.10)!,
                  ]
                : active
                    ? [
                        Color.lerp(Midnight.surface, stripColor, 0.11)!,
                        Midnight.surface,
                      ]
                    : [
                        Midnight.surface.withOpacity(0.82),
                        Midnight.surface.withOpacity(0.82),
                      ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isSelected
                ? Midnight.lavender.withOpacity(0.9)
                : (active
                    ? stripColor.withOpacity(0.36)
                    : Midnight.outline.withOpacity(0.65)),
            width: isSelected ? 1.8 : 1.1,
          ),
          boxShadow: [
            if (isSelected)
              BoxShadow(
                color: Midnight.accent.withOpacity(0.24),
                blurRadius: 18,
                offset: const Offset(0, 6),
              )
            else if (active)
              BoxShadow(
                color: stripColor.withOpacity(0.11),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onLongPress: () => selectionMode
                  ? _toggleAlarmSelection(alarm.id)
                  : _enterSelectionWith(alarm.id),
              onTap: () {
                if (selectionMode) {
                  _toggleAlarmSelection(alarm.id);
                  return;
                }
                Navigator.push(
                  context,
                  SmoothPageRoute(
                    builder: (_) => AlarmEditorScreen(
                      existing: alarm,
                      devices: _devices,
                      existingAlarms: _activeValidationPool,
                    ),
                  ),
                );
              },
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Luminous left accent strip
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      width: isSelected ? 6 : 4.5,
                      decoration: BoxDecoration(
                        gradient: (isSelected || active)
                            ? LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  isSelected ? Midnight.lavender : stripColor,
                                  (isSelected ? Midnight.accent : stripColor)
                                      .withOpacity(0.4),
                                ],
                              )
                            : null,
                        color: (isSelected || active) ? null : Colors.white12,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      AnimatedDefaultTextStyle(
                                        duration:
                                            const Duration(milliseconds: 240),
                                        style: TextStyle(
                                          fontFeatures: Midnight.digits,
                                          fontSize: 40,
                                          height: 1.04,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -1.6,
                                          color: active
                                              ? Colors.white
                                              : Midnight.muted,
                                        ),
                                        child: Text(alarm.formattedTime),
                                      ),
                                      const SizedBox(height: 5),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: (active
                                                      ? (alarm.skipNextOnce
                                                          ? Midnight.amber
                                                          : secondary)
                                                      : Midnight.muted)
                                                  .withOpacity(0.14),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              alarm.skipNextOnce
                                                  ? 'Lewati 1x'
                                                  : remaining,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: active
                                                    ? (alarm.skipNextOnce
                                                        ? Midnight.amber
                                                        : secondary)
                                                    : Midnight.muted,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (alarm.label.isNotEmpty) ...[
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                alarm.label,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: active
                                                      ? Midnight.ink
                                                      : Midnight.muted,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: selectionMode
                                      ? Padding(
                                          key: ValueKey('sel_${alarm.id}_$isSelected'),
                                          padding: const EdgeInsets.only(right: 10),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 180),
                                            width: 28,
                                            height: 28,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: isSelected
                                                  ? Midnight.accent
                                                  : Colors.white.withOpacity(0.05),
                                              border: Border.all(
                                                color: isSelected
                                                    ? Midnight.lavender
                                                    : Midnight.muted.withOpacity(0.65),
                                                width: 1.8,
                                              ),
                                              boxShadow: isSelected
                                                  ? [
                                                      BoxShadow(
                                                        color: Midnight.accent
                                                            .withOpacity(0.45),
                                                        blurRadius: 8,
                                                      ),
                                                    ]
                                                  : const [],
                                            ),
                                            child: isSelected
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 18,
                                                    color: Colors.white,
                                                  )
                                                : null,
                                          ),
                                        )
                                      : Row(
                                          key: ValueKey('ctrl_${alarm.id}'),
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Switch(
                                              value: alarm.isEnabled,
                                              onChanged: (val) {
                                                HapticFeedback.selectionClick();
                                                _safeToggleAlarm(alarm, val);
                                              },
                                            ),
                                            PopupMenuButton<String>(
                                              icon: const Icon(
                                                Icons.more_vert_rounded,
                                                color: Midnight.muted,
                                              ),
                                              onSelected: (action) {
                                                if (action == 'test') {
                                                  _openRingScreenById(alarm.id,
                                                      isTest: true);
                                                } else if (action == 'duplicate') {
                                                  _duplicateAlarm(alarm);
                                                } else if (action == 'skip') {
                                                  _firebase.toggleSkipNext(
                                                      alarm.id, !alarm.skipNextOnce);
                                                  AppToast.info(
                                                    context,
                                                    alarm.skipNextOnce
                                                        ? 'Jadwal berikutnya diaktifkan lagi'
                                                        : 'Alarm akan dilewati 1x',
                                                  );
                                                } else if (action == 'dismiss') {
                                                  _dismissAlarm(alarm);
                                                } else if (action == 'delete') {
                                                  _firebase.deleteAlarm(alarm.id);
                                                  AppToast.info(
                                                    context,
                                                    'Alarm "${alarm.label}" dihapus',
                                                  );
                                                }
                                              },
                                              itemBuilder: (_) => [
                                                const PopupMenuItem(
                                                  value: 'test',
                                                  child: Text('Test Bunyikan'),
                                                ),
                                                const PopupMenuItem(
                                                  value: 'duplicate',
                                                  child: Text('Duplikat Alarm'),
                                                ),
                                                PopupMenuItem(
                                                  value: 'skip',
                                                  child: Text(
                                                    alarm.skipNextOnce
                                                        ? 'Batal Lewati Sekali'
                                                        : 'Lewati Sekali',
                                                  ),
                                                ),
                                                const PopupMenuItem(
                                                  value: 'dismiss',
                                                  child: Text('Matikan Sekarang'),
                                                ),
                                                const PopupMenuItem(
                                                  value: 'delete',
                                                  child: Text(
                                                    'Hapus Alarm',
                                                    style: TextStyle(color: Midnight.rose),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                            if (alarm.repeatDays.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              _WeekdayMiniRow(
                                repeatDays: alarm.repeatDays,
                                accent: stripColor,
                                active: active,
                              ),
                            ],
                            const SizedBox(height: 10),
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  _PillBadge(
                                    label: alarm.isGlobal
                                        ? 'Umum (Semua)'
                                        : '${alarm.targetDeviceIds.length} Device',
                                    color: alarm.isGlobal ? accent : secondary,
                                    icon: alarm.isGlobal
                                        ? Icons.public_rounded
                                        : Icons.smartphone_rounded,
                                  ),
                                  if (alarm.repeatDays.isEmpty)
                                    _PillBadge(
                                      label: alarm.repeatSummary,
                                      color: Midnight.secondaryText,
                                      icon: Icons.event_outlined,
                                    ),
                                  _PillBadge(
                                    label: ringtone.name,
                                    color: ringtone.accentColor,
                                    icon: ringtone.icon,
                                  ),
                                  if (alarm.groupTag != 'Umum')
                                    _PillBadge(
                                      label: alarm.groupTag,
                                      color: Midnight.green,
                                      icon: Icons.folder_outlined,
                                    ),
                                  if (alarm.preAlarmMinutes > 0)
                                    _PillBadge(
                                      label: 'Pre -${alarm.preAlarmMinutes}m',
                                      color: Midnight.blue,
                                      icon: Icons.wb_twilight_rounded,
                                    ),
                                  if (alarm.dismissChallenge != 'none')
                                    _PillBadge(
                                      label: alarm.challengeLabel,
                                      color: Midnight.amber,
                                      icon: Icons.psychology_rounded,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showVersionHistorySheet() {
    Widget buildReleaseCard(ReleaseEntry entry) {
      final isCurrent = entry.version == AppVersion.full;
      return Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Midnight.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isCurrent
                ? Midnight.green.withOpacity(0.48)
                : Midnight.outline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (isCurrent ? Midnight.green : Midnight.accent)
                        .withOpacity(0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    entry.displayVersion,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: isCurrent ? Midnight.mint : Midnight.lavender,
                    ),
                  ),
                ),
                if (isCurrent) ...[
                  const SizedBox(width: 8),
                  const Text(
                    'Terpasang',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Midnight.mint,
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  entry.date,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Midnight.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              entry.title,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14.5,
              ),
            ),
            const SizedBox(height: 6),
            ...entry.notes.map(
              (n) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '• ',
                      style: TextStyle(color: Midnight.muted),
                    ),
                    Expanded(
                      child: Text(
                        n,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Midnight.secondaryText,
                          height: 1.38,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 920,
      barrierLabel: 'Riwayat Versi Genta Alarm',
      builder: (ctx, isTablet) {
        Widget buildBody(ScrollController? controller) {
          const releases = AppVersion.releases;
          return Column(
            children: [
              AdaptiveModalDragHandle(isTablet: isTablet),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isTablet ? 24 : 20,
                  isTablet ? 20 : 14,
                  isTablet ? 18 : 14,
                  12,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Midnight.blue.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Midnight.blue.withOpacity(0.32),
                        ),
                      ),
                      child: const Icon(
                        Icons.history_edu_rounded,
                        color: Midnight.blue,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Riwayat Versi Genta Alarm',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            () {
                              final patch = ShorebirdUpdateService
                                  .instance.state.value.currentPatchNumber;
                              return patch != null
                                  ? 'Versi aktif di perangkat ini: ${AppVersion.display} (Patch #$patch)'
                                  : 'Versi aktif di perangkat ini: ${AppVersion.display}';
                            }(),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Midnight.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: !isTablet
                    ? ListView.separated(
                        controller: controller,
                        padding: const EdgeInsets.all(16),
                        itemCount: releases.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (_, index) =>
                            buildReleaseCard(releases[index]),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (releases.isNotEmpty)
                              buildReleaseCard(releases.first),
                            if (releases.length > 1) ...[
                              const SizedBox(height: 14),
                              for (var i = 1; i < releases.length; i += 2) ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: buildReleaseCard(releases[i]),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: i + 1 < releases.length
                                          ? buildReleaseCard(releases[i + 1])
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                ),
                                if (i + 2 < releases.length)
                                  const SizedBox(height: 14),
                              ],
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          );
        }

        if (isTablet) {
          final h = math.min(MediaQuery.sizeOf(ctx).height * 0.78, 680.0);
          return AdaptiveModalSurface(
            isTablet: true,
            accentColor: Midnight.blue,
            height: h,
            child: buildBody(null),
          );
        }

        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (_, controller) => AdaptiveModalSurface(
            isTablet: false,
            accentColor: Midnight.blue,
            child: buildBody(controller),
          ),
        );
      },
    );
  }

  Widget _buildDeviceCard(DeviceModel d) {
    final isMe = d.deviceId == _currentDeviceId;
    final isWebDev = d.platform == 'web';
    final cleanVersion = AppVersion.formatDisplay(d.appVersion);
    final isLatest =
        d.appVersion == AppVersion.full ||
        d.appVersion.split('+').first.trim() == AppVersion.version;
    final versionLabel =
        cleanVersion.isNotEmpty ? cleanVersion : 'Versi lama';
    final versionColor =
        d.appVersion.isEmpty || !isLatest ? Midnight.amber : Midnight.blue;
    final active = d.isEffectivelyScreenOn(now: _now);
    final offline = d.isOffline(now: _now);
    final dotColor =
        active ? Midnight.green : (offline ? Midnight.muted : Midnight.amber);
    final statusText = d.screenStatusLabel(now: _now);
    final hasCustomAlias = d.customAlias != null &&
        d.customAlias!.trim().isNotEmpty &&
        d.customAlias!.trim() != d.deviceName.trim();

    Widget miniTag(String label, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
          decoration: BoxDecoration(
            color: color.withOpacity(0.16),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withOpacity(0.30), width: 0.8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        );

    Widget actionPill({
      required IconData icon,
      required String label,
      required Color color,
      required VoidCallback onTap,
    }) =>
        BouncyTap(
          pressedScale: 0.94,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
            decoration: BoxDecoration(
              color: color.withOpacity(0.12),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: color.withOpacity(0.28), width: 0.8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Midnight.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isMe
              ? Midnight.green.withOpacity(0.36)
              : Midnight.outline.withOpacity(0.80),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        (isMe ? Midnight.green : Midnight.accent)
                            .withOpacity(0.24),
                        (isMe ? Midnight.green : Midnight.accent)
                            .withOpacity(0.08),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: (isMe ? Midnight.green : Midnight.accent)
                          .withOpacity(0.32),
                    ),
                  ),
                  child: Icon(
                    isWebDev
                        ? Icons.laptop_mac_rounded
                        : Icons.smartphone_rounded,
                    color: isMe ? Midnight.mint : Midnight.lavender,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.displayName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: Midnight.ink,
                        ),
                      ),
                      if (hasCustomAlias) ...[
                        const SizedBox(height: 2),
                        Text(
                          d.deviceName,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Midnight.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (isMe) miniTag('Device Ini', Midnight.mint),
                          miniTag(versionLabel, versionColor),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: dotColor.withOpacity(0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: dotColor.withOpacity(0.30),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6.5,
                                  height: 6.5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: dotColor,
                                    boxShadow: active
                                        ? [
                                            BoxShadow(
                                              color: dotColor.withOpacity(0.7),
                                              blurRadius: 6,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    statusText,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: active
                                          ? Midnight.mint
                                          : (offline
                                              ? Midnight.secondaryText
                                              : Midnight.amber),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 11),
            Divider(height: 1, color: Colors.white.withOpacity(0.06)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isMe && !isWebDev)
                  actionPill(
                    icon: Icons.phonelink_ring_rounded,
                    label: 'Bunyikan HP',
                    color: Midnight.blue,
                    onTap: () async {
                      HapticFeedback.lightImpact();
                      await _firebase.pingDevice(d.deviceId);
                      await _firebase.logHistory(
                        alarmId: 'ping',
                        label: d.displayName,
                        scheduledTime: 'Sekarang',
                        action: 'ping',
                      );
                      if (!mounted) return;
                      AppToast.info(
                        context,
                        'Sinyal bunyi dikirim ke ${d.displayName}!',
                      );
                    },
                  ),
                actionPill(
                  icon: Icons.edit_outlined,
                  label: 'Ubah Nama',
                  color: Midnight.lavender,
                  onTap: () => _renameDeviceDialog(d),
                ),
                if (!isMe)
                  actionPill(
                    icon: Icons.delete_outline_rounded,
                    label: 'Hapus',
                    color: Midnight.rose,
                    onTap: () {
                      _firebase.removeDevice(d.deviceId);
                      AppToast.info(
                        context,
                        'Device "${d.displayName}" dihapus',
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showConnectedDevicesSheet() {
    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 940,
      barrierLabel: 'Perangkat Terhubung',
      builder: (ctx, isTablet) {
        Widget buildSheetBody(ScrollController? scrollController) {
          return StreamBuilder<List<DeviceModel>>(
            stream: _firebase.watchDevices(),
            initialData: _devices,
            builder: (_, snap) {
              final list = snap.data ?? _devices;
              final activeCount =
                  list.where((d) => d.isEffectivelyScreenOn(now: _now)).length;
              return Column(
                children: [
                  AdaptiveModalDragHandle(isTablet: isTablet),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isTablet ? 24 : 20,
                      isTablet ? 20 : 16,
                      isTablet ? 18 : 16,
                      12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Midnight.green.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Midnight.green.withOpacity(0.32),
                            ),
                          ),
                          child: const Icon(
                            Icons.devices_rounded,
                            color: Midnight.mint,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Perangkat Terhubung',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '${list.length} perangkat terdaftar • $activeCount layar aktif',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Midnight.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: list.isEmpty
                        ? const Center(
                            child: Text(
                              'Belum ada perangkat terhubung',
                              style: TextStyle(color: Midnight.muted),
                            ),
                          )
                        : !isTablet
                            ? ListView.builder(
                                controller: scrollController,
                                padding:
                                    const EdgeInsets.fromLTRB(16, 14, 16, 28),
                                itemCount: list.length,
                                itemBuilder: (_, i) => SceneEntrance(
                                  delay: Duration(
                                    milliseconds: (i * 45).clamp(0, 220),
                                  ),
                                  offsetY: 12,
                                  child: _buildDeviceCard(list[i]),
                                ),
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 18, 24, 24),
                                itemCount: (list.length / 2).ceil(),
                                itemBuilder: (_, rowIdx) {
                                  final leftIdx = rowIdx * 2;
                                  final rightIdx = leftIdx + 1;
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: SceneEntrance(
                                          delay: Duration(
                                            milliseconds:
                                                (leftIdx * 40).clamp(0, 200),
                                          ),
                                          offsetY: 12,
                                          child: _buildDeviceCard(list[leftIdx]),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: rightIdx < list.length
                                            ? SceneEntrance(
                                                delay: Duration(
                                                  milliseconds: (rightIdx * 40)
                                                      .clamp(0, 200),
                                                ),
                                                offsetY: 12,
                                                child: _buildDeviceCard(
                                                  list[rightIdx],
                                                ),
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    ],
                                  );
                                },
                              ),
                  ),
                ],
              );
            },
          );
        }

        if (isTablet) {
          final h = math.min(MediaQuery.sizeOf(ctx).height * 0.80, 680.0);
          return AdaptiveModalSurface(
            isTablet: true,
            accentColor: Midnight.green,
            height: h,
            child: buildSheetBody(null),
          );
        }

        return DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          expand: false,
          builder: (_, scrollController) {
            return AdaptiveModalSurface(
              isTablet: false,
              accentColor: Midnight.green,
              child: buildSheetBody(scrollController),
            );
          },
        );
      },
    );
  }

  void _showPermissionsSheet() {
    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 780,
      barrierLabel: 'Izin & Keandalan Alarm',
      builder: (ctx, isTablet) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final allReady = _permissions?.allReady ?? false;
            final accent = allReady ? Midnight.green : Midnight.amber;

            final checklistCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Midnight.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Midnight.outline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PermissionRow(
                    label: 'Izin Notifikasi (Android 13+)',
                    granted: _permissions?.notificationsEnabled ?? false,
                  ),
                  const Divider(height: 18),
                  _PermissionRow(
                    label: 'Izin Alarm Tepat Waktu (Exact Alarm)',
                    granted: _permissions?.exactAlarmsAllowed ?? true,
                  ),
                  if (isTablet) ...[
                    const Divider(height: 20),
                    Row(
                      children: [
                        Icon(
                          allReady
                              ? Icons.check_circle_rounded
                              : Icons.info_rounded,
                          size: 16,
                          color: allReady ? Midnight.mint : Midnight.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            allReady
                                ? 'Semua izin utama siap menjaga alarm tepat waktu.'
                                : 'Aktifkan izin & nonaktifkan pembatasan baterai agar alarm tetap berbunyi saat layar terkunci.',
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: Midnight.secondaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );

            final checkButton = SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  final res = await _localAlarms.requestPermissions();
                  if (mounted) setState(() => _permissions = res);
                  setSheetState(() {});
                  if (!mounted) return;
                  AppToast.success(
                    context,
                    res.allReady
                        ? 'Semua izin alarm aktif!'
                        : 'Izinkan notifikasi & exact alarm di pengaturan.',
                  );
                },
                icon: const Icon(Icons.verified_user_outlined, size: 18),
                label: const Text('Cek & Aktifkan Izin Alarm'),
              ),
            );

            return AdaptiveModalSurface(
              isTablet: isTablet,
              accentColor: accent,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AdaptiveModalDragHandle(isTablet: isTablet),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        isTablet ? 24 : 20,
                        isTablet ? 20 : 16,
                        isTablet ? 18 : 14,
                        14,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: accent.withOpacity(0.16),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              Icons.verified_user_rounded,
                              color: allReady ? Midnight.mint : Midnight.amber,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Izin & Keandalan Alarm',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'Pastikan izin aktif agar alarm berbunyi tepat waktu',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Midnight.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        isTablet ? 24 : 20,
                        isTablet ? 20 : 16,
                        isTablet ? 24 : 20,
                        isTablet ? 24 : 28,
                      ),
                      child: isTablet
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 6,
                                  child: checklistCard,
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 5,
                                  child: Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: Midnight.surface,
                                      borderRadius: BorderRadius.circular(18),
                                      border:
                                          Border.all(color: Midnight.outline),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        checkButton,
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          onPressed: _localAlarms
                                              .openBatteryOptimizationSettings,
                                          icon: const Icon(
                                            Icons.battery_charging_full_rounded,
                                            size: 17,
                                          ),
                                          label: const Text(
                                            'Bebas Hemat Baterai',
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          onPressed:
                                              _localAlarms.openMiuiAutostart,
                                          icon: const Icon(
                                            Icons.rocket_launch_outlined,
                                            size: 17,
                                          ),
                                          label: const Text(
                                            'Autostart Xiaomi / Tablet',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : SafeArea(
                              top: false,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  checklistCard,
                                  const SizedBox(height: 14),
                                  checkButton,
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: _localAlarms
                                              .openBatteryOptimizationSettings,
                                          icon: const Icon(
                                            Icons.battery_charging_full_rounded,
                                            size: 17,
                                          ),
                                          label: const Text('Hemat Baterai'),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed:
                                              _localAlarms.openMiuiAutostart,
                                          icon: const Icon(
                                            Icons.rocket_launch_outlined,
                                            size: 17,
                                          ),
                                          label: const Text('Autostart'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showBackupSheet() {
    showAdaptiveModalSheet<void>(
      context: context,
      tabletMaxWidth: 760,
      barrierLabel: 'Sinkronisasi Otomatis',
      builder: (ctx, isTablet) {
        final lastText = _lastBackupAt != null
            ? '${_lastBackupAt!.hour.toString().padLeft(2, '0')}:${_lastBackupAt!.minute.toString().padLeft(2, '0')}'
            : 'Real-time';
        return AdaptiveModalSurface(
          isTablet: isTablet,
          accentColor: Midnight.blue,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AdaptiveModalDragHandle(isTablet: isTablet),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    isTablet ? 24 : 20,
                    isTablet ? 20 : 16,
                    isTablet ? 18 : 14,
                    14,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Midnight.blue.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.cloud_done_rounded,
                          color: Midnight.blue,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sinkronisasi Otomatis',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Cloud & cache offline selalu diperbarui otomatis',
                              style: TextStyle(
                                fontSize: 12,
                                color: Midnight.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isTablet) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Midnight.green.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: Midnight.green.withOpacity(0.34),
                            ),
                          ),
                          child: const Text(
                            'Otomatis',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Midnight.mint,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    isTablet ? 24 : 20,
                    isTablet ? 20 : 16,
                    isTablet ? 24 : 20,
                    isTablet ? 24 : 28,
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _SettingsMetricBox(
                                icon: Icons.alarm_rounded,
                                color: Midnight.accent,
                                label: 'Alarm Tersinkron',
                                value: '${_latestAlarms.length}',
                              ),
                            ),
                            SizedBox(width: isTablet ? 14 : 10),
                            Expanded(
                              child: _SettingsMetricBox(
                                icon: Icons.music_note_rounded,
                                color: Midnight.pink,
                                label: 'Audio Offline',
                                value: '$_backedUpAudioCount file',
                              ),
                            ),
                            SizedBox(width: isTablet ? 14 : 10),
                            Expanded(
                              child: _SettingsMetricBox(
                                icon: Icons.schedule_rounded,
                                color: Midnight.blue,
                                label: 'Sinkron Terakhir',
                                value: lastText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: EdgeInsets.all(isTablet ? 16 : 14),
                          decoration: BoxDecoration(
                            color: Midnight.green.withOpacity(0.10),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Midnight.green.withOpacity(0.30),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 20,
                                color: Midnight.mint,
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Setiap perubahan alarm dan nada dering otomatis tersimpan ke Cloud serta cache offline perangkat ini tanpa perlu backup manual.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.42,
                                    color: Midnight.secondaryText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmSignOut() async {
    final confirm = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Keluar dari Akun',
      barrierColor: Colors.black.withOpacity(0.68),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (ctx, _, __) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(ctx).width >= 680 ? 460 : 420,
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(Midnight.surface, Midnight.rose, 0.10)!,
                      Midnight.surface,
                      Midnight.background,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Midnight.rose.withOpacity(0.35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Midnight.rose.withOpacity(0.16),
                      blurRadius: 30,
                      offset: const Offset(0, 12),
                    ),
                    BoxShadow(
                      color: Colors.black.withOpacity(0.55),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Midnight.rose.withOpacity(0.18),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Midnight.rose.withOpacity(0.38),
                            ),
                          ),
                          child: const Icon(
                            Icons.logout_rounded,
                            color: Midnight.rose,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Keluar dari Akun?',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Midnight.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Sinkronisasi alarm cloud di perangkat ini akan berhenti sementara sampai Anda masuk kembali.',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: Midnight.secondaryText,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            style: OutlinedButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 13),
                            ),
                            child: const Text('Batal'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Midnight.red,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 13),
                            ),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Keluar'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    if (confirm == true) {
      await _firebase.signOut();
    }
  }

  Widget _buildSettingsTab() {
    final userEmail = _firebase.currentUser?.email ?? '-';
    final rawName = userEmail.contains('@')
        ? userEmail.split('@').first
        : userEmail;
    final displayName = rawName.isEmpty
        ? 'Pengguna Genta'
        : '${rawName[0].toUpperCase()}${rawName.substring(1)}';
    final avatarInitial =
        displayName.isNotEmpty ? displayName[0].toUpperCase() : 'G';

    final activeDeviceCount =
        _devices.where((d) => d.isEffectivelyScreenOn(now: _now)).length;
    final permsReady = _permissions?.allReady ?? true;
    final lastBackupShort = _lastBackupAt != null
        ? '${_lastBackupAt!.hour.toString().padLeft(2, '0')}:${_lastBackupAt!.minute.toString().padLeft(2, '0')}'
        : 'Auto';

    final profileStatsBar = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.24),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _HeroMiniStat(
              icon: Icons.devices_rounded,
              color: Midnight.mint,
              value: '${_devices.length}',
              label: '$activeDeviceCount aktif',
              onTap: _showConnectedDevicesSheet,
            ),
          ),
          Container(width: 1, height: 28, color: Colors.white10),
          Expanded(
            child: _HeroMiniStat(
              icon: Icons.cloud_done_rounded,
              color: Midnight.blue,
              value: '${_latestAlarms.length}',
              label: 'Tersinkron',
              onTap: _showBackupSheet,
            ),
          ),
          if (!kIsWeb) ...[
            Container(width: 1, height: 28, color: Colors.white10),
            Expanded(
              child: _HeroMiniStat(
                icon: Icons.verified_user_rounded,
                color: permsReady ? Midnight.green : Midnight.amber,
                value: permsReady ? 'Siap' : 'Cek',
                label: 'Izin sistem',
                onTap: _showPermissionsSheet,
              ),
            ),
          ],
        ],
      ),
    );

    final profileIdentityRow = Row(
      children: [
        BreathingFloat(
          floatDistance: 2.2,
          scaleDelta: 0.02,
          child: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Midnight.green, Midnight.blue],
              ),
              boxShadow: [
                BoxShadow(
                  color: Midnight.green.withOpacity(0.38),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Center(
              child: Text(
                avatarInitial,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: Midnight.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: Midnight.green.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: Midnight.green.withOpacity(0.38),
                      ),
                    ),
                    child: const Text(
                      kIsWeb ? 'Web Panel' : 'Cloud Sync',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Midnight.mint,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                userEmail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Midnight.secondaryText,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final heroDecoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Midnight.green.withOpacity(0.16),
          Midnight.accent.withOpacity(0.12),
          Midnight.surface,
        ],
      ),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: Midnight.green.withOpacity(0.28),
        width: 1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withOpacity(0.28),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
    );

    final profileHero = Container(
      decoration: heroDecoration,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          profileIdentityRow,
          const SizedBox(height: 16),
          profileStatsBar,
        ],
      ),
    );

    final profileHeroWide = Container(
      decoration: heroDecoration,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: Row(
        children: [
          Expanded(flex: 6, child: profileIdentityRow),
          const SizedBox(width: 20),
          Expanded(flex: 5, child: profileStatsBar),
        ],
      ),
    );

    final devicesAndSyncSection = _SettingsGroupCard(
      children: [
        _SettingsMenuTile(
          icon: Icons.devices_rounded,
          accentColor: Midnight.green,
          title: 'Perangkat Terhubung',
          subtitle:
              '${_devices.length} perangkat • $activeDeviceCount layar aktif',
          badgeText: '${_devices.length}',
          badgeColor: Midnight.mint,
          onTap: _showConnectedDevicesSheet,
        ),
        if (_devices.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _devices.map((d) {
                  final active = d.isEffectivelyScreenOn(now: _now);
                  final offline = d.isOffline(now: _now);
                  final dot = active
                      ? Midnight.green
                      : (offline ? Midnight.muted : Midnight.amber);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: BouncyTap(
                      onTap: _showConnectedDevicesSheet,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Midnight.raised.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: active
                                ? Midnight.green.withOpacity(0.38)
                                : Colors.white10,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6.5,
                              height: 6.5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: dot,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              d.displayName,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Midnight.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        if (!kIsWeb) ...[
          const Divider(height: 1, indent: 64),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                const _SettingsIconBadge(
                  icon: Icons.sync_rounded,
                  color: Midnight.blue,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sinkron Background 24 Jam',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Terima alarm real-time walau aplikasi diminimalkan',
                        style: TextStyle(
                          fontSize: 12,
                          color: Midnight.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _foregroundSyncEnabled,
                  onChanged: (val) async {
                    setState(() => _foregroundSyncEnabled = val);
                    await _localAlarms.setForegroundSyncEnabled(val);
                    if (!mounted) return;
                    AppToast.info(
                      context,
                      val
                          ? 'Sinkronisasi Real-Time 24 Jam aktif'
                          : 'Sinkronisasi Foreground dimatikan',
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );

    final systemSection = _SettingsGroupCard(
      children: [
        _SettingsMenuTile(
          icon: Icons.verified_user_rounded,
          accentColor: permsReady ? Midnight.green : Midnight.amber,
          title: 'Izin Alarm & Notifikasi',
          subtitle: permsReady
              ? 'Notifikasi & Exact Alarm aktif'
              : 'Perlu izin agar alarm tepat waktu',
          badgeText: permsReady ? 'Aktif' : 'Perlu Cek',
          badgeColor: permsReady ? Midnight.mint : Midnight.amber,
          onTap: _showPermissionsSheet,
        ),
        const Divider(height: 1, indent: 64),
        _SettingsMenuTile(
          icon: Icons.battery_charging_full_rounded,
          accentColor: Midnight.amber,
          title: 'Bebas Hemat Baterai',
          subtitle: 'Cegah sistem memutus layanan alarm di background',
          onTap: _localAlarms.openBatteryOptimizationSettings,
        ),
        const Divider(height: 1, indent: 64),
        _SettingsMenuTile(
          icon: Icons.rocket_launch_rounded,
          accentColor: Midnight.pink,
          title: 'Autostart Xiaomi / Tablet',
          subtitle: 'Buka pengaturan mulai otomatis untuk MIUI / HyperOS',
          onTap: _localAlarms.openMiuiAutostart,
        ),
      ],
    );

    final dataSection = _SettingsGroupCard(
      children: [
        _SettingsMenuTile(
          icon: Icons.cloud_done_rounded,
          accentColor: Midnight.blue,
          title: 'Sinkronisasi Otomatis',
          subtitle:
              '${_latestAlarms.length} alarm • $_backedUpAudioCount audio • $lastBackupShort',
          badgeText: 'Otomatis',
          badgeColor: Midnight.mint,
          onTap: _showBackupSheet,
        ),
      ],
    );

    final aboutSection = _SettingsGroupCard(
      children: [
        _SettingsMenuTile(
          icon: Icons.auto_stories_rounded,
          accentColor: Midnight.accent,
          title: 'Panduan Awal (Onboarding)',
          subtitle: 'Pelajari ulang fitur sinkronisasi & analisis tidur',
          onTap: () => Navigator.push(
            context,
            SmoothPageRoute(
              builder: (ctx) => OnboardingScreen(
                onFinished: () => Navigator.pop(ctx),
              ),
            ),
          ),
        ),
        const Divider(height: 1, indent: 64),
        if (!kIsWeb) ...[
          ValueListenableBuilder<ShorebirdUpdateState>(
            valueListenable: ShorebirdUpdateService.instance.state,
            builder: (context, ota, _) {
              final patchTag = ota.currentPatchNumber != null
                  ? 'Patch #${ota.currentPatchNumber}'
                  : 'Rilis Dasar';
              final String subtitle;
              final String badgeText;
              final Color badgeColor;
              switch (ota.phase) {
                case ShorebirdUpdatePhase.checking:
                  subtitle = 'Memeriksa pembaruan patch Shorebird...';
                  badgeText = 'Cek...';
                  badgeColor = Midnight.blue;
                case ShorebirdUpdatePhase.downloading:
                  subtitle = 'Mengunduh patch OTA di latar belakang...';
                  badgeText = 'Unduh';
                  badgeColor = Midnight.accent;
                case ShorebirdUpdatePhase.restartRequired:
                  subtitle =
                      'Patch #${ota.nextPatchNumber ?? ""} siap! Ketuk untuk muat ulang.';
                  badgeText = 'Restart';
                  badgeColor = Midnight.mint;
                case ShorebirdUpdatePhase.upToDate:
                  if (ota.hasBaseReleaseUpdate) {
                    subtitle =
                        'Versi baru v${ota.latestRemoteVersion} tersedia • Ketuk untuk detail';
                    badgeText = 'Baru';
                    badgeColor = Midnight.amber;
                  } else {
                    subtitle = '$patchTag • Sudah versi terbaru';
                    badgeText = 'Terbaru';
                    badgeColor = Midnight.mint;
                  }
                case ShorebirdUpdatePhase.error:
                  subtitle = ota.errorMessage ?? 'Ketuk untuk coba cek ulang';
                  badgeText = 'Ulangi';
                  badgeColor = Midnight.amber;
                case ShorebirdUpdatePhase.unavailable:
                  if (ota.hasBaseReleaseUpdate) {
                    subtitle =
                        'Versi baru v${ota.latestRemoteVersion} tersedia • Ketuk untuk detail';
                    badgeText = 'Baru';
                    badgeColor = Midnight.amber;
                  } else {
                    subtitle =
                        'Aktif otomatis pada rilis Android resmi (${AppVersion.display})';
                    badgeText = 'Standby';
                    badgeColor = Midnight.muted;
                  }
                case ShorebirdUpdatePhase.idle:
                  if (ota.hasBaseReleaseUpdate) {
                    subtitle =
                        'Versi baru v${ota.latestRemoteVersion} tersedia • Ketuk untuk cek';
                    badgeText = 'Baru';
                    badgeColor = Midnight.amber;
                  } else {
                    subtitle = '$patchTag • Ketuk untuk cek pembaruan OTA';
                    badgeText = 'Cek OTA';
                    badgeColor = Midnight.blue;
                  }
              }
              return _SettingsMenuTile(
                icon: Icons.system_update_rounded,
                accentColor: badgeColor,
                title: 'Pembaruan Aplikasi (OTA)',
                subtitle: subtitle,
                badgeText: badgeText,
                badgeColor: badgeColor,
                onTap: () => _handleShorebirdTileTap(ota),
              );
            },
          ),
          const Divider(height: 1, indent: 64),
        ],
        _SettingsMenuTile(
          icon: Icons.new_releases_rounded,
          accentColor: Midnight.lavender,
          title: 'Versi & Riwayat Perubahan',
          subtitle: 'Genta Alarm ${AppVersion.display}',
          badgeText: AppVersion.display,
          badgeColor: Midnight.lavender,
          onTap: _showVersionHistorySheet,
        ),
        const Divider(height: 1, indent: 64),
        _SettingsMenuTile(
          icon: Icons.logout_rounded,
          accentColor: Midnight.rose,
          title: 'Keluar Akun',
          titleColor: Midnight.rose,
          subtitle: 'Putuskan sinkronisasi akun dari perangkat ini',
          showChevron: false,
          onTap: _confirmSignOut,
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;
        if (!isWide) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 124),
            children: [
              SceneEntrance(child: profileHero),
              const SizedBox(height: 20),
              const SceneEntrance(
                delay: Duration(milliseconds: 50),
                child: _SettingsSectionLabel(
                  label: 'PERANGKAT & SINKRONISASI',
                ),
              ),
              SceneEntrance(
                delay: const Duration(milliseconds: 70),
                child: devicesAndSyncSection,
              ),
              if (!kIsWeb) ...[
                const SizedBox(height: 18),
                const SceneEntrance(
                  delay: Duration(milliseconds: 110),
                  child: _SettingsSectionLabel(
                    label: 'SISTEM & KEANDALAN',
                  ),
                ),
                SceneEntrance(
                  delay: const Duration(milliseconds: 130),
                  child: systemSection,
                ),
              ],
              const SizedBox(height: 18),
              const SceneEntrance(
                delay: Duration(milliseconds: 170),
                child: _SettingsSectionLabel(label: 'SINKRONISASI & CACHE'),
              ),
              SceneEntrance(
                delay: const Duration(milliseconds: 190),
                child: dataSection,
              ),
              const SizedBox(height: 18),
              const SceneEntrance(
                delay: Duration(milliseconds: 220),
                child: _SettingsSectionLabel(label: 'TENTANG & AKUN'),
              ),
              SceneEntrance(
                delay: const Duration(milliseconds: 240),
                child: aboutSection,
              ),
            ],
          );
        }

        final twoColDevices = constraints.maxWidth >= 1120;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SceneEntrance(child: profileHeroWide),
                  const SizedBox(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!kIsWeb) ...[
                              const _SettingsSectionLabel(
                                  label: 'SISTEM & KEANDALAN'),
                              systemSection,
                              const SizedBox(height: 18),
                            ],
                            const _SettingsSectionLabel(
                                label: 'SINKRONISASI & CACHE'),
                            dataSection,
                            const SizedBox(height: 18),
                            const _SettingsSectionLabel(
                                label: 'TENTANG & AKUN'),
                            aboutSection,
                          ],
                        ),
                      ),
                      const SizedBox(width: 22),
                      Expanded(
                        flex: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const _SettingsSectionLabel(
                              label: 'PERANGKAT & SINKRONISASI',
                            ),
                            devicesAndSyncSection,
                            const SizedBox(height: 18),
                            _SettingsSectionLabel(
                              label:
                                  'DAFTAR PERANGKAT (${_devices.length} TERHUBUNG)',
                            ),
                            if (_devices.isEmpty)
                              Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                  color: Midnight.surface,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: Midnight.outline.withOpacity(0.75),
                                  ),
                                ),
                                child: const Text(
                                  'Belum ada perangkat terhubung.',
                                  style: TextStyle(color: Midnight.muted),
                                ),
                              )
                            else if (twoColDevices)
                              _ResponsiveGrid(
                                columns: 2,
                                spacing: 12,
                                children: List.generate(
                                  _devices.length,
                                  (i) => SceneEntrance(
                                    delay: Duration(
                                        milliseconds: (i * 45).clamp(0, 220)),
                                    child: _buildDeviceCard(_devices[i]),
                                  ),
                                ),
                              )
                            else
                              ...List.generate(
                                _devices.length,
                                (i) => SceneEntrance(
                                  delay: Duration(
                                      milliseconds: (i * 45).clamp(0, 220)),
                                  child: _buildDeviceCard(_devices[i]),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Multi-column responsive wrap layout that gives each card equal width without fixed height overflow.
class _ResponsiveGrid extends StatelessWidget {
  final int columns;
  final double spacing;
  final List<Widget> children;

  const _ResponsiveGrid({
    required this.columns,
    required this.spacing,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalSpacing = spacing * (columns - 1);
        final itemWidth = (constraints.maxWidth - totalSpacing) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: children
              .map((c) => SizedBox(width: itemWidth, child: c))
              .toList(),
        );
      },
    );
  }
}

class _PillBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const _PillBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Midnight.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  final String label;
  final bool granted;

  const _PermissionRow({required this.label, required this.granted});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 18,
            color: granted ? Midnight.mint : Midnight.amber,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}

/// Circular frosted glass action button for the top navbar.
class _GlassNavAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  const _GlassNavAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tint = color ?? Midnight.ink;
    return Tooltip(
      message: tooltip,
      child: BouncyTap(
        onTap: onTap,
        pressedScale: 0.90,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color != null
                ? color!.withOpacity(0.14)
                : Midnight.surface.withOpacity(0.88),
            shape: BoxShape.circle,
            border: Border.all(
              color: color != null
                  ? color!.withOpacity(0.45)
                  : Midnight.outline.withOpacity(0.70),
              width: 1,
            ),
          ),
          child: Icon(icon, size: 19, color: tint),
        ),
      ),
    );
  }
}

/// Wide-screen glassmorphic pill button with icon and label for the top navbar.
class _GlassNavPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final Color? accentColor;

  const _GlassNavPill({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final tint = accentColor ?? Midnight.lavender;
    return Tooltip(
      message: tooltip,
      child: BouncyTap(
        onTap: onTap,
        pressedScale: 0.94,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: accentColor != null
                ? accentColor!.withOpacity(0.13)
                : Midnight.surface.withOpacity(0.9),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: accentColor != null
                  ? accentColor!.withOpacity(0.38)
                  : Midnight.outline.withOpacity(0.72),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: tint),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: accentColor != null ? tint : Midnight.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating glassmorphic side dock for tablet & desktop layouts.
class _TabletSideRail extends StatelessWidget {
  final int selectedIndex;
  final bool extended;
  final DateTime now;
  final int deviceCount;
  final int activeDeviceCount;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onCreateAlarm;
  final List<CurvedNavDestination> destinations;

  const _TabletSideRail({
    required this.selectedIndex,
    required this.extended,
    required this.now,
    required this.deviceCount,
    required this.activeDeviceCount,
    required this.onDestinationSelected,
    required this.onCreateAlarm,
    required this.destinations,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = destinations[selectedIndex].accentColor;
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');

    return SafeArea(
      top: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          width: extended ? 222 : 80,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(Midnight.surface, activeColor, 0.08)!,
                Midnight.surface.withOpacity(0.95),
                Midnight.background.withOpacity(0.95),
              ],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: activeColor.withOpacity(0.24),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: activeColor.withOpacity(0.10),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Colors.black.withOpacity(0.38),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 12 : 10,
              vertical: 14,
            ),
            child: Column(
              children: [
                // Quick Create CTA at top of dock
                BouncyTap(
                  onTap: onCreateAlarm,
                  pressedScale: 0.94,
                  child: Container(
                    height: 46,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Midnight.accent, Midnight.action],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Midnight.accent.withOpacity(0.36),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: extended
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_rounded,
                                  color: Colors.white, size: 20),
                              SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Alarm Baru',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : const Tooltip(
                            message: 'Alarm Baru',
                            child: Icon(Icons.add_rounded,
                                color: Colors.white, size: 24),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Divider(
                  height: 1,
                  color: Colors.white.withOpacity(0.07),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: ListView.separated(
                    itemCount: destinations.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final dest = destinations[idx];
                      final selected = idx == selectedIndex;
                      final color = dest.accentColor;

                      return Tooltip(
                        message: extended ? '' : dest.label,
                        child: BouncyTap(
                          pressedScale: 0.95,
                          onTap: () => onDestinationSelected(idx),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 260),
                            curve: Curves.easeOutCubic,
                            height: 50,
                            padding: EdgeInsets.symmetric(
                              horizontal: extended ? 12 : 0,
                            ),
                            decoration: BoxDecoration(
                              gradient: selected
                                  ? LinearGradient(
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight,
                                      colors: [
                                        color.withOpacity(0.24),
                                        color.withOpacity(0.10),
                                      ],
                                    )
                                  : null,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: selected
                                    ? color.withOpacity(0.45)
                                    : Colors.transparent,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: extended
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                AnimatedScale(
                                  scale: selected ? 1.08 : 1.0,
                                  duration: const Duration(milliseconds: 240),
                                  child: Icon(
                                    selected ? dest.selectedIcon : dest.icon,
                                    size: 22,
                                    color: selected
                                        ? Colors.white
                                        : Midnight.muted,
                                  ),
                                ),
                                if (extended) ...[
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      dest.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: selected
                                            ? Colors.white
                                            : Midnight.secondaryText,
                                      ),
                                    ),
                                  ),
                                  if (selected)
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: color,
                                        boxShadow: [
                                          BoxShadow(
                                            color: color.withOpacity(0.8),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                // Bottom live status / version card
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.symmetric(
                    horizontal: extended ? 12 : 6,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.25),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.06)),
                  ),
                  child: extended
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '$hh:$mm',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: Midnight.digits,
                                    color: Midnight.ink,
                                  ),
                                ),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: activeColor.withOpacity(0.16),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    AppVersion.display,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Color.lerp(
                                          activeColor, Colors.white, 0.35),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: activeDeviceCount > 0
                                        ? Midnight.green
                                        : Midnight.muted,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '$deviceCount device • $activeDeviceCount aktif',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Midnight.secondaryText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        )
                      : Column(
                          children: [
                            Text(
                              '$hh:$mm',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                fontFeatures: Midnight.digits,
                                color: Midnight.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$deviceCount dev',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Midnight.mint,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Balanced right-hand cockpit summary card shown alongside the Hero Clock on
/// tablet screens when no paired sleep card is active.
class _TabletAlarmOverviewCard extends StatelessWidget {
  final int activeCount;
  final int totalCount;
  final int umumCount;
  final int thisDeviceCount;
  final int deviceCount;
  final int activeDeviceCount;
  final bool isHolidayActive;
  final Color accent;
  final VoidCallback onCreateAlarm;
  final VoidCallback onOpenDevices;
  final VoidCallback onOpenCalculator;

  const _TabletAlarmOverviewCard({
    required this.activeCount,
    required this.totalCount,
    required this.umumCount,
    required this.thisDeviceCount,
    required this.deviceCount,
    required this.activeDeviceCount,
    required this.isHolidayActive,
    required this.accent,
    required this.onCreateAlarm,
    required this.onOpenDevices,
    required this.onOpenCalculator,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Midnight.raised.withOpacity(0.95),
            Midnight.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Midnight.outline.withOpacity(0.85),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.dashboard_customize_rounded,
                  size: 18,
                  color: Color.lerp(accent, Colors.white, 0.3),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Ringkasan Sinkronisasi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Midnight.ink,
                  ),
                ),
              ),
              if (isHolidayActive)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Midnight.amber.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: Midnight.amber.withOpacity(0.35)),
                  ),
                  child: const Text(
                    'Mode Libur',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Midnight.amber,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _OverviewMetricTile(
                  value: '$activeCount/$totalCount',
                  label: 'Alarm Aktif',
                  color: Midnight.accent,
                  icon: Icons.alarm_on_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _OverviewMetricTile(
                  value: '$umumCount',
                  label: 'Sinkron Umum',
                  color: Midnight.blue,
                  icon: Icons.public_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: BouncyTap(
                  onTap: onOpenDevices,
                  pressedScale: 0.96,
                  child: _OverviewMetricTile(
                    value: '$activeDeviceCount/$deviceCount',
                    label: 'Layar Aktif',
                    color: activeDeviceCount > 0
                        ? Midnight.green
                        : Midnight.muted,
                    icon: Icons.devices_rounded,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onCreateAlarm,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Alarm Baru'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: onOpenCalculator,
                icon: const Icon(Icons.bedtime_outlined, size: 17),
                label: const Text('Siklus Tidur'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OverviewMetricTile extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final IconData icon;

  const _OverviewMetricTile({
    required this.value,
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.24),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const Spacer(),
              Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  fontFeatures: Midnight.digits,
                  color: Color.lerp(color, Colors.white, 0.35),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Midnight.secondaryText,
            ),
          ),
        ],
      ),
    );
  }
}

/// Item metadata for [FloatingCurvedNavBar].
class CurvedNavDestination {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Color accentColor;

  const CurvedNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.accentColor = Midnight.accent,
  });
}

/// Modern glassmorphic floating bottom navigation dock with an animated
/// cubic-bezier curve cradle, dynamic per-tab glow, and levitating orb.
class FloatingCurvedNavBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<CurvedNavDestination> destinations;

  const FloatingCurvedNavBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  @override
  Widget build(BuildContext context) {
    final count = destinations.length;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        (bottomInset > 0 ? bottomInset : 12) + 6,
      ),
      child: SizedBox(
        height: 88,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: selectedIndex.toDouble()),
          duration: const Duration(milliseconds: 460),
          curve: Curves.easeOutBack,
          builder: (context, animatedIndex, _) {
            final lowIdx = animatedIndex.floor().clamp(0, count - 1);
            final highIdx = animatedIndex.ceil().clamp(0, count - 1);
            final frac = (animatedIndex - lowIdx).clamp(0.0, 1.0);
            final activeAccent = Color.lerp(
                  destinations[lowIdx].accentColor,
                  destinations[highIdx].accentColor,
                  frac,
                ) ??
                Midnight.accent;

            // Gentle levitation arc when traveling between tabs
            final travelLift = (4.0 * frac * (1.0 - frac)) * 6.0;

            return LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                final slotWidth = maxWidth / count;
                final activeCenterX = (animatedIndex + 0.5) * slotWidth;
                const barTop = 20.0;
                const barHeight = 68.0;
                const orbSize = 54.0;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 1. Frosted glass curved pill dock with luminous bezier cradle
                    Positioned(
                      left: 0,
                      right: 0,
                      top: barTop,
                      height: barHeight,
                      child: Stack(
                        children: [
                          // Drop shadow layer
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CurvedDockShadowPainter(
                                notchCenterX: activeCenterX,
                                glowColor: activeAccent,
                              ),
                            ),
                          ),
                          // Frosted glass blur clipped precisely to the curved path
                          Positioned.fill(
                            child: ClipPath(
                              clipper: _CurvedDockClipper(
                                notchCenterX: activeCenterX,
                              ),
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 16,
                                  sigmaY: 16,
                                ),
                                child: CustomPaint(
                                  painter: _CurvedPillPainter(
                                    notchCenterX: activeCenterX,
                                    fillColor:
                                        Midnight.surface.withOpacity(0.84),
                                    topGlowColor: activeAccent,
                                    borderColor:
                                        Colors.white.withOpacity(0.14),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 2. Levitating active orb with radiant aura & spring icon transition
                    Positioned(
                      left: activeCenterX - (orbSize / 2),
                      top: 2 - travelLift,
                      width: orbSize,
                      height: orbSize,
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color.lerp(activeAccent, Colors.white, 0.16)!,
                                activeAccent,
                                Color.lerp(activeAccent, Midnight.action, 0.45)!,
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: activeAccent.withOpacity(0.55),
                                blurRadius: 20,
                                spreadRadius: 1,
                                offset: const Offset(0, 7),
                              ),
                              BoxShadow(
                                color: Colors.black.withOpacity(0.35),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                            border: Border.all(
                              color: Colors.white.withOpacity(0.45),
                              width: 1.5,
                            ),
                          ),
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 240),
                              transitionBuilder: (child, anim) =>
                                  ScaleTransition(
                                scale: CurvedAnimation(
                                  parent: anim,
                                  curve: Curves.easeOutBack,
                                ),
                                child: FadeTransition(
                                  opacity: anim,
                                  child: child,
                                ),
                              ),
                              child: Icon(
                                destinations[selectedIndex].selectedIcon,
                                key: ValueKey<int>(selectedIndex),
                                color: Colors.white,
                                size: 25,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 3. Interactive tab destinations
                    Positioned(
                      left: 0,
                      right: 0,
                      top: barTop,
                      height: barHeight,
                      child: Row(
                        children: List.generate(count, (index) {
                          final item = destinations[index];
                          final isSelected = index == selectedIndex;
                          final distance =
                              (animatedIndex - index).abs().clamp(0.0, 1.0);

                          return Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onDestinationSelected(index),
                              child: Semantics(
                                selected: isSelected,
                                button: true,
                                label: item.label,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      height: 26,
                                      child: Opacity(
                                        opacity:
                                            Curves.easeIn.transform(distance),
                                        child: Transform.translate(
                                          offset: Offset(
                                            0,
                                            -12 * (1 - distance),
                                          ),
                                          child: Transform.scale(
                                            scale: 0.78 + 0.22 * distance,
                                            child: Icon(
                                              item.icon,
                                              size: 22,
                                              color: Midnight.secondaryText,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    AnimatedDefaultTextStyle(
                                      duration:
                                          const Duration(milliseconds: 240),
                                      curve: Curves.easeOutCubic,
                                      style: TextStyle(
                                        fontSize: isSelected ? 11.5 : 10.8,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: isSelected
                                            ? Midnight.ink
                                            : Midnight.muted,
                                        letterSpacing: isSelected ? -0.1 : 0,
                                      ),
                                      child: Text(
                                        item.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 300),
                                      curve: Curves.easeOutCubic,
                                      width: isSelected ? 18 : 0,
                                      height: 3,
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? item.accentColor
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(2),
                                        boxShadow: isSelected
                                            ? [
                                                BoxShadow(
                                                  color: item.accentColor
                                                      .withOpacity(0.75),
                                                  blurRadius: 8,
                                                ),
                                              ]
                                            : const [],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

Path _buildCurvedDockPath(Size size, double notchCenterX) {
  const cornerRadius = 28.0;
  const notchHalfWidth = 44.0;
  const notchDepth = 23.0;

  final cx = notchCenterX.clamp(
    cornerRadius + notchHalfWidth - 6,
    size.width - cornerRadius - notchHalfWidth + 6,
  );

  final s1 = cx - notchHalfWidth;
  final s2 = cx + notchHalfWidth;

  return Path()
    ..moveTo(cornerRadius, 0)
    ..lineTo(s1, 0)
    ..cubicTo(
      s1 + notchHalfWidth * 0.40,
      0,
      cx - notchHalfWidth * 0.48,
      notchDepth,
      cx,
      notchDepth,
    )
    ..cubicTo(
      cx + notchHalfWidth * 0.48,
      notchDepth,
      s2 - notchHalfWidth * 0.40,
      0,
      s2,
      0,
    )
    ..lineTo(size.width - cornerRadius, 0)
    ..arcToPoint(
      Offset(size.width, cornerRadius),
      radius: const Radius.circular(cornerRadius),
    )
    ..lineTo(size.width, size.height - cornerRadius)
    ..arcToPoint(
      Offset(size.width - cornerRadius, size.height),
      radius: const Radius.circular(cornerRadius),
    )
    ..lineTo(cornerRadius, size.height)
    ..arcToPoint(
      Offset(0, size.height - cornerRadius),
      radius: const Radius.circular(cornerRadius),
    )
    ..lineTo(0, cornerRadius)
    ..arcToPoint(
      const Offset(cornerRadius, 0),
      radius: const Radius.circular(cornerRadius),
    )
    ..close();
}

class _CurvedDockClipper extends CustomClipper<Path> {
  final double notchCenterX;

  const _CurvedDockClipper({required this.notchCenterX});

  @override
  Path getClip(Size size) => _buildCurvedDockPath(size, notchCenterX);

  @override
  bool shouldReclip(covariant _CurvedDockClipper oldClipper) {
    return oldClipper.notchCenterX != notchCenterX;
  }
}

class _CurvedDockShadowPainter extends CustomPainter {
  final double notchCenterX;
  final Color glowColor;

  const _CurvedDockShadowPainter({
    required this.notchCenterX,
    required this.glowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildCurvedDockPath(size, notchCenterX);
    canvas.drawShadow(
      path.shift(const Offset(0, 6)),
      Colors.black.withOpacity(0.82),
      20,
      true,
    );
    canvas.drawShadow(
      path.shift(const Offset(0, 2)),
      glowColor.withOpacity(0.18),
      14,
      true,
    );
  }

  @override
  bool shouldRepaint(covariant _CurvedDockShadowPainter oldDelegate) {
    return oldDelegate.notchCenterX != notchCenterX ||
        oldDelegate.glowColor != glowColor;
  }
}

class _CurvedPillPainter extends CustomPainter {
  final double notchCenterX;
  final Color fillColor;
  final Color topGlowColor;
  final Color borderColor;

  const _CurvedPillPainter({
    required this.notchCenterX,
    required this.fillColor,
    required this.topGlowColor,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildCurvedDockPath(size, notchCenterX);
    final alignX = ((notchCenterX / size.width) * 2 - 1).clamp(-1.0, 1.0);

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = RadialGradient(
        center: Alignment(alignX, -1.05),
        radius: 0.95,
        colors: [
          Color.alphaBlend(topGlowColor.withOpacity(0.24), fillColor),
          fillColor,
        ],
      ).createShader(Offset.zero & size);

    canvas.drawPath(path, fillPaint);

    // Highlighted luminous top rim that tracks the active tab glow
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
        begin: Alignment(alignX - 0.6, -1),
        end: Alignment(alignX + 0.6, 1),
        colors: [
          borderColor,
          topGlowColor.withOpacity(0.55),
          borderColor,
        ],
      ).createShader(Offset.zero & size);

    canvas.drawPath(path, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _CurvedPillPainter oldDelegate) {
    return oldDelegate.notchCenterX != notchCenterX ||
        oldDelegate.fillColor != fillColor ||
        oldDelegate.topGlowColor != topGlowColor ||
        oldDelegate.borderColor != borderColor;
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  final String label;

  const _SettingsSectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.1,
          color: Midnight.muted,
        ),
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  final List<Widget> children;

  const _SettingsGroupCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Midnight.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Midnight.outline.withOpacity(0.8),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

class _SettingsIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _SettingsIconBadge({
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withOpacity(0.26),
            color.withOpacity(0.10),
          ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: color.withOpacity(0.32),
          width: 0.9,
        ),
      ),
      child: Icon(icon, color: color, size: 19),
    );
  }
}

class _SettingsMenuTile extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final Color? titleColor;
  final String subtitle;
  final String? badgeText;
  final Color? badgeColor;
  final bool showChevron;
  final VoidCallback onTap;

  const _SettingsMenuTile({
    required this.icon,
    required this.accentColor,
    required this.title,
    this.titleColor,
    required this.subtitle,
    this.badgeText,
    this.badgeColor,
    this.showChevron = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pillColor = badgeColor ?? accentColor;
    return BouncyTap(
      pressedScale: 0.985,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            _SettingsIconBadge(icon: icon, color: accentColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: titleColor ?? Midnight.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Midnight.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (badgeText != null) ...[
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: pillColor.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: pillColor.withOpacity(0.32),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  badgeText!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: pillColor,
                  ),
                ),
              ),
            ],
            if (showChevron) ...[
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: Midnight.muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeroMiniStat extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;
  final VoidCallback onTap;

  const _HeroMiniStat({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BouncyTap(
      pressedScale: 0.95,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 5),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: Midnight.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsMetricBox extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _SettingsMetricBox({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Midnight.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Midnight.outline),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Midnight.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              color: Midnight.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroClockArcPainter extends CustomPainter {
  final double progress;
  final Color color;

  const _HeroClockArcPainter({
    required this.progress,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width - 42, 64);
    const radius = 58.0;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withOpacity(0.05);

    canvas.drawCircle(center, radius, track);

    final sweep = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..color = color.withOpacity(0.32);

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.02, 1.0),
      false,
      sweep,
    );
  }

  @override
  bool shouldRepaint(covariant _HeroClockArcPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _QuickActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool highlighted;
  final VoidCallback onTap;

  const _QuickActionPill({
    required this.icon,
    required this.label,
    required this.color,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BouncyTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.fromLTRB(8, 7, 13, 7),
        decoration: BoxDecoration(
          gradient: highlighted
              ? LinearGradient(
                  colors: [
                    color.withOpacity(0.28),
                    color.withOpacity(0.12),
                  ],
                )
              : null,
          color: highlighted ? null : Midnight.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlighted
                ? color.withOpacity(0.55)
                : Midnight.outline.withOpacity(0.8),
          ),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: color.withOpacity(0.22),
                    blurRadius: 12,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: color.withOpacity(0.18),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 15, color: color),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: highlighted ? Colors.white : Midnight.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekdayMiniRow extends StatelessWidget {
  final List<int> repeatDays;
  final Color accent;
  final bool active;

  const _WeekdayMiniRow({
    required this.repeatDays,
    required this.accent,
    required this.active,
  });

  static const _labels = ['S', 'S', 'R', 'K', 'J', 'S', 'M'];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(7, (i) {
        final day = i + 1;
        final isOn = repeatDays.contains(day);
        return Container(
          width: 24,
          height: 24,
          margin: const EdgeInsets.only(right: 5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isOn
                ? (active ? accent : Midnight.muted).withOpacity(0.22)
                : Colors.white.withOpacity(0.04),
            border: Border.all(
              color: isOn
                  ? (active ? accent : Midnight.muted).withOpacity(0.55)
                  : Colors.white.withOpacity(0.06),
              width: 0.9,
            ),
          ),
          child: Center(
            child: Text(
              _labels[i],
              style: TextStyle(
                fontSize: 10,
                fontWeight: isOn ? FontWeight.w800 : FontWeight.w500,
                color: isOn
                    ? (active ? Colors.white : Midnight.secondaryText)
                    : Midnight.muted.withOpacity(0.6),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _ShorebirdUpdateBanner extends StatelessWidget {
  final Future<bool> Function() onRestart;
  final VoidCallback onDismiss;
  final VoidCallback onOpenReleaseInfo;

  const _ShorebirdUpdateBanner({
    required this.onRestart,
    required this.onDismiss,
    required this.onOpenReleaseInfo,
  });

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    return ValueListenableBuilder<ShorebirdUpdateState>(
      valueListenable: ShorebirdUpdateService.instance.state,
      builder: (context, ota, _) {
        final isDownloading = ota.phase == ShorebirdUpdatePhase.downloading;
        final isReady = ota.phase == ShorebirdUpdatePhase.restartRequired;
        final isBaseRelease =
            !isDownloading && !isReady && ota.hasBaseReleaseUpdate;
        final visible =
            !ota.bannerDismissed && (isDownloading || isReady || isBaseRelease);
        if (!visible) return const SizedBox.shrink();

        final accent = isReady
            ? Midnight.mint
            : (isBaseRelease ? Midnight.amber : Midnight.blue);

        final titleText = isReady
            ? 'Pembaruan Genta Alarm siap diterapkan'
            : (isBaseRelease
                ? 'Versi baru Genta Alarm tersedia (v${ota.latestRemoteVersion})'
                : 'Mengunduh pembaruan OTA...');

        final subtitleText = isReady
            ? 'Patch #${ota.nextPatchNumber ?? ""} telah terunduh. Muat ulang untuk mengaktifkan.'
            : (isBaseRelease
                ? 'Rilis terbaru v${ota.latestRemoteVersion} sudah tersedia. Perbarui APK untuk fitur & perbaikan terbaru.'
                : 'Menyiapkan patch perbaikan terbaru di latar belakang');

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1320),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      accent.withOpacity(0.18),
                      Midnight.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withOpacity(0.45)),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withOpacity(0.14),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    if (isDownloading)
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.3,
                          color: accent,
                        ),
                      )
                    else
                      Icon(
                        isBaseRelease
                            ? Icons.new_releases_rounded
                            : Icons.system_update_alt_rounded,
                        size: 20,
                        color: accent,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            titleText,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Midnight.ink,
                            ),
                          ),
                          Text(
                            subtitleText,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Midnight.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isReady || isBaseRelease) ...[
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: isReady ? onRestart : onOpenReleaseInfo,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          isReady ? 'Muat Ulang' : 'Detail',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: onDismiss,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Tutup',
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
