import 'package:flutter/material.dart';

/// KHSDownloader palette: deep indigo base, one violet→aqua brand gradient.
class KC {
  static const ink = Color(0xFF0E0F2E);
  static const panel = Color(0xFF171941);
  static const panelHi = Color(0xFF23266A);
  static const violet = Color(0xFF7A5CFF);
  static const aqua = Color(0xFF22E1D2);
  static const coral = Color(0xFFFF6B7A);
  static const lime = Color(0xFFB6F36B);
  static const text = Color(0xFFF1F2FF);
  static const mute = Color(0xFF9A9CC8);
  static const line = Color(0x1FFFFFFF);

  static const brand = LinearGradient(
    colors: [violet, aqua],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const hero = LinearGradient(
    colors: [Color(0xFF4B2FD6), Color(0xFF7A5CFF), Color(0xFF1FB5D0)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    stops: [0, 0.55, 1],
  );
  static const warm = LinearGradient(
    colors: [Color(0xFFFF6B7A), Color(0xFFFFA45C)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
        seedColor: KC.violet, brightness: Brightness.dark),
  );
  return base.copyWith(
    scaffoldBackgroundColor: KC.ink,
    textTheme: base.textTheme.apply(bodyColor: KC.text, displayColor: KC.text),
    dividerColor: KC.line,
    popupMenuTheme: PopupMenuThemeData(
      color: KC.panelHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: KC.panel,
      indicatorColor: KC.violet.withAlpha(90),
      height: 68,
      labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: KC.panelHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}
