import 'package:flutter_test/flutter_test.dart';
import 'package:sync_alarm/config/app_version.dart';
import 'package:sync_alarm/services/shorebird_update_service.dart';

void main() {
  test('parseRemoteVersionJson parses Flutter version.json payload', () {
    const raw =
        '{"app_name":"sync_alarm","version":"1.6.0","build_number":"11","package_name":"sync_alarm"}';
    final parsed = ShorebirdUpdateService.parseRemoteVersionJson(raw);
    expect(parsed, isNotNull);
    expect(parsed!.version, '1.6.0');
    expect(parsed.buildNumber, 11);
  });

  test('parseRemoteVersionJson returns null on malformed payload', () {
    expect(ShorebirdUpdateService.parseRemoteVersionJson('invalid'), isNull);
    expect(
      ShorebirdUpdateService.parseRemoteVersionJson('{"version":"1.5.2"}'),
      isNull,
    );
  });

  test('isRemoteReleaseNewer compares build numbers and semver accurately', () {
    expect(
      ShorebirdUpdateService.isRemoteReleaseNewer(
        currentVersion: '1.5.2',
        currentBuildNumber: 10,
        remoteVersion: '1.5.2',
        remoteBuildNumber: 10,
      ),
      isFalse,
    );
    expect(
      ShorebirdUpdateService.isRemoteReleaseNewer(
        currentVersion: '1.5.2',
        currentBuildNumber: 10,
        remoteVersion: '1.5.3',
        remoteBuildNumber: 11,
      ),
      isTrue,
    );
    expect(
      ShorebirdUpdateService.isRemoteReleaseNewer(
        currentVersion: '1.5.2',
        currentBuildNumber: 10,
        remoteVersion: '1.6.0',
        remoteBuildNumber: 10,
      ),
      isTrue,
    );
    expect(
      ShorebirdUpdateService.isRemoteReleaseNewer(
        currentVersion: '1.5.2',
        currentBuildNumber: 10,
        remoteVersion: '1.5.1',
        remoteBuildNumber: 9,
      ),
      isFalse,
    );
  });

  test('ShorebirdUpdateState hasBaseReleaseUpdate reflects newer remote build', () {
    const current = ShorebirdUpdateState(
      phase: ShorebirdUpdatePhase.upToDate,
      latestRemoteVersion: AppVersion.version,
      latestRemoteBuildNumber: AppVersion.buildNumber,
    );
    expect(current.hasBaseReleaseUpdate, isFalse);

    const newer = ShorebirdUpdateState(
      phase: ShorebirdUpdatePhase.upToDate,
      latestRemoteVersion: '9.9.9',
      latestRemoteBuildNumber: AppVersion.buildNumber + 1,
    );
    expect(newer.hasBaseReleaseUpdate, isTrue);
  });
}
