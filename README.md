# Alarm-App (Genta Alarm)

**Genta Alarm** adalah aplikasi alarm cerdas multi-perangkat (HP & Tablet Android) berbasis **Flutter & Firebase** dengan tema **Midnight Indigo**, sinkronisasi real-time lintas perangkat, analitik & pelacakan jadwal tidur, widget Home Screen Android, serta pembaruan Over-The-Air (OTA) via **Shorebird Code Push**.

- **Versi Rilis Saat Ini:** `v1.5.3+11` (Android ABI version codes: `2011` `arm64-v8a`, `1011` `armeabi-v7a`, `4011` `x86_64`)
- **Changelog Lengkap:** [`CHANGELOG.md`](./CHANGELOG.md)
- **Sumber Versi Tunggal:** [`lib/config/app_version.dart`](./lib/config/app_version.dart)

---

## Fitur Utama

1. **Sinkronisasi Multi-Device Real-Time (HP & Tablet)**
   - Alarm **Umum (Global)** berbunyi serentak di semua perangkat aktif; mematikan atau menunda (snooze) dari satu perangkat otomatis menghentikan bunyi di perangkat lainnya secara instan.
   - Alarm **Spesifik Perangkat** yang hanya aktif pada perangkat target terpilih.
   - Fitur **Panggilan Cari HP (Remote Ping)** untuk membunyikan perangkat lain dari jarak jauh.
   - Cache offline otomatis (`SharedPreferences` + penjadwalan `AndroidAlarmManager` exact alarm clock) sehingga alarm tetap berbunyi tepat waktu meski tanpa internet.

2. **Paket Fitur Alarm Cerdas & Anti-Salah Matikan**
   - **Tantangan Matematika** dengan tingkat kesulitan yang dapat dipilih & proteksi tombol Back (`PopScope`) saat alarm berbunyi.
   - **Pre-Alarm Lembut** (pengingat ringan sebelum alarm utama), **Fade-In Volume**, dan **10 Nada Dering Bawaan** + **Upload Nada Kustom** (sinkron Cloud & backup lokal).
   - **Mode Libur** (nonaktifkan sementara grup alarm `Kerja`), **Skip 1x Berikutnya**, **Quick Alarm**, **Multi-Select Hold-to-Delete**, dan **Riwayat Alarm**.
   - **Validasi Anti-Spam & Coalescing:** Mencegah duplikasi alarm di jam/hari/perangkat yang sama, membatasi maksimal 30 alarm aktif, dan menggabungkan pemicu di menit yang sama.

3. **Smart Tidur & Analitik Siklus Tidur 90 Menit**
   - Pasangan jadwal **Waktu Tidur & Bangun**, kalkulator siklus tidur 90 menit, serta deteksi status layar & pengisian daya perangkat untuk mencatat durasi tidur malam secara otomatis.

4. **UI/UX Adaptif Midnight Indigo (Mobile & Tablet Cockpit)**
   - Tata letak responsif dengan `_TabletSideRail` & Bento Cockpit 2 kolom pada layar lebar/tablet, modal proporsional, serta Onboarding interaktif beranimasi parallax.
   - Optimasi hemat baterai: seluruh timer UI berhenti otomatis saat layar mati/di latar belakang, isolasi rebuild detik jam dengan `ValueNotifier`, dan deduplikasi penjadwalan alarm.

5. **Pembaruan Aplikasi & OTA (Shorebird Code Push)**
   - Pemeriksaan otomatis patch OTA & versi rilis baru di latar belakang, lengkap dengan notifikasi sistem, indikator unduhan di dalam aplikasi, dan fitur **Muat Ulang** instan menggunakan `RestartTrampolineActivity` (`:restart` process).

---

## Breakdown Versi Release & Tahap Pengembangan

| Versi (`version+build`) | Tanggal | Fase Pengembangan | Fokus & Rincian Perubahan |
| :--- | :---: | :--- | :--- |
| **`v1.5.3+11`** | 2026-11-29 | **Release 10 — OTA Auto-Reload & Battery Optimization** | • Perbaikan fitur **Muat Ulang** setelah update patch Shorebird OTA dengan `RestartTrampolineActivity` (`android:process=":restart"`) agar aplikasi langsung terbuka kembali tanpa crash/tertutup.<br>• Optimasi hemat baterai: pause seluruh timer UI saat layar mati/background, isolasi rebuild jam 1 detik dengan `ValueNotifier`, penghentian loop GPU tak terbatas pada `BreathingFloat`, serta sinkronisasi background non-wakeup 30 menit dengan deduplikasi jadwal & Firestore.<br>• Redesign halaman **Onboarding** interaktif dengan animasi parallax & pratinjau langsung. |
| **`v1.5.2+10`** | 2026-11-29 | **Release 9 — Shorebird FFI Fallback, Update Notifications & Multi-Select** | • Perbaikan error `Invalid argument(s)` saat memeriksa/mengunduh patch Shorebird OTA di Flutter 3.24.4 dengan fallback simbol FFI native v1/v2 (`shorebird_check_for_update` / `shorebird_update`).<br>• Notifikasi lokal Android otomatis saat patch OTA siap diterapkan atau rilis APK dasar baru tersedia.<br>• Fitur **Hold-to-Select** pada kartu alarm untuk memilih banyak alarm, pilih semua, dan hapus batch atomik. |
| **`v1.5.1+9`** | 2026-11-29 | **Release 8 — Anti-Spam Validation, Black-Screen Fix & OTA Indicator** | • Validasi jadwal alarm bentrok & batas maksimal 30 alarm aktif untuk mencegah spam notifikasi.<br>• Coalescing penjadwalan per menit, gerbang anti-spam saat alarm berbunyi, dan batas auto-stop 10 menit.<br>• Perbaikan menyeluruh race condition layar hitam (`_isClosing` guard, `AlarmRingScreen.isActiveRouteOpen`, `PopScope` tantangan).<br>• Banner & indikator progres unduhan patch Shorebird OTA di halaman utama dan menu Pengaturan. |
| **`v1.5.0+8`** | 2026-11-28 | **Release 7 — Major UI Redesign, Auto-Sync & APK Size Reduction** | • Redesign menyeluruh halaman Alarm, Pengaturan terkategori, layout Tablet (`_TabletSideRail` & Bento cockpit), bottom navbar melayang, dan modal perangkat.<br>• Sinkronisasi otomatis Cloud & cache offline pada setiap perubahan data.<br>• Deteksi status layar aktif/offline real-time & optimasi ukuran APK dengan R8, resource shrinking, single-ABI filter, dan kompresi native libs (~15–16 MB per ABI). |
| **`v1.4.0+6`** | 2026-11-28 | **Release 6 — Shorebird OTA Integration** | • Integrasi dasar **Shorebird Code Push** untuk pembaruan kode Dart secara Over-The-Air pada ketiga ABI Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`). |
| **`v1.3.1+5`** | 2026-11-28 | **Release 5 — Midnight Indigo Theme Refinement** | • Pembaruan tema **Midnight Indigo** dengan kartu jam hero utama, tipografi angka tabular (`FontFeature.tabularFigures`), peningkatan kontras kontrol, dan pembaruan tampilan widget Android. |
| **`v1.3.0+4`** | 2026-11-28 | **Release 4 — Unified Versioning & Release Pipeline** | • Sistem versi terpusat (`lib/config/app_version.dart`) yang sinkron dengan `pubspec.yaml` dan diuji otomatis oleh `flutter test`.<br>• Pelaporan `appVersion` per perangkat di Firestore, sheet **Riwayat Versi**, dan otomatisasi build lewat `scripts/release.ps1`. |
| **`v1.2.0+3`** | 2026-11-28 | **Release 3 — Cross-Device Dismiss Sync & Tablet Responsive UI** | • Perbaikan sinkronisasi mematikan alarm Umum lintas perangkat (HP ↔ Tablet) menggunakan server timestamp & listener dokumen langsung saat berbunyi.<br>• Tata letak adaptif Tablet/Desktop (`NavigationRail` & grid multi-kolom) dan pengingat waktu tidur hening. |
| **`v1.1.0+2`** | 2026-11-28 | **Release 2 — Smart Sleep Analytics, Smart Alarm Suite & Home Widget** | • Fitur **Jadwal Tidur** berpasangan, **Kalkulator Siklus Tidur 90 Menit**, dan pelacakan tidur malam multi-device.<br>• Mode Libur, Pre-Alarm Lembut, Duplikat Alarm, Riwayat Alarm, Cari HP Lain, dan Widget Home Screen Android (`GentaAlarmWidgetProvider`). |
| **`v1.0.0+1`** | 2026-11-28 | **Release 1 — Initial Foundation** | • Fondasi aplikasi Genta Alarm: sinkronisasi alarm Umum & Per-Device via Cloud Firestore, 10 nada dering bawaan + upload nada kustom, tantangan matematika, swipe-to-dismiss, dan foreground sync service. |

---

## Arsitektur Proyek

```text
lib/
├── config/
│   └── app_version.dart             # Sumber tunggal versi aplikasi & riwayat rilis (diuji unit test)
├── models/
│   ├── alarm_model.dart             # Model data alarm, jadwal berulang, snooze, & serialisasi backup
│   ├── device_model.dart            # Identitas perangkat, status layar/charger, & versi terpasang
│   ├── ringtone_model.dart          # Daftar 10 nada bawaan & metadata nada kustom
│   └── sleep_model.dart             # Konfigurasi target tidur & log analitik tidur harian
├── screens/
│   ├── home_screen.dart             # Cockpit utama (Tab Alarm, Tidur, Nada, Pengaturan + Tablet Rail)
│   ├── alarm_editor_screen.dart     # Editor alarm lengkap dengan validasi jadwal & pratinjau nada
│   ├── alarm_ring_screen.dart       # Layar alarm berbunyi (Swipe-to-dismiss & tantangan matematika)
│   ├── sleep_analytics_screen.dart  # Dashboard analitik tidur & jadwal tidur berpasangan
│   ├── ringtone_picker_screen.dart  # Pengelola nada dering bawaan & unggah audio kustom
│   ├── onboarding_screen.dart       # Onboarding interaktif dengan animasi parallax & izin sistem
│   └── splash_screen.dart           # Layar pembuka beranimasi dengan identitas versi
├── services/
│   ├── firebase_service.dart        # Sinkronisasi Firestore real-time, batch delete, & status perangkat
│   ├── local_alarm_service.dart     # Penjadwalan AndroidAlarmManager, notifikasi, widget, & foreground sync
│   ├── ringtone_service.dart        # Pemutaran audio loop alarm, fade-in volume, & cache audio lokal
│   ├── sleep_tracking_service.dart  # Kalkulasi otomatis sesi tidur malam lintas perangkat
│   ├── shorebird_update_service.dart#Manajemen pemeriksaan, unduhan, notifikasi, & restart OTA Shorebird
│   └── shorebird_updater_*.dart     # Abstraksi FFI native (fallback v1/v2) & stub web
├── utils/
│   ├── alarm_validation.dart        # Aturan validasi bentrok jadwal, kuota alarm, & coalescing pemicu
│   ├── app_animations.dart          # Komponen animasi (BouncyTap, SmoothPageRoute, BreathingFloat)
│   └── app_modals.dart              # Sistem dialog, bottom sheet adaptif tablet, & AppToast Midnight
└── widgets/
    ├── alarm_history_sheet.dart     # Riwayat aktivitas alarm
    └── sleep_calculator_sheet.dart  # Kalkulator siklus tidur 90 menit
```

---

## Panduan Build, Rilis & Patch OTA (Android)

### 1. Persiapan Awal
Pastikan Flutter SDK (`3.24.4`), JDK 17, dan Shorebird CLI sudah terpasang:
```powershell
flutter pub get
flutter analyze
flutter test
```

### 2. Membuat Rilis Dasar Baru (Base APK Release)
Untuk perubahan yang menyentuh kode native Android (`android/`), plugin, atau aset:
1. Perbarui `version: X.Y.Z+B` di [`pubspec.yaml`](./pubspec.yaml).
2. Sinkronkan `AppVersion.version`, `AppVersion.buildNumber`, dan daftar `AppVersion.releases` di [`lib/config/app_version.dart`](./lib/config/app_version.dart).
3. Tambahkan catatan rilis di [`CHANGELOG.md`](./CHANGELOG.md).
4. Jalankan pipeline rilis:
   ```powershell
   ./scripts/release.ps1 -Bump none -SkipWeb
   ```
   Skrip ini menghasilkan 3 APK per-ABI terverifikasi di `releases/vX.Y.Z+B/`:
   - `arm64-v8a` → versionCode `2000 + B` (contoh: `1.5.3+2011`)
   - `armeabi-v7a` → versionCode `1000 + B` (contoh: `1.5.3+1011`)
   - `x86_64` → versionCode `4000 + B` (contoh: `1.5.3+4011`)

### 3. Mengirim Patch OTA Dart-Only (Shorebird)
Untuk pembaruan kode Dart tanpa mengubah versi dasar:
```powershell
./scripts/patch-android.ps1 -Notes "Deskripsi perubahan patch"
```
Setelah diuji di jalur `staging`, promosikan ke `stable` untuk ketiga ABI:
```powershell
shorebird patches promote --release-version 1.5.3+2011 --patch-number <N>
shorebird patches promote --release-version 1.5.3+1011 --patch-number <N>
shorebird patches promote --release-version 1.5.3+4011 --patch-number <N>
```
