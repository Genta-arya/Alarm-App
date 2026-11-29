import '../config/midnight_theme.dart';
import 'package:flutter/material.dart';

import '../models/ringtone_model.dart';
import '../services/firebase_service.dart';
import '../services/ringtone_service.dart';
import '../utils/app_animations.dart';
import '../utils/app_toast.dart';

/// Reusable ringtone browser, Cloudinary uploader, animated wave preview, and picker.
class RingtonePickerScreen extends StatefulWidget {
  final String? selectedSoundId;
  final bool selectionMode;

  const RingtonePickerScreen({
    super.key,
    this.selectedSoundId,
    this.selectionMode = true,
  });

  @override
  State<RingtonePickerScreen> createState() => _RingtonePickerScreenState();
}

class _RingtonePickerScreenState extends State<RingtonePickerScreen> {
  final _ringtones = RingtoneService.instance;
  final _firebase = FirebaseService();
  String _selectedCategory = 'Semua';
  bool _importing = false;

  static const _categories = [
    'Semua',
    'Kustom',
    'Lembut',
    'Klasik',
    'Modern',
    'Santai',
    'Tegas',
    'Enerjik',
  ];

  @override
  void dispose() {
    if (widget.selectionMode) {
      _ringtones.stopPreview();
    }
    super.dispose();
  }

  Future<void> _importFromDevice() async {
    setState(() => _importing = true);
    try {
      final imported = await _ringtones.importAndUploadRingtone();
      if (imported != null) {
        if (imported.isSyncedToCloud) {
          await _firebase.saveCustomRingtone(imported);
        }
        if (mounted) {
          AppToast.success(
            context,
            'Nada dering "${imported.name}" diupload ke Cloudinary & dibackup lokal',
          );
          if (widget.selectionMode) {
            await _ringtones.stopPreview();
            if (mounted) Navigator.pop(context, imported);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Gagal mengimpor/upload audio: $e');
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _deleteCustom(RingtoneItem item) async {
    await _ringtones.deleteCustomRingtone(item.id);
    await _firebase.deleteCustomRingtone(item.id);
    if (mounted) {
      AppToast.info(context, 'Nada dering "${item.name}" dihapus');
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = ValueListenableBuilder<List<RingtoneItem>>(
      valueListenable: _ringtones.customRingtones,
      builder: (context, customList, _) {
        final all = [...customList, ...RingtoneItem.builtInRingtones];
        final filtered = _selectedCategory == 'Semua'
            ? all
            : all.where((r) => r.category == _selectedCategory).toList();

        return ValueListenableBuilder<String?>(
          valueListenable: _ringtones.playingPreviewId,
          builder: (context, playingId, _) {
            final uploadCard = BouncyTap(
              onTap: _importing ? null : _importFromDevice,
              pressedScale: 0.98,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Midnight.accent.withOpacity(0.24),
                      Midnight.pink.withOpacity(0.16),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Midnight.accent.withOpacity(0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: Midnight.accent.withOpacity(0.25),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: _importing
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(
                              Icons.library_music_rounded,
                              color: Colors.white,
                            ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _importing
                                ? 'Mengunggah ke Cloudinary...'
                                : 'Tambah Nada Dering Sendiri',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Pilih MP3/WAV/M4A — upload ke Cloudinary & otomatis backup lokal di semua device',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Midnight.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.add_circle_outline_rounded),
                  ],
                ),
              ),
            );

            final playingItem = playingId == null
                ? null
                : all.where((r) => r.id == playingId).firstOrNull;

            final studioStatusCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Midnight.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: playingItem != null
                      ? Midnight.pink.withOpacity(0.45)
                      : Midnight.outline.withOpacity(0.75),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: (playingItem != null
                              ? Midnight.pink
                              : Midnight.blue)
                          .withOpacity(0.18),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      playingItem != null
                          ? Icons.graphic_eq_rounded
                          : Icons.queue_music_rounded,
                      color: playingItem != null
                          ? Midnight.pink
                          : Midnight.blue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          playingItem != null
                              ? 'Sedang Memutar'
                              : 'Koleksi Nada Dering',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Midnight.muted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          playingItem != null
                              ? playingItem.name
                              : '${all.length} Nada • ${customList.length} Kustom',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Midnight.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (playingItem != null)
                    IconButton(
                      tooltip: 'Hentikan Preview',
                      onPressed: _ringtones.stopPreview,
                      icon: const Icon(
                        Icons.stop_circle_rounded,
                        color: Midnight.pink,
                      ),
                    ),
                ],
              ),
            );

            return LayoutBuilder(
              builder: (context, constraints) {
                final isTablet = constraints.maxWidth >= 720;
                final cols = constraints.maxWidth >= 980
                    ? 3
                    : constraints.maxWidth >= 620
                        ? 2
                        : 1;

                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1240),
                    child: Column(
                      children: [
                        SceneEntrance(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              isTablet ? 24 : 16,
                              isTablet ? 16 : 12,
                              isTablet ? 24 : 16,
                              10,
                            ),
                            child: isTablet
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(flex: 6, child: uploadCard),
                                        const SizedBox(width: 14),
                                        Expanded(
                                            flex: 4, child: studioStatusCard),
                                      ],
                                    ),
                                  )
                                : uploadCard,
                          ),
                        ),
                        SceneEntrance(
                          delay: const Duration(milliseconds: 70),
                          offsetY: 10,
                          child: SizedBox(
                            height: 46,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet ? 24 : 16,
                              ),
                              itemCount: _categories.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (context, idx) {
                                final cat = _categories[idx];
                                final selected = cat == _selectedCategory;
                                final count = cat == 'Semua'
                                    ? all.length
                                    : all
                                        .where((r) => r.category == cat)
                                        .length;
                                return ChoiceChip(
                                  label: Text(
                                    isTablet ? '$cat ($count)' : cat,
                                  ),
                                  selected: selected,
                                  onSelected: (_) =>
                                      setState(() => _selectedCategory = cat),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: filtered.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Belum ada nada dering di kategori ini',
                                    style: TextStyle(color: Midnight.muted),
                                  ),
                                )
                              : cols == 1
                                  ? ListView.separated(
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        4,
                                        16,
                                        widget.selectionMode ? 24 : 120,
                                      ),
                                      itemCount: filtered.length,
                                      separatorBuilder: (_, __) =>
                                          const SizedBox(height: 10),
                                      itemBuilder: (_, idx) =>
                                          _buildRingtoneCard(
                                              filtered[idx], idx, playingId),
                                    )
                                  : GridView.builder(
                                      padding: EdgeInsets.fromLTRB(
                                        isTablet ? 24 : 16,
                                        4,
                                        isTablet ? 24 : 16,
                                        widget.selectionMode ? 24 : 110,
                                      ),
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: cols,
                                        mainAxisSpacing: 14,
                                        crossAxisSpacing: 14,
                                        mainAxisExtent: 98 *
                                            MediaQuery.textScalerOf(context)
                                                .scale(1)
                                                .clamp(1.0, 3.0),
                                      ),
                                      itemCount: filtered.length,
                                      itemBuilder: (_, idx) =>
                                          _buildRingtoneCard(
                                              filtered[idx], idx, playingId),
                                    ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );

    if (!widget.selectionMode) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pilih Nada Dering'),
      ),
      body: body,
    );
  }

  Widget _buildRingtoneCard(
    RingtoneItem item,
    int idx,
    String? playingId,
  ) {
    final isPlaying = playingId == item.id;
    final isSelected = widget.selectedSoundId == item.id;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 220 + (idx * 35).clamp(0, 260)),
      curve: Curves.easeOutCubic,
      builder: (_, val, child) => Opacity(
        opacity: val,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - val)),
          child: child,
        ),
      ),
      child: Card(
        color: isSelected ? const Color(0xFF29233D) : Midnight.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isSelected
                ? Midnight.lavender
                : isPlaying
                    ? item.accentColor.withOpacity(0.6)
                    : Colors.white.withOpacity(0.07),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Center(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 6,
            ),
            onTap: widget.selectionMode
                ? () {
                    _ringtones.stopPreview();
                    Navigator.pop(context, item);
                  }
                : () => _ringtones.togglePreview(item),
            leading: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: item.accentColor.withOpacity(0.18),
                borderRadius: BorderRadius.circular(14),
              ),
              child: isPlaying
                  ? _AnimatedWaveBars(color: item.accentColor)
                  : Icon(item.icon, color: item.accentColor),
            ),
            title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(item.category, style: const TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: Midnight.lavender)),
                Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Midnight.secondaryText)),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton.filledTonal(
                  onPressed: () => _ringtones.togglePreview(item),
                  style: IconButton.styleFrom(
                    backgroundColor: isPlaying
                        ? Midnight.blue.withOpacity(0.18)
                        : Colors.white.withOpacity(0.06),
                  ),
                  icon: Icon(
                    isPlaying ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    color: isPlaying ? Midnight.blue : Midnight.ink,
                  ),
                  tooltip: isPlaying ? 'Berhenti' : 'Preview',
                ),
                if (item.isCustom)
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Midnight.rose,
                    ),
                    onPressed: () => _deleteCustom(item),
                  ),
                if (widget.selectionMode && isSelected)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: Midnight.ink,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedWaveBars extends StatefulWidget {
  final Color color;

  const _AnimatedWaveBars({required this.color});

  @override
  State<_AnimatedWaveBars> createState() => _AnimatedWaveBarsState();
}

class _AnimatedWaveBarsState extends State<_AnimatedWaveBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final v = _ctrl.value;
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _bar(8 + 12 * v),
            const SizedBox(width: 3),
            _bar(20 - 10 * v),
            const SizedBox(width: 3),
            _bar(10 + 14 * (1 - v)),
          ],
        );
      },
    );
  }

  Widget _bar(double height) {
    return Container(
      width: 3.5,
      height: height,
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
