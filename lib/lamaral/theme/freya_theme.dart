/*
 * This file is part of wger Workout Manager <https://github.com/wger-project>.
 * Copyright (c) 2026 wger Team
 *
 * wger Workout Manager is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

// Freya (lamaral fork) visual language, health runbooks/freya-visual-redesign-PLAN.md §2.
// Applied over the whole app by FreyaAppShell (hook H7); no upstream file is touched.

import 'package:material_ui/material_ui.dart';

/// The two accent candidates the V1 mockups compare (plan §2). Mateus picks one; the other goes.
///   A crimson: crimson for everything.
///   B teal: teal for everything.
///   C crimsonTeal (V1.1): crimson brand + primary actions, teal for live progress and selection.
enum FreyaAccent { crimson, teal, crimsonTeal }

/// Build-time pick: `--dart-define=FREYA_ACCENT=B` gives teal, anything else crimson.
const String _accentEnv = String.fromEnvironment('FREYA_ACCENT');
final FreyaAccent _accentFromEnv = switch (_accentEnv) {
  'B' => FreyaAccent.teal,
  'C' => FreyaAccent.crimsonTeal,
  _ => FreyaAccent.crimson,
};

/// Test/mockup override of the accent; null = [_accentFromEnv].
@visibleForTesting
FreyaAccent? freyaAccentOverride;

FreyaAccent get freyaAccent => freyaAccentOverride ?? _accentFromEnv;

/// Font family of the "Freya number" (timer, reps, kg): SF Pro Rounded. Not a system family Flutter can name on
/// iOS, so on a device it falls back to the system font (SF Pro) until the font is bundled (V4 decision); the
/// render harness registers /System/Library/Fonts/SFNSRounded.ttf under this name.
const String freyaRoundedFamily = 'FreyaRounded';

/// Freya's semantic colours (iOS system colours), reachable as `FreyaColors.of(context)`.
@immutable
class FreyaColors extends ThemeExtension<FreyaColors> {
  const FreyaColors({
    required this.accent,
    required this.onAccent,
    required this.progress,
    required this.onProgress,
    required this.success,
    required this.groupedBackground,
    required this.card,
    required this.label,
    required this.secondaryLabel,
    required this.fill,
    required this.separator,
  });

  /// The one accent: primary action and live progress only.
  final Color accent;
  final Color onAccent;

  /// Live progress and selection (rest ring, set dots, selected chips, progress bars, switches).
  final Color progress;
  final Color onProgress;

  /// System green, only for "set done" / "rest over".
  final Color success;
  final Color groupedBackground;
  final Color card;
  final Color label;

  /// ≥ 4.5:1 on both [groupedBackground] and [card].
  final Color secondaryLabel;

  /// secondarySystemFill: ring tracks, tonal buttons, stepper buttons.
  final Color fill;
  final Color separator;

  static FreyaColors of(BuildContext context) =>
      Theme.of(context).extension<FreyaColors>() ?? freyaColors(Theme.of(context).brightness);

  @override
  FreyaColors copyWith({Color? accent}) => FreyaColors(
    accent: accent ?? this.accent,
    onAccent: onAccent,
    progress: progress,
    onProgress: onProgress,
    success: success,
    groupedBackground: groupedBackground,
    card: card,
    label: label,
    secondaryLabel: secondaryLabel,
    fill: fill,
    separator: separator,
  );

  @override
  FreyaColors lerp(FreyaColors? other, double t) => t < 0.5 || other == null ? this : other;
}

const _crimsonLight = Color(0xFFC8102E);
const _crimsonDark = Color(0xFFFF4D5E);
// V1.1: #087F99 instead of the plan's #0A84A0 in light mode: white text on it is 4.66:1 (#0A84A0: 4.36:1).
const _tealLight = Color(0xFF087F99);
const _tealDark = Color(0xFF3CC8E0);

/// The primary-action / brand colour.
Color _accentColor(FreyaAccent a, Brightness b) {
  final dark = b == Brightness.dark;
  return switch (a) {
    FreyaAccent.teal => dark ? _tealDark : _tealLight,
    _ => dark ? _crimsonDark : _crimsonLight,
  };
}

/// The live-progress / selection colour.
Color _progressColor(FreyaAccent a, Brightness b) {
  final dark = b == Brightness.dark;
  return switch (a) {
    FreyaAccent.crimson => dark ? _crimsonDark : _crimsonLight,
    _ => dark ? _tealDark : _tealLight,
  };
}

FreyaColors freyaColors(Brightness b, [FreyaAccent? accent]) {
  final dark = b == Brightness.dark;
  return FreyaColors(
    accent: _accentColor(accent ?? freyaAccent, b),
    // The dark accents are light tints: white text on them is ~3:1 (crimson) / ~1.9:1 (teal), black is ≥ 7:1.
    onAccent: dark ? Colors.black : Colors.white,
    progress: _progressColor(accent ?? freyaAccent, b),
    onProgress: dark ? Colors.black : Colors.white,
    success: dark ? const Color(0xFF30D158) : const Color(0xFF248A3D),
    groupedBackground: dark ? Colors.black : const Color(0xFFF2F2F7),
    card: dark ? const Color(0xFF1C1C1E) : Colors.white,
    label: dark ? Colors.white : Colors.black,
    secondaryLabel: dark ? const Color(0xFFAEAEB2) : const Color(0xFF636366),
    fill: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
    separator: dark ? const Color(0xFF38383A) : const Color(0xFFC6C6C8),
  );
}

/// The Freya number: SF Pro Rounded semibold with tabular figures.
TextStyle freyaNumberStyle(double size, {Color? color, FontWeight weight = FontWeight.w600}) =>
    TextStyle(
      fontFamily: freyaRoundedFamily,
      fontFamilyFallback: const ['CupertinoSystemDisplay', '.SF Pro Display'],
      fontSize: size,
      fontWeight: weight,
      fontFeatures: const [FontFeature.tabularFigures()],
      height: 1.05,
      letterSpacing: 0,
      color: color,
    );

/// iOS text styles on the M3 slots. No fontFamily: the platform typography (SF Pro on iOS) applies.
TextTheme _textTheme(Color label, Color secondary) {
  TextStyle s(double size, FontWeight w, double tracking, {Color? color}) => TextStyle(
    fontSize: size,
    fontWeight: w,
    letterSpacing: tracking,
    color: color ?? label,
    height: 1.2,
  );
  return TextTheme(
    displayLarge: s(34, FontWeight.w700, 0.4), // Large Title
    displayMedium: s(34, FontWeight.w700, 0.4),
    displaySmall: s(28, FontWeight.w700, 0.4),
    headlineLarge: s(34, FontWeight.w700, 0.4),
    headlineMedium: s(28, FontWeight.w700, 0.4), // Title 1
    headlineSmall: s(22, FontWeight.w700, -0.3), // Title 2
    titleLarge: s(20, FontWeight.w600, -0.4), // Title 3
    titleMedium: s(17, FontWeight.w600, -0.4), // Headline
    titleSmall: s(15, FontWeight.w600, -0.2),
    bodyLarge: s(17, FontWeight.w400, -0.4), // Body
    bodyMedium: s(15, FontWeight.w400, -0.2), // Subheadline
    bodySmall: s(13, FontWeight.w400, -0.1, color: secondary), // Footnote
    labelLarge: s(17, FontWeight.w600, -0.4), // buttons
    labelMedium: s(13, FontWeight.w500, -0.1),
    labelSmall: s(11, FontWeight.w500, 0.1),
  );
}

final Map<(Brightness, FreyaAccent), ThemeData> _cache = {};

/// Freya's theme for [brightness]; cached, since the shell asks on every app rebuild.
ThemeData freyaTheme(Brightness brightness, {FreyaAccent? accent}) {
  final a = accent ?? freyaAccent;
  return _cache.putIfAbsent((brightness, a), () => _build(brightness, a));
}

ThemeData _build(Brightness brightness, FreyaAccent accent) {
  final c = freyaColors(brightness, accent);
  final dark = brightness == Brightness.dark;
  final accentTint = Color.alphaBlend(c.accent.withValues(alpha: dark ? 0.22 : 0.12), c.card);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: accentTint,
    onPrimaryContainer: c.label,
    // "Red is reserved for the primary action" (V1.1): wger's secondary paints non-error things (calendar weekend
    // and selected day, chart lines, measurement values). It gets the progress colour when that isn't crimson,
    // else a neutral grey.
    secondary: accent == FreyaAccent.crimson ? c.secondaryLabel : c.progress,
    onSecondary: accent == FreyaAccent.crimson
        ? (dark ? Colors.black : Colors.white)
        : c.onProgress,
    secondaryContainer: c.fill,
    onSecondaryContainer: c.label,
    tertiary: c.success,
    onTertiary: dark ? Colors.black : Colors.white,
    tertiaryContainer: c.fill,
    onTertiaryContainer: c.label,
    error: dark ? const Color(0xFFFF453A) : const Color(0xFFD70015),
    onError: dark ? Colors.black : Colors.white,
    // Cards, dialogs, sheets, app bars and inputs set their own colour; wger paints the empty track of its goal
    // bars with surface, which has to show on both a card and the grouped background (V1.1).
    surface: c.fill,
    onSurface: c.label,
    onSurfaceVariant: c.secondaryLabel,
    surfaceDim: c.groupedBackground,
    surfaceBright: c.card,
    surfaceContainerLowest: c.card,
    surfaceContainerLow: c.card,
    surfaceContainer: c.card,
    surfaceContainerHigh: dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
    surfaceContainerHighest: c.fill,
    outline: c.separator,
    outlineVariant: c.separator,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: dark ? Colors.white : const Color(0xFF1C1C1E),
    onInverseSurface: dark ? Colors.black : Colors.white,
    inversePrimary: _accentColor(accent, dark ? Brightness.light : Brightness.dark),
    surfaceTint: Colors.transparent,
  );

  // Merged onto the platform typography (SF Pro on iOS) so component styles below carry the family too.
  final text = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    textTheme: _textTheme(c.label, c.secondaryLabel),
  ).textTheme;
  const r12 = BorderRadius.all(Radius.circular(12));
  const r16 = BorderRadius.all(Radius.circular(16));
  final buttonText = text.labelLarge!.copyWith(color: null);

  ButtonStyle filled(Color bg, Color fg) => ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.fill : bg,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.secondaryLabel : fg,
    ),
    minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
    shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r12)),
    textStyle: WidgetStatePropertyAll(buttonText),
    elevation: const WidgetStatePropertyAll(0),
    side: const WidgetStatePropertyAll(BorderSide.none),
  );

  const inputBorder = OutlineInputBorder(borderRadius: r12, borderSide: BorderSide.none);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: c.groupedBackground,
    canvasColor: c.groupedBackground,
    cardColor: c.card,
    dividerColor: c.separator,
    splashFactory: NoSplash.splashFactory,
    extensions: [c],
    iconTheme: IconThemeData(color: c.label),
    appBarTheme: AppBarTheme(
      backgroundColor: c.groupedBackground,
      foregroundColor: c.label,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: text.titleMedium,
      iconTheme: IconThemeData(color: c.accent),
      actionsIconTheme: IconThemeData(color: c.accent),
    ),
    cardTheme: CardThemeData(
      color: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: const RoundedRectangleBorder(borderRadius: r16),
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(style: filled(c.accent, c.onAccent)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: filled(c.accent, c.onAccent)),
    // iOS has no outlined button: the secondary style is the grey "tonal" one.
    outlinedButtonTheme: OutlinedButtonThemeData(style: filled(c.fill, c.label)),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(c.accent),
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        textStyle: WidgetStatePropertyAll(buttonText.copyWith(fontWeight: FontWeight.w400)),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r12)),
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(44, 44))),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accent,
      foregroundColor: c.onAccent,
      elevation: 2,
      shape: const RoundedRectangleBorder(borderRadius: r16),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
      border: inputBorder,
      enabledBorder: inputBorder,
      disabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(borderSide: BorderSide(color: c.accent, width: 1.5)),
      errorBorder: inputBorder.copyWith(borderSide: BorderSide(color: scheme.error, width: 1)),
      focusedErrorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      labelStyle: text.bodyLarge!.copyWith(color: c.secondaryLabel),
      floatingLabelStyle: text.bodyMedium!.copyWith(color: c.secondaryLabel),
      hintStyle: text.bodyLarge!.copyWith(color: c.secondaryLabel),
      helperStyle: text.bodySmall,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodyMedium!.copyWith(color: c.secondaryLabel),
      leadingAndTrailingTextStyle: text.bodyLarge!.copyWith(color: c.secondaryLabel),
      iconColor: c.secondaryLabel,
      minTileHeight: 44,
    ),
    dividerTheme: DividerThemeData(color: c.separator, thickness: 0.5, space: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF121212) : const Color(0xFFF9F9F9),
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 56,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.accent : c.secondaryLabel,
          size: 26,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelSmall!.copyWith(
          color: s.contains(WidgetState.selected) ? c.accent : c.secondaryLabel,
          fontSize: 10,
        ),
      ),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF121212) : const Color(0xFFF9F9F9),
      selectedItemColor: c.accent,
      unselectedItemColor: c.secondaryLabel,
      elevation: 0,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: c.accent,
      unselectedLabelColor: c.secondaryLabel,
      indicatorColor: c.accent,
      dividerColor: c.separator,
      labelStyle: text.titleSmall,
      unselectedLabelStyle: text.bodyMedium,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.fill,
      selectedColor: Color.alphaBlend(c.progress.withValues(alpha: dark ? 0.3 : 0.16), c.card),
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: text.bodyMedium,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.progress,
      linearTrackColor: c.fill,
      circularTrackColor: c.fill,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.progress,
      inactiveTrackColor: c.fill,
      thumbColor: Colors.white,
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.progress : c.fill,
      ),
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.progress : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(c.onProgress),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.progress : c.secondaryLabel,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.progress : c.fill,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.onProgress : c.label,
        ),
        side: const WidgetStatePropertyAll(BorderSide.none),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
      titleTextStyle: text.titleMedium,
      contentTextStyle: text.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.groupedBackground,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: r12),
      textStyle: text.bodyLarge,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
      contentTextStyle: text.bodyMedium!.copyWith(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(borderRadius: r12),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      backgroundColor: c.card,
      collapsedBackgroundColor: c.card,
      shape: const RoundedRectangleBorder(borderRadius: r12),
      collapsedShape: const RoundedRectangleBorder(borderRadius: r12),
      iconColor: c.secondaryLabel,
      collapsedIconColor: c.secondaryLabel,
    ),
  );
}

/// Puts Freya's theme (light or dark, whichever MaterialApp resolved) over [child].
class FreyaTheme extends StatelessWidget {
  const FreyaTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Theme(data: freyaTheme(brightness), child: child);
  }
}
