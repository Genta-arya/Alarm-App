# Genta Alarm Workspace Guidelines

## Versioning & Release Rule (Always Enforced)
For a new base release (including native, asset, plugin and Flutter SDK changes):
1. Bump the semantic version and Android/Web build number in `pubspec.yaml` (`version: X.Y.Z+B` — e.g. increment `PATCH` and `B` for bugfixes/UI tweaks, `MINOR` and `B` for new features).
2. Keep `lib/config/app_version.dart` (`AppVersion.version`, `AppVersion.buildNumber`, and `AppVersion.releases`) in exact sync with `pubspec.yaml`. Note: `flutter test` checks this invariant.
3. Add a matching entry at the top of `CHANGELOG.md`.
4. Run `scripts/release.ps1 -Bump none` (or use `scripts/release.ps1 -Bump patch|minor`) to analyze, test, deploy Web Hosting (`alarm-cf82e`), build three single-ABI Android releases with Shorebird, and archive versioned APKs in `releases/vX.Y.Z+B/`.
5. Do not leave stale unversioned APKs as the primary deliverable—always provide the path to `releases/vX.Y.Z+B/genta-alarm-vX.Y.Z+B-arm64-v8a.apk` (and the Web URL).

For Dart-only Android updates, keep the base version and build unchanged. Run scripts/patch-android.ps1 for each supported ABI, test on staging, then promote the tested patch numbers. Record changes and patch numbers per ABI. Deploy Web separately if its code also changed.
