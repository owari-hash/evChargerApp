import 'package:flutter/material.dart';

/// Semantic surface and text colours that flip between light and dark.
///
/// The brand colours (forest, sage) stay put in both modes; what changes is
/// which of them carries text and which carries a surface. The old
/// `AppTheme.darkForest` did both jobs at once, which is why it could not
/// simply be swapped for a dark value.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.card,
    required this.border,
    required this.ink,
    required this.inkMuted,
    required this.panel,
    required this.onPanel,
    required this.accent,
    required this.shadow,
  });

  /// Scaffold background.
  final Color bg;

  /// Raised card surface sitting on [bg].
  final Color card;

  /// Hairline border around a [card].
  final Color border;

  /// Primary text and icon colour on [bg] / [card].
  final Color ink;

  /// Secondary text on [bg] / [card].
  final Color inkMuted;

  /// Deliberately dark feature surface (nav bar, hero, primary button).
  final Color panel;

  /// Text and icons drawn on [panel].
  final Color onPanel;

  /// Brand accent, identical in both modes.
  final Color accent;

  /// Ambient shadow colour, softened in dark mode.
  final Color shadow;

  // Values match evChargerKiosk's design tokens (src/app/globals.css)
  // exactly, so the web app and this app read as the same product.
  static const AppPalette light = AppPalette(
    bg: Color(0xFFF5F8F6),
    card: Color(0xFFFFFFFF),
    border: Color(0xFFDDE6E1),
    ink: Color(0xFF0D1F17),
    inkMuted: Color(0xFF57695F),
    // Brighter than the ink colour: as a large surface the near-black forest
    // read as flat. Still 10:1 against white text.
    panel: Color(0xFF124A33),
    onPanel: Color(0xFFFFFFFF),
    accent: Color(0xFF1F8A56),
    shadow: Color(0x1A000000),
  );

  // Emerald night: green-black glass rather than blue-grey, so dark mode
  // carries the brand the way the Waze night theme carries its blue.
  static const AppPalette dark = AppPalette(
    bg: Color(0xFF040A08),
    card: Color(0xFF0D1915),
    border: Color(0xFF1B2D26),
    ink: Color(0xFFE8F2EE),
    inkMuted: Color(0xFF93A89F),
    panel: Color(0xFF192E23),
    onPanel: Color(0xFFF2F8F4),
    accent: Color(0xFF10B981),
    shadow: Color(0x66000000),
  );

  /// Palette for the current theme. Falls back to [light] outside a theme.
  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? light;

  @override
  AppPalette copyWith({
    Color? bg,
    Color? card,
    Color? border,
    Color? ink,
    Color? inkMuted,
    Color? panel,
    Color? onPanel,
    Color? accent,
    Color? shadow,
  }) {
    return AppPalette(
      bg: bg ?? this.bg,
      card: card ?? this.card,
      border: border ?? this.border,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      panel: panel ?? this.panel,
      onPanel: onPanel ?? this.onPanel,
      accent: accent ?? this.accent,
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      card: Color.lerp(card, other.card, t)!,
      border: Color.lerp(border, other.border, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      onPanel: Color.lerp(onPanel, other.onPanel, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
    );
  }
}

/// Shorthand so screens can read `context.palette.card`.
extension AppPaletteContext on BuildContext {
  AppPalette get palette => AppPalette.of(this);
}

/// Holds the app's light/dark selection. Listened to by the root widget.
class ThemeController {
  ThemeController._();

  static final ValueNotifier<ThemeMode> mode = ValueNotifier<ThemeMode>(
    ThemeMode.light,
  );

  static bool get isDark => mode.value == ThemeMode.dark;

  static void toggle() =>
      mode.value = isDark ? ThemeMode.light : ThemeMode.dark;
}

class AppTheme {
  // Brand Colors inspired by reference image
  /// ₮ and any glyph Geist lacks come from the platform face.
  static const List<String> _fallback = <String>['SF Pro Text', 'Roboto'];

  static const Color darkForest = Color(0xFF0D2619);
  static const Color forestAccent = Color(0xFF1B4D3E);
  // Matches evChargerKiosk's --brand / --foreground / --border / --muted.
  static const Color sageGreen = Color(0xFF1F8A56);
  static const Color lightSage = Color(0xFFD8ECE1);
  static const Color softBg = Color(0xFFF5F8F6);
  static const Color cardWhite = Color(0xFFFFFFFF);
  static const Color borderSubtle = Color(0xFFDDE6E1);
  static const Color textDark = Color(0xFF0D1F17);
  static const Color textMuted = Color(0xFF57695F);
  static const Color warningOrange = Color(0xFFE67E22);
  static const Color errorRed = Color(0xFFE74C3C);

  /// Every «Цуцлах» button: red with white text, so backing out is never
  /// mistaken for the action itself.
  static ButtonStyle get cancelButtonStyle => TextButton.styleFrom(
    backgroundColor: errorRed,
    foregroundColor: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );

  static ThemeData get lightTheme => _build(AppPalette.light, Brightness.light);

  static ThemeData get darkTheme => _build(AppPalette.dark, Brightness.dark);

  static ThemeData _build(AppPalette p, Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: p.bg,
      primaryColor: p.panel,
      canvasColor: p.bg,
      dividerColor: p.border,
      extensions: <ThemeExtension<dynamic>>[p],
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: isDark ? p.accent : p.panel,
        onPrimary: p.onPanel,
        secondary: p.accent,
        onSecondary: Colors.white,
        surface: p.card,
        onSurface: p.ink,
        // Without this Material falls back to onSurface for hints, so a
        // placeholder rendered in the same ink as a typed value.
        onSurfaceVariant: p.inkMuted,
        error: errorRed,
        onError: Colors.white,
      ),
      hintColor: p.inkMuted.withValues(alpha: 0.55),
      // Placeholders must never be mistaken for a value the driver typed:
      // lighter colour, lighter weight, italic. Labels stay readable.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? p.bg : const Color(0xFFF9FBFA),
        hintStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.inkMuted.withValues(alpha: 0.55),
          fontWeight: FontWeight.w400,
          fontStyle: FontStyle.italic,
          fontSize: 15,
        ),
        labelStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.inkMuted,
          fontWeight: FontWeight.w500,
          fontSize: 15,
        ),
        floatingLabelStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.accent,
          fontWeight: FontWeight.w600,
        ),
        helperStyle: TextStyle(color: p.inkMuted, fontSize: 12.5),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.border, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.accent, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: errorRed, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: errorRed, width: 2),
        ),
      ),
      // Matches the kiosk website's --font-sans.
      fontFamily: 'Geist',
      // ₮ and any glyph Geist lacks come from the platform face.
      fontFamilyFallback: _fallback,
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.ink,
        elevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: p.ink),
        titleTextStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.ink,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
      cardTheme: CardThemeData(
        color: p.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.ink,
          fontSize: 18,
          fontWeight: FontWeight.w900,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'Geist',
          fontFamilyFallback: _fallback,
          color: p.inkMuted,
          fontSize: 14,
          height: 1.45,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.card,
        surfaceTintColor: Colors.transparent,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: p.card,
        selectedItemColor: isDark ? p.accent : p.panel,
        unselectedItemColor: p.inkMuted,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.panel,
          foregroundColor: p.onPanel,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          // A component text style replaces the inherited one outright, so it
          // has to name Geist itself or buttons fall back to the system font.
          textStyle: const TextStyle(
            fontFamily: 'Geist',
            fontFamilyFallback: _fallback,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.border, width: 1.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: p.ink),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.panel,
        contentTextStyle: TextStyle(color: p.onPanel),
      ),
    );
  }
}
