import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_version.dart';
import 'shorebird_updater_stub.dart';
import 'shorebird_updater_stub.dart'
    if (dart.library.io) 'shorebird_updater_native.dart' as platform;

enum ShorebirdUpdatePhase {
  unavailable,
  idle,
  checking,
  downloading,
  restartRequired,
  upToDate,
  error,
}

typedef UpdateNotifyCallback = Future<void> Function({
  required String title,
  required String body,
});

class RemoteReleaseInfo {
  final String version;
  final int buildNumber;

  const RemoteReleaseInfo({
    required this.version,
    required this.buildNumber,
  });
}

class ShorebirdUpdateState {
  final ShorebirdUpdatePhase phase;
  final int? currentPatchNumber;
  final int? nextPatchNumber;
  final String? latestRemoteVersion;
  final int? latestRemoteBuildNumber;
  final String? errorMessage;
  final DateTime? lastCheckedAt;
  final bool bannerDismissed;

  const ShorebirdUpdateState({
    required this.phase,
    this.currentPatchNumber,
    this.nextPatchNumber,
    this.latestRemoteVersion,
    this.latestRemoteBuildNumber,
    this.errorMessage,
    this.lastCheckedAt,
    this.bannerDismissed = false,
  });

  bool get isBusy =>
      phase == ShorebirdUpdatePhase.checking ||
      phase == ShorebirdUpdatePhase.downloading;

  bool get isAvailable => phase != ShorebirdUpdatePhase.unavailable;

  bool get hasBaseReleaseUpdate {
    final remoteBuild = latestRemoteBuildNumber;
    final remoteVer = latestRemoteVersion;
    if (remoteBuild == null && (remoteVer == null || remoteVer.isEmpty)) {
      return false;
    }
    return ShorebirdUpdateService.isRemoteReleaseNewer(
      currentVersion: AppVersion.version,
      currentBuildNumber: AppVersion.buildNumber,
      remoteVersion: remoteVer ?? AppVersion.version,
      remoteBuildNumber: remoteBuild ?? AppVersion.buildNumber,
    );
  }

  ShorebirdUpdateState copyWith({
    ShorebirdUpdatePhase? phase,
    int? currentPatchNumber,
    int? nextPatchNumber,
    bool clearNextPatch = false,
    String? latestRemoteVersion,
    int? latestRemoteBuildNumber,
    String? errorMessage,
    bool clearError = false,
    DateTime? lastCheckedAt,
    bool? bannerDismissed,
  }) {
    return ShorebirdUpdateState(
      phase: phase ?? this.phase,
      currentPatchNumber: currentPatchNumber ?? this.currentPatchNumber,
      nextPatchNumber:
          clearNextPatch ? null : (nextPatchNumber ?? this.nextPatchNumber),
      latestRemoteVersion: latestRemoteVersion ?? this.latestRemoteVersion,
      latestRemoteBuildNumber:
          latestRemoteBuildNumber ?? this.latestRemoteBuildNumber,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
    );
  }
}

/// Manages Shorebird OTA patch checks, remote base-release checks, visible download UI, and update notifications.
class ShorebirdUpdateService {
  ShorebirdUpdateService._();
  static final ShorebirdUpdateService instance = ShorebirdUpdateService._();

  static const _systemChannel = MethodChannel('com.alarm/system');
  static const _remoteVersionUrl = 'https://alarm-cf82e.web.app/version.json';
  static const _notifiedOtaKey = 'genta_notified_ota_patch_v1';
  static const _notifiedBaseBuildKey = 'genta_notified_base_build_v1';
  static const _lastOtaCheckMsKey = 'genta_last_ota_check_ms_v1';

  final ValueNotifier<ShorebirdUpdateState> state = ValueNotifier(
    const ShorebirdUpdateState(phase: ShorebirdUpdatePhase.idle),
  );

  UpdateNotifyCallback? notifyHandler;

  ShorebirdPlatformAdapter? _adapter;
  bool _initialized = false;
  Future<ShorebirdUpdateState>? _inFlightCheck;

  static RemoteReleaseInfo? parseRemoteVersionJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final version = decoded['version']?.toString().trim() ?? '';
      final rawBuild = decoded['build_number'] ?? decoded['buildNumber'];
      final buildNumber = int.tryParse(rawBuild?.toString().trim() ?? '');
      if (version.isEmpty || buildNumber == null || buildNumber <= 0) {
        return null;
      }
      return RemoteReleaseInfo(version: version, buildNumber: buildNumber);
    } catch (_) {
      return null;
    }
  }

  static bool isRemoteReleaseNewer({
    required String currentVersion,
    required int currentBuildNumber,
    required String remoteVersion,
    required int remoteBuildNumber,
  }) {
    if (remoteBuildNumber > currentBuildNumber) return true;
    final curParts = currentVersion
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();
    final remParts = remoteVersion
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();
    final maxLen = curParts.length > remParts.length
        ? curParts.length
        : remParts.length;
    for (int i = 0; i < maxLen; i++) {
      final c = i < curParts.length ? curParts[i] : 0;
      final r = i < remParts.length ? remParts[i] : 0;
      if (r > c) return true;
      if (r < c) return false;
    }
    return false;
  }

  ShorebirdPlatformAdapter? _ensureAdapter() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    _adapter ??= platform.createShorebirdPlatformAdapter();
    if (_adapter == null || !_adapter!.isAvailable) return null;
    return _adapter;
  }

  /// Non-blocking startup initialization: reads current patch and checks for OTA & base updates.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    final adapter = _ensureAdapter();
    if (adapter == null) {
      state.value = const ShorebirdUpdateState(
        phase: ShorebirdUpdatePhase.unavailable,
      );
      if (!kIsWeb) {
        await checkRemoteBaseRelease();
      }
      return;
    }

    try {
      final current = await adapter.readCurrentPatchNumber();
      final next = await adapter.readNextPatchNumber();
      final pendingRestart = next != null && next != current;

      state.value = state.value.copyWith(
        phase: pendingRestart
            ? ShorebirdUpdatePhase.restartRequired
            : ShorebirdUpdatePhase.idle,
        currentPatchNumber: current,
        nextPatchNumber: next,
        clearError: true,
      );

      if (pendingRestart) {
        await _notifyOtaReadyIfNeeded(next);
        await checkRemoteBaseRelease();
      } else {
        await checkAndDownload(userInitiated: false);
      }
    } catch (e) {
      debugPrint('Shorebird init check skipped: $e');
    }
  }

  /// Checks for updates when returning to foreground if enough time has elapsed.
  Future<void> checkIfStale({
    Duration minInterval = const Duration(minutes: 15),
  }) async {
    final last = state.value.lastCheckedAt;
    if (last != null && DateTime.now().difference(last) < minInterval) {
      return;
    }
    if (state.value.isBusy) return;
    if (state.value.phase == ShorebirdUpdatePhase.restartRequired) {
      await checkRemoteBaseRelease();
      return;
    }
    await checkAndDownload(userInitiated: false);
  }

  /// Background periodic check called from [backgroundSyncCallback] at most every 30 minutes.
  Future<void> checkInBackgroundIfDue({
    Duration minInterval = const Duration(minutes: 30),
  }) async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = prefs.getInt(_lastOtaCheckMsKey) ?? 0;
      if (nowMs - lastMs < minInterval.inMilliseconds) {
        return;
      }
      await prefs.setInt(_lastOtaCheckMsKey, nowMs);

      await checkRemoteBaseRelease();

      final adapter = _ensureAdapter();
      if (adapter == null) return;

      final current = await adapter.readCurrentPatchNumber();
      final next = await adapter.readNextPatchNumber();
      if (next != null && next != current) {
        await _notifyOtaReadyIfNeeded(next);
        return;
      }

      final status = await adapter.checkForUpdate();
      if (status == ShorebirdPlatformCheckResult.outdated) {
        await adapter.update();
        final afterNext = await adapter.readNextPatchNumber();
        if (afterNext != null && afterNext != current) {
          await _notifyOtaReadyIfNeeded(afterNext);
        }
      } else if (status == ShorebirdPlatformCheckResult.restartRequired) {
        final afterNext = await adapter.readNextPatchNumber();
        if (afterNext != null && afterNext != current) {
          await _notifyOtaReadyIfNeeded(afterNext);
        }
      }
    } catch (e) {
      debugPrint('Background update check skipped: $e');
    }
  }

  Future<RemoteReleaseInfo?> checkRemoteBaseRelease() async {
    if (kIsWeb) return null;
    try {
      final resp = await http
          .get(Uri.parse(_remoteVersionUrl))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final info = parseRemoteVersionJson(resp.body);
      if (info == null) return null;

      state.value = state.value.copyWith(
        latestRemoteVersion: info.version,
        latestRemoteBuildNumber: info.buildNumber,
      );

      final isNewer = isRemoteReleaseNewer(
        currentVersion: AppVersion.version,
        currentBuildNumber: AppVersion.buildNumber,
        remoteVersion: info.version,
        remoteBuildNumber: info.buildNumber,
      );
      if (isNewer) {
        await _notifyBaseReleaseIfNeeded(info);
      }
      return info;
    } catch (e) {
      debugPrint('Remote version check skipped: $e');
      return null;
    }
  }

  Future<ShorebirdUpdateState> checkAndDownload({
    bool userInitiated = false,
  }) {
    final existing = _inFlightCheck;
    if (existing != null) return existing;

    final future = _runCheckAndDownload(userInitiated: userInitiated);
    _inFlightCheck = future;
    future.whenComplete(() {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    });
    return future;
  }

  Future<ShorebirdUpdateState> _runCheckAndDownload({
    required bool userInitiated,
  }) async {
    final remoteFuture = checkRemoteBaseRelease();
    final adapter = _ensureAdapter();
    if (adapter == null) {
      await remoteFuture;
      final nextState = state.value.copyWith(
        phase: ShorebirdUpdatePhase.unavailable,
        lastCheckedAt: DateTime.now(),
      );
      state.value = nextState;
      return nextState;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _lastOtaCheckMsKey,
        DateTime.now().millisecondsSinceEpoch,
      );

      final current = await adapter.readCurrentPatchNumber();
      state.value = state.value.copyWith(
        phase: ShorebirdUpdatePhase.checking,
        currentPatchNumber: current,
        bannerDismissed: false,
        clearError: true,
      );

      final status = await adapter.checkForUpdate();
      await remoteFuture;

      switch (status) {
        case ShorebirdPlatformCheckResult.outdated:
          state.value = state.value.copyWith(
            phase: ShorebirdUpdatePhase.downloading,
            bannerDismissed: false,
            clearError: true,
          );
          await adapter.update();
          final afterCurrent = await adapter.readCurrentPatchNumber();
          final afterNext = await adapter.readNextPatchNumber();
          final readyState = state.value.copyWith(
            phase: ShorebirdUpdatePhase.restartRequired,
            currentPatchNumber: afterCurrent,
            nextPatchNumber: afterNext,
            lastCheckedAt: DateTime.now(),
            bannerDismissed: false,
            clearError: true,
          );
          state.value = readyState;
          if (afterNext != null && afterNext != afterCurrent) {
            await _notifyOtaReadyIfNeeded(afterNext);
          }
          return readyState;

        case ShorebirdPlatformCheckResult.restartRequired:
          final afterCurrent = await adapter.readCurrentPatchNumber();
          final afterNext = await adapter.readNextPatchNumber();
          final readyState = state.value.copyWith(
            phase: ShorebirdUpdatePhase.restartRequired,
            currentPatchNumber: afterCurrent,
            nextPatchNumber: afterNext,
            lastCheckedAt: DateTime.now(),
            bannerDismissed: false,
            clearError: true,
          );
          state.value = readyState;
          if (afterNext != null && afterNext != afterCurrent) {
            await _notifyOtaReadyIfNeeded(afterNext);
          }
          return readyState;

        case ShorebirdPlatformCheckResult.upToDate:
          final afterCurrent = await adapter.readCurrentPatchNumber();
          final afterNext = await adapter.readNextPatchNumber();
          final upToDateState = state.value.copyWith(
            phase: ShorebirdUpdatePhase.upToDate,
            currentPatchNumber: afterCurrent,
            nextPatchNumber: afterNext,
            lastCheckedAt: DateTime.now(),
            clearError: true,
          );
          state.value = upToDateState;
          return upToDateState;

        case ShorebirdPlatformCheckResult.unavailable:
          final unavail = state.value.copyWith(
            phase: ShorebirdUpdatePhase.unavailable,
            lastCheckedAt: DateTime.now(),
          );
          state.value = unavail;
          return unavail;
      }
    } on ShorebirdPlatformUpdateError catch (e) {
      await remoteFuture;
      final err = state.value.copyWith(
        phase: userInitiated
            ? ShorebirdUpdatePhase.error
            : ShorebirdUpdatePhase.idle,
        errorMessage: 'Gagal mengunduh patch: ${e.message}',
        lastCheckedAt: DateTime.now(),
      );
      state.value = err;
      return err;
    } catch (e) {
      await remoteFuture;
      final err = state.value.copyWith(
        phase: userInitiated
            ? ShorebirdUpdatePhase.error
            : ShorebirdUpdatePhase.idle,
        errorMessage: _formatErrorMessage(e),
        lastCheckedAt: DateTime.now(),
      );
      state.value = err;
      return err;
    }
  }

  String _formatErrorMessage(Object error) {
    final raw = error.toString();
    if (raw.contains('Failed to lookup symbol') ||
        raw.contains('Invalid argument')) {
      return 'Engine updater versi ini belum sinkron. Gunakan APK terbaru.';
    }
    return 'Gagal memeriksa pembaruan: $raw';
  }

  Future<void> _notifyOtaReadyIfNeeded(int patchNumber) async {
    final handler = notifyHandler;
    if (handler == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = '${AppVersion.full}#$patchNumber';
      if (prefs.getString(_notifiedOtaKey) == token) return;
      await prefs.setString(_notifiedOtaKey, token);
      await handler(
        title: 'Pembaruan Genta Alarm Siap (Patch #$patchNumber)',
        body:
            'Patch terbaru telah diunduh. Ketuk untuk membuka dan memuat ulang aplikasi.',
      );
    } catch (e) {
      debugPrint('Notify OTA update warning: $e');
    }
  }

  Future<void> _notifyBaseReleaseIfNeeded(RemoteReleaseInfo info) async {
    final handler = notifyHandler;
    if (handler == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getInt(_notifiedBaseBuildKey) == info.buildNumber) return;
      await prefs.setInt(_notifiedBaseBuildKey, info.buildNumber);
      await handler(
        title: 'Versi Baru Genta Alarm Tersedia (v${info.version})',
        body:
            'Pembaruan aplikasi v${info.version} telah dirilis. Ketuk untuk melihat detail.',
      );
    } catch (e) {
      debugPrint('Notify base release warning: $e');
    }
  }

  void dismissBanner() {
    state.value = state.value.copyWith(bannerDismissed: true);
  }

  Future<bool> restartApp() async {
    if (kIsWeb) return false;
    try {
      final ok = await _systemChannel.invokeMethod<bool>('restartApp');
      return ok ?? true;
    } catch (_) {
      return false;
    }
  }
}
