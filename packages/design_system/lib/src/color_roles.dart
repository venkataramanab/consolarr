// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show Brightness;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

/// Named colour roles.
///
/// Depth comes from a ladder of neighbouring tonal surfaces (never pure
/// black, never neutral grey) rather than shadows. Text has three tiers and
/// every tier meets WCAG AA (4.5:1) on every surface. Status colours always
/// travel with a text or icon twin; colour is never the only signal.
@immutable
class ConsolarrColorRoles {
  const ConsolarrColorRoles({
    required this.brightness,
    required this.chrome,
    required this.page,
    required this.card,
    required this.raised,
    required this.track,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.onAccent,
    required this.success,
    required this.warning,
    required this.error,
    required this.scrim,
  });

  /// Charcoal tonal surfaces on one blue-slate hue, one teal accent.
  static const dark = ConsolarrColorRoles(
    brightness: Brightness.dark,
    chrome: Color(0xFF14171C),
    page: Color(0xFF181B21),
    card: Color(0xFF1F232A),
    raised: Color(0xFF272C34),
    track: Color(0xFF303640),
    border: Color(0xFF7A8392),
    textPrimary: Color(0xFFECEFF4),
    textSecondary: Color(0xFFB9C0CC),
    textTertiary: Color(0xFF97A0AF),
    accent: Color(0xFF5CC8D7),
    onAccent: Color(0xFF08191D),
    success: Color(0xFF7BD99A),
    warning: Color(0xFFF0C369),
    error: Color(0xFFFF8F8F),
    scrim: Color(0x8A000000),
  );

  /// The same tonal ladder, inverted.
  static const light = ConsolarrColorRoles(
    brightness: Brightness.light,
    chrome: Color(0xFFE6EAF0),
    page: Color(0xFFF2F4F8),
    card: Color(0xFFFBFCFD),
    raised: Color(0xFFFFFFFF),
    track: Color(0xFFDCE1E9),
    border: Color(0xFF7A8391),
    textPrimary: Color(0xFF12161D),
    textSecondary: Color(0xFF3F4856),
    textTertiary: Color(0xFF4A5463),
    accent: Color(0xFF0A6A7D),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF1B6B3A),
    warning: Color(0xFF8A5A00),
    error: Color(0xFFB3261E),
    scrim: Color(0x8A000000),
  );

  /// High-contrast dark variant: near-white text on deeper surfaces, text and
  /// status colours at WCAG AAA (7:1) on every surface, a track and border that reach 3:1 on every surface.
  static const darkHighContrast = ConsolarrColorRoles(
    brightness: Brightness.dark,
    chrome: Color(0xFF0B0D10),
    page: Color(0xFF0F1216),
    card: Color(0xFF161A20),
    raised: Color(0xFF1E232B),
    track: Color(0xFF727C8A),
    border: Color(0xFF727C8A),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFE6EAF0),
    textTertiary: Color(0xFFCFD6E1),
    accent: Color(0xFF86E3F1),
    onAccent: Color(0xFF020A0C),
    success: Color(0xFF9BF0B6),
    warning: Color(0xFFFFD98A),
    error: Color(0xFFFFB3B3),
    scrim: Color(0xCC000000),
  );

  /// High-contrast light variant (AAA on every surface).
  static const lightHighContrast = ConsolarrColorRoles(
    brightness: Brightness.light,
    chrome: Color(0xFFE9EDF3),
    page: Color(0xFFFFFFFF),
    card: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    track: Color(0xFF6B7280),
    border: Color(0xFF6B7280),
    textPrimary: Color(0xFF000000),
    textSecondary: Color(0xFF1B222D),
    textTertiary: Color(0xFF2F3947),
    accent: Color(0xFF004B59),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF0B4F26),
    warning: Color(0xFF5C3A00),
    error: Color(0xFF8C1A13),
    scrim: Color(0xCC000000),
  );

  /// The roles for [brightness], in the high-contrast variant when asked.
  static ConsolarrColorRoles forBrightness(
    Brightness brightness, {
    bool highContrast = false,
  }) => switch ((brightness, highContrast)) {
    (Brightness.dark, false) => dark,
    (Brightness.dark, true) => darkHighContrast,
    (Brightness.light, false) => light,
    (Brightness.light, true) => lightHighContrast,
  };

  /// Whether this is one of the high-contrast variants.
  bool get isHighContrast =>
      identical(this, darkHighContrast) || identical(this, lightHighContrast);

  final Brightness brightness;

  // Surface ladder, outermost to innermost.
  /// Navigation chrome (floating bars).
  final Color chrome;

  /// Page background.
  final Color page;

  /// Cards.
  final Color card;

  /// Raised cards and chips.
  final Color raised;

  /// Progress track.
  final Color track;

  /// Outlines that alone tell a control from its surface, such as an
  /// unselected chip: 3:1 (WCAG 1.4.11) on every surface, the glass sheet
  /// included.
  final Color border;

  // Text tiers.
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  // Accent and status.
  final Color accent;
  final Color onAccent;
  final Color success;
  final Color warning;
  final Color error;

  /// The dim layer behind a modal drawer or dialog. Darker in the
  /// high-contrast variants so the page behind it recedes further.
  final Color scrim;

  /// Surfaces text is drawn on, outermost to innermost. [track] is not one of
  /// them: it is a graphic (progress track, skeleton, borders, dividers) and
  /// carries no text.
  List<Color> get surfaces => [chrome, page, card, raised];

  /// Non-text colours that must stay distinguishable from every surface (in
  /// the high-contrast variants at 3:1, WCAG 1.4.11).
  List<Color> get graphics => [track, border];

  /// All text tiers, strongest first.
  List<Color> get textTiers => [textPrimary, textSecondary, textTertiary];

  /// Soft status colours.
  List<Color> get statusColors => [success, warning, error];
}
