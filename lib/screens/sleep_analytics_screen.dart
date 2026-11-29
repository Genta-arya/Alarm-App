import '../config/midnight_theme.dart';
import 'package:flutter/material.dart';

import '../models/device_model.dart';
import '../models/sleep_log_model.dart';
import '../services/firebase_service.dart';
import '../services/sleep_tracking_service.dart';
import '../utils/app_animations.dart';
import '../utils/app_toast.dart';

/// Paired Bedtime/Wake-up scheduler, live multi-device sleep inference card, and 7-day sleep analytics chart.
class SleepAnalyticsScreen extends StatefulWidget {
  final List<DeviceModel> devices;
  final SleepGoalConfig goal;
  final List<SleepLogModel> logs;

  const SleepAnalyticsScreen({
    super.key,
    required this.devices,
    required this.goal,
    required this.logs,
  });

  @override
  State<SleepAnalyticsScreen> createState() => _SleepAnalyticsScreenState();
}

class _SleepAnalyticsScreenState extends State<SleepAnalyticsScreen> {
  final _sleepService = SleepTrackingService.instance;
  final _firebase = FirebaseService();

  late int _bedHour;
  late int _bedMinute;
  late int _wakeHour;
  late int _wakeMinute;
  late int _idleThreshold;
  late bool _autoTrack;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _syncFromWidgetGoal();
  }

  @override
  void didUpdateWidget(covariant SleepAnalyticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.goal.formattedBedtime != widget.goal.formattedBedtime ||
        oldWidget.goal.formattedWakeTime != widget.goal.formattedWakeTime) {
      _syncFromWidgetGoal();
    }
  }

  void _syncFromWidgetGoal() {
    _bedHour = widget.goal.bedtimeHour;
    _bedMinute = widget.goal.bedtimeMinute;
    _wakeHour = widget.goal.wakeHour;
    _wakeMinute = widget.goal.wakeMinute;
    _idleThreshold = widget.goal.idleThresholdMinutes;
    _autoTrack = widget.goal.autoTrackEnabled;
  }

  Future<void> _pickBedtime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _bedHour, minute: _bedMinute),
    );
    if (picked != null) {
      setState(() {
        _bedHour = picked.hour;
        _bedMinute = picked.minute;
      });
    }
  }

  Future<void> _pickWakeTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _wakeHour, minute: _wakeMinute),
    );
    if (picked != null) {
      setState(() {
        _wakeHour = picked.hour;
        _wakeMinute = picked.minute;
      });
    }
  }

  Future<void> _saveSchedule() async {
    setState(() => _saving = true);
    try {
      final cfg = widget.goal.copyWith(
        bedtimeHour: _bedHour,
        bedtimeMinute: _bedMinute,
        wakeHour: _wakeHour,
        wakeMinute: _wakeMinute,
        idleThresholdMinutes: _idleThreshold,
        autoTrackEnabled: _autoTrack,
      );
      await _sleepService.savePairedSleepSchedule(
        config: cfg,
        soundName: 'morning_chime',
      );
      if (mounted) {
        AppToast.success(
          context,
          'Alarm Tidur (${cfg.formattedBedtime}) & Bangun (${cfg.formattedWakeTime}) disinkronkan!',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal menyimpan jadwal tidur: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _markWokeUpNow() async {
    final latest = widget.logs.isNotEmpty ? widget.logs.first : null;
    await _sleepService.completeWakeUpSession(
      goal: widget.goal,
      devices: widget.devices,
      currentLog: latest,
    );
    if (mounted) {
      AppToast.success(context, 'Sesi tidur malam dicatat & dianalisis!');
    }
  }

  @override
  Widget build(BuildContext context) {
    final eval = _sleepService.evaluateDevices(
      goal: widget.goal,
      devices: widget.devices,
    );

    final bedFmt =
        '${_bedHour.toString().padLeft(2, '0')}:${_bedMinute.toString().padLeft(2, '0')}';
    final wakeFmt =
        '${_wakeHour.toString().padLeft(2, '0')}:${_wakeMinute.toString().padLeft(2, '0')}';

    final previewGoal = widget.goal.copyWith(
      bedtimeHour: _bedHour,
      bedtimeMinute: _bedMinute,
      wakeHour: _wakeHour,
      wakeMinute: _wakeMinute,
    );
    final targetHrs = (previewGoal.targetDurationMinutes / 60).toStringAsFixed(1);
    final targetCycles =
        (previewGoal.targetDurationMinutes / 90).toStringAsFixed(1);

    final completedLogs = widget.logs.where((l) => !l.isOngoing).toList();
    final avgScore = completedLogs.isEmpty
        ? 0
        : (completedLogs.map((e) => e.sleepScore).reduce((a, b) => a + b) /
                completedLogs.length)
            .round();
    final avgDurationMins = completedLogs.isEmpty
        ? 0
        : (completedLogs
                    .map((e) => e.actualDurationMinutes)
                    .reduce((a, b) => a + b) /
                completedLogs.length)
            .round();

    Color statusColor;
    IconData statusIcon;
    switch (eval.status) {
      case SleepInferenceStatus.likelyAsleep:
        statusColor = Midnight.green;
        statusIcon = Icons.bedtime_rounded;
        break;
      case SleepInferenceStatus.awakeDeviceActive:
        statusColor = Midnight.amber;
        statusIcon = Icons.phonelink_ring_rounded;
        break;
      case SleepInferenceStatus.idleWaitingThreshold:
        statusColor = Midnight.blue;
        statusIcon = Icons.hourglass_bottom_rounded;
        break;
      case SleepInferenceStatus.outsideWindow:
        statusColor = Midnight.accent;
        statusIcon = Icons.nights_stay_rounded;
        break;
    }

    final statusCard = Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    statusColor.withOpacity(0.22),
                    Midnight.surface,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: statusColor.withOpacity(0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      BreathingFloat(
                        floatDistance: 2.5,
                        scaleDelta: 0.05,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: statusColor.withOpacity(0.18),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: statusColor.withOpacity(0.35),
                                blurRadius: 14,
                              ),
                            ],
                          ),
                          child: Icon(statusIcon, color: statusColor, size: 22),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              eval.headline,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              eval.detail,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Midnight.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: widget.devices
                        .where((d) => d.platform == 'android')
                        .map((d) {
                      final now = DateTime.now();
                      final activeNow = d.isEffectivelyScreenOn(now: now);
                      final offline = d.isOffline(now: now);
                      final lastSeen = d.lastActiveAt ?? d.lastSeen;
                      final minsAgo =
                          now.difference(lastSeen).inMinutes.clamp(0, 99999);
                      final chipText = activeNow
                          ? '${d.displayName}: Layar Aktif'
                          : offline
                              ? '${d.displayName}: Offline (${d.formatLastSeen(now: now)})'
                              : '${d.displayName}: Diam ${minsAgo}m';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.28),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: activeNow
                                ? Midnight.amber.withOpacity(0.45)
                                : Colors.white12,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              activeNow
                                  ? Icons.screen_lock_portrait_rounded
                                  : offline
                                      ? Icons.power_settings_new_rounded
                                      : Icons.bedtime_outlined,
                              size: 13,
                              color: activeNow
                                  ? Midnight.amber
                                  : offline
                                      ? Midnight.muted
                                      : Midnight.mint,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              chipText,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  if (eval.status != SleepInferenceStatus.outsideWindow) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _markWokeUpNow,
                        icon: const Icon(Icons.wb_sunny_outlined, size: 18),
                        label: const Text('Catat Bangun & Hitung Skor Tidur'),
                      ),
                    ),
                  ],
                ],
              ),
            );

    final scheduleCard = Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 18,
                          color: Midnight.blue,
                        ),
                        SizedBox(width: 8),
                        Expanded(child: Text(
                          'Jadwal Tidur & Bangun (Sync 3 Device)',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        )),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Target durasi $targetHrs jam ($targetCycles siklus REM 90 mnt)',
                      style: const TextStyle(color: Midnight.secondaryText, fontSize: 12.5),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _TimeTile(
                            label: 'Jam Tidur',
                            time: bedFmt,
                            icon: Icons.bedtime_rounded,
                            color: Midnight.lavender,
                            onTap: _pickBedtime,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _TimeTile(
                            label: 'Jam Bangun',
                            time: wakeFmt,
                            icon: Icons.wb_sunny_rounded,
                            color: Midnight.blue,
                            onTap: _pickWakeTime,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Deteksi tidur otomatis saat semua HP diam:',
                            style: TextStyle(fontSize: 12.5, color: Midnight.secondaryText),
                          ),
                        ),
                        DropdownButton<int>(
                          value: _idleThreshold,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(value: 15, child: Text('15 mnt')),
                            DropdownMenuItem(value: 20, child: Text('20 mnt')),
                            DropdownMenuItem(value: 30, child: Text('30 mnt')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _idleThreshold = v);
                          },
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Aktifkan Pelacakan Tidur Multi-Device'),
                      subtitle: const Text(
                        'Menggabungkan aktivitas layar & buka kunci dari seluruh HP',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: _autoTrack,
                      onChanged: (v) async {
                        setState(() => _autoTrack = v);
                        await _firebase.saveSleepGoal(
                          widget.goal.copyWith(autoTrackEnabled: v),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _saveSchedule,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync_rounded),
                        label: const Text('Pasang Alarm Tidur & Bangun'),
                      ),
                    ),
                  ],
                ),
              ),
            );

    final metricsRow = Row(
              children: [
                Expanded(
                  child: _MetricCard(
                    title: 'Rata-Rata Skor',
                    value: completedLogs.isEmpty ? '--' : '$avgScore/100',
                    subtitle: avgScore >= 80
                        ? 'Kualitas Baik'
                        : (completedLogs.isEmpty ? 'Belum ada data' : 'Perlu ditingkatkan'),
                    color: Midnight.green,
                    icon: Icons.insights_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricCard(
                    title: 'Rata-Rata Durasi',
                    value: completedLogs.isEmpty
                        ? '--'
                        : '${avgDurationMins ~/ 60}j ${avgDurationMins % 60}m',
                    subtitle: completedLogs.isEmpty
                        ? 'Mulai malam ini'
                        : '${SleepLogModel.computeCycles(avgDurationMins)} siklus',
                    color: Midnight.blue,
                    icon: Icons.timelapse_rounded,
                  ),
                ),
              ],
            );

    final chartCard = Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Analisis Tidur 7 Malam Terakhir',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 160,
                      child: widget.logs.isEmpty
                          ? const Center(
                              child: Text(
                                'Grafik akan terisi otomatis setelah sesi tidur malam tercatat.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Midnight.muted,
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : _SleepBarChart(
                              logs: widget.logs.take(7).toList().reversed.toList(),
                              targetMinutes: previewGoal.targetDurationMinutes,
                            ),
                    ),
                  ],
                ),
              ),
            );

    final logItems = widget.logs.take(5).map((log) {
                final dur = log.actualDurationMinutes;
                final durText = '${dur ~/ 60}j ${dur % 60}m';
                final sleepAt = log.actualFellAsleepAt;
                final sleepStr = sleepAt != null
                    ? '${sleepAt.hour.toString().padLeft(2, '0')}:${sleepAt.minute.toString().padLeft(2, '0')}'
                    : '--:--';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            Midnight.accent.withOpacity(0.18),
                        child: Text(
                          '${log.sleepScore}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Midnight.accent,
                          ),
                        ),
                      ),
                      title: Text('${log.dateKey} • $durText (${log.cyclesCompleted} siklus)'),
                      subtitle: Text(
                        'Tidur $sleepStr • Gangguan layar: ${log.interruptionCount}x${log.isOngoing ? " • Sedang berjalan" : ""}',
                        style: const TextStyle(fontSize: 12, color: Midnight.secondaryText),
                      ),
                    ),
                  ),
                );
              }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 720;
        if (!isWide) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
            children: [
              SceneEntrance(child: statusCard),
              const SizedBox(height: 18),
              SceneEntrance(
                delay: const Duration(milliseconds: 70),
                child: scheduleCard,
              ),
              const SizedBox(height: 18),
              SceneEntrance(
                delay: const Duration(milliseconds: 130),
                child: metricsRow,
              ),
              const SizedBox(height: 16),
              SceneEntrance(
                delay: const Duration(milliseconds: 180),
                child: chartCard,
              ),
              if (logItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                SceneEntrance(
                  delay: const Duration(milliseconds: 220),
                  child: Text(
                    'Catatan Tidur Terbaru',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                ...List.generate(
                  logItems.length,
                  (i) => SceneEntrance(
                    delay: Duration(milliseconds: 240 + i * 45),
                    child: logItems[i],
                  ),
                ),
              ],
            ],
          );
        }

        final targetMetricCard = _MetricCard(
          title: 'Target Tidur',
          value: '$targetHrs jam',
          subtitle: '$targetCycles siklus REM',
          color: Midnight.lavender,
          icon: Icons.bedtime_rounded,
        );

        final wideMetricsRow = Row(
          children: [
            Expanded(
              child: _MetricCard(
                title: 'Rata-Rata Skor',
                value: completedLogs.isEmpty ? '--' : '$avgScore/100',
                subtitle: avgScore >= 80
                    ? 'Kualitas Baik'
                    : (completedLogs.isEmpty
                        ? 'Belum ada data'
                        : 'Perlu ditingkatkan'),
                color: Midnight.green,
                icon: Icons.insights_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MetricCard(
                title: 'Rata-Rata Durasi',
                value: completedLogs.isEmpty
                    ? '--'
                    : '${avgDurationMins ~/ 60}j ${avgDurationMins % 60}m',
                subtitle: completedLogs.isEmpty
                    ? 'Mulai malam ini'
                    : '${SleepLogModel.computeCycles(avgDurationMins)} siklus',
                color: Midnight.blue,
                icon: Icons.timelapse_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: targetMetricCard),
          ],
        );

        final twoColLogs = constraints.maxWidth >= 1040;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      children: [
                        SceneEntrance(child: statusCard),
                        const SizedBox(height: 16),
                        SceneEntrance(
                          delay: const Duration(milliseconds: 70),
                          child: scheduleCard,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SceneEntrance(
                          delay: const Duration(milliseconds: 40),
                          child: wideMetricsRow,
                        ),
                        const SizedBox(height: 16),
                        SceneEntrance(
                          delay: const Duration(milliseconds: 100),
                          child: chartCard,
                        ),
                        if (logItems.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          SceneEntrance(
                            delay: const Duration(milliseconds: 140),
                            child: Text(
                              'Catatan Tidur Terbaru',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (twoColLogs)
                            LayoutBuilder(
                              builder: (_, box) {
                                final itemW = (box.maxWidth - 12) / 2;
                                return Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: logItems
                                      .map((w) => SizedBox(width: itemW, child: w))
                                      .toList(),
                                );
                              },
                            )
                          else
                            ...logItems,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TimeTile extends StatelessWidget {
  final String label;
  final String time;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _TimeTile({
    required this.label,
    required this.time,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BouncyTap(
      onTap: onTap,
      pressedScale: 0.95,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withOpacity(0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: TextStyle(fontSize: 12, color: color))),
              ],
            ),
            const SizedBox(height: 6),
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
                time,
                key: ValueKey(time),
                style: const TextStyle(
                  fontFeatures: Midnight.digits, fontSize: 28,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final Color color;
  final IconData icon;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 12, color: Midnight.secondaryText),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(fontSize: 11.5, color: color)),
          ],
        ),
      ),
    );
  }
}

class _SleepBarChart extends StatelessWidget {
  final List<SleepLogModel> logs;
  final int targetMinutes;

  const _SleepBarChart({required this.logs, required this.targetMinutes});

  @override
  Widget build(BuildContext context) {
    final maxMinutes = [
      targetMinutes.toDouble(),
      ...logs.map((e) => e.actualDurationMinutes.toDouble()),
      540.0,
    ].reduce((a, b) => a > b ? a : b);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: logs.map((log) {
        final mins = log.actualDurationMinutes.toDouble();
        final frac = (mins / maxMinutes).clamp(0.05, 1.0);
        final shortDate =
            log.dateKey.length >= 10 ? log.dateKey.substring(8, 10) : log.dateKey;
        final color = log.sleepScore >= 80
            ? Midnight.green
            : log.sleepScore >= 60
                ? Midnight.blue
                : Midnight.amber;

        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '${(mins / 60).toStringAsFixed(1)}j',
                  style: const TextStyle(fontSize: 10.5, color: Midnight.secondaryText),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0.05, end: frac),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.easeOutCubic,
                    builder: (_, animatedFrac, child) => FractionallySizedBox(
                      heightFactor: animatedFrac,
                      child: child,
                    ),
                    child: Container(
                      width: 24,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [color, color.withOpacity(0.45)],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: color.withOpacity(0.28),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Tgl $shortDate',
                  style: const TextStyle(fontSize: 10.5, color: Midnight.muted),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}
