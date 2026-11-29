enum ShorebirdPlatformCheckResult {
  upToDate,
  outdated,
  restartRequired,
  unavailable,
}

class ShorebirdPlatformUpdateError implements Exception {
  final String message;
  const ShorebirdPlatformUpdateError(this.message);
}

abstract class ShorebirdPlatformAdapter {
  bool get isAvailable;
  Future<int?> readCurrentPatchNumber();
  Future<int?> readNextPatchNumber();
  Future<ShorebirdPlatformCheckResult> checkForUpdate();
  Future<void> update();
}

ShorebirdPlatformAdapter? createShorebirdPlatformAdapter() => null;
