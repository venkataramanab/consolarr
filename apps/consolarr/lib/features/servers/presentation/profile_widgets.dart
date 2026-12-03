// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// How a profile is named on screen as a **title**: the localized "Default"
/// for the built-in profile (stored empty), else the user's text wrapped in a
/// bidirectional isolate, so an Arabic name in an English screen (or the
/// reverse) cannot reorder the text and digits around it.
///
/// Display only: never log it, never put it in analytics.
String profileTitle(AppLocalizations l10n, ConnectionProfile profile) =>
    profile.name.isEmpty ? l10n.profileDefaultName : isolate(profile.name);

/// The name to pass as a `{name}` placeholder of an ARB message. The message
/// puts the isolate around it itself, so it is passed raw here.
String profileNameArg(AppLocalizations l10n, ConnectionProfile profile) =>
    profile.name.isEmpty ? l10n.profileDefaultName : profile.name;

/// A tappable row with a radio mark, for a choice among profiles or modes.
/// Announced as a button in a mutually exclusive group, and as checked when
/// [selected]. With [selected] `null` it is a plain action row (no mark).
class ProfileOptionTile extends StatelessWidget {
  const ProfileOptionTile({
    required this.label,
    required this.onTap,
    this.hint,
    this.selected,
    super.key,
  });

  /// Already prepared for display (see [profileTitle]).
  final String label;
  final String? hint;
  final bool? selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final on = selected ?? false;
    return Semantics(
      inMutuallyExclusiveGroup: selected != null,
      checked: selected == null ? null : on,
      button: true,
      label: ConsolarrSeparators.of(context).joinList([label, hint]),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: TouchTargets.of(context).minimum,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: ConsolarrSpacing.sm),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge,
                      ),
                      if (hint != null)
                        Text(hint!, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                if (selected != null) ...[
                  const SizedBox(width: ConsolarrSpacing.md),
                  Icon(
                    on
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: on ? roles.accent : roles.textSecondary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
