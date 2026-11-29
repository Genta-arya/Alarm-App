/// Single source of truth for Genta Alarm's app version and release history.
class AppVersion {
  const AppVersion._();

  /// Must match the `version:` field in `pubspec.yaml` (`<version>+<buildNumber>`).
  static const String version = '1.5.3';
  static const int buildNumber = 11;

  static String get full => '$version+$buildNumber';
  static String get display => 'v$version';
  static String get shortTag => 'v$version+$buildNumber';

  /// Formats any stored version string (`1.4.0+6` or `1.4.0`) for UI display
  /// without exposing internal build numbers (`v1.4.0`).
  static String formatDisplay(String raw) {
    final clean = raw.split('+').first.trim();
    return clean.isEmpty ? '' : 'v$clean';
  }

  static const List<ReleaseEntry> releases = [
    ReleaseEntry(
      version: '1.5.3+11',
      date: '2026-11-29',
      title: 'Perbaikan Muat Ulang Otomatis OTA, Optimasi Hemat Baterai & Redesign Onboarding',
      notes: [
        'Perbaikan fitur Muat Ulang setelah update patch Shorebird OTA dengan RestartTrampolineActivity (:restart process) agar aplikasi langsung terbuka kembali tanpa tertutup/crash.',
        'Optimasi hemat baterai drastis: pause semua timer saat layar mati/background, isolasi rebuild jam 1 detik dengan ValueNotifier, dan pengurangan wakeup/tulis Firestore.',
        'Redesign Onboarding interaktif dengan animasi parallax dan pratinjau langsung.',
      ],
    ),
    ReleaseEntry(
      version: '1.5.2+10',
      date: '2026-11-29',
      title: 'Perbaikan Shorebird OTA, Notifikasi Update & Hold-Select Hapus Alarm',
      notes: [
        'Perbaikan error Invalid argument(s) saat memeriksa/mengunduh patch Shorebird OTA dengan fallback simbol native v1/v2.',
        'Notifikasi sistem otomatis saat ada patch OTA siap diterapkan atau versi aplikasi baru tersedia.',
        'Hold (tahan) kartu alarm untuk masuk mode multi-select, pilih semua, dan hapus banyak alarm sekaligus.',
      ],
    ),
    ReleaseEntry(
      version: '1.5.1+9',
      date: '2026-11-29',
      title: 'Validasi Anti-Spam, Perbaikan Layar Hitam & Indikator Update OTA',
      notes: [
        'Aturan validasi alarm bentrok & batas maksimal 30 alarm aktif agar tidak terjadi spam notifikasi di jam yang sama.',
        'Coalescing penjadwalan & gerbang anti-spam notifikasi saat berbunyi, plus perbaikan race condition layar hitam (blank hitam) dan tombol Back saat alarm aktif.',
        'Indikator progres unduhan patch Shorebird OTA & tombol Muat Ulang langsung di dalam aplikasi dan menu Pengaturan.',
      ],
    ),
    ReleaseEntry(
      version: '1.5.0+8',
      date: '2026-11-28',
      title: 'Redesign UI, Sinkron Otomatis & Optimasi APK',
      notes: [
        'Redesign Onboarding, halaman Alarm, menu Pengaturan, layout Tablet, navbar melayang, dan modal perangkat.',
        'Sinkronisasi otomatis Cloud & cache offline tanpa perlu backup manual.',
        'Status layar aktif/offline perangkat real-time lebih akurat dan ukuran APK diperkecil dengan R8, resource shrinking, single-ABI filter, & kompresi native libs.',
      ],
    ),
    ReleaseEntry(
      version: '1.4.0+6',
      date: '2026-11-28',
      title: 'Pembaruan otomatis Android',
      notes: [
        'Rilis dasar untuk pembaruan fitur Flutter dan perbaikan bug melalui Shorebird.',
      ],
    ),
    ReleaseEntry(
      version: '1.3.1+5',
      date: '2026-11-28',
      title: 'Redesign Midnight Indigo',
      notes: [
        'Tampilan Android dan Web diperbarui dengan jam utama yang lebih menonjol dan angka stabil.',
        'Kontras teks, kontrol alarm, pilihan nada, dan widget Android diperjelas.',
      ],
    ),
    ReleaseEntry(
      version: '1.3.0+4',
      date: '2026-11-28',
      title: 'Sistem Versi & Status Versi Per-Device',
      notes: [
        'Menambahkan identitas versi aplikasi (versionName & versionCode) di HP, Tablet, dan Web.',
        'Menampilkan versi terpasang pada setiap kartu device di tab Perangkat.',
        'Menambahkan sheet Riwayat Versi (Changelog) di tab Perangkat dan label versi di Splash Screen.',
        'Menyiapkan skrip rilis otomatis dengan arsip APK berversi per build.',
      ],
    ),
    ReleaseEntry(
      version: '1.2.0+3',
      date: '2026-11-28',
      title: 'Perbaikan Sinkron Mati Lintas Device & UI Tablet',
      notes: [
        'Perbaikan matikan alarm Umum dari HP agar langsung menghentikan bunyi di Tablet (server timestamp + listener langsung).',
        'Perbaikan layar hitam saat mematikan alarm dari kondisi aplikasi tertutup.',
        'Tampilan responsif Tablet/Desktop (NavigationRail & grid multi-kolom) serta perbaikan badge menempel di kartu Jadwal Tidur.',
        'Pengingat waktu tidur menggunakan push notifikasi hening tanpa suara, plus build Split APK (~22 MB).',
      ],
    ),
    ReleaseEntry(
      version: '1.1.0+2',
      date: '2026-11-28',
      title: 'Smart Tidur, Paket Fitur Cerdas & Web Panel',
      notes: [
        'Jadwal Tidur berpasangan (Tidur + Bangun), Kalkulator Siklus Tidur 90 menit, dan pelacakan tidur multi-device.',
        'Mode Libur (grup Kerja/Tidur/Pribadi), Pre-Alarm Lembut, Duplikat Alarm, Riwayat Alarm, & Bunyikan HP Lain.',
        'Widget Home Screen Android & Web Control Panel di alarm-cf82e.web.app.',
      ],
    ),
    ReleaseEntry(
      version: '1.0.0+1',
      date: '2026-11-28',
      title: 'Rilis Awal Genta Alarm',
      notes: [
        'Sinkronisasi alarm Umum & Per-Device antar perangkat Android via Firebase.',
        '10 nada dering bawaan + upload nada dering kustom ke Cloudinary & backup lokal.',
        'Tantangan matematika, swipe-to-dismiss, dan layanan sinkron 24 jam.',
      ],
    ),
  ];
}

/// Represents a single versioned release entry shown in the Changelog sheet.
class ReleaseEntry {
  final String version;
  final String date;
  final String title;
  final List<String> notes;

  String get displayVersion => AppVersion.formatDisplay(version);

  const ReleaseEntry({
    required this.version,
    required this.date,
    required this.title,
    required this.notes,
  });
}
