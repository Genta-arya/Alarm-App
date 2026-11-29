import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/midnight_theme.dart';
import '../models/alarm_history_model.dart';
import '../services/firebase_service.dart';
import '../utils/app_animations.dart';
import '../utils/app_modals.dart';

/// Modal sheet displaying synced alarm dismiss, snooze, and remote ping history across all devices.
class AlarmHistorySheet extends StatelessWidget {
  final bool isTablet;

  const AlarmHistorySheet({super.key, this.isTablet = false});

  Widget _buildHistoryCard(AlarmHistoryModel item, int idx) {
    final timeStr =
        '${item.createdAt.hour.toString().padLeft(2, '0')}:${item.createdAt.minute.toString().padLeft(2, '0')}';
    final Color color;
    final IconData icon;
    switch (item.action) {
      case 'snooze':
        color = Midnight.amber;
        icon = Icons.snooze_rounded;
        break;
      case 'ping':
        color = Midnight.blue;
        icon = Icons.phonelink_ring_rounded;
        break;
      default:
        color = Midnight.green;
        icon = Icons.alarm_off_rounded;
    }

    return SceneEntrance(
      delay: Duration(milliseconds: (idx * 35).clamp(0, 220)),
      offsetY: 12,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Midnight.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Midnight.outline),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withOpacity(0.16),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: color.withOpacity(0.32)),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${item.scheduledTime} • ${item.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${item.actionLabel} oleh ${item.deviceName} • $timeStr',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Midnight.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firebase = FirebaseService();
    final screenH = MediaQuery.sizeOf(context).height;
    final modalHeight = isTablet
        ? math.min(screenH * 0.78, 660.0)
        : screenH * 0.70;

    return AdaptiveModalSurface(
      isTablet: isTablet,
      accentColor: Midnight.blue,
      height: modalHeight,
      child: Column(
        children: [
          AdaptiveModalDragHandle(isTablet: isTablet),
          Padding(
            padding: EdgeInsets.fromLTRB(
              isTablet ? 24 : 20,
              isTablet ? 20 : 14,
              isTablet ? 18 : 14,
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
                    Icons.history_rounded,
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
                        'Riwayat Aktivitas Alarm',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Aktivitas matikan, tunda & panggil perangkat lintas device',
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
          Expanded(
            child: StreamBuilder<List<AlarmHistoryModel>>(
              stream: firebase.watchHistory(),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snap.data ?? const [];
                if (items.isEmpty) {
                  return const Center(
                    child: Text(
                      'Belum ada riwayat alarm.',
                      style: TextStyle(color: Midnight.muted),
                    ),
                  );
                }

                if (!isTablet) {
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) => _buildHistoryCard(items[idx], idx),
                  );
                }

                final rowCount = (items.length / 2).ceil();
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                  itemCount: rowCount,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (_, rowIdx) {
                    final leftIdx = rowIdx * 2;
                    final rightIdx = leftIdx + 1;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildHistoryCard(items[leftIdx], leftIdx),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: rightIdx < items.length
                              ? _buildHistoryCard(items[rightIdx], rightIdx)
                              : const SizedBox.shrink(),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
