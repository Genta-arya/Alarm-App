import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sync_alarm/config/midnight_theme.dart';
import 'package:sync_alarm/screens/onboarding_screen.dart';

void main() {
  test('Small labels meet the contrast target on their surfaces', () {
    for (final pair in [
      (Colors.white, Midnight.action),
      (Midnight.muted, Midnight.raised),
      (Midnight.secondaryText, Midnight.surface),
      (Midnight.lavender, Midnight.raised),
    ]) {
      final ratio = (pair.$1.computeLuminance() + 0.05) /
          (pair.$2.computeLuminance() + 0.05);
      expect(ratio, greaterThanOrEqualTo(4.5));
    }
  });

  for (final width in [360.0, 768.0, 1280.0]) {
    testWidgets('Onboarding can finish at width $width with enlarged text',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(Size(width, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var finished = false;
      await tester.pumpWidget(MaterialApp(
        theme: Midnight.theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: OnboardingScreen(onFinished: () => finished = true),
      ));
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Lanjut'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Mulai Sekarang'));
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
