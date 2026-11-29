import 'config/midnight_theme.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';
import 'screens/alarm_ring_screen.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/splash_screen.dart';
import 'services/firebase_service.dart';
import 'services/local_alarm_service.dart';
import 'services/ringtone_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await LocalAlarmService.instance.init();
  await RingtoneService.instance.init();
  runApp(const GentaAlarmApp());
}

class GentaAlarmApp extends StatelessWidget {
  const GentaAlarmApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Bypass SplashScreen & Onboarding immediately if launched from a ringing alarm notification!
    final launchedAlarm = LocalAlarmService.instance.initialLaunchedAlarm;
    final launchedDeviceId =
        LocalAlarmService.instance.initialLaunchedDeviceId;

    return MaterialApp(
      title: 'Genta Alarm',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: Midnight.theme,
      home: (launchedAlarm != null && launchedDeviceId != null)
          ? AlarmRingScreen(
              alarm: launchedAlarm,
              currentDeviceId: launchedDeviceId,
              isFromColdLaunch: true,
            )
          : SplashScreen(
              nextBuilder: (showOnboarding) =>
                  AppRoot(showOnboarding: showOnboarding),
            ),
    );
  }
}

class AppRoot extends StatefulWidget {
  final bool showOnboarding;

  const AppRoot({super.key, required this.showOnboarding});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  late bool _showOnboarding;
  final _firebase = FirebaseService();

  @override
  void initState() {
    super.initState();
    _showOnboarding = widget.showOnboarding;
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (_showOnboarding) {
      child = OnboardingScreen(
        key: const ValueKey('onboarding'),
        onFinished: () => setState(() => _showOnboarding = false),
      );
    } else {
      child = StreamBuilder(
        key: const ValueKey('auth_gate'),
        stream: _firebase.authStateChanges,
        builder: (context, snapshot) {
          final Widget target;
          if (snapshot.connectionState == ConnectionState.waiting) {
            target = const Scaffold(
              key: ValueKey('loading'),
              body: Center(child: CircularProgressIndicator()),
            );
          } else if (snapshot.hasData) {
            target = const HomeScreen(key: ValueKey('home'));
          } else {
            target = const LoginScreen(key: ValueKey('login'));
          }
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 380),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: target,
          );
        },
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }
}
