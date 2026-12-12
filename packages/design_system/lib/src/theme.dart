// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/src/color_roles.dart';
import 'package:design_system/src/effects.dart';
import 'package:design_system/src/motion.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:design_system/src/type_scale.dart';
import 'package:material_ui/material_ui.dart';

/// The page transition of pushed pages on Android.
///
/// With motion allowed it is the platform's own (Android 14 predictive back,
/// which also plays the system back preview). When the system setting or the
/// app's own reduce-motion setting is on ([ConsolarrEffects.animate] false)
/// the page cross-fades: nothing slides or zooms, and the page below does
/// not move.
///
/// Both directions last [ConsolarrMotion.standard] (220 ms).
///
/// The choice is made on every transition from the route's context, so a
/// setting changed while the app runs applies to the next push or pop.
class ConsolarrPageTransitionsBuilder extends PageTransitionsBuilder {
  const ConsolarrPageTransitionsBuilder();

  static const PageTransitionsBuilder _standard =
      PredictiveBackPageTransitionsBuilder();

  @override
  Duration get transitionDuration => ConsolarrMotion.standard;

  @override
  Duration get reverseTransitionDuration => ConsolarrMotion.standard;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (ConsolarrEffects.of(context).animate) {
      return _standard.buildTransitions<T>(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: ConsolarrMotion.standardCurve,
      ),
      child: child,
    );
  }
}

/// Builds Material themes from Consolarr tokens.
abstract final class ConsolarrTheme {
  /// The dark theme; [highContrast] selects the high-contrast roles and
  /// [touchTargets] the minimum size of Material buttons.
  static ThemeData dark({
    bool highContrast = false,
    TouchTargets touchTargets = TouchTargets.standard,
  }) => _build(
    ConsolarrColorRoles.forBrightness(
      Brightness.dark,
      highContrast: highContrast,
    ),
    touchTargets,
  );

  /// The light theme; see [dark].
  static ThemeData light({
    bool highContrast = false,
    TouchTargets touchTargets = TouchTargets.standard,
  }) => _build(
    ConsolarrColorRoles.forBrightness(
      Brightness.light,
      highContrast: highContrast,
    ),
    touchTargets,
  );

  static ThemeData _build(ConsolarrColorRoles c, TouchTargets touch) {
    final scheme = ColorScheme(
      brightness: c.brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.accent,
      onSecondary: c.onAccent,
      error: c.error,
      onError: c.brightness == Brightness.dark ? c.page : c.raised,
      surface: c.page,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLowest: c.chrome,
      surfaceContainerLow: c.page,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.raised,
      surfaceContainerHighest: c.track,
      outline: c.textTertiary,
      outlineVariant: c.track,
    );

    TextStyle style(TextStyle base, Color color) => base.copyWith(
      color: color,
      fontFamily: ConsolarrTypeScale.family,
      package: ConsolarrTypeScale.package,
    );

    final textTheme = TextTheme(
      displaySmall: style(ConsolarrTypeScale.display, c.textPrimary),
      headlineSmall: style(ConsolarrTypeScale.title, c.textPrimary),
      titleMedium: style(ConsolarrTypeScale.heading, c.textPrimary),
      bodyLarge: style(ConsolarrTypeScale.body, c.textPrimary),
      bodyMedium: style(ConsolarrTypeScale.body, c.textSecondary),
      labelLarge: style(ConsolarrTypeScale.label, c.textPrimary),
      bodySmall: style(ConsolarrTypeScale.caption, c.textTertiary),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.page,
      canvasColor: c.page,
      fontFamily: ConsolarrTypeScale.family,
      package: ConsolarrTypeScale.package,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: c.chrome,
        foregroundColor: c.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: textTheme.titleMedium,
      ),
      cardTheme: CardThemeData(
        color: c.card,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: ConsolarrRadii.card),
      ),
      // An unselected chip is told apart from its surface by the outline
      // alone: the border role keeps it at 3:1. A selected chip is filled.
      chipTheme: ChipThemeData(
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? BorderSide.none
              : BorderSide(color: c.border),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: touch.size,
          foregroundColor: c.textPrimary,
        ),
      ),
      // A floated label sits within the 4dp the contrast guideline samples
      // around the field's text. In the accent or secondary colour, its
      // anti-aliased edge reads as the text colour and fall below
      // 4.5:1; the strongest text colour keeps it above.
      inputDecorationTheme: InputDecorationTheme(
        floatingLabelStyle: TextStyle(color: c.textPrimary),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {TargetPlatform.android: ConsolarrPageTransitionsBuilder()},
      ),
      visualDensity: VisualDensity.standard,
      extensions: [ConsolarrRolesExtension(c)],
    );
  }
}
