import 'package:flutter/material.dart';

class Midnight {
  const Midnight._();

  static const background = Color(0xFF0B0E14);
  static const surface = Color(0xFF151A24);
  static const raised = Color(0xFF202638);
  static const outline = Color(0xFF364058);
  static const accent = Color(0xFF7C5CFF);
  static const action = Color(0xFF6948E8);
  static const lavender = Color(0xFFC1B4FF);
  static const blue = Color(0xFF38BDF8);
  static const ink = Color(0xFFF4F5FF);
  static const secondaryText = Color(0xFFC3CADB);
  static const muted = Color(0xFFA4AEC4);
  static const green = Color(0xFF22C55E);
  static const mint = Color(0xFF86EFAC);
  static const amber = Color(0xFFFBBF54);
  static const red = Color(0xFFEF4444);
  static const rose = Color(0xFFFB7185);
  static const pink = Color(0xFFEC4899);
  static const digits = [FontFeature.tabularFigures()];
  static const dialGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF312951), Color(0xFF1B2032), surface],
  );

  static ThemeData get theme {
    const scheme = ColorScheme.dark(
      primary: accent,
      onPrimary: Colors.white,
      primaryContainer: action,
      onPrimaryContainer: Colors.white,
      secondary: blue,
      onSecondary: background,
      secondaryContainer: Color(0xFF35304E),
      onSecondaryContainer: lavender,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: secondaryText,
      outline: outline,
      error: rose,
    );
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: outline),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        backgroundColor: background,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: ink),
      ),
      cardTheme: CardTheme(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: outline)),
      ),
      dialogTheme: DialogTheme(backgroundColor: surface, shape: shape),
      bottomSheetTheme: const BottomSheetThemeData(backgroundColor: surface),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: Color(0xFF393052),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: Color(0xFF393052),
      ),
      dividerTheme: const DividerThemeData(color: outline, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: action,
        shape: shape,
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
        foregroundColor: lavender,
        side: const BorderSide(color: outline),
        shape: shape,
      )),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: lavender)),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: action,
        foregroundColor: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: raised,
        border: field,
        enabledBorder: field,
        focusedBorder: field.copyWith(
            borderSide: const BorderSide(color: lavender, width: 2)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : muted),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? action : raised),
      ),
    );
  }
}
