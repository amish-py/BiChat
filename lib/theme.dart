// lib/theme.dart
import 'package:flutter/material.dart';

class AppColors {
  static const Color bg = Color(0xFF09090B);
  static const Color card = Color(0xFF141416);
  static const Color card2 = Color(0xFF18181B);
  static const Color border = Color(0xFF27272A);
  static const Color muted = Color(0xFF71717A);
  static const Color green = Color(0xFFFAFAFA);
  // Destructive actions render in high-contrast white/gray rather than red,
  // keeping the whole UI strictly monochrome.
  static const Color red = Color(0xFFE4E4E7);
}

ThemeData buildTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: const ColorScheme.dark(
      primary: Colors.white,
      surface: AppColors.card,
    ),
    splashFactory: NoSplash.splashFactory,
  );
}