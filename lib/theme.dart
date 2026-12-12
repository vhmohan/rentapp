import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Apple-style look: grouped background, flat rounded cards, tight tracking on
/// big text, generous tap targets, spring-like (Cupertino) page transitions.
const kBlue = Color(0xFF007AFF);
const kGroupedBg = Color(0xFFF2F2F7);
const kLabel2 = Color(0xFF6C6C70);

bool get reduceMotion =>
    ui.PlatformDispatcher.instance.accessibilityFeatures.disableAnimations;

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: kBlue,
    brightness: Brightness.light,
  ).copyWith(primary: kBlue, surface: Colors.white);

  TextStyle t(double size, FontWeight w, double track, [double? h]) =>
      TextStyle(fontSize: size, fontWeight: w, letterSpacing: track, height: h);

  // Large text gets tighter tracking, small text slightly looser (as on iOS).
  final text = TextTheme(
    headlineLarge: t(34, FontWeight.w700, -0.8, 1.1),
    headlineMedium: t(28, FontWeight.w700, -0.6, 1.15),
    titleLarge: t(22, FontWeight.w600, -0.4, 1.2),
    titleMedium: t(17, FontWeight.w600, -0.3, 1.3),
    bodyLarge: t(17, FontWeight.w400, -0.2, 1.4),
    bodyMedium: t(15, FontWeight.w400, -0.1, 1.4),
    bodySmall: t(13, FontWeight.w400, 0, 1.4),
    labelLarge: t(16, FontWeight.w600, -0.2),
    labelSmall: t(11, FontWeight.w500, 0.2),
  );

  // Reduced motion: plain cross-fade instead of the sliding spring push.
  const slide = CupertinoPageTransitionsBuilder();
  const fade = FadeUpwardsPageTransitionsBuilder();
  final builder = reduceMotion ? fade : slide;

  final radius = BorderRadius.circular(14);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kGroupedBg,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      for (final p in TargetPlatform.values) p: builder,
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: kGroupedBg.withValues(alpha: 0.9),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: t(17, FontWeight.w600, -0.3).copyWith(color: Colors.black),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: const DividerThemeData(
        color: Color(0x1F3C3C43), thickness: 0.5, space: 0.5),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 50),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: t(16, FontWeight.w600, -0.2),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 50),
        shape: RoundedRectangleBorder(borderRadius: radius),
        side: const BorderSide(color: Color(0x33007AFF)),
        textStyle: t(16, FontWeight.w500, -0.2),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: radius, borderSide: const BorderSide(color: kBlue, width: 1.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide.none,
      backgroundColor: Colors.white,
    ),
    listTileTheme: const ListTileThemeData(
      minVerticalPadding: 14,
      minTileHeight: 64,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
      indicatorColor: kBlue.withValues(alpha: 0.12),
      labelTextStyle: WidgetStatePropertyAll(t(11, FontWeight.w500, 0.2)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

/// Translucent "glass" bar: content scrolls underneath. Falls back to a solid
/// bar when the user asks for higher contrast / reduced transparency.
class GlassBar extends StatelessWidget {
  final Widget child;
  const GlassBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final solid = MediaQuery.of(context).highContrast;
    final bar = DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: solid ? 1 : 0.72),
        border: const Border(
            top: BorderSide(color: Color(0x1F3C3C43), width: 0.5)),
      ),
      child: child,
    );
    if (solid) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: bar,
      ),
    );
  }
}
