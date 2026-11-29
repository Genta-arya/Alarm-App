import '../config/midnight_theme.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/alarm_model.dart';
import '../models/device_model.dart';
import '../models/ringtone_model.dart';
import '../services/firebase_service.dart';
import '../services/ringtone_service.dart';
import '../utils/alarm_validation.dart';
import '../utils/app_animations.dart';
import '../utils/app_toast.dart';
import 'ringtone_picker_screen.dart';

/// Rich alarm editor supporting custom ringtones, fade-in, snooze, anti-oversleep challenges, and Umum vs Per-Device targeting.
class AlarmEditorScreen extends StatefulWidget {
  final AlarmModel? existing;
  final List<DeviceModel> devices;
  final List<AlarmModel>? existingAlarms;

  const AlarmEditorScreen({
    super.key,
    this.existing,
    required this.devices,
    this.existingAlarms,
  });

  @override
  State<AlarmEditorScreen> createState() => _AlarmEditorScreenState();
}

class _AlarmEditorScreenState extends State<AlarmEditorScreen> {
  final _firebase = FirebaseService();
  final _ringtones = RingtoneService.instance;

  late TimeOfDay _time;
  late TextEditingController _labelCtrl;
  late Set<int> _repeatDays;
  late bool _isGlobal;
  late Set<String> _selectedDevices;
  late int _snoozeMinutes;
  late bool _vibrate;
  late String _soundName;
  late double _volume;
  late int _fadeInSeconds;
  late int _preAlarmMinutes;
  late String _groupTag;
  late String _dismissChallenge;
  late bool _autoDelete;
  late List<AlarmModel> _knownAlarms;
  bool _saving = false;

  static const _dayLabels = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
  static const _quickLabels = [
    'Bangun Pagi',
    'Subuh',
    'Kerja',
    'Meeting',
    'Olahraga',
    'Minum Obat',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _time = e != null
        ? TimeOfDay(hour: e.hour, minute: e.minute)
        : TimeOfDay.now();
    _labelCtrl = TextEditingController(text: e?.label ?? '');
    _repeatDays = Set<int>.from(e?.repeatDays ?? const []);
    _isGlobal = e?.isGlobal ?? true;
    _selectedDevices = Set<String>.from(e?.targetDeviceIds ?? const []);
    _snoozeMinutes = e?.snoozeMinutes ?? 5;
    _vibrate = e?.vibrate ?? true;
    _soundName = e?.soundName ?? 'morning_chime';
    _volume = e?.volume ?? 1.0;
    _fadeInSeconds = e?.fadeInSeconds ?? 10;
    _preAlarmMinutes = e?.preAlarmMinutes ?? 0;
    _groupTag = e?.groupTag ?? 'Umum';
    _dismissChallenge = e?.dismissChallenge ?? 'none';
    _autoDelete = e?.autoDelete ?? false;
    _knownAlarms = List<AlarmModel>.from(widget.existingAlarms ?? const []);
    if (widget.existingAlarms == null) {
      _firebase.fetchAlarmsOnce().then((list) {
        if (mounted) setState(() => _knownAlarms = list);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _ringtones.stopPreview();
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time,
    );
    if (picked != null) setState(() => _time = picked);
  }

  void _addMinutes(int delta) {
    final total = (_time.hour * 60 + _time.minute + delta) % (24 * 60);
    setState(() {
      _time = TimeOfDay(hour: total ~/ 60, minute: total % 60);
    });
  }

  Future<void> _pickRingtone() async {
    await _ringtones.stopPreview();
    if (!mounted) return;
    final picked = await Navigator.push<RingtoneItem>(
      context,
      SmoothPageRoute(
        builder: (_) => RingtonePickerScreen(
          selectedSoundId: _soundName,
          selectionMode: true,
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _soundName = picked.id);
    }
  }

  AlarmModel _buildDraftAlarm({String? id}) {
    final selectedRingtone = _ringtones.resolveRingtone(_soundName);
    return AlarmModel(
      id: id ?? widget.existing?.id ?? '__draft__',
      hour: _time.hour,
      minute: _time.minute,
      label:
          _labelCtrl.text.trim().isEmpty ? 'Alarm' : _labelCtrl.text.trim(),
      repeatDays: _repeatDays.toList()..sort(),
      isEnabled: widget.existing?.isEnabled ?? true,
      isGlobal: _isGlobal,
      targetDeviceIds: _isGlobal ? const [] : _selectedDevices.toList(),
      snoozeMinutes: _snoozeMinutes,
      vibrate: _vibrate,
      soundName: _soundName,
      customSoundLabel: selectedRingtone.name,
      volume: _volume,
      fadeInSeconds: _fadeInSeconds,
      preAlarmMinutes: _preAlarmMinutes,
      groupTag: _groupTag,
      dismissChallenge: _dismissChallenge,
      skipNextOnce: false,
      autoDelete: _autoDelete,
      lastDismissedAt: widget.existing?.lastDismissedAt,
      lastDismissedBy: widget.existing?.lastDismissedBy,
      updatedAt: DateTime.now(),
    );
  }

  AlarmValidationResult _currentValidation() {
    return AlarmValidation.validateAlarmSave(
      _buildDraftAlarm(),
      _knownAlarms,
    );
  }

  void _pickSuggestedFreeSlot() {
    final slot = AlarmValidation.findNextFreeSlot(
      baseHour: _time.hour,
      baseMinute: _time.minute,
      repeatDays: _repeatDays.toList()..sort(),
      isGlobal: _isGlobal,
      targetDeviceIds: _isGlobal ? const [] : _selectedDevices.toList(),
      existingAlarms: _knownAlarms,
      excludeId: widget.existing?.id,
    );
    if (slot != null) {
      setState(() => _time = TimeOfDay(hour: slot.hour, minute: slot.minute));
    }
  }

  Future<void> _save() async {
    if (!_isGlobal && _selectedDevices.isEmpty) {
      AppToast.warning(
        context,
        'Pilih minimal 1 device untuk alarm Per-Device',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final latestPool = _knownAlarms.isNotEmpty
          ? _knownAlarms
          : await _firebase.fetchAlarmsOnce();
      final alarm = _buildDraftAlarm(
        id: widget.existing?.id ?? const Uuid().v4(),
      );
      final validation = AlarmValidation.validateAlarmSave(alarm, latestPool);
      if (!validation.isValid) {
        if (mounted) {
          AppToast.warning(context, validation.errorMessage!);
        }
        return;
      }

      await _firebase.saveAlarm(alarm);
      if (mounted) {
        AppToast.success(
          context,
          'Alarm ${alarm.formattedTime} berhasil disimpan & disinkronkan',
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal menyimpan: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;
    final formatted =
        '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Alarm Baru' : 'Edit Alarm'),
        actions: [
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded, size: 18),
            label: const Text('Simpan'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 760;
          final leftSection = <Widget>[
          SceneEntrance(
            child: BouncyTap(
              onTap: _pickTime,
              pressedScale: 0.98,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                decoration: BoxDecoration(
                  gradient: Midnight.dialGradient,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: accent.withOpacity(0.45)),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withOpacity(0.16),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.9, end: 1.0).animate(
                            CurvedAnimation(
                              parent: anim,
                              curve: Curves.easeOutBack,
                            ),
                          ),
                          child: child,
                        ),
                      ),
                      child: Text(
                        formatted,
                        key: ValueKey(formatted),
                        style: const TextStyle(
                          fontFeatures: Midnight.digits, fontSize: 64,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -2,
                          height: 1.0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Ketuk jam untuk ubah waktu',
                      style: TextStyle(color: Midnight.secondaryText, fontSize: 12),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('+5 mnt'),
                          onPressed: () => _addMinutes(5),
                        ),
                        ActionChip(
                          label: const Text('+15 mnt'),
                          onPressed: () => _addMinutes(15),
                        ),
                        ActionChip(
                          label: const Text('+1 jam'),
                          onPressed: () => _addMinutes(60),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Builder(
            builder: (context) {
              final check = _currentValidation();
              if (check.isValid) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Midnight.amber.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Midnight.amber.withOpacity(0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Midnight.amber,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Jadwal Alarm Bentrok',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: Midnight.amber,
                              ),
                            ),
                          ),
                          if (check.conflictingAlarm != null)
                            TextButton(
                              onPressed: _pickSuggestedFreeSlot,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('Cari Jam Kosong'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        check.errorMessage ?? '',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Midnight.secondaryText,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          TextField(
            controller: _labelCtrl,
            decoration: const InputDecoration(
              labelText: 'Label Alarm',
              hintText: 'Contoh: Bangun Pagi',
              prefixIcon: Icon(Icons.label_outline_rounded),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _quickLabels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final text = _quickLabels[idx];
                return ActionChip(
                  label: Text(text, style: const TextStyle(fontSize: 12)),
                  onPressed: () => setState(() => _labelCtrl.text = text),
                );
              },
            ),
          ),
          const SizedBox(height: 22),
          const _SectionTitle(icon: Icons.repeat_rounded, title: 'Jadwal Ulang'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ActionChip(
                label: const Text('Setiap Hari'),
                onPressed: () =>
                    setState(() => _repeatDays = {1, 2, 3, 4, 5, 6, 7}),
              ),
              ActionChip(
                label: const Text('Hari Kerja'),
                onPressed: () => setState(() => _repeatDays = {1, 2, 3, 4, 5}),
              ),
              ActionChip(
                label: const Text('Akhir Pekan'),
                onPressed: () => setState(() => _repeatDays = {6, 7}),
              ),
              ActionChip(
                label: const Text('Sekali'),
                onPressed: () => setState(() => _repeatDays.clear()),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween, runSpacing: 4,
            children: List.generate(7, (idx) {
              final day = idx + 1;
              final selected = _repeatDays.contains(day);
              return GestureDetector(
                onTap: () {
                  setState(() {
                    if (selected) {
                      _repeatDays.remove(day);
                    } else {
                      _repeatDays.add(day);
                    }
                  });
                },
                child: AnimatedScale(
                  scale: selected ? 1.08 : 1.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutBack,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: selected ? Midnight.action : Midnight.surface,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected
                            ? accent
                            : Colors.white.withOpacity(0.12),
                      ),
                      boxShadow: selected
                          ? [
                              BoxShadow(
                                color: accent.withOpacity(0.4),
                                blurRadius: 10,
                              ),
                            ]
                          : const [],
                    ),
                    child: Center(
                      child: Text(
                        _dayLabels[idx],
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: selected ? Colors.white : Midnight.secondaryText,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
          ];
          final rightSection = <Widget>[
          const _SectionTitle(
            icon: Icons.music_note_rounded,
            title: 'Nada Dering & Audio',
          ),
          const SizedBox(height: 10),
          ValueListenableBuilder<List<RingtoneItem>>(
            valueListenable: _ringtones.customRingtones,
            builder: (context, _, __) {
              final current = _ringtones.resolveRingtone(_soundName);
              return ValueListenableBuilder<String?>(
                valueListenable: _ringtones.playingPreviewId,
                builder: (context, playingId, _) {
                  final isPlaying = playingId == current.id;
                  return Card(
                    child: ListTile(
                      onTap: _pickRingtone,
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: current.accentColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(current.icon, color: current.accentColor),
                      ),
                      title: Text(
                        current.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${current.category} • Ketuk untuk ganti / upload MP3',
                        style: const TextStyle(fontSize: 12, color: Midnight.secondaryText),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: () => _ringtones.togglePreview(current),
                            icon: Icon(
                              isPlaying
                                  ? Icons.stop_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                            tooltip: 'Preview Nada Dering',
                          ),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.volume_up_rounded, size: 20),
                      const SizedBox(width: 10),
                      const Text('Volume Alarm'),
                      const Spacer(),
                      Text(
                        '${(_volume * 100).round()}%',
                        style: TextStyle(
                          color: secondary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _volume,
                    min: 0.2,
                    max: 1.0,
                    divisions: 8,
                    onChanged: (v) => setState(() => _volume = v),
                  ),
                  const Divider(height: 8),
                  Row(
                    children: [
                      const Expanded(child: Text('Volume Naik Bertahap (Fade-In)')),
                      DropdownButton<int>(
                        value: _fadeInSeconds,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('Mati')),
                          DropdownMenuItem(value: 10, child: Text('10 detik')),
                          DropdownMenuItem(value: 20, child: Text('20 detik')),
                          DropdownMenuItem(value: 30, child: Text('30 detik')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _fadeInSeconds = v);
                        },
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Getar saat berbunyi'),
                    value: _vibrate,
                    onChanged: (val) => setState(() => _vibrate = val),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pre-Alarm Lembut (10 menit sebelumnya)'),
                    subtitle: const Text(
                      'Bunyikan nada lembut 10 menit sebelum alarm utama',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _preAlarmMinutes > 0,
                    onChanged: (val) =>
                        setState(() => _preAlarmMinutes = val ? 10 : 0),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          const _SectionTitle(
            icon: Icons.folder_outlined,
            title: 'Grup Alarm (Untuk Mode Libur)',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: ['Umum', 'Kerja', 'Tidur', 'Pribadi'].map((g) {
              return ChoiceChip(
                label: Text(g),
                selected: _groupTag == g,
                onSelected: (_) => setState(() => _groupTag = g),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),
          const _SectionTitle(
            icon: Icons.psychology_rounded,
            title: 'Snooze & Anti-Kesiangan',
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Durasi Snooze',
                    style: TextStyle(color: Midnight.secondaryText, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [5, 10, 15, 20, 30].map((m) {
                      return ChoiceChip(
                        label: Text('$m mnt'),
                        selected: _snoozeMinutes == m,
                        onSelected: (_) => setState(() => _snoozeMinutes = m),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Tantangan Mematikan Alarm',
                    style: TextStyle(color: Midnight.secondaryText, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'none',
                        label: Text('Normal'),
                        icon: Icon(Icons.touch_app_rounded),
                      ),
                      ButtonSegment(
                        value: 'math',
                        label: Text('Hitung'),
                        icon: Icon(Icons.calculate_rounded),
                      ),
                      ButtonSegment(
                        value: 'typing',
                        label: Text('Ketik'),
                        icon: Icon(Icons.keyboard_rounded),
                      ),
                    ],
                    selected: {_dismissChallenge},
                    onSelectionChanged: (val) =>
                        setState(() => _dismissChallenge = val.first),
                  ),
                  if (_repeatDays.isEmpty) ...[
                    const Divider(height: 20),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Hapus otomatis setelah berbunyi'),
                      value: _autoDelete,
                      onChanged: (val) => setState(() => _autoDelete = val),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          const _SectionTitle(
            icon: Icons.devices_rounded,
            title: 'Target Device (Sync Panel)',
          ),
          const SizedBox(height: 8),
          Card(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Alarm Umum (Semua Device)'),
                    subtitle: const Text(
                      'Berbunyi & berhenti serentak di semua device',
                    ),
                    value: _isGlobal,
                    onChanged: (val) => setState(() => _isGlobal = val),
                  ),
                  if (!_isGlobal) ...[
                    const Divider(height: 1),
                    if (widget.devices.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Belum ada device terdaftar.'),
                      )
                    else
                      ...widget.devices.map((d) {
                        return CheckboxListTile(
                          title: Text(d.displayName),
                          subtitle: Text(
                            d.deviceName,
                            style: const TextStyle(fontSize: 12),
                          ),
                          value: _selectedDevices.contains(d.deviceId),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedDevices.add(d.deviceId);
                              } else {
                                _selectedDevices.remove(d.deviceId);
                              }
                            });
                          },
                        );
                      }),
                  ],
                ],
              ),
            ),
          ),
          ];

          if (!isWide) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
              children: [
                ...leftSection,
                const SizedBox(height: 24),
                SceneEntrance(
                  delay: const Duration(milliseconds: 100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rightSection,
                  ),
                ),
              ],
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 48),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: leftSection,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: rightSection,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;

  const _SectionTitle({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.secondary),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
      ],
    );
  }
}
