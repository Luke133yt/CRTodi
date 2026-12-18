import 'package:flutter/material.dart';

/// Colours of the CRT phosphor look: near-black background, mint accent,
/// amber highlights.
class CrtColors {
  static const bg = Color(0xFF0A0B10);
  static const surface = Color(0xFF14161F);
  static const surfaceHigh = Color(0xFF1D2030);
  static const accent = Color(0xFF4FE3C1);
  static const amber = Color(0xFFFFB454);
  static const danger = Color(0xFFFF6B6B);
  static const textDim = Color(0xFF9AA0B5);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: CrtColors.accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: CrtColors.surface,
    primary: CrtColors.accent,
    secondary: CrtColors.amber,
    tertiary: CrtColors.amber,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: CrtColors.bg,
    canvasColor: CrtColors.bg,
    visualDensity: VisualDensity.standard,
    focusColor: CrtColors.accent.withValues(alpha: 0.25),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: CrtColors.surface,
      indicatorColor: Color(0x334FE3C1),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: CrtColors.surface,
      indicatorColor: Color(0x334FE3C1),
    ),
  );
}
