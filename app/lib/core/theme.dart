import 'package:material_ui/material_ui.dart';

/// Design tokens from PRD section 7.1.
abstract final class C {
  static const canvas = Color(0xFF0E1117);
  static const surface = Color(0xFF161B24);
  static const elevated = Color(0xFF1F2633);
  static const navGlass = Color(0xE0161B24);
  static const track = Color(0xFF252D3D);
  static const hairline = Color(0x12FFFFFF);
  static const text = Color(0xFFF4F6F9);
  static const text2 = Color(0xFF9AA4B2);
  static const muted = Color(0xFF636E7E);
  static const sky = Color(0xFF7CC4FA);
  static const optimal = Color(0xFF5EEAD4);
  static const caution = Color(0xFFF5B971);
  static const alert = Color(0xFFF87171);
  static const residual = Color(0xFF64748B);

  /// Appliances and circuits. Kept apart from the status colours so a colour never means two things.
  static const series = [sky, Color(0xFFB9A5F5), Color(0xFFE8A0BF), Color(0xFFE9DDB4)];

  static const heroCalm = [Color(0xFF1C2E4A), Color(0xFF111927), canvas];
  static const heroCaution = [Color(0xFF3A2B1C), Color(0xFF1A1717), canvas];
  static const heroAlert = [Color(0xFF431D22), Color(0xFF1B1316), canvas];
}

/// Windows at least this wide get a side rail and two columns.
const wideAt = 1000.0;

/// Drawn 2 px clear of a control when the keyboard is on it, so it shows on white and dark fills alike.
const focusRing = BorderSide(color: C.sky, width: 2, strokeAlign: 3);

abstract final class T {
  static TextStyle _serif(double size, double height, double weight) => TextStyle(
    fontFamily: 'Fraunces',
    letterSpacing: size * -0.015,
    fontSize: size,
    height: height,
    color: C.text,
    fontWeight: FontWeight.w500,
    fontVariations: [FontVariation('wght', weight), FontVariation('opsz', size.clamp(9, 144))],
    fontFeatures: const [FontFeature.tabularFigures(), FontFeature.liningFigures()],
  );
  static TextStyle _sans(double size, double height, FontWeight w, Color color) => TextStyle(
    fontFamily: 'Inter',
    letterSpacing: 0,
    fontSize: size,
    height: height,
    color: color,
    fontWeight: w,
    fontVariations: [FontVariation('wght', w.value.toDouble())],
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static final hero = _serif(40, 1.1, 500);
  static final title = _serif(24, 1.2, 500);
  static final eyebrow = _sans(11, 1.3, FontWeight.w600, C.text2).copyWith(letterSpacing: 1.4);
  static final metric = _sans(22, 1.25, FontWeight.w600, C.text);
  static final body = _sans(14, 1.5, FontWeight.w400, C.text);
  static final body2 = _sans(14, 1.5, FontWeight.w400, C.text2);
  static final label = _sans(14, 1.35, FontWeight.w500, C.text);
  static final button = _sans(15, 1.2, FontWeight.w600, C.canvas);
  static final caption = _sans(12, 1.35, FontWeight.w400, C.text2);
}

ThemeData buildTheme() => ThemeData(
  brightness: Brightness.dark,
  visualDensity: VisualDensity.standard, // desktop browsers would otherwise shrink every button
  scaffoldBackgroundColor: C.canvas,
  fontFamily: 'Inter',
  splashFactory: InkSparkle.splashFactory,
  colorScheme: const ColorScheme.dark(
    primary: C.sky,
    onPrimary: C.canvas,
    secondary: C.optimal,
    surface: C.surface,
    onSurface: C.text,
    error: C.alert,
    onError: C.canvas,
  ),
  textTheme: TextTheme(bodyMedium: T.body, bodyLarge: T.body, titleMedium: T.label),
  dividerColor: C.hairline,
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: C.elevated,
    labelStyle: T.body2,
    hintStyle: T.body2,
    helperStyle: T.caption,
    helperMaxLines: 3,
    errorMaxLines: 3,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: C.sky),
    ),
  ),
  snackBarTheme: SnackBarThemeData(
    backgroundColor: C.elevated,
    contentTextStyle: T.body,
    behavior: SnackBarBehavior.floating,
    insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 96), // clear of the navigation bar
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  ),
  sliderTheme: SliderThemeData(
    activeTrackColor: C.sky,
    thumbColor: C.text,
    inactiveTrackColor: C.track,
    padding: EdgeInsets.symmetric(vertical: 14), // the track lines up with the text above it
    tickMarkShape: SliderTickMarkShape.noTickMark,
  ),
);
