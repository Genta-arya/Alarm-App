import '../config/midnight_theme.dart';
import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../models/alarm_model.dart';
import '../services/firebase_service.dart';
import '../services/local_alarm_service.dart';
import '../services/ringtone_service.dart';
import '../services/sleep_tracking_service.dart';
import '../utils/app_toast.dart';

/// Full-screen alarm ringing UI with pulsing animation, audio loop, snooze, and anti-oversleep challenges.
class AlarmRingScreen extends StatefulWidget {
  static bool isActiveRouteOpen = false;

  final AlarmModel alarm;
  final String currentDeviceId;
  final bool isTestMode;
  final bool isFromColdLaunch;

  const AlarmRingScreen({
    super.key,
    required this.alarm,
    required this.currentDeviceId,
    this.isTestMode = false,
    this.isFromColdLaunch = false,
  });

  @override
  State<AlarmRingScreen> createState() => _AlarmRingScreenState();
}

class _AlarmRingScreenState extends State<AlarmRingScreen>
    with SingleTickerProviderStateMixin {
  final _firebase = FirebaseService();
  final _ringtones = RingtoneService.instance;
  final _challengeCtrl = TextEditingController();

  late AnimationController _pulseController;
  StreamSubscription<String>? _remoteDismissSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _alarmDocSub;
  Timer? _vibeTimer;
  Timer? _autoStopTimer;
  bool _isClosing = false;

  late int _mathA;
  late int _mathB;
  late String _typingTarget;
  String? _challengeError;

  @override
  void initState() {
    super.initState();
    AlarmRingScreen.isActiveRouteOpen = true;
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _autoStopTimer = Timer(const Duration(minutes: 10), () {
      _stopAndClose('Alarm otomatis berhenti setelah 10 menit');
    });

    final rng = Random();
    _mathA = 12 + rng.nextInt(38);
    _mathB = 11 + rng.nextInt(29);
    const words = ['BANGUN77', 'PAGI2026', 'SEMANGAT', 'FOKUS99', 'ALARM01'];
    _typingTarget = words[rng.nextInt(words.length)];

    _startAudioAndVibration();
    _remoteDismissSub =
        LocalAlarmService.instance.onRemoteDismiss.listen((alarmId) {
      if (alarmId == widget.alarm.id && mounted) {
        _stopAndClose('Alarm Umum dimatikan dari device lain');
      }
    });

    if (widget.alarm.isGlobal && !widget.isTestMode) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        _alarmDocSub = FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('alarms')
            .doc(widget.alarm.id)
            .snapshots()
            .listen((doc) {
          final data = doc.data();
          if (data == null || !mounted) return;
          final remote = AlarmModel.fromMap(data, docId: doc.id);
          final dismissedAt = remote.lastDismissedAt;
          final initial = widget.alarm.lastDismissedAt;
          final changed = dismissedAt != null &&
              remote.lastDismissedBy != widget.currentDeviceId &&
              (initial == null || dismissedAt.isAfter(initial)) &&
              DateTime.now().difference(dismissedAt).abs().inMinutes < 5;
          if (changed || !remote.isEnabled) {
            _stopAndClose('Alarm Umum dimatikan dari device lain');
          }
        });
      }
    }
  }

  Future<void> _startAudioAndVibration() async {
    await _ringtones.playAlarmLoop(
      widget.alarm.soundName,
      volume: widget.alarm.volume,
      fadeInSeconds: widget.alarm.fadeInSeconds,
    );
    if (widget.alarm.vibrate) {
      _vibeTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        HapticFeedback.heavyImpact();
      });
    }
  }

  Future<void> _stopAndClose([String? message]) async {
    if (_isClosing) return;
    _isClosing = true;

    _autoStopTimer?.cancel();
    _vibeTimer?.cancel();
    _remoteDismissSub?.cancel();
    _alarmDocSub?.cancel();
    AlarmRingScreen.isActiveRouteOpen = false;

    await _ringtones.stopAlarmLoop();
    await LocalAlarmService.instance.cancelLocalNotification(widget.alarm.id);
    if (!mounted) return;

    final navigator = Navigator.of(context);
    if (widget.isFromColdLaunch || !navigator.canPop()) {
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const AppRoot(showOnboarding: false),
        ),
        (_) => false,
      );
      return;
    }

    if (message != null) {
      AppToast.info(context, message);
    }
    navigator.pop();
  }

  Future<void> _handleDismiss() async {
    if (widget.alarm.dismissChallenge == 'math') {
      final answer = int.tryParse(_challengeCtrl.text.trim());
      if (answer != _mathA + _mathB) {
        setState(() => _challengeError = 'Jawaban belum tepat, coba lagi!');
        return;
      }
    } else if (widget.alarm.dismissChallenge == 'typing') {
      if (_challengeCtrl.text.trim().toUpperCase() != _typingTarget) {
        setState(() => _challengeError = 'Kode harus persis "$_typingTarget"');
        return;
      }
    }

    // Stop audio & close screen immediately so the slider never sticks waiting on network calls!
    await _stopAndClose(
      widget.alarm.isGlobal && !widget.isTestMode
          ? 'Alarm Umum dimatikan di semua device'
          : 'Alarm dimatikan',
    );

    if (!widget.isTestMode) {
      unawaited(_syncDismissInBackground());
    }
  }

  Future<void> _syncDismissInBackground() async {
    try {
      if (widget.alarm.isGlobal) {
        await _firebase.dismissGlobalAlarm(
          widget.alarm.id,
          widget.currentDeviceId,
        );
      }
      await _firebase.logHistory(
        alarmId: widget.alarm.id,
        label: widget.alarm.label,
        scheduledTime: widget.alarm.formattedTime,
        action: 'dismiss',
      );
      if (widget.alarm.groupTag == 'Tidur' &&
          widget.alarm.label.toLowerCase().contains('bangun')) {
        final goal = await _firebase.watchSleepGoal().first;
        final devices = await _firebase.watchDevices().first;
        final logs = await _firebase.watchSleepLogs().first;
        final key = SleepTrackingService.instance.sessionDateKeyFor(
          goal,
          DateTime.now(),
        );
        final todayLog = logs.where((l) => l.dateKey == key).firstOrNull;
        await SleepTrackingService.instance.completeWakeUpSession(
          goal: goal,
          devices: devices,
          currentLog: todayLog,
        );
      }
      if (widget.alarm.autoDelete && widget.alarm.repeatDays.isEmpty) {
        await _firebase.deleteAlarm(widget.alarm.id);
      } else if (widget.alarm.repeatDays.isEmpty && !widget.alarm.autoDelete) {
        await _firebase.toggleAlarm(widget.alarm.id, false);
      }
    } catch (_) {}
  }

  Future<void> _handleSnooze() async {
    await _stopAndClose('Ditunda ${widget.alarm.snoozeMinutes} menit lagi');
    if (!widget.isTestMode) {
      unawaited(() async {
        try {
          await _firebase.snoozeAlarm(widget.alarm);
          await _firebase.logHistory(
            alarmId: widget.alarm.id,
            label: widget.alarm.label,
            scheduledTime: widget.alarm.formattedTime,
            action: 'snooze',
          );
        } catch (_) {}
      }());
    }
  }

  @override
  void dispose() {
    AlarmRingScreen.isActiveRouteOpen = false;
    _autoStopTimer?.cancel();
    _remoteDismissSub?.cancel();
    _alarmDocSub?.cancel();
    _vibeTimer?.cancel();
    _pulseController.dispose();
    _challengeCtrl.dispose();
    _ringtones.stopAlarmLoop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;
    final ringtone = _ringtones.resolveRingtone(widget.alarm.soundName);

    return PopScope(
      canPop: widget.isTestMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !widget.isTestMode) {
          AppToast.warning(
            context,
            'Gunakan tombol Tunda atau Swipe untuk mematikan alarm',
          );
        }
      },
      child: Scaffold(
      backgroundColor: Midnight.background,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, bounds) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 500,
                minHeight: (bounds.maxHeight - 40).clamp(0.0, double.infinity)),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: (widget.alarm.isGlobal ? accent : secondary)
                          .withOpacity(0.18),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: (widget.alarm.isGlobal ? accent : secondary)
                            .withOpacity(0.45),
                      ),
                    ),
                    child: Text(
                      widget.isTestMode
                          ? 'MODE UJI COBA'
                          : (widget.alarm.isGlobal
                              ? 'ALARM UMUM • SINKRON SEMUA DEVICE'
                              : 'ALARM PER-DEVICE'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                        color: widget.alarm.isGlobal ? Midnight.lavender : secondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  final scale = 1.0 + (_pulseController.value * 0.1);
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 220,
                      height: 220,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            accent.withOpacity(0.35),
                            accent.withOpacity(0.05),
                            Colors.transparent,
                          ],
                        ),
                        border: Border.all(
                          color: accent.withOpacity(
                            0.35 + _pulseController.value * 0.4,
                          ),
                          width: 2,
                        ),
                      ),
                      child: child,
                    ),
                  );
                },
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.alarm.formattedTime,
                      style: const TextStyle(
                        fontFeatures: Midnight.digits, fontSize: 54,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.alarm.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        color: Midnight.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(ringtone.icon, size: 16, color: ringtone.accentColor),
                  const SizedBox(width: 6),
                  Text(
                    ringtone.name,
                    style: const TextStyle(color: Midnight.secondaryText, fontSize: 13),
                  ),
                ],
              ),
              if (widget.alarm.dismissChallenge != 'none') ...[
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Midnight.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withOpacity(0.1)),
                  ),
                  child: Column(
                    children: [
                      Text(
                        widget.alarm.dismissChallenge == 'math'
                            ? 'Selesaikan soal untuk mematikan:'
                            : 'Ketik kode "$_typingTarget" untuk mematikan:',
                        style: const TextStyle(color: Midnight.secondaryText),
                      ),
                      const SizedBox(height: 10),
                      if (widget.alarm.dismissChallenge == 'math')
                        Text(
                          '$_mathA + $_mathB = ?',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: secondary,
                          ),
                        ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _challengeCtrl,
                        keyboardType: widget.alarm.dismissChallenge == 'math'
                            ? TextInputType.number
                            : TextInputType.text,
                        textAlign: TextAlign.center,
                        decoration: InputDecoration(
                          hintText: widget.alarm.dismissChallenge == 'math'
                              ? 'Masukkan angka...'
                              : 'Ketik $_typingTarget',
                          errorText: _challengeError,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: OutlinedButton.icon(
                  onPressed: _handleSnooze,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: Colors.white.withOpacity(0.2)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.snooze_rounded),
                  label: Text(
                    'Tunda ${widget.alarm.snoozeMinutes} Menit',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _SwipeToDismissSlider(
                label: widget.alarm.isGlobal && !widget.isTestMode
                    ? 'Swipe untuk matikan semua device'
                    : 'Swipe untuk matikan',
                onDismiss: _handleDismiss,
              ),
            ],
          ))),
          );
        }),
      ),
      ),
    );
  }
}

class _SwipeToDismissSlider extends StatefulWidget {
  final String label;
  final Future<void> Function() onDismiss;

  const _SwipeToDismissSlider({
    required this.label,
    required this.onDismiss,
  });

  @override
  State<_SwipeToDismissSlider> createState() => _SwipeToDismissSliderState();
}

class _SwipeToDismissSliderState extends State<_SwipeToDismissSlider>
    with TickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;
  late final AnimationController _snapCtrl;
  double _dragPercent = 0.0;
  double _snapStart = 0.0;
  double _snapEnd = 0.0;
  bool _triggered = false;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addListener(() {
        final t = Curves.easeOutBack.transform(_snapCtrl.value);
        setState(() {
          _dragPercent = (_snapStart + (_snapEnd - _snapStart) * t).clamp(0.0, 1.0);
        });
      });
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    _snapCtrl.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    _snapCtrl.stop();
    _snapStart = _dragPercent;
    _snapEnd = target;
    _snapCtrl.forward(from: 0.0);
  }

  Future<void> _nudgeHint() async {
    if (_triggered) return;
    _snapStart = 0.0;
    _snapEnd = 0.16;
    await _snapCtrl.forward(from: 0.0);
    if (!mounted || _triggered) return;
    _snapStart = _dragPercent;
    _snapEnd = 0.0;
    await _snapCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    const height = 64.0;
    const thumbSize = 54.0;
    const pad = 5.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxTravel =
            (constraints.maxWidth - thumbSize - pad * 2).clamp(1.0, double.infinity);
        final thumbOffset = pad + (maxTravel * _dragPercent);

        return GestureDetector(
          onTap: _nudgeHint,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              gradient: LinearGradient(
                colors: [
                  Midnight.red.withOpacity(0.22 + 0.35 * _dragPercent),
                  const Color(0xFF991B1B).withOpacity(0.26 + 0.35 * _dragPercent),
                ],
              ),
              border: Border.all(
                color: Midnight.red.withOpacity(0.55),
                width: 1.3,
              ),
              boxShadow: [
                BoxShadow(
                  color: Midnight.red.withOpacity(0.18 + 0.2 * _dragPercent),
                  blurRadius: 18,
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: (1.0 - _dragPercent * 1.4).clamp(0.0, 1.0),
                  child: AnimatedBuilder(
                    animation: _shimmerCtrl,
                    builder: (_, __) {
                      final shift = (_shimmerCtrl.value * 10) - 5;
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(width: 28),
                          Flexible(child: Text(
                            widget.label, textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Midnight.secondaryText,
                              letterSpacing: 0.3,
                            ),
                          )),
                          const SizedBox(width: 6),
                          Transform.translate(
                            offset: Offset(shift, 0),
                            child: const Icon(
                              Icons.double_arrow_rounded,
                              size: 16,
                              color: Midnight.muted,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Positioned(
                  left: thumbOffset,
                  child: GestureDetector(
                    onHorizontalDragStart: (_) => _snapCtrl.stop(),
                    onHorizontalDragUpdate: (details) {
                      if (_triggered) return;
                      setState(() {
                        _dragPercent =
                            (_dragPercent + details.delta.dx / maxTravel)
                                .clamp(0.0, 1.0);
                      });
                    },
                    onHorizontalDragEnd: (_) async {
                      if (_triggered) return;
                      if (_dragPercent >= 0.72) {
                        _triggered = true;
                        _animateTo(1.0);
                        await widget.onDismiss();
                        if (mounted) {
                          _triggered = false;
                          _animateTo(0.0);
                        }
                      } else {
                        _animateTo(0.0);
                      }
                    },
                    child: Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          colors: [Midnight.red, Color(0xFFDC2626)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Midnight.red.withOpacity(0.55),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.alarm_off_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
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
}
