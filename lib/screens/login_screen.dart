import '../config/midnight_theme.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/firebase_service.dart';
import '../utils/app_animations.dart';
import '../utils/app_toast.dart';

/// Email & Password login/register screen with password eye toggle and Toast feedback.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _firebase = FirebaseService();

  bool _isRegister = false;
  bool _loading = false;
  bool _obscurePassword = true;

  late final AnimationController _animCtrl;
  late final Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..forward();
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  String _friendlyAuthError(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'invalid-credential':
        case 'wrong-password':
          return 'Email atau password salah. Periksa kembali lalu coba lagi.';
        case 'user-not-found':
          return 'Akun dengan email ini belum terdaftar.';
        case 'invalid-email':
          return 'Format email tidak valid.';
        case 'email-already-in-use':
          return 'Email sudah terdaftar. Silakan masuk saja.';
        case 'weak-password':
          return 'Password terlalu lemah (minimal 6 karakter).';
        case 'too-many-requests':
          return 'Terlalu banyak percobaan gagal. Tunggu sebentar ya.';
        case 'network-request-failed':
          return 'Tidak ada koneksi internet. Periksa jaringan Anda.';
      }
      return e.message ?? 'Gagal autentikasi (${e.code})';
    }
    return 'Terjadi kesalahan: $e';
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;

    if (email.isEmpty || !email.contains('@')) {
      AppToast.warning(context, 'Masukkan alamat email yang valid.');
      return;
    }
    if (pass.length < 6) {
      AppToast.warning(context, 'Password minimal 6 karakter.');
      return;
    }

    setState(() => _loading = true);
    try {
      if (_isRegister) {
        await _firebase.signUp(email, pass);
        if (mounted) {
          AppToast.success(context, 'Akun berhasil dibuat! Menghubungkan device...');
        }
      } else {
        await _firebase.signIn(email, pass);
        if (mounted) {
          AppToast.success(context, 'Berhasil masuk ke Genta Alarm!');
        }
      }
      await _firebase.registerCurrentDevice();
    } catch (e) {
      if (mounted) {
        AppToast.error(context, _friendlyAuthError(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: FadeTransition(
            opacity: _fadeAnim,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 424),
              padding: const EdgeInsets.fromLTRB(22, 30, 22, 18),
              decoration: BoxDecoration(gradient: Midnight.dialGradient,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Midnight.outline)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BreathingFloat(
                    floatDistance: 4.5,
                    scaleDelta: 0.04,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.85, end: 1.0),
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeOutBack,
                      builder: (_, s, child) =>
                          Transform.scale(scale: s, child: child),
                      child: Container(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [
                              accent.withOpacity(0.32),
                              secondary.withOpacity(0.16),
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          border: Border.all(color: accent.withOpacity(0.45)),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withOpacity(0.28),
                              blurRadius: 26,
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.notifications_active_rounded,
                          size: 52,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 80),
                    child: Text(
                      'Genta Alarm',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            letterSpacing: -0.5,
                          ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 130),
                    child: Text(
                      'Satu panel untuk semua device Anda',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Midnight.secondaryText,
                          ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 180),
                    child: TextField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 230),
                    child: TextField(
                      controller: _passCtrl,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _loading ? null : _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: Midnight.secondaryText,
                          ),
                          tooltip: _obscurePassword
                              ? 'Tampilkan password'
                              : 'Sembunyikan password',
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  SceneEntrance(
                    delay: const Duration(milliseconds: 280),
                    child: SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _loading ? null : _submit,
                        child: _loading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: Text(
                                  _isRegister ? 'Daftar Akun' : 'Masuk',
                                  key: ValueKey(_isRegister),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => setState(() => _isRegister = !_isRegister),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: Text(
                        _isRegister
                            ? 'Sudah punya akun? Masuk'
                            : 'Belum punya akun? Daftar',
                        key: ValueKey(_isRegister),
                      ),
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
}
