import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/ringtone_model.dart';
import 'cloudinary_service.dart';

/// Manages built-in ringtones, Cloudinary cloud upload, local offline backups, and Web/Android preview playback.
class RingtoneService {
  RingtoneService._();
  static final RingtoneService instance = RingtoneService._();

  static const _prefsKey = 'sync_alarm_custom_ringtones_v2';

  final AudioPlayer _previewPlayer = AudioPlayer();
  final AudioPlayer _alarmPlayer = AudioPlayer();

  final ValueNotifier<String?> playingPreviewId = ValueNotifier<String?>(null);
  final ValueNotifier<List<RingtoneItem>> customRingtones =
      ValueNotifier<List<RingtoneItem>>([]);

  Timer? _fadeTimer;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    _previewPlayer.onPlayerComplete.listen((_) {
      playingPreviewId.value = null;
    });

    if (!kIsWeb) {
      await _previewPlayer.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            usageType: AndroidUsageType.media,
            contentType: AndroidContentType.music,
            audioFocus: AndroidAudioFocus.gainTransientMayDuck,
          ),
        ),
      );

      await _alarmPlayer.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            usageType: AndroidUsageType.alarm,
            contentType: AndroidContentType.sonification,
            audioFocus: AndroidAudioFocus.gainTransient,
            stayAwake: true,
          ),
        ),
      );
    }

    await loadCustomRingtones();
  }

  Future<Directory> _customDir() async {
    final docDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${docDir.path}/custom_ringtones');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> loadCustomRingtones() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefsKey) ?? const [];
    final items = <RingtoneItem>[];
    for (final entry in raw) {
      try {
        final decoded = jsonDecode(entry) as Map<String, dynamic>;
        final item = RingtoneItem.fromJson(decoded);
        final hasLocal = !kIsWeb &&
            item.localFilePath != null &&
            await File(item.localFilePath!).exists();
        if (hasLocal || item.isSyncedToCloud) {
          items.add(item);
        }
      } catch (_) {}
    }
    customRingtones.value = items;
  }

  Future<void> _persistCustomRingtones(List<RingtoneItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = items.map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_prefsKey, encoded);
    customRingtones.value = List.unmodifiable(items);
  }

  /// Picks an audio file (Android or Web), saves a local backup on Android, and uploads to Cloudinary.
  Future<RingtoneItem?> importAndUploadRingtone() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      allowMultiple: false,
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) return null;

    final picked = result.files.first;
    final id = 'custom_${const Uuid().v4().substring(0, 8)}';
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(picked.name);
    final ext = extMatch?.group(1)?.toLowerCase() ?? 'mp3';
    final displayName = picked.name.replaceFirst(RegExp(r'\.[^.]+$'), '');

    Uint8List bytes;
    String? destPath;

    if (kIsWeb) {
      if (picked.bytes == null) return null;
      bytes = picked.bytes!;
    } else {
      final srcPath = picked.path;
      if (srcPath == null) return null;
      final srcFile = File(srcPath);
      if (!await srcFile.exists()) return null;
      final dir = await _customDir();
      destPath = '${dir.path}/$id.$ext';
      await srcFile.copy(destPath);
      bytes = await File(destPath).readAsBytes();
    }

    final sizeKb = (bytes.length / 1024).round();
    final upload = await CloudinaryService.instance.uploadAudioBytes(
      bytes,
      filename: picked.name,
      publicId: id,
    );

    final item = RingtoneItem(
      id: id,
      name: displayName,
      subtitle: kIsWeb
          ? 'Cloudinary Cloud ($sizeKb KB)'
          : 'Cloudinary + Backup Lokal ($sizeKb KB)',
      category: 'Kustom',
      isCustom: true,
      localFilePath: destPath,
      cloudUrl: upload.secureUrl,
      cloudinaryPublicId: upload.publicId,
      fileExtension: ext,
      accentColor: const Color(0xFFEC4899),
    );

    final next = [item, ...customRingtones.value];
    await _persistCustomRingtones(next);
    return item;
  }

  /// Syncs cloud custom ringtones from Firestore and downloads local offline backups on Android.
  Future<void> syncRemoteCustomRingtones(List<RingtoneItem> remoteItems) async {
    if (remoteItems.isEmpty) return;
    final current = List<RingtoneItem>.from(customRingtones.value);
    final byId = {for (final item in current) item.id: item};
    bool changed = false;

    if (kIsWeb) {
      for (final remote in remoteItems) {
        if (!remote.isSyncedToCloud) continue;
        if (!byId.containsKey(remote.id)) {
          byId[remote.id] = remote;
          changed = true;
        }
      }
      if (changed) {
        await _persistCustomRingtones(byId.values.toList());
      }
      return;
    }

    final dir = await _customDir();
    for (final remote in remoteItems) {
      if (!remote.isSyncedToCloud) continue;
      final existing = byId[remote.id];
      final existingHasFile = existing?.localFilePath != null &&
          await File(existing!.localFilePath!).exists();

      if (existingHasFile) continue;

      final ext = remote.fileExtension ?? 'mp3';
      final destPath = '${dir.path}/${remote.id}.$ext';

      try {
        final resp = await http.get(Uri.parse(remote.cloudUrl!));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          await File(destPath).writeAsBytes(resp.bodyBytes, flush: true);
          final sizeKb = (resp.bodyBytes.length / 1024).round();
          byId[remote.id] = remote.copyWith(
            localFilePath: destPath,
            subtitle: 'Cloudinary + Backup Lokal ($sizeKb KB)',
          );
          changed = true;
        }
      } catch (e) {
        debugPrint('Failed downloading ringtone backup ${remote.id}: $e');
      }
    }

    if (changed) {
      await _persistCustomRingtones(byId.values.toList());
    }
  }

  Future<int> countLocalBackedUpRingtones() async {
    if (kIsWeb) return customRingtones.value.length;
    int count = 0;
    for (final item in customRingtones.value) {
      if (item.localFilePath != null &&
          await File(item.localFilePath!).exists()) {
        count++;
      }
    }
    return count;
  }

  Future<void> deleteCustomRingtone(String id) async {
    if (playingPreviewId.value == id) {
      await stopPreview();
    }
    final next = <RingtoneItem>[];
    for (final item in customRingtones.value) {
      if (item.id == id) {
        if (!kIsWeb && item.localFilePath != null) {
          final file = File(item.localFilePath!);
          if (await file.exists()) {
            await file.delete();
          }
        }
      } else {
        next.add(item);
      }
    }
    await _persistCustomRingtones(next);
  }

  List<RingtoneItem> get allRingtones => [
        ...customRingtones.value,
        ...RingtoneItem.builtInRingtones,
      ];

  RingtoneItem resolveRingtone(String soundId) {
    return RingtoneItem.findById(soundId, customList: customRingtones.value);
  }

  Future<Source> _sourceFor(RingtoneItem item) async {
    if (item.isCustom) {
      if (!kIsWeb &&
          item.localFilePath != null &&
          await File(item.localFilePath!).exists()) {
        return DeviceFileSource(item.localFilePath!);
      }
      if (item.isSyncedToCloud) {
        return UrlSource(item.cloudUrl!);
      }
    }
    final fallback =
        item.assetPath ?? RingtoneItem.builtInRingtones.first.assetPath!;
    return AssetSource(fallback);
  }

  Future<void> togglePreview(RingtoneItem item) async {
    await init();
    if (playingPreviewId.value == item.id) {
      await stopPreview();
      return;
    }

    await _previewPlayer.stop();
    await _previewPlayer.setReleaseMode(ReleaseMode.stop);
    await _previewPlayer.setVolume(0.95);
    await _previewPlayer.play(await _sourceFor(item));
    playingPreviewId.value = item.id;
  }

  Future<void> stopPreview() async {
    await _previewPlayer.stop();
    playingPreviewId.value = null;
  }

  int _alarmPlayGen = 0;

  Future<void> playAlarmLoop(
    String soundId, {
    double volume = 1.0,
    int fadeInSeconds = 0,
  }) async {
    await init();
    await stopPreview();
    await stopAlarmLoop();
    final gen = ++_alarmPlayGen;

    final item = resolveRingtone(soundId);
    final source = await _sourceFor(item);
    if (gen != _alarmPlayGen) return;

    await _alarmPlayer.setReleaseMode(ReleaseMode.loop);
    if (gen != _alarmPlayGen) return;

    final startVol = fadeInSeconds > 0 ? 0.15 : volume.clamp(0.1, 1.0);
    await _alarmPlayer.setVolume(startVol);
    if (gen != _alarmPlayGen) return;

    await _alarmPlayer.play(source);
    if (gen != _alarmPlayGen) {
      await _alarmPlayer.stop();
      return;
    }

    if (fadeInSeconds > 0) {
      final target = volume.clamp(0.1, 1.0);
      final steps = fadeInSeconds * 2;
      int step = 0;
      _fadeTimer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
        if (gen != _alarmPlayGen) {
          timer.cancel();
          return;
        }
        step++;
        final progress = (step / steps).clamp(0.0, 1.0);
        final nextVol = startVol + (target - startVol) * progress;
        _alarmPlayer.setVolume(nextVol);
        if (step >= steps) {
          timer.cancel();
        }
      });
    }
  }

  Future<void> stopAlarmLoop() async {
    _alarmPlayGen++;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    await _alarmPlayer.stop();
  }
}
