import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// EchoLink "Aurora" design tokens and Material 3 theme.
class AppColors {
  AppColors._();

  static const background = Color(0xFF100B24);
  static const surface = Color(0xFF1B1438);
  static const surfaceElevated = Color(0xFF291E52);
  static const border = Color(0xFF4A3B7A);
  static const metal = surfaceElevated;
  static const metalLight = Color(0xFF5B4D8A);
  static const metalMid = Color(0xFFC9C1E8);
  static const metalDark = border;
  static const surfaceHighlight = Color(0xFF36296A);
  static const surfaceShadow = Color(0xFF07040F);
  static const wellBackground = Color(0xFF150F2E);
  static const wellBorder = Color(0xFF3A2D66);

  static const accent = Color(0xFFB39DFF);
  static const accentInk = accent;
  static const onAccent = Color(0xFF170B38);
  static const partner = Color(0xFFFF85C0);
  static const success = Color(0xFF3DF0B0);
  static const warning = Color(0xFFFFC247);
  static const danger = Color(0xFFD91E4F);
  static const dangerDark = Color(0xFF8F1233);
  static const dangerInk = Color(0xFFFF8FA8);
  static const dangerOnWell = dangerInk;

  static const textPrimary = Color(0xFFF7F5FF);
  static const textSecondary = Color(0xFFC9C1E8);
  static const textMuted = Color(0xFF9C92C4);
  static const onWell = textPrimary;
  static const secondaryButton = surfaceElevated;

  static const brand = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent, partner],
  );

  static TextStyle monoStyle({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w600,
    Color color = textPrimary,
  }) =>
      TextStyle(
        fontFamily: 'monospace',
        fontFeatures: const [FontFeature.tabularFigures()],
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );
}

class AppTheme {
  AppTheme._();

  static RoundedRectangleBorder _shape(double r, [Color? side]) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(r),
        side: side == null ? BorderSide.none : BorderSide(color: side),
      );

  static OutlineInputBorder _input(Color c, [double w = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: c, width: w),
      );

  static ThemeData get theme {
    const label = TextStyle(fontSize: 15, fontWeight: FontWeight.w700);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.accent,
        onPrimary: AppColors.onAccent,
        secondary: AppColors.partner,
        onSecondary: AppColors.onAccent,
        surface: AppColors.surface,
        onSurface: AppColors.textPrimary,
        error: AppColors.danger,
        onError: Colors.white,
      ),
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.accent.withValues(alpha: 0.28),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.accent.withValues(alpha: 0.28),
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 0,
        shape: _shape(22, AppColors.border),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surfaceElevated,
        shape: _shape(24, AppColors.border),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.wellBackground,
        floatingLabelBehavior: FloatingLabelBehavior.never,
        hintStyle: const TextStyle(color: AppColors.textMuted),
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        errorStyle: const TextStyle(color: AppColors.dangerInk),
        border: _input(AppColors.border),
        enabledBorder: _input(AppColors.border),
        focusedBorder: _input(AppColors.accent, 2),
        errorBorder: _input(AppColors.dangerInk),
        focusedErrorBorder: _input(AppColors.dangerInk, 2),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          minimumSize: const Size(48, 52),
          shape: _shape(16),
          textStyle: label,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: AppColors.surfaceElevated,
          foregroundColor: AppColors.textPrimary,
          minimumSize: const Size(48, 52),
          side: const BorderSide(color: AppColors.border),
          shape: _shape(16),
          textStyle: label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.accent),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surfaceElevated,
        contentTextStyle: const TextStyle(color: AppColors.textPrimary),
        shape: _shape(14, AppColors.border),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
