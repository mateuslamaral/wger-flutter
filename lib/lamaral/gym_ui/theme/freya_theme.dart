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

/// Direction A "neon runic" (health design/freya/direction-A-spec.md, locked 2026-12-15): crimson only. The V1/V1.1
/// accent switch (crimson / teal / crimson+teal) is gone: the brand is the runic heart, and teal fought it.

/// Font family the render harness registers for SF Pro Rounded (kept for the harness; Freya numbers no longer use
/// it, see [freyaNumberStyle]).
const String freyaRoundedFamily = 'FreyaRounded';

/// The iOS system display face (SF Pro Display). Flutter's engine resolves this name to the system font on iOS.
const String freyaDisplayFamily = 'CupertinoSystemDisplay';

/// Freya's semantic colours, reachable as `FreyaColors.of(context)`.
@immutable
class FreyaColors extends ThemeExtension<FreyaColors> {
  const FreyaColors({
    required this.accent,
    required this.onAccent,
    required this.accentBright,
    required this.progress,
    required this.onProgress,
    required this.success,
    required this.onSuccess,
    required this.groupedBackground,
    required this.card,
    required this.label,
    required this.secondaryLabel,
    required this.fill,
    required this.separator,
    required this.glow,
    required this.edge,
    required this.pattern,
  });

  /// Crimson core: primary button fill, brand. White text on it is ≥ 4.5:1 in both modes.
  final Color accent;
  final Color onAccent;

  /// Crimson bright edge: the hero arc and the top of the primary button. Graphics only, never body text.
  final Color accentBright;

  /// Live progress and selection (rest ring, set dots, selected chips, progress bars): crimson since direction A.
  final Color progress;
  final Color onProgress;

  /// Green, only for "set done" / "rest over".
  final Color success;
  final Color onSuccess;

  /// The near-black base (warm-red undertone) / warm off-white in light mode.
  final Color groupedBackground;

  /// One step lighter than the base.
  final Color card;
  final Color label;

  /// ≥ 4.5:1 on the base, the card and the fill (numbers in the final report of the vA pass).
  final Color secondaryLabel;

  /// Two steps lighter: ring tracks, secondary buttons, stepper buttons, chips.
  final Color fill;
  final Color separator;

  /// The one glow (hero arc + primary button). Transparent in light mode: the geometry stays, the glow goes.
  final Color glow;

  /// The chamfered cards' edge line (crimson at ~25 %).
  final Color edge;

  /// The rune pattern's lines (crimson at ~8 %).
  final Color pattern;

  bool get hasGlow => glow.a > 0;

  static FreyaColors of(BuildContext context) =>
      Theme.of(context).extension<FreyaColors>() ?? freyaColors(Theme.of(context).brightness);

  @override
  FreyaColors copyWith({Color? accent}) => FreyaColors(
    accent: accent ?? this.accent,
    onAccent: onAccent,
    accentBright: accentBright,
    progress: progress,
    onProgress: onProgress,
    success: success,
    onSuccess: onSuccess,
    groupedBackground: groupedBackground,
    card: card,
    label: label,
    secondaryLabel: secondaryLabel,
    fill: fill,
    separator: separator,
    glow: glow,
    edge: edge,
    pattern: pattern,
  );

  @override
  FreyaColors lerp(FreyaColors? other, double t) => t < 0.5 || other == null ? this : other;
}

const _crimsonCore = Color(0xFFC8102E); // white text 5.88:1
const _crimsonCoreDark = Color(0xFFD4143C); // white text 5.30:1
const _crimsonBright = Color(0xFFFF3358);

FreyaColors freyaColors(Brightness b) {
  final dark = b == Brightness.dark;
  return FreyaColors(
    accent: dark ? _crimsonCoreDark : _crimsonCore,
    onAccent: Colors.white,
    accentBright: dark ? _crimsonBright : _crimsonCore,
    progress: dark ? _crimsonBright : _crimsonCore,
    onProgress: dark ? Colors.black : Colors.white,
    success: dark ? const Color(0xFF30D158) : const Color(0xFF1E7B34),
    onSuccess: dark ? Colors.black : Colors.white,
    // OLED: true black lets the iPhone switch those pixels off; cards sit just above it.
    groupedBackground: dark ? const Color(0xFF000000) : const Color(0xFFF8F4F3),
    card: dark ? const Color(0xFF0E0A0B) : Colors.white,
    label: dark ? const Color(0xFFF7F3F3) : const Color(0xFF17110F),
    // ≥ 7:1 on card, fill and page in both modes (accessibility audit A-010).
    secondaryLabel: dark ? const Color(0xFFBCB3B5) : const Color(0xFF4D4446),
    fill: dark ? const Color(0xFF241B1E) : const Color(0xFFEFE8E7),
    separator: dark ? const Color(0xFF3A2C30) : const Color(0xFFDDD2D2),
    glow: dark ? _crimsonBright : const Color(0x00000000),
    edge: (dark ? _crimsonBright : _crimsonCore).withValues(alpha: dark ? 0.28 : 0.22),
    pattern: (dark ? _crimsonBright : _crimsonCore).withValues(alpha: dark ? 0.18 : 0.12),
  );
}

/// The Freya number: SF Pro Display, bold, tabular figures (the spec's "bold geometric sans").
TextStyle freyaNumberStyle(double size, {Color? color, FontWeight weight = FontWeight.w700}) =>
    TextStyle(
      fontFamily: freyaDisplayFamily,
      fontFamilyFallback: const ['.SF Pro Display'],
      fontSize: size,
      fontWeight: weight,
      fontVariations: [FontVariation.weight(weight.value.toDouble())],
      fontFeatures: const [FontFeature.tabularFigures()],
      height: 1.05,
      letterSpacing: size >= 40 ? -1 : 0,
      color: color,
    );

/// Primary and secondary button labels: 19 pt bold, WCAG large text.
const double freyaButtonTextSize = 19;

/// The chamfer (45° cut) of cards and panels.
const double freyaCut = 12;
const double freyaCutSmall = 8;

/// A chamfered shape with the crimson edge line; the cards' and stepper tiles' shape.
ShapeBorder freyaChamfer(FreyaColors c, {double cut = freyaCut, Color? edge}) =>
    BeveledRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(cut)),
      side: BorderSide(color: edge ?? c.edge),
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

final Map<Brightness, ThemeData> _cache = {};

/// Freya's theme for [brightness]; cached, since the shell asks on every app rebuild.
ThemeData freyaTheme(Brightness brightness) =>
    _cache.putIfAbsent(brightness, () => _build(brightness));

ThemeData _build(Brightness brightness) {
  final c = freyaColors(brightness);
  final dark = brightness == Brightness.dark;
  final accentTint = Color.alphaBlend(c.accent.withValues(alpha: dark ? 0.22 : 0.12), c.card);

  final scheme = ColorScheme(
    brightness: brightness,
    // Upstream paints text, icons and bars with primary: the bright crimson keeps that text ≥ 4.5:1 on the dark
    // base (the core crimson is ~3.7:1 there). Freya's own filled buttons use the core with white text.
    primary: c.accentBright,
    onPrimary: dark ? Colors.black : Colors.white,
    primaryContainer: accentTint,
    onPrimaryContainer: c.label,
    // "Red is reserved for the primary action" (V1.1): wger's secondary paints non-error things (calendar weekend
    // and selected day, chart lines, measurement values), so it is a neutral grey.
    secondary: c.secondaryLabel,
    onSecondary: dark ? Colors.black : Colors.white,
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
    surfaceContainerHigh: c.fill,
    surfaceContainerHighest: c.fill,
    // Upstream draws muted text in `outline` (MutedText), so it must read as text, not as a divider (audit A-001).
    outline: c.secondaryLabel,
    outlineVariant: c.separator,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: dark ? Colors.white : const Color(0xFF1C1C1E),
    onInverseSurface: dark ? Colors.black : Colors.white,
    inversePrimary: dark ? _crimsonCore : _crimsonBright,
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
  // Buttons are rounded rectangles (spec); cards and panels are chamfered.
  const r14 = BorderRadius.all(Radius.circular(14));
  // 19 pt bold is WCAG "large": white on crimson (5.3-5.9:1) then meets the 4.5:1 rule (audit A-008).
  final buttonText = text.labelLarge!.copyWith(
    color: null,
    fontSize: freyaButtonTextSize,
    fontWeight: FontWeight.w700,
  );

  ButtonStyle filled(Color bg, Color fg) => ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.fill : bg,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? c.secondaryLabel : fg,
    ),
    minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
    shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r14)),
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
      // Direction A: crimson is for the hero and the primary action, so bar icons are plain.
      iconTheme: IconThemeData(color: c.label),
      actionsIconTheme: IconThemeData(color: c.label),
    ),
    cardTheme: CardThemeData(
      color: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: freyaChamfer(c),
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(style: filled(c.accent, c.onAccent)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: filled(c.accent, c.onAccent)),
    // iOS has no outlined button: the secondary style is the grey "tonal" one.
    outlinedButtonTheme: OutlinedButtonThemeData(style: filled(c.fill, c.label)),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        // Text links read in the label colour; crimson body text can't reach 7:1 (audit A-009). FreyaLinkLabel adds
        // the crimson chevron where a link leads somewhere.
        foregroundColor: WidgetStatePropertyAll(c.label),
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        textStyle: WidgetStatePropertyAll(
          text.labelLarge!.copyWith(color: null, fontWeight: FontWeight.w600),
        ),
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
      shape: const RoundedRectangleBorder(borderRadius: r14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.card,
      border: inputBorder,
      enabledBorder: inputBorder,
      disabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: c.accentBright, width: 1.5),
      ),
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
      backgroundColor: dark ? const Color(0xFF000000) : const Color(0xFFFCF9F8),
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 56,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.accentBright : c.secondaryLabel,
          size: 26,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelSmall!.copyWith(
          color: s.contains(WidgetState.selected) ? c.accentBright : c.secondaryLabel,
          fontSize: 10,
        ),
      ),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF000000) : const Color(0xFFFCF9F8),
      selectedItemColor: c.accentBright,
      unselectedItemColor: c.secondaryLabel,
      elevation: 0,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: c.accentBright,
      unselectedLabelColor: c.secondaryLabel,
      indicatorColor: c.accentBright,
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
      backgroundColor: dark ? c.fill : const Color(0xFF1F1719),
      contentTextStyle: text.bodyMedium!.copyWith(color: Colors.white),
      // A toast is dark in light mode too
      actionTextColor: _crimsonBright,
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(borderRadius: r12),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      backgroundColor: c.card,
      collapsedBackgroundColor: c.card,
      shape: freyaChamfer(c, cut: freyaCutSmall),
      collapsedShape: freyaChamfer(c, cut: freyaCutSmall),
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

/// What a chart's fourth part is drawn in, after the crimson, the green and the grey: a blue, told from all three.
Color freyaFourthColor(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark ? const Color(0xFF64D2FF) : const Color(0xFF0071A4);
