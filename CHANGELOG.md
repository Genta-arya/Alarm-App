# Changelog Genta Alarm

Semua perubahan aplikasi dicatat per versi (`MAJOR.MINOR.PATCH+BUILD`), disinkronkan antara `pubspec.yaml`, `lib/config/app_version.dart`, build Android/Web, dan arsip APK di folder `releases/`.

## [1.5.3+11] - 2026-11-29
### Diperbaiki & Dioptimalkan
- Perbaikan fitur **Muat Ulang** setelah unduh patch Shorebird OTA menggunakan `RestartTrampolineActivity` (`android:process=":restart"`) sehingga saat proses lama dihentikan untuk memuat patch baru, aplikasi langsung terbuka kembali secara otomatis tanpa tertutup/crash ke launcher.
- Optimasi hemat baterai: semua timer UI dihentikan otomatis saat aplikasi di background/layar mati, rebuild jam 1 detik diisolasi dengan `ValueNotifier`, loop animasi `BreathingFloat` tanpa henti dihentikan setelah transisi masuk, dan sinkronisasi background memakai `wakeup: false` (30 menit) dengan deduplikasi jadwal & Firestore.
- Redesign halaman Onboarding interaktif dengan animasi parallax dan tata letak adaptif.

## [1.5.2+10] - 2026-11-29
### Diperbaiki & Ditambahkan
- Perbaikan error `Invalid argument(s)` saat pemeriksaan patch Shorebird OTA dengan fallback FFI `shorebird_check_for_update` / `shorebird_update`.
- Notifikasi lokal Android saat ada patch OTA yang siap diterapkan atau rilis aplikasi baru (`https://alarm-cf82e.web.app/version.json`), termasuk cek berkala di latar belakang dan saat kembali ke aplikasi.
- Fitur hold (tahan) kartu alarm untuk mode multi-select, pilih semua, dan hapus batch atomik di Firestore.

## [1.5.1+9] - 2026-11-29
### Diperbaiki & Ditambahkan
- Aturan validasi jadwal alarm (mencegah duplikasi/bentrok di jam, hari, & device yang sama serta batas maksimal 30 alarm aktif).
- Coalescing penjadwalan per menit + gerbang anti-spam notifikasi saat alarm berbunyi + batas auto-stop 10 menit agar aman bagi baterai.
- Perbaikan menyeluruh kasus layar blank hitam (`_isClosing` guard, stream cleanup sinkron sebelum `await`, guard `AlarmRingScreen.isActiveRouteOpen`, `prefs.reload()` saat cold launch, & fallback route `AppRoot`).
- Perbaikan edge-case: background dismiss untuk alarm sekali pakai langsung menonaktifkan/menghapus alarm, snooze dari notifikasi mempertahankan volume/fade/isGlobal, race condition `RingtoneService`, `PopScope` agar Back tidak mem-bypass tantangan, & validasi bounds `AlarmModel.fromMap`.
- Indikator progres unduhan & status patch Shorebird OTA (`shorebird_code_push` + banner melayang + status di Pengaturan + restart aplikasi langsung).

## [1.5.0+8] - 2026-11-28
### Ditambahkan & Diperbaiki
- Redesign menyeluruh Onboarding, halaman Alarm, Pengaturan terkategori, layout Tablet (`_TabletSideRail` & Bento cockpit), bottom navbar curve melayang, kartu perangkat tanpa teks terpotong, dan modal Midnight Indigo.
- Sinkronisasi otomatis Cloud & cache offline pada setiap perubahan alarm, nada dering, dan saat kembali ke aplikasi (tanpa backup manual).
- Deteksi status layar aktif/offline perangkat real-time lebih akurat (termasuk sinkron saat layar dimatikan/dikunci).
- Optimasi ukuran APK Android dengan R8 code/resource shrinking (`minifyEnabled`, `shrinkResources`), `resourceConfigurations` (`en`, `in`, `id`), filter single-ABI (`abiFilters`), dan kompresi `jniLibs` (`useLegacyPackaging`).

## [1.4.0+6] - 2026-11-28
- Rilis dasar pembaruan Android melalui Shorebird. Patch Dart diunduh di latar belakang dan diterapkan saat aplikasi berikutnya dimulai.

## [1.3.1+5] - 2026-11-28
### Redesign Midnight Indigo
- Tema Android dan Web diperbarui dengan jam utama yang lebih menonjol dan angka stabil.
- Kontras teks, kontrol alarm, pilihan nada, dan widget Android diperjelas.

## [1.3.0+4] - 2026-11-28
### Ditambahkan
- Sistem versi terpusat (`lib/config/app_version.dart`) yang sinkron dengan `pubspec.yaml` (`versionName` & `versionCode` Android).
- Pelaporan `appVersion` per perangkat ke Firestore sehingga tab **Perangkat** langsung memperlihatkan versi aplikasi di masing-masing HP, Tablet, dan Web.
- Sheet **Riwayat Versi** di dalam aplikasi (tab **Perangkat**) dan info versi pada `SplashScreen`.
- Skrip otomatisasi rilis `scripts/release.ps1` untuk bump versi, build Web + Hosting deploy, build `--split-per-abi`, dan pengarsipan APK berversi di `releases/v<versi>/`.

## [1.2.0+3] - 2026-11-28
### Diperbaiki & Ditingkatkan
- Perbaikan cross-device dismiss untuk alarm **Umum** menggunakan `FieldValue.serverTimestamp()` serta listener Firestore langsung di `alarmRingCallback` dan `AlarmRingScreen`.
- Perbaikan layar hitam setelah mematikan alarm dari kondisi aplikasi tertutup (*cold launch*).
- Tampilan responsif Tablet/Desktop (`NavigationRail` + grid multi-kolom) dan perbaikan badge tumpang tindih pada kartu **Jadwal Tidur**.
- Notifikasi **Waktunya Tidur** dibuat hening (`isSilentReminder: true`) tanpa suara mengganggu.
- Optimasi ukuran APK via `--split-per-abi` (~22.2 MB untuk ARM64).

## [1.1.0+2] - 2026-11-28
### Ditambahkan
- Tab **Tidur** dengan jadwal tidur berpasangan, Kalkulator Siklus Tidur 90 menit, dan deteksi tidur otomatis multi-device.
- **Mode Libur** (grup alarm), **Pre-Alarm Lembut**, **Duplikat Alarm**, **Riwayat Alarm**, dan **Bunyikan HP Lain**.
- Native Android Home Screen Widget (`GentaAlarmWidgetProvider`) & Web Control Panel (`https://alarm-cf82e.web.app`).

## [1.0.0+1] - 2026-11-28
### Rilis Awal
- Sinkronisasi alarm **Umum** dan **Per-Device** antar perangkat via Firebase.
- 10 nada dering bawaan + upload nada dering kustom ke Cloudinary & backup offline lokal.
