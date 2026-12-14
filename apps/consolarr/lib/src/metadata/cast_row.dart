// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// One person of a cast list. Name and role are plain text; [photo] is only
/// ever a server image or a validated public image (never an arbitrary URL).
@immutable
class CastEntry {
  const CastEntry({required this.name, this.role, this.photo});

  final String name;
  final String? role;
  final ImageProvider? photo;
}

/// Width of one card at the default text size, and size of the round photo.
/// The card widens as much as its text grows (up to [_maxCardScale]) so an
/// ordinary name is not cut mid-word at large text.
const _cardWidth = 96.0;
const _maxCardScale = 2.0;
const _photoSize = 72.0;

/// A horizontally scrolling row of cast members: round photo (a placeholder
/// icon when there is none, or when it fails to load), name and role.
///
/// Photos are decoded at display size. The row's height and the cards'
/// width follow the size the text is actually drawn at, so nonlinear text
/// scaling (which grows small text more than large sizes) is handled: a name
/// or role takes at most two lines and ends in an ellipsis instead of being
/// clipped.
class CastRow extends StatelessWidget {
  const CastRow({required this.entries, super.key});

  final List<CastEntry> entries;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final textStyle = Theme.of(context).textTheme.bodySmall;
    final fontSize = textStyle?.fontSize ?? 12;
    // Scale the font size itself, never a length: a nonlinear scaler grows
    // 12 and 96 by different factors.
    final scaledFont = scaler.scale(fontSize);
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: textStyle),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout();
    final lineHeight = math.max(scaledFont * 1.5, painter.preferredLineHeight);
    painter.dispose();
    // Photo, gap and up to two lines of name and two of role.
    final height = _photoSize + ConsolarrSpacing.sm + lineHeight * 4;
    final cardWidth = (_cardWidth * scaledFont / fontSize).clamp(
      _cardWidth,
      _cardWidth * _maxCardScale,
    );
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: ConsolarrSpacing.sm),
        itemBuilder: (context, i) =>
            _CastCard(entry: entries[i], width: cardWidth),
      ),
    );
  }
}

class _CastCard extends StatelessWidget {
  const _CastCard({required this.entry, required this.width});

  final CastEntry entry;
  final double width;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final roles = context.roles;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final photo = entry.photo;
    final placeholder = ColoredBox(
      color: roles.raised,
      child: Icon(Icons.person_outline, color: roles.textSecondary),
    );
    final role = entry.role;
    return Semantics(
      container: true,
      label: role == null
          ? entry.name
          : l10n.castMemberSemantics(entry.name, role),
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipOval(
              child: SizedBox(
                width: _photoSize,
                height: _photoSize,
                child: photo == null
                    ? placeholder
                    : Image(
                        image: ResizeImage(
                          photo,
                          width: (_photoSize * dpr).round(),
                        ),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => placeholder,
                        frameBuilder: (_, child, frame, sync) =>
                            frame == null && !sync ? placeholder : child,
                      ),
              ),
            ),
            const SizedBox(height: ConsolarrSpacing.sm),
            Text(
              entry.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            if (role != null)
              Text(
                role,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: roles.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
