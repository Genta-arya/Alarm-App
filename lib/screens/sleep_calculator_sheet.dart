import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../config/midnight_theme.dart';
import '../models/alarm_model.dart';
import '../services/firebase_service.dart';
import '../utils/alarm_validation.dart';
import '../utils/app_animations.dart';
import '../utils/app_modals.dart';
import '../utils/app_toast.dart';

/// Sleep Cycle Calculator (90-minute REM cycles) to suggest ideal bedtimes and create synced bedtime alarms.
class SleepCalculatorSheet extends StatefulWidget {
  final bool isTablet;
  final List<AlarmModel>? existingAlarms;

  const SleepCalculatorSheet({
    super.key,
    this.isTablet = false,
    this.existingAlarms,
  });

  @override
  State<SleepCalculatorSheet> createState() => _SleepCalculatorSheetState();
}

class _SleepCalculatorSheetState extends State<SleepCalculatorSheet> {
  final _firebase = FirebaseService();
  TimeOfDay _wakeTime = const TimeOfDay(hour: 5, minute: 30);
  bool _creating = false;

  List<({TimeOfDay bedtime, int cycles, String quality, Color color})>
      _computeSuggestions() {
    final wakeMinutes = _wakeTime.hour * 60 + _wakeTime.minute;
    // 15 minutes average time to fall asleep + N * 90 minutes cycle
    final configs = [
      (cycles: 6, quality: 'Optimal (9 jam)', color: Midnight.green),
      (cycles: 5, quality: 'Ideal (7.5 jam)', color: Midnight.blue),
      (cycles: 4, quality: 'Cukup (6 jam)', color: Midnight.amber),
    ];

    return configs.map((c) {
      var bedMins = (wakeMinutes - (c.cycles * 90) - 15) % (24 * 60);
      if (bedMins < 0) bedMins += 24 * 60;
      return (
        bedtime: TimeOfDay(hour: bedMins ~/ 60, minute: bedMins % 60),
        cycles: c.cycles,
        quality: c.quality,
        color: c.color,
      );
    }).toList();
  }

  Future<void> _createBedtimeReminder(TimeOfDay time, String quality) async {
    setState(() => _creating = true);
    try {
      final existing = widget.existingAlarms ?? await _firebase.fetchAlarmsOnce();
      final alarm = AlarmModel(
        id: const Uuid().v4(),
        hour: time.hour,
        minute: time.minute,
        label: 'Waktu Tidur ($quality)',
        repeatDays: const [1, 2, 3, 4, 5, 6, 7],
        isEnabled: true,
        isGlobal: true,
        targetDeviceIds: const [],
        soundName: 'zen_marimba',
        fadeInSeconds: 20,
        updatedAt: DateTime.now(),
      );
      final validation = AlarmValidation.validateAlarmSave(alarm, existing);
      if (!validation.isValid) {
        if (mounted) {
          AppToast.warning(context, validation.errorMessage!);
        }
        return;
      }
      await _firebase.saveAlarm(alarm);
      if (mounted) {
        Navigator.pop(context);
        AppToast.success(
          context,
          'Pengingat tidur ${alarm.formattedTime} dipasang untuk semua device!',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal memasang pengingat: $e');
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Widget _buildWakeTargetCard(String wakeFmt, {required bool tablet}) {
    return BouncyTap(
      onTap: () async {
        final picked = await showTimePicker(
          context: context,
          initialTime: _wakeTime,
        );
        if (picked != null) setState(() => _wakeTime = picked);
      },
      pressedScale: 0.98,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: tablet ? 20 : 18,
          vertical: tablet ? 18 : 14,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Midnight.accent.withOpacity(0.16),
              Midnight.raised,
            ],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Midnight.accent.withOpacity(0.42),
          ),
        ),
        child: tablet
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Target Bangun',
                        style: TextStyle(
                          color: Midnight.secondaryText,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Midnight.blue.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: Midnight.blue.withOpacity(0.35),
                          ),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit_rounded,
                                size: 13, color: Midnight.blue),
                            SizedBox(width: 5),
                            Text(
                              'Ubah Jam',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Midnight.blue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    child: Align(
                      key: ValueKey(wakeFmt),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        wakeFmt,
                        style: const TextStyle(
                          fontFeatures: Midnight.digits,
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                          color: Midnight.blue,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Termasuk estimasi 15 menit hingga terlelap + siklus tidur 90 menit.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Midnight.muted,
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  const Text(
                    'Target Bangun',
                    style:
                        TextStyle(color: Midnight.secondaryText, fontSize: 14),
                  ),
                  const Spacer(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.9, end: 1.0).animate(anim),
                        child: child,
                      ),
                    ),
                    child: Text(
                      wakeFmt,
                      key: ValueKey(wakeFmt),
                      style: const TextStyle(
                        fontFeatures: Midnight.digits,
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: Midnight.blue,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.edit_rounded,
                      size: 18, color: Midnight.muted),
                ],
              ),
      ),
    );
  }

  Widget _buildSuggestionList(
    List<({TimeOfDay bedtime, int cycles, String quality, Color color})>
        suggestions,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(suggestions.length, (i) {
        final s = suggestions[i];
        final tFmt =
            '${s.bedtime.hour.toString().padLeft(2, '0')}:${s.bedtime.minute.toString().padLeft(2, '0')}';
        return SceneEntrance(
          delay: Duration(milliseconds: 55 + i * 55),
          offsetY: 12,
          child: Padding(
            padding: EdgeInsets.only(bottom: i == suggestions.length - 1 ? 0 : 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              decoration: BoxDecoration(
                color: Midnight.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: s.color.withOpacity(0.38)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: Align(
                            key: ValueKey(tFmt),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              tFmt,
                              style: const TextStyle(
                                fontFeatures: Midnight.digits,
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${s.cycles} Siklus • ${s.quality}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: s.color,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(
                    onPressed: _creating
                        ? null
                        : () => _createBedtimeReminder(s.bedtime, s.quality),
                    child: const Text('Pasang Alarm'),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _computeSuggestions();
    final wakeFmt =
        '${_wakeTime.hour.toString().padLeft(2, '0')}:${_wakeTime.minute.toString().padLeft(2, '0')}';

    return AdaptiveModalSurface(
      isTablet: widget.isTablet,
      accentColor: Midnight.blue,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AdaptiveModalDragHandle(isTablet: widget.isTablet),
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.isTablet ? 24 : 20,
                widget.isTablet ? 20 : 14,
                widget.isTablet ? 18 : 14,
                14,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Midnight.blue.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Midnight.blue.withOpacity(0.32)),
                    ),
                    child: const Icon(
                      Icons.bedtime_rounded,
                      color: Midnight.blue,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kalkulator Siklus Tidur',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Rekomendasi jam tidur berbasis siklus REM 90 menit',
                          style: TextStyle(
                            fontSize: 12,
                            color: Midnight.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.isTablet ? 24 : 20,
                widget.isTablet ? 20 : 16,
                widget.isTablet ? 24 : 20,
                widget.isTablet ? 24 : 28,
              ),
              child: widget.isTablet
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Tentukan jam bangun yang diinginkan, lalu pilih salah satu jadwal tidur di samping untuk memasang pengingat serentak.',
                                style: TextStyle(
                                  color: Midnight.secondaryText,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                              const SizedBox(height: 14),
                              _buildWakeTargetCard(wakeFmt, tablet: true),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 7,
                          child: _buildSuggestionList(suggestions),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Hitung jam tidur terbaik berdasarkan siklus tidur 90 menit agar bangun lebih segar.',
                            style: TextStyle(
                              color: Midnight.secondaryText,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        _buildWakeTargetCard(wakeFmt, tablet: false),
                        const SizedBox(height: 16),
                        _buildSuggestionList(suggestions),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
