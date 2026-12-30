import 'package:flutter/material.dart';

/// Same colours as the CamMind dashboard (apps/web/src/app/globals.css).
class Tones extends ThemeExtension<Tones> {
  const Tones({
    required this.canvas,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.accent,
    required this.danger,
    required this.warn,
    required this.ok,
  });

  final Color canvas, surface, ink, muted, line, accent, danger, warn, ok;

  static const dark = Tones(
    canvas: Color(0xFF0A0C10),
    surface: Color(0xFF12161E),
    ink: Color(0xFFE6E8EC),
    muted: Color(0xFF9AA3B2),
    line: Color(0xFF232A36),
    accent: Color(0xFF38BDF8),
    danger: Color(0xFFF87171),
    warn: Color(0xFFFBBF24),
    ok: Color(0xFF4ADE80),
  );

  static const light = Tones(
    canvas: Color(0xFFF5F7FA),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF0F172A),
    muted: Color(0xFF5B677A),
    line: Color(0xFFE2E8F0),
    accent: Color(0xFF0274AD),
    danger: Color(0xFFDC2626),
    warn: Color(0xFFB45309),
    ok: Color(0xFF15803D),
  );

  @override
  Tones copyWith() => this;

  @override
  Tones lerp(Tones? other, double t) => t < .5 ? this : (other ?? this);
}

extension TonesOf on BuildContext {
  Tones get tones => Theme.of(this).extension<Tones>()!;
}

ThemeData themeFor(Brightness brightness) {
  final t = brightness == Brightness.dark ? Tones.dark : Tones.light;
  final onAccent = brightness == Brightness.dark ? const Color(0xFF05202E) : Colors.white;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  return ThemeData(
    brightness: brightness,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: t.canvas,
    extensions: [t],
    colorScheme: ColorScheme.fromSeed(seedColor: t.accent, brightness: brightness).copyWith(
      primary: t.accent,
      onPrimary: onAccent,
      surface: t.canvas,
      onSurface: t.ink,
      onSurfaceVariant: t.muted,
      outline: t.line,
      outlineVariant: t.line,
      error: t.danger,
    ),
    textTheme: TextTheme(
      headlineMedium: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: t.ink, letterSpacing: -.4),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.ink, height: 1.3, letterSpacing: 0),
      bodyLarge: TextStyle(fontSize: 16, color: t.ink, height: 1.4, letterSpacing: 0),
      bodyMedium: TextStyle(fontSize: 14, color: t.ink, height: 1.4, letterSpacing: 0),
      bodySmall: TextStyle(fontSize: 13, color: t.muted, height: 1.4, letterSpacing: 0),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: t.canvas,
      foregroundColor: t.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 17,
        letterSpacing: 0,
        fontWeight: FontWeight.w600,
        color: t.ink,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        shape: shape,
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 15, letterSpacing: 0, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: shape,
        side: BorderSide(color: t.line),
        foregroundColor: t.ink,
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 14, letterSpacing: 0, fontWeight: FontWeight.w500),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: t.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: t.accent.withValues(alpha: .16),
      height: 66,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontFamily: 'Inter', fontSize: 12, letterSpacing: 0, fontWeight: FontWeight.w500, color: t.ink),
      ),
    ),
  );
}

/// A plain bordered surface, used for every card in the app.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap});

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tones;
    return Material(
      color: t.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: t.line),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

InputDecoration fieldLook(BuildContext context, String label) {
  final t = context.tones;
  OutlineInputBorder border(Color c) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: c),
  );
  return InputDecoration(
    labelText: label,
    alignLabelWithHint: true,
    filled: true,
    fillColor: t.surface,
    labelStyle: TextStyle(color: t.muted),
    enabledBorder: border(t.line),
    focusedBorder: border(t.accent),
  );
}
