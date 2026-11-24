import 'package:flutter/material.dart';
import 'app_motion.dart';

class AppTheme {
  // 1. Core Palette (Dark Gaming Aesthetic)
  static const Color background = Color(0xFF0B0B0D); // Near-black primary background
  static const Color surface = Color(0xFF141417); // Dark charcoal secondary background
  static const Color surfaceElevated = Color(0xFF1D1D22); // Elevated card & dialog surfaces
  static const Color surfaceVariant = Color(0xFF222228); // Subtle container / input background
  static const Color cardBorder = Color(0xFF29292F); // Subtle charcoal borders and dividers
  static const Color cardBorderActive = Color(0xFF3E3E48); // Subtle active/hover border

  // Oarfish Brand Identity
  static const Color oarfishBlack = Color(0xFF0B0B0D); // Deep Black
  static const Color oarfishCharcoal = Color(0xFF17171B); // Charcoal
  static const Color oarfishOrange = Color(0xFFFF8A24); // Primary Orange
  static const Color oarfishIvory = Color(0xFFF5F1E9); // Warm Ivory

  // 2. Accents (Selective Warm Orange)
  static const Color primaryOrange = Color(0xFFFF8A24); // Primary warm orange
  static const Color mutedOrange = Color(0xFFC96A19); // Muted secondary orange
  static const Color lightOrange = Color(0xFFFF9E47); // Lighter accent highlight
  static const Color orangeGlow = Color(0x33FF8A24); // Subtle accent glow

  // 3. Functional / Status Colors
  static const Color successGreen = Color(0xFF388E3C);
  static const Color errorRed = Color(0xFFD32F2F);
  static const Color warningAmber = Color(0xFFF57C00);

  // 4. Platform Indicators
  static const Color platformGba = Color(0xFF7E57C2); // Refined GBA purple
  static const Color platformNds = Color(0xFF3F82DB); // Refined NDS blue

  // 5. Typography Colors
  static const Color textPrimary = Color(0xFFF5F5F5); // Off-white
  static const Color textSecondary = Color(0xFF96969E); // Muted grey
  static const Color textMuted = Color(0xFF65656E); // Subtle captions

  // Backward compatibility aliases
  static const Color primaryCyan = primaryOrange;
  static const Color accentAmber = lightOrange;
  static const Color pokeballRed = errorRed;
  static const Color purpleGBA = platformGba;
  static const Color blueNDS = platformNds;
  static const Color cardColor = surface;

  // Spacing Scale
  static const double space4 = 4.0;
  static const double space8 = 8.0;
  static const double space12 = 12.0;
  static const double space16 = 16.0;
  static const double space20 = 20.0;
  static const double space24 = 24.0;
  static const double space32 = 32.0;

  // Border Radii
  static const double radiusSmall = 6.0;
  static const double radiusMedium = 10.0;
  static const double radiusLarge = 14.0;

  static ThemeData get darkTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: primaryOrange,
      cardColor: surface,
      canvasColor: background,
      pageTransitionsTheme: AppMotion.pageTransitionsTheme,
      colorScheme: const ColorScheme.dark(
        primary: primaryOrange,
        secondary: mutedOrange,
        surface: surface,
        error: errorRed,
        onPrimary: Colors.black,
        onSecondary: Colors.white,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.3,
        ),
        iconTheme: IconThemeData(color: textPrimary),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: surface,
        selectedItemColor: primaryOrange,
        unselectedItemColor: textMuted,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.4,
        ),
        unselectedLabelStyle: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.normal,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
          side: const BorderSide(color: cardBorder, width: 1.0),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceElevated,
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          side: const BorderSide(color: cardBorder, width: 1.0),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryOrange,
          foregroundColor: Colors.black,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            letterSpacing: 0.3,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: const BorderSide(color: cardBorder, width: 1.0),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryOrange,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        hintStyle: const TextStyle(color: textMuted, fontSize: 13),
        labelStyle: const TextStyle(color: textSecondary, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: cardBorder, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: cardBorder, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: primaryOrange, width: 1.2),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: cardBorder,
        thickness: 1.0,
        space: 16.0,
      ),
    );
  }
}
