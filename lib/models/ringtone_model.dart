import 'package:flutter/material.dart';

/// Represents a built-in or user-uploaded alarm ringtone (backed by Cloudinary + local offline backup).
class RingtoneItem {
  final String id;
  final String name;
  final String subtitle;
  final String category;
  final bool isCustom;
  final String? assetPath; // e.g. 'sounds/morning_chime.wav'
  final String? rawResName; // e.g. 'morning_chime' in android res/raw
  final String? localFilePath; // Local offline backup path on this device
  final String? cloudUrl; // Hosted Cloudinary URL for multi-device sync
  final String? cloudinaryPublicId;
  final String? fileExtension;
  final Color accentColor;
  final IconData icon;

  const RingtoneItem({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.category,
    this.isCustom = false,
    this.assetPath,
    this.rawResName,
    this.localFilePath,
    this.cloudUrl,
    this.cloudinaryPublicId,
    this.fileExtension,
    this.accentColor = const Color(0xFF7C5CFF),
    this.icon = Icons.music_note_rounded,
  });

  bool get isSyncedToCloud => cloudUrl != null && cloudUrl!.isNotEmpty;

  RingtoneItem copyWith({
    String? name,
    String? subtitle,
    String? localFilePath,
    String? cloudUrl,
    String? cloudinaryPublicId,
    String? fileExtension,
  }) {
    return RingtoneItem(
      id: id,
      name: name ?? this.name,
      subtitle: subtitle ?? this.subtitle,
      category: category,
      isCustom: isCustom,
      assetPath: assetPath,
      rawResName: rawResName,
      localFilePath: localFilePath ?? this.localFilePath,
      cloudUrl: cloudUrl ?? this.cloudUrl,
      cloudinaryPublicId: cloudinaryPublicId ?? this.cloudinaryPublicId,
      fileExtension: fileExtension ?? this.fileExtension,
      accentColor: accentColor,
      icon: icon,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'subtitle': subtitle,
        'category': category,
        'isCustom': isCustom,
        'localFilePath': localFilePath,
        'cloudUrl': cloudUrl,
        'cloudinaryPublicId': cloudinaryPublicId,
        'fileExtension': fileExtension,
      };

  /// Cloud metadata written to Firestore (excludes device-specific localFilePath).
  Map<String, dynamic> toCloudMap() => {
        'id': id,
        'name': name,
        'subtitle': subtitle,
        'category': category,
        'isCustom': true,
        'cloudUrl': cloudUrl,
        'cloudinaryPublicId': cloudinaryPublicId,
        'fileExtension': fileExtension,
      };

  factory RingtoneItem.fromJson(Map<String, dynamic> json) {
    return RingtoneItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Custom Audio',
      subtitle: json['subtitle'] as String? ?? 'Nada Dering Kustom',
      category: json['category'] as String? ?? 'Kustom',
      isCustom: true,
      localFilePath: json['localFilePath'] as String?,
      cloudUrl: json['cloudUrl'] as String?,
      cloudinaryPublicId: json['cloudinaryPublicId'] as String?,
      fileExtension: json['fileExtension'] as String?,
      accentColor: const Color(0xFFEC4899),
      icon: Icons.audio_file_rounded,
    );
  }

  static const List<RingtoneItem> builtInRingtones = [
    RingtoneItem(
      id: 'morning_chime',
      name: 'Morning Chime',
      subtitle: 'Melodi harpa lembut & harmonis',
      category: 'Lembut',
      assetPath: 'sounds/morning_chime.wav',
      rawResName: 'morning_chime',
      accentColor: Color(0xFF38BDF8),
      icon: Icons.wb_twilight_rounded,
    ),
    RingtoneItem(
      id: 'classic_bell',
      name: 'Classic Twin Bell',
      subtitle: 'Lonceng jam beker klasik lantang',
      category: 'Klasik',
      assetPath: 'sounds/classic_bell.wav',
      rawResName: 'classic_bell',
      accentColor: Color(0xFFF59E0B),
      icon: Icons.notifications_active_rounded,
    ),
    RingtoneItem(
      id: 'digital_pulse',
      name: 'Digital Pulse',
      subtitle: 'Beep jam digital modern 4-ketukan',
      category: 'Modern',
      assetPath: 'sounds/digital_pulse.wav',
      rawResName: 'digital_pulse',
      accentColor: Color(0xFF7C5CFF),
      icon: Icons.watch_rounded,
    ),
    RingtoneItem(
      id: 'zen_marimba',
      name: 'Zen Marimba',
      subtitle: 'Ketukan kayu marimba santai',
      category: 'Santai',
      assetPath: 'sounds/zen_marimba.wav',
      rawResName: 'zen_marimba',
      accentColor: Color(0xFF10B981),
      icon: Icons.spa_rounded,
    ),
    RingtoneItem(
      id: 'radar_alert',
      name: 'Radar Alert',
      subtitle: 'Nada naik tegas untuk bangun cepat',
      category: 'Tegas',
      assetPath: 'sounds/radar_alert.wav',
      rawResName: 'radar_alert',
      accentColor: Color(0xFFFB7185),
      icon: Icons.radar_rounded,
    ),
    RingtoneItem(
      id: 'crystal_arp',
      name: 'Crystal Arpeggio',
      subtitle: 'Arpeggio kristal jernih & cerah',
      category: 'Lembut',
      assetPath: 'sounds/crystal_arp.wav',
      rawResName: 'crystal_arp',
      accentColor: Color(0xFF22D3EE),
      icon: Icons.auto_awesome_rounded,
    ),
    RingtoneItem(
      id: 'piano_dawn',
      name: 'Piano Dawn',
      subtitle: 'Progresi akor piano elektrik hangat',
      category: 'Santai',
      assetPath: 'sounds/piano_dawn.wav',
      rawResName: 'piano_dawn',
      accentColor: Color(0xFFA78BFA),
      icon: Icons.piano_rounded,
    ),
    RingtoneItem(
      id: 'retro_arcade',
      name: 'Retro Arcade',
      subtitle: 'Fanfare 8-bit penuh energi',
      category: 'Enerjik',
      assetPath: 'sounds/retro_arcade.wav',
      rawResName: 'retro_arcade',
      accentColor: Color(0xFFF472B6),
      icon: Icons.videogame_asset_rounded,
    ),
    RingtoneItem(
      id: 'cosmic_beacon',
      name: 'Cosmic Beacon',
      subtitle: 'Sinyal luar angkasa futuristik',
      category: 'Modern',
      assetPath: 'sounds/cosmic_beacon.wav',
      rawResName: 'cosmic_beacon',
      accentColor: Color(0xFF60A5FA),
      icon: Icons.satellite_alt_rounded,
    ),
    RingtoneItem(
      id: 'urgent_siren',
      name: 'Urgent Siren',
      subtitle: 'Nada keras anti-kesiangan',
      category: 'Tegas',
      assetPath: 'sounds/urgent_siren.wav',
      rawResName: 'urgent_siren',
      accentColor: Color(0xFFEF4444),
      icon: Icons.campaign_rounded,
    ),
  ];

  static RingtoneItem findById(
    String id, {
    List<RingtoneItem> customList = const [],
  }) {
    for (final item in customList) {
      if (item.id == id) return item;
    }
    for (final item in builtInRingtones) {
      if (item.id == id) return item;
    }
    return builtInRingtones.first;
  }
}
