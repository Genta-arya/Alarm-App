import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/midnight_theme.dart';
import '../utils/app_animations.dart';

class _OnboardingFeatureItem {
  final IconData icon;
  final String title;
  final String subtitle;

  const _OnboardingFeatureItem({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

class _OnboardingSlideSpec {
  final String stepTag;
  final String badge;
  final String title;
  final String subtitle;
  final Color accent;
  final Color secondary;
  final List<_OnboardingFeatureItem> features;
  final List<String> highlights;

  const _OnboardingSlideSpec({
    required this.stepTag,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.secondary,
    required this.features,
    required this.highlights,
  });
}

/// Interactive, animated 3-slide cinematic onboarding shown on first launch
/// and accessible anytime via Settings.
class OnboardingScreen extends StatefulWidget {
  final VoidCallback onFinished;

  const OnboardingScreen({super.key, required this.onFinished});

  static const String seenKey = 'genta_alarm_onboarding_seen_v1';

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  final _pageCtrl = PageController();
  late final AnimationController _pulseCtrl;
  int _index = 0;

  static const List<_OnboardingSlideSpec> _slides = [
    _OnboardingSlideSpec(
      stepTag: 'LANGKAH 01 • EKOSISTEM SINKRON',
      badge: 'SINKRON REAL-TIME',
      title: 'Satu Panel Kendali,\nSemua Perangkat Anda',
      subtitle:
          'Atur alarm sekali dari HP, Tablet, atau Web Panel—langsung tersinkron instan ke seluruh perangkat tanpa perlu backup manual.',
      accent: Midnight.accent,
      secondary: Midnight.blue,
      features: [
        _OnboardingFeatureItem(
          icon: Icons.sync_rounded,
          title: 'Sinkronisasi Cloud Otomatis',
          subtitle: 'Jadwal & status perangkat terhubung real-time 24 jam',
        ),
        _OnboardingFeatureItem(
          icon: Icons.devices_rounded,
          title: 'Pantau Layar & Baterai',
          subtitle: 'Lihat perangkat mana yang sedang aktif atau mengisi daya',
        ),
      ],
      highlights: ['Multi-Device', 'Sync Instan', 'Web Control Panel'],
    ),
    _OnboardingSlideSpec(
      stepTag: 'LANGKAH 02 • MODE CERDAS',
      badge: 'KONTROL FLEKSIBEL',
      title: 'Mode Umum Serentak\n& Target Per-Device',
      subtitle:
          'Ketuk kartu di atas untuk mencoba! Alarm Umum berbunyi serentak dan berhenti bersama saat dimatikan dari salah satu perangkat.',
      accent: Midnight.blue,
      secondary: Midnight.green,
      features: [
        _OnboardingFeatureItem(
          icon: Icons.public_rounded,
          title: 'Matikan Sekali untuk Semua',
          subtitle: 'Dismiss di HP otomatis menghentikan dering di Tablet',
        ),
        _OnboardingFeatureItem(
          icon: Icons.phonelink_setup_rounded,
          title: 'Target Khusus & Cari HP',
          subtitle: 'Pilih HP spesifik atau bunyikan radar pencari perangkat',
        ),
      ],
      highlights: ['Stop Serentak', 'Target Spesifik', 'Anti-Spam Pintar'],
    ),
    _OnboardingSlideSpec(
      stepTag: 'LANGKAH 03 • AUDIO & TIDUR',
      badge: 'CLOUD & SIAP OFFLINE',
      title: 'Nada Dering Cloud,\nOffline & Siklus Tidur',
      subtitle:
          'Unggah MP3 favorit ke Cloud dengan backup lokal otomatis agar tetap berbunyi tanpa internet, lengkap dengan kalkulator tidur 90 menit.',
      accent: Midnight.pink,
      secondary: Midnight.accent,
      features: [
        _OnboardingFeatureItem(
          icon: Icons.cloud_done_rounded,
          title: 'MP3 Cloud + Cache Offline',
          subtitle: 'Nada kustom otomatis tersimpan di penyimpanan perangkat',
        ),
        _OnboardingFeatureItem(
          icon: Icons.bedtime_rounded,
          title: 'Analisis Tidur & Tantangan Bangun',
          subtitle: 'Rekomendasi siklus tidur & kuis matematika anti-ketiduran',
        ),
      ],
      highlights: ['Upload MP3', '100% Siap Offline', 'Siklus Tidur 90m'],
    ),
  ];

  @override
  void initState() {
    super.initState();
    // Bounded entrance & interactive pulse animation (pumpAndSettle-safe).
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  void _replayPulse() {
    _pulseCtrl.forward(from: 0.0);
  }

  Future<void> _complete() async {
    HapticFeedback.mediumImpact();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(OnboardingScreen.seenKey, true);
    widget.onFinished();
  }

  void _goToPage(int target) {
    if (target < 0 || target >= _slides.length) return;
    HapticFeedback.selectionClick();
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  double get _currentPage {
    if (_pageCtrl.hasClients && _pageCtrl.position.haveDimensions) {
      return _pageCtrl.page ?? _index.toDouble();
    }
    return _index.toDouble();
  }

  Color _lerpSlideAccent(double page) {
    final i = page.floor().clamp(0, _slides.length - 1);
    final next = (i + 1).clamp(0, _slides.length - 1);
    final t = (page - i).clamp(0.0, 1.0);
    return Color.lerp(_slides[i].accent, _slides[next].accent, t) ??
        _slides[i].accent;
  }

  Color _lerpSlideSecondary(double page) {
    final i = page.floor().clamp(0, _slides.length - 1);
    final next = (i + 1).clamp(0, _slides.length - 1);
    final t = (page - i).clamp(0.0, 1.0);
    return Color.lerp(_slides[i].secondary, _slides[next].secondary, t) ??
        _slides[i].secondary;
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _index == _slides.length - 1;
    final activeSlide = _slides[_index];

    return Scaffold(
      backgroundColor: Midnight.background,
      body: AnimatedBuilder(
        animation: Listenable.merge([_pageCtrl, _pulseCtrl]),
        builder: (context, child) {
          final page = _currentPage;
          final pulse = Curves.easeOutCubic.transform(_pulseCtrl.value);
          final accent = _lerpSlideAccent(page);
          final secondary = _lerpSlideSecondary(page);

          return Stack(
            children: [
              // Morphing primary aurora nebula
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(-0.55 + page * 0.55, -0.72),
                      radius: 1.15 + pulse * 0.12,
                      colors: [
                        accent.withOpacity(0.28),
                        secondary.withOpacity(0.08),
                        Midnight.background.withOpacity(0.0),
                      ],
                    ),
                  ),
                ),
              ),
              // Secondary counter-drifting glow
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(0.72 - page * 0.45, 0.58),
                      radius: 1.08 + pulse * 0.08,
                      colors: [
                        secondary.withOpacity(0.20),
                        accent.withOpacity(0.05),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              // Cosmic constellation & starfield backdrop
              Positioned.fill(
                child: CustomPaint(
                  painter: _CosmicBackdropPainter(
                    accent: accent,
                    secondary: secondary,
                    shift: page * 36 + pulse * 12,
                  ),
                ),
              ),
              child!,
            ],
          );
        },
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, outerConstraints) {
              final isTablet = outerConstraints.maxWidth >= 780 &&
                  outerConstraints.maxHeight >= 520;

              return Column(
                children: [
                  _buildTopBar(activeSlide, isLast, isTablet),
                  Expanded(
                    child: PageView.builder(
                      controller: _pageCtrl,
                      itemCount: _slides.length,
                      onPageChanged: (i) {
                        HapticFeedback.selectionClick();
                        setState(() => _index = i);
                        _replayPulse();
                      },
                      itemBuilder: (context, idx) {
                        return AnimatedBuilder(
                          animation: Listenable.merge([_pageCtrl, _pulseCtrl]),
                          builder: (context, _) {
                            final delta = (_currentPage - idx).clamp(-1.0, 1.0);
                            return _buildSlidePage(
                              context: context,
                              idx: idx,
                              slide: _slides[idx],
                              pageDelta: delta,
                              isTablet: isTablet,
                              maxHeight: outerConstraints.maxHeight,
                            );
                          },
                        );
                      },
                    ),
                  ),
                  _buildBottomDock(activeSlide, isLast, isTablet),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    _OnboardingSlideSpec activeSlide,
    bool isLast,
    bool isTablet,
  ) {
    final progress = (_index + 1) / _slides.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isTablet ? 36 : 20,
        isTablet ? 14 : 10,
        isTablet ? 36 : 16,
        6,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Column(
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 360),
                  padding: const EdgeInsets.all(2.2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    gradient: LinearGradient(
                      colors: [activeSlide.accent, activeSlide.secondary],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: activeSlide.accent.withOpacity(0.42),
                        blurRadius: 14,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      'assets/images/genta_logo.png',
                      width: 30,
                      height: 30,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 30,
                        height: 30,
                        color: Midnight.surface,
                        child: const Icon(
                          Icons.alarm_rounded,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Genta Alarm',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: Midnight.ink,
                        ),
                      ),
                      Text(
                        activeSlide.stepTag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: activeSlide.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Midnight.surface.withOpacity(0.88),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: activeSlide.accent.withOpacity(0.35),
                    ),
                  ),
                  child: Text(
                    '${_index + 1}/${_slides.length}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      fontFeatures: Midnight.digits,
                      color: Midnight.ink,
                    ),
                  ),
                ),
                if (!isLast) ...[
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: _complete,
                    style: TextButton.styleFrom(
                      foregroundColor: Midnight.secondaryText,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    child: const Text(
                      'Lewati',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            // Animated glowing step progress bar
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: Container(
                height: 3.5,
                width: double.infinity,
                color: Colors.white.withOpacity(0.08),
                alignment: Alignment.centerLeft,
                child: AnimatedFractionallySizedBox(
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutCubic,
                  widthFactor: progress,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 360),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [activeSlide.accent, activeSlide.secondary],
                      ),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlidePage({
    required BuildContext context,
    required int idx,
    required _OnboardingSlideSpec slide,
    required double pageDelta,
    required bool isTablet,
    required double maxHeight,
  }) {
    final absDelta = pageDelta.abs();
    final scale = 1.0 - (absDelta * 0.08);
    final opacity = (1.0 - (absDelta * 0.45)).clamp(0.0, 1.0);

    if (isTablet) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Opacity(
              opacity: opacity,
              child: Transform.scale(
                scale: scale,
                child: Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(Midnight.surface, slide.accent, 0.10)!
                            .withOpacity(0.92),
                        Midnight.surface.withOpacity(0.84),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(
                      color: slide.accent.withOpacity(0.32),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: slide.accent.withOpacity(0.16),
                        blurRadius: 36,
                        offset: const Offset(0, 16),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 11,
                        child: Transform.translate(
                          offset: Offset(pageDelta * -32, 0),
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.0,
                            child: SizedBox(
                              height: 310,
                              child: _buildHeroShowcase(
                                idx,
                                slide.accent,
                                slide.secondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 32),
                      Expanded(
                        flex: 10,
                        child: Transform.translate(
                          offset: Offset(pageDelta * 24, 0),
                          child: _buildCopyColumn(
                            slide: slide,
                            compact: false,
                            alignStart: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final compact = maxHeight < 680;
    final heroHeight = maxHeight < 580 ? 200.0 : (compact ? 228.0 : 256.0);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: scale,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.translate(
                    offset: Offset(pageDelta * -36, 0),
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.0,
                      child: SizedBox(
                        height: heroHeight,
                        width: double.infinity,
                        child: _buildHeroShowcase(
                          idx,
                          slide.accent,
                          slide.secondary,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 14 : 20),
                  Transform.translate(
                    offset: Offset(pageDelta * 20, 0),
                    child: _buildCopyColumn(
                      slide: slide,
                      compact: compact,
                      alignStart: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCopyColumn({
    required _OnboardingSlideSpec slide,
    required bool compact,
    required bool alignStart,
  }) {
    final textAlign = alignStart ? TextAlign.left : TextAlign.center;
    final crossAlign =
        alignStart ? CrossAxisAlignment.start : CrossAxisAlignment.center;

    return Column(
      crossAxisAlignment: crossAlign,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Glowing badge pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5.5),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                slide.accent.withOpacity(0.24),
                slide.secondary.withOpacity(0.14),
              ],
            ),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: slide.accent.withOpacity(0.48),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: slide.accent.withOpacity(0.22),
                blurRadius: 14,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: slide.accent,
                  boxShadow: [
                    BoxShadow(
                      color: slide.accent,
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  slide.badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.15,
                    color: Midnight.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? 10 : 14),
        Text(
          slide.title,
          textAlign: textAlign,
          style: TextStyle(
            fontSize: compact ? 23 : 27,
            fontWeight: FontWeight.w800,
            height: 1.16,
            letterSpacing: -0.7,
            color: Midnight.ink,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          slide.subtitle,
          textAlign: textAlign,
          style: TextStyle(
            fontSize: compact ? 13.2 : 14.2,
            color: Midnight.secondaryText,
            height: 1.48,
          ),
        ),
        SizedBox(height: compact ? 12 : 16),
        // Feature bento cards
        ...List.generate(slide.features.length, (i) {
          final feat = slide.features[i];
          final cardAccent = i == 0 ? slide.accent : slide.secondary;
          return Padding(
            padding: EdgeInsets.only(bottom: i == 0 ? 8 : 0),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: 13,
                vertical: compact ? 9 : 11,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    cardAccent.withOpacity(0.14),
                    Midnight.surface.withOpacity(0.88),
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: cardAccent.withOpacity(0.32),
                  width: 0.9,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: cardAccent.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: cardAccent.withOpacity(0.40),
                      ),
                    ),
                    child: Icon(feat.icon, size: 17, color: cardAccent),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          feat.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Midnight.ink,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          feat.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.2,
                            color: Midnight.secondaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: cardAccent.withOpacity(0.85),
                  ),
                ],
              ),
            ),
          );
        }),
        SizedBox(height: compact ? 10 : 14),
        // Highlight chips
        Wrap(
          alignment: alignStart ? WrapAlignment.start : WrapAlignment.center,
          spacing: 7,
          runSpacing: 7,
          children: slide.highlights
              .map(
                (tag) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4.5,
                  ),
                  decoration: BoxDecoration(
                    color: Midnight.raised.withOpacity(0.78),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.10),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 11.5,
                        color: slide.accent,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Midnight.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  Widget _buildBottomDock(
    _OnboardingSlideSpec activeSlide,
    bool isLast,
    bool isTablet,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isTablet ? 36 : 20,
        6,
        isTablet ? 36 : 20,
        isTablet ? 24 : 18,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isTablet ? 1040 : 480),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Midnight.surface.withOpacity(0.88),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: activeSlide.accent.withOpacity(0.28),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.38),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              // Interactive step indicators
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(_slides.length, (i) {
                  final active = i == _index;
                  final passed = i < _index;
                  final color = activeSlide.accent;
                  return GestureDetector(
                    onTap: () => _goToPage(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                      margin: const EdgeInsets.only(right: 7),
                      width: active ? 30 : 9,
                      height: 9,
                      decoration: BoxDecoration(
                        gradient: active
                            ? LinearGradient(
                                colors: [
                                  activeSlide.accent,
                                  activeSlide.secondary,
                                ],
                              )
                            : null,
                        color: active
                            ? null
                            : (passed
                                ? color.withOpacity(0.48)
                                : Colors.white24),
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: active
                            ? [
                                BoxShadow(
                                  color: color.withOpacity(0.65),
                                  blurRadius: 10,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  );
                }),
              ),
              // Primary animated CTA button
              BouncyTap(
                onTap: () {
                  if (isLast) {
                    _complete();
                  } else {
                    _goToPage(_index + 1);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        activeSlide.accent,
                        Color.lerp(
                          activeSlide.accent,
                          activeSlide.secondary,
                          0.5,
                        )!,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: [
                      BoxShadow(
                        color: activeSlide.accent.withOpacity(0.45),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                    border: Border.all(
                      color: Colors.white.withOpacity(0.28),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          isLast ? 'Mulai Sekarang' : 'Lanjut',
                          key: ValueKey('cta_$isLast'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Icon(
                        isLast
                            ? Icons.rocket_launch_rounded
                            : Icons.arrow_forward_rounded,
                        key: ValueKey('cta_ic_$isLast'),
                        color: Colors.white,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroShowcase(int idx, Color accent, Color secondary) {
    final pulse = Curves.easeOutCubic.transform(_pulseCtrl.value);
    final swipePhase = _currentPage;
    switch (idx) {
      case 0:
        return _MultiDeviceOrbitHero(
          accent: accent,
          secondary: secondary,
          phase: pulse + swipePhase * 0.35,
          onInteract: _replayPulse,
        );
      case 1:
        return _DualModeHero(
          accent: accent,
          secondary: secondary,
          phase: pulse + swipePhase * 0.25,
          onInteract: _replayPulse,
        );
      default:
        return _CloudAudioHero(
          accent: accent,
          secondary: secondary,
          phase: pulse + swipePhase * 0.4,
          onInteract: _replayPulse,
        );
    }
  }
}

/// Slide 1 visual: Interactive radar & orbiting sync nodes between Master 05:30 clock and 4 devices.
class _MultiDeviceOrbitHero extends StatefulWidget {
  final Color accent;
  final Color secondary;
  final double phase;
  final VoidCallback onInteract;

  const _MultiDeviceOrbitHero({
    required this.accent,
    required this.secondary,
    required this.phase,
    required this.onInteract,
  });

  @override
  State<_MultiDeviceOrbitHero> createState() => _MultiDeviceOrbitHeroState();
}

class _MultiDeviceOrbitHeroState extends State<_MultiDeviceOrbitHero> {
  int _selectedNode = 0;

  static const _nodes = [
    (
      icon: Icons.smartphone_rounded,
      label: 'HP Utama',
      status: 'Layar Aktif • 100%',
      color: Midnight.mint,
    ),
    (
      icon: Icons.tablet_android_rounded,
      label: 'Tablet Kamar',
      status: 'Tersinkron • 05:30',
      color: Midnight.blue,
    ),
    (
      icon: Icons.laptop_mac_rounded,
      label: 'Web Panel',
      status: 'Cloud Ready',
      color: Midnight.amber,
    ),
    (
      icon: Icons.smartphone_rounded,
      label: 'HP Kerja',
      status: 'Siaga • 05:30',
      color: Midnight.lavender,
    ),
  ];

  void _select(int index) {
    HapticFeedback.selectionClick();
    setState(() => _selectedNode = index);
    widget.onInteract();
  }

  @override
  Widget build(BuildContext context) {
    final activeNode = _nodes[_selectedNode];
    final bob = math.sin(widget.phase * math.pi) * 4.0;

    return Stack(
      alignment: Alignment.center,
      children: [
        // Radar & signal packets
        CustomPaint(
          size: const Size(250, 230),
          painter: _OrbitRingsPainter(
            accent: widget.accent,
            secondary: widget.secondary,
            progress: widget.phase + (_selectedNode * 0.25),
          ),
        ),

        // Outer pulsing halo around central clock
        AnimatedContainer(
          duration: const Duration(milliseconds: 360),
          width: 132 + (_selectedNode.isEven ? 6.0 : 0.0),
          height: 132 + (_selectedNode.isEven ? 6.0 : 0.0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: activeNode.color.withOpacity(0.26),
              width: 1.5,
            ),
          ),
        ),

        // Central interactive master alarm dial
        GestureDetector(
          onTap: () => _select((_selectedNode + 1) % _nodes.length),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 320),
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  widget.accent.withOpacity(0.55),
                  Midnight.surface.withOpacity(0.96),
                ],
              ),
              border: Border.all(
                color: Colors.white.withOpacity(0.32),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: activeNode.color.withOpacity(0.38),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.alarm_on_rounded,
                  color: activeNode.color,
                  size: 21,
                ),
                const SizedBox(height: 2),
                const Text(
                  '05:30',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    fontFeatures: Midnight.digits,
                    letterSpacing: -0.8,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: activeNode.color.withOpacity(0.20),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    activeNode.label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 7.8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: activeNode.color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Top-Left Device Node (HP Utama)
        Positioned(
          top: 8 + bob,
          left: 8,
          child: GestureDetector(
            onTap: () => _select(0),
            child: _FloatingMiniBadge(
              icon: _nodes[0].icon,
              label: _nodes[0].label,
              sublabel: _nodes[0].status,
              accent: _nodes[0].color,
              selected: _selectedNode == 0,
            ),
          ),
        ),

        // Top-Right Device Node (Tablet Kamar)
        Positioned(
          top: 10 - bob,
          right: 8,
          child: GestureDetector(
            onTap: () => _select(1),
            child: _FloatingMiniBadge(
              icon: _nodes[1].icon,
              label: _nodes[1].label,
              sublabel: _nodes[1].status,
              accent: _nodes[1].color,
              selected: _selectedNode == 1,
            ),
          ),
        ),

        // Bottom-Left Device Node (Web Panel)
        Positioned(
          bottom: 8 - bob,
          left: 10,
          child: GestureDetector(
            onTap: () => _select(2),
            child: _FloatingMiniBadge(
              icon: _nodes[2].icon,
              label: _nodes[2].label,
              sublabel: _nodes[2].status,
              accent: _nodes[2].color,
              selected: _selectedNode == 2,
            ),
          ),
        ),

        // Bottom-Right Device Node (HP Kerja)
        Positioned(
          bottom: 8 + bob,
          right: 10,
          child: GestureDetector(
            onTap: () => _select(3),
            child: _FloatingMiniBadge(
              icon: _nodes[3].icon,
              label: _nodes[3].label,
              sublabel: _nodes[3].status,
              accent: _nodes[3].color,
              selected: _selectedNode == 3,
            ),
          ),
        ),
      ],
    );
  }
}

/// Slide 2 visual: Interactive Umum vs Per-Device cards that user can tap/toggle directly in onboarding.
class _DualModeHero extends StatefulWidget {
  final Color accent;
  final Color secondary;
  final double phase;
  final VoidCallback onInteract;

  const _DualModeHero({
    required this.accent,
    required this.secondary,
    required this.phase,
    required this.onInteract,
  });

  @override
  State<_DualModeHero> createState() => _DualModeHeroState();
}

class _DualModeHeroState extends State<_DualModeHero> {
  bool _isGlobalActive = true;
  bool _dismissDemoTriggered = false;

  void _toggleMode(bool globalMode) {
    HapticFeedback.selectionClick();
    setState(() {
      _isGlobalActive = globalMode;
      _dismissDemoTriggered = false;
    });
    widget.onInteract();
  }

  void _triggerSimultaneousStop() {
    HapticFeedback.mediumImpact();
    setState(() => _dismissDemoTriggered = !_dismissDemoTriggered);
    widget.onInteract();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: 215,
          height: 215,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                widget.accent.withOpacity(0.28),
                widget.secondary.withOpacity(0.10),
                Colors.transparent,
              ],
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 325),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Interactive Mode Umum card
              GestureDetector(
                onTap: () => _toggleMode(true),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        widget.accent
                            .withOpacity(_isGlobalActive ? 0.28 : 0.10),
                        Midnight.surface.withOpacity(0.95),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: _isGlobalActive
                          ? widget.accent.withOpacity(0.75)
                          : Colors.white.withOpacity(0.12),
                      width: _isGlobalActive ? 1.4 : 1.0,
                    ),
                    boxShadow: _isGlobalActive
                        ? [
                            BoxShadow(
                              color: widget.accent.withOpacity(0.28),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: widget.accent.withOpacity(0.22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.public_rounded,
                          color: widget.accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Alarm Umum • 05:30',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Midnight.mint.withOpacity(0.18),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    _dismissDemoTriggered
                                        ? 'DIMATIKAN'
                                        : '3 DEVICE',
                                    style: const TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: Midnight.mint,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _dismissDemoTriggered
                                  ? 'Berhenti serentak di HP & Tablet!'
                                  : 'Ketuk "Stop 1x" untuk simulasi matikan serentak',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: Midnight.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: _triggerSimultaneousStop,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _dismissDemoTriggered
                                ? Midnight.green.withOpacity(0.24)
                                : widget.accent.withOpacity(0.26),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _dismissDemoTriggered
                                  ? Midnight.mint
                                  : widget.accent,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _dismissDemoTriggered
                                    ? Icons.check_rounded
                                    : Icons.alarm_off_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _dismissDemoTriggered ? 'Mati!' : 'Stop 1x',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Interactive Per-Device card
              GestureDetector(
                onTap: () => _toggleMode(false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        widget.secondary
                            .withOpacity(!_isGlobalActive ? 0.24 : 0.08),
                        Midnight.surface.withOpacity(0.94),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: !_isGlobalActive
                          ? widget.secondary.withOpacity(0.75)
                          : Colors.white.withOpacity(0.12),
                      width: !_isGlobalActive ? 1.4 : 1.0,
                    ),
                    boxShadow: !_isGlobalActive
                        ? [
                            BoxShadow(
                              color: widget.secondary.withOpacity(0.24),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: widget.secondary.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.phonelink_setup_rounded,
                          color: widget.secondary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Mode Per-Device • 06:15',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.8,
                                color: Midnight.ink,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Hanya berbunyi di HP Kamar & Tablet',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Midnight.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: widget.secondary.withOpacity(0.20),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: widget.secondary.withOpacity(0.45),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.smartphone_rounded,
                              size: 12,
                              color: widget.secondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              !_isGlobalActive ? 'Aktif' : 'Target',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: widget.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Slide 3 visual: Interactive audio waveform equalizer disc + floating Cloud, Offline, & Sleep Cycle cards.
class _CloudAudioHero extends StatefulWidget {
  final Color accent;
  final Color secondary;
  final double phase;
  final VoidCallback onInteract;

  const _CloudAudioHero({
    required this.accent,
    required this.secondary,
    required this.phase,
    required this.onInteract,
  });

  @override
  State<_CloudAudioHero> createState() => _CloudAudioHeroState();
}

class _CloudAudioHeroState extends State<_CloudAudioHero> {
  int _presetIndex = 0;

  static const _presets = [
    ('MP3 CLOUD', [20.0, 36.0, 52.0, 30.0, 48.0, 26.0, 40.0, 22.0, 34.0]),
    ('CHIME PAGI', [32.0, 24.0, 44.0, 52.0, 34.0, 46.0, 28.0, 38.0, 22.0]),
    ('RADAR BEAT', [46.0, 30.0, 22.0, 48.0, 28.0, 52.0, 34.0, 44.0, 26.0]),
  ];

  void _cyclePreset() {
    HapticFeedback.selectionClick();
    setState(() => _presetIndex = (_presetIndex + 1) % _presets.length);
    widget.onInteract();
  }

  @override
  Widget build(BuildContext context) {
    final preset = _presets[_presetIndex];
    final heights = preset.$2;

    return Stack(
      alignment: Alignment.center,
      children: [
        // Outer soundwave ripple rings
        CustomPaint(
          size: const Size(240, 220),
          painter: _SoundWaveRipplePainter(
            accent: widget.accent,
            secondary: widget.secondary,
            progress: widget.phase,
          ),
        ),

        // Central interactive equalizer disc
        GestureDetector(
          onTap: _cyclePreset,
          child: Container(
            width: 132,
            height: 132,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  widget.accent.withOpacity(0.42),
                  Midnight.surface.withOpacity(0.96),
                ],
              ),
              border: Border.all(
                color: Colors.white.withOpacity(0.28),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: widget.accent.withOpacity(0.45),
                  blurRadius: 26,
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  height: 56,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List.generate(heights.length, (i) {
                      final wave = 0.72 +
                          0.28 *
                              math
                                  .sin(widget.phase * math.pi + i * 0.65)
                                  .abs();
                      final h = (heights[i] * wave).clamp(12.0, 54.0);
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        width: 5.2,
                        height: h,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              widget.accent,
                              widget.secondary,
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.music_note_rounded,
                        size: 11,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        preset.$1,
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Top-right badge: Cloud MP3
        Positioned(
          top: 10,
          right: 10,
          child: GestureDetector(
            onTap: _cyclePreset,
            child: _FloatingMiniBadge(
              icon: Icons.cloud_upload_rounded,
              label: 'Upload MP3',
              sublabel: 'Sinkron Otomatis',
              accent: widget.accent,
            ),
          ),
        ),

        // Bottom-left badge: Offline Ready
        Positioned(
          bottom: 10,
          left: 10,
          child: GestureDetector(
            onTap: _cyclePreset,
            child: const _FloatingMiniBadge(
              icon: Icons.offline_pin_rounded,
              label: 'Offline Cache',
              sublabel: 'Tetap Bunyi',
              accent: Midnight.mint,
            ),
          ),
        ),

        // Top-left badge: Sleep Cycle 90m
        Positioned(
          top: 12,
          left: 10,
          child: GestureDetector(
            onTap: _cyclePreset,
            child: const _FloatingMiniBadge(
              icon: Icons.bedtime_rounded,
              label: 'Siklus 90m',
              sublabel: 'Bangun Segar',
              accent: Midnight.blue,
            ),
          ),
        ),
      ],
    );
  }
}

class _FloatingMiniBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? sublabel;
  final Color accent;
  final bool selected;

  const _FloatingMiniBadge({
    required this.icon,
    required this.label,
    this.sublabel,
    required this.accent,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
      decoration: BoxDecoration(
        color: selected
            ? Color.lerp(Midnight.surface, accent, 0.22)!.withOpacity(0.98)
            : Midnight.surface.withOpacity(0.94),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withOpacity(selected ? 0.85 : 0.45),
          width: selected ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: selected
                ? accent.withOpacity(0.32)
                : Colors.black.withOpacity(0.35),
            blurRadius: selected ? 16 : 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: accent.withOpacity(0.18),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 13.5, color: accent),
          ),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10.8,
                  fontWeight: FontWeight.w800,
                  color: Midnight.ink,
                ),
              ),
              if (sublabel != null)
                Text(
                  sublabel!,
                  style: TextStyle(
                    fontSize: 9.2,
                    fontWeight: FontWeight.w600,
                    color: accent.withOpacity(0.9),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OrbitRingsPainter extends CustomPainter {
  final Color accent;
  final Color secondary;
  final double progress;

  const _OrbitRingsPainter({
    required this.accent,
    required this.secondary,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = math.min(size.width, size.height) * 0.46;
    final innerR = outerR * 0.72;
    final angleOffset = progress * math.pi;

    final outerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = SweepGradient(
        transform: GradientRotation(angleOffset),
        colors: [
          accent.withOpacity(0.06),
          accent.withOpacity(0.65),
          secondary.withOpacity(0.55),
          accent.withOpacity(0.06),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: outerR));

    final innerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..shader = SweepGradient(
        transform: GradientRotation(-angleOffset * 1.3),
        colors: [
          Colors.white.withOpacity(0.04),
          secondary.withOpacity(0.45),
          Colors.white.withOpacity(0.04),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: innerR));

    canvas.drawCircle(center, outerR, outerPaint);
    canvas.drawCircle(center, innerR, innerPaint);

    // Orbiting signal packets
    final packetGlow = Paint()
      ..color = secondary.withOpacity(0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    final packetCore = Paint()..color = Colors.white;

    for (final baseAngle in [0.4, 1.9, 3.5, 5.1]) {
      final a = baseAngle + angleOffset * 0.8;
      final p = Offset(
        center.dx + math.cos(a) * outerR,
        center.dy + math.sin(a) * outerR,
      );
      canvas.drawCircle(p, 5.5, packetGlow);
      canvas.drawCircle(p, 2.6, packetCore);
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitRingsPainter oldDelegate) =>
      oldDelegate.accent != accent ||
      oldDelegate.secondary != secondary ||
      oldDelegate.progress != progress;
}

class _SoundWaveRipplePainter extends CustomPainter {
  final Color accent;
  final Color secondary;
  final double progress;

  const _SoundWaveRipplePainter({
    required this.accent,
    required this.secondary,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = math.min(size.width, size.height) * 0.48;

    for (int i = 0; i < 3; i++) {
      final wave = ((progress * 0.45) + (i / 3.0)) % 1.0;
      final r = 58.0 + (maxR - 58.0) * wave;
      final alpha = (1.0 - wave).clamp(0.0, 1.0);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = (i.isEven ? accent : secondary).withOpacity(0.38 * alpha);
      canvas.drawCircle(center, r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SoundWaveRipplePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.accent != accent ||
      oldDelegate.secondary != secondary;
}

class _CosmicBackdropPainter extends CustomPainter {
  final Color accent;
  final Color secondary;
  final double shift;

  const _CosmicBackdropPainter({
    required this.accent,
    required this.secondary,
    required this.shift,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final dotPaint = Paint();
    const step = 46.0;
    for (double x = (shift % step) - step; x < size.width; x += step) {
      for (double y = 24; y < size.height * 0.68; y += step) {
        final fade = (1.0 - (y / (size.height * 0.68))).clamp(0.0, 1.0);
        final twinkle = 0.65 + 0.35 * math.sin((x * 0.04) + (y * 0.03));
        dotPaint.color = accent.withOpacity(0.11 * fade * twinkle);
        canvas.drawCircle(Offset(x, y), 1.25, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CosmicBackdropPainter oldDelegate) =>
      oldDelegate.accent != accent ||
      oldDelegate.secondary != secondary ||
      oldDelegate.shift != shift;
}
