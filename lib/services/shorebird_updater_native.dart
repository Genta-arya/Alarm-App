import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'shorebird_updater_stub.dart';

bool _runLegacyCheckForUpdate() {
  final lib = ffi.DynamicLibrary.process();
  final fn = lib.lookupFunction<ffi.Bool Function(), bool Function()>(
    'shorebird_check_for_update',
  );
  return fn();
}

void _runLegacyUpdate() {
  final lib = ffi.DynamicLibrary.process();
  final fn = lib.lookupFunction<ffi.Void Function(), void Function()>(
    'shorebird_update',
  );
  fn();
}

class _NativeShorebirdAdapter implements ShorebirdPlatformAdapter {
  final ShorebirdUpdater _updater;

  _NativeShorebirdAdapter(this._updater);

  @override
  bool get isAvailable => _updater.isAvailable;

  @override
  Future<int?> readCurrentPatchNumber() async {
    final p = await _updater.readCurrentPatch();
    return p?.number;
  }

  @override
  Future<int?> readNextPatchNumber() async {
    final p = await _updater.readNextPatch();
    return p?.number;
  }

  @override
  Future<ShorebirdPlatformCheckResult> checkForUpdate() async {
    try {
      final status = await _updater.checkForUpdate();
      switch (status) {
        case UpdateStatus.upToDate:
          return ShorebirdPlatformCheckResult.upToDate;
        case UpdateStatus.outdated:
          return ShorebirdPlatformCheckResult.outdated;
        case UpdateStatus.restartRequired:
          return ShorebirdPlatformCheckResult.restartRequired;
        case UpdateStatus.unavailable:
          return ShorebirdPlatformCheckResult.unavailable;
      }
    } on ArgumentError {
      // Flutter 3.24.4 Shorebird engine exposes legacy `shorebird_check_for_update`
      // instead of `shorebird_check_for_downloadable_update` required by v2.0.0.
      final outdated = await Isolate.run(_runLegacyCheckForUpdate);
      if (outdated) return ShorebirdPlatformCheckResult.outdated;
      final current = await readCurrentPatchNumber();
      final next = await readNextPatchNumber();
      if (next != null && next != current) {
        return ShorebirdPlatformCheckResult.restartRequired;
      }
      return ShorebirdPlatformCheckResult.upToDate;
    }
  }

  @override
  Future<void> update() async {
    try {
      await _updater.update();
    } on UpdateException catch (e) {
      throw ShorebirdPlatformUpdateError(e.message);
    } on ArgumentError {
      await Isolate.run(_runLegacyUpdate);
      final current = await readCurrentPatchNumber();
      final next = await readNextPatchNumber();
      if (next == null || next == current) {
        throw const ShorebirdPlatformUpdateError(
          'Gagal mengunduh patch dari server Shorebird.',
        );
      }
    }
  }
}

ShorebirdPlatformAdapter? createShorebirdPlatformAdapter() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return null;
  }
  try {
    final updater = ShorebirdUpdater();
    if (!updater.isAvailable) return null;
    return _NativeShorebirdAdapter(updater);
  } catch (_) {
    return null;
  }
}
