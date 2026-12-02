import 'package:flutter/material.dart';

class RC {
  static const bg = Color(0xFF0A0A0B);
  static const surface = Color(0xFF151517);
  static const surface2 = Color(0xFF1F1F23);
  static const line = Color(0xFF2C2C31);
  static const red = Color(0xFFE10600);
  static const redDark = Color(0xFF8E0400);
  static const yellow = Color(0xFFFFD200);
  static const text = Colors.white;
  static const muted = Color(0xFF9A9AA2);
  static const green = Color(0xFF2EE59D);
  static const blue = Color(0xFF3DA9FC);

  static const series = [red, blue, yellow, green];

  /// Green → yellow → red as speed increases.
  static Color speedColor(double v, double max) {
    final t = max <= 0 ? 0.0 : (v / max).clamp(0.0, 1.0);
    if (t < 0.5) return Color.lerp(green, yellow, t * 2)!;
    return Color.lerp(yellow, red, (t - 0.5) * 2)!;
  }

  /// Left = blue, upright = grey, right = red; stronger with the angle.
  static Color leanColor(double deg, double max) {
    final t = max <= 0 ? 0.0 : (deg.abs() / max).clamp(0.0, 1.0);
    return Color.lerp(const Color(0xFF6E6E76), deg < 0 ? blue : red, t)!;
  }
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: RC.red,
      brightness: Brightness.dark,
      primary: RC.red,
      surface: RC.surface,
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: RC.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: RC.bg,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w900,
        fontStyle: FontStyle.italic,
        letterSpacing: 1.2,
        color: Colors.white,
      ),
    ),
    cardTheme: CardThemeData(
      color: RC.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: RC.line),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF0F0F11),
      indicatorColor: RC.red.withValues(alpha: 0.18),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? RC.red : RC.muted),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 10,
          letterSpacing: -.2,
          fontWeight: FontWeight.w700,
          color: s.contains(WidgetState.selected) ? Colors.white : RC.muted,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: RC.surface2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: RC.red, width: 1.5),
      ),
      labelStyle: const TextStyle(color: RC.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: RC.red,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: RC.line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: RC.surface2,
      selectedColor: RC.red,
      side: const BorderSide(color: RC.line),
      labelStyle: const TextStyle(fontWeight: FontWeight.w700),
    ),
    dividerColor: RC.line,
  );
}

/// Racing-style italic uppercase heading.
class RaceTitle extends StatelessWidget {
  final String text;
  final double size;
  final Color color;
  const RaceTitle(this.text, {super.key, this.size = 18, this.color = Colors.white});

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w900,
          fontStyle: FontStyle.italic,
          letterSpacing: 1.1,
          color: color,
        ),
      );
}
