import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sync_alarm/config/app_version.dart';
import 'package:sync_alarm/models/device_model.dart';

void main() {
  test('DeviceModel prefers customAlias over deviceName', () {
    final d = DeviceModel(
      deviceId: 'dev-1',
      deviceName: 'XIAOMI 2311DRK48G',
      customAlias: 'HP Utama',
      lastSeen: DateTime(2026, 1, 1),
    );
    expect(d.displayName, 'HP Utama');
  });

  test('DeviceModel serializes and parses appVersion', () {
    final d = DeviceModel(
      deviceId: 'dev-2',
      deviceName: 'Tablet',
      lastSeen: DateTime(2026, 11, 28),
      appVersion: '1.3.0+4',
    );
    final roundTrip = DeviceModel.fromMap(d.toMap(), docId: 'dev-2');
    expect(roundTrip.appVersion, '1.3.0+4');
  });

  test('AppVersion matches pubspec.yaml version and buildNumber', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml must declare version: X.Y.Z+B');
    expect(AppVersion.version, match!.group(1));
    expect(AppVersion.buildNumber.toString(), match.group(2));
    expect(AppVersion.releases.first.version, AppVersion.full);
    expect(AppVersion.display, 'v${AppVersion.version}');
    expect(AppVersion.display.contains('Build'), isFalse);
    expect(AppVersion.releases.first.displayVersion, 'v${AppVersion.version}');
    expect(AppVersion.formatDisplay('1.3.0+4'), 'v1.3.0');
  });
}
