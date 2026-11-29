import '../config/midnight_theme.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_version.dart';
import 'onboarding_screen.dart';

/// Animated splash screen displaying the custom Genta Alarm icon and smooth transition.
class SplashScreen extends StatefulWidget {
  final Widget Function(bool showOnboarding) nextBuilder;

  const SplashScreen({super.key, required this.nextBuilder});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _introCtrl;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();

    _introCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();

    _scaleAnim = CurvedAnimation(
      parent: _introCtrl,
      curve: Curves.easeOutBack,
    );
    _fadeAnim = CurvedAnimation(
      parent: _introCtrl,
      curve: Curves.easeOut,
    );

    _navigateNext();
  }

  Future<void> _navigateNext() async {
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getBool(OnboardingScreen.seenKey) ?? false;
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, __, ___) => widget.nextBuilder(!seen),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: anim,
          child: child,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _introCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const accent = Midnight.accent;
    const secondary = Midnight.blue;

    return Scaffold(
      backgroundColor: Midnight.background,
      body: SizedBox.expand(
        child: Stack(
          alignment: Alignment.center,
          children: [
          AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (context, _) {
              final angle = _pulseCtrl.value * 2 * math.pi;
              final pulse = 0.92 + 0.08 * math.sin(angle);
              return Transform.scale(
                scale: pulse,
                child: Container(
                  width: 272,
                  height: 272,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(
                      transform: GradientRotation(angle),
                      colors: [
                        accent.withOpacity(0.24),
                        secondary.withOpacity(0.18),
                        Colors.transparent,
                        accent.withOpacity(0.24),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          FadeTransition(
            opacity: _fadeAnim,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ScaleTransition(
                  scale: _scaleAnim,
                  child: Container(
                    width: 128,
                    height: 128,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withOpacity(0.35),
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(30),
                      child: Image.asset(
                        'assets/images/genta_logo.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 26),
                const Text(
                  'Genta Alarm',
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.8,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sinkronisasi Alarm Pintar Multi-Device',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: Midnight.secondaryText,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 36),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: secondary.withOpacity(0.8),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 32,
            left: 0,
            right: 0,
            child: FadeTransition(
              opacity: _fadeAnim,
              child: Center(
                child: Text(
                  AppVersion.display,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Midnight.muted,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}
