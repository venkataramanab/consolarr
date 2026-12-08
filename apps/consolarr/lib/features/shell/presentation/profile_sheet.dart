// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/presentation/profile_widgets.dart';
import 'package:consolarr/features/settings/settings_paths.dart';
import 'package:consolarr/src/router.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// What the profile sheet was closed with.
sealed class ProfileSheetPick {
  const ProfileSheetPick();
}

/// A profile was picked (it may be the active one).
class ProfileSheetSwitch extends ProfileSheetPick {
  const ProfileSheetSwitch(this.profileId);
  final String profileId;
}

/// "Manage profiles" was picked.
class ProfileSheetManage extends ProfileSheetPick {
  const ProfileSheetManage();
}

/// Opens the profile sheet from the drawer footer and carries out the choice
/// (NAV-01, SRV-16): a picked profile is switched to through
/// [ProfileSwitcher] and the drawer closes; "Manage profiles" closes the drawer
/// and opens `/settings/profiles`.
///
/// Everything needed after the sheet closes is read **before** the first
/// `await`, so a drawer that went away meanwhile touches nothing disposed.
/// [closeDrawer] is called only while [context] is still mounted. A refused
/// switch (the app is locked) keeps the drawer and says so.
///
/// Neither the profile's name nor its id is logged here.
Future<void> showProfileSheet(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback closeDrawer,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final router = ref.read(routerProvider);
  final switcher = ref.read(profileSwitcherProvider);
  final pick = await showGlassSheet<ProfileSheetPick>(
    context: context,
    title: l10n.shellProfileSheetTitle,
    closeLabel: l10n.commonClose,
    builder: (_) => const ProfileSheetBody(),
  );
  // No `context.mounted` guard here: the lock closes the drawer while the
  // sheet stays, and a refused switch must still say so.
  if (pick == null) return;
  switch (pick) {
    case ProfileSheetManage():
      if (context.mounted) closeDrawer();
      router.go(SettingsPaths.profiles);
    case ProfileSheetSwitch(:final profileId):
      final result = await switcher.switchTo(
        profileId,
        source: ProfileSwitchSourceParam.drawer,
      );
      switch (result) {
        case ProfileSwitchResult.switched:
        case ProfileSwitchResult.alreadyActive:
          if (context.mounted) closeDrawer();
        case ProfileSwitchResult.locked:
          messenger?.showSnackBar(
            SnackBar(content: Text(l10n.shellProfileSwitchLocked)),
          );
        case ProfileSwitchResult.unknownProfile:
          messenger?.showSnackBar(
            SnackBar(content: Text(l10n.profilesActionFailed)),
          );
        case ProfileSwitchResult.superseded:
          break;
      }
  }
}

/// The body of the profile sheet: one radio row per profile (only the active
/// one is selected) and the "Manage profiles" row.
class ProfileSheetBody extends ConsumerWidget {
  const ProfileSheetBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profiles = ref.watch(profilesProvider);
    final activeId = ref.watch(activeProfileProvider).value?.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ConsolarrSpacing.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (profiles.hasValue)
            for (final p in profiles.requireValue)
              ProfileOptionTile(
                label: profileTitle(l10n, p),
                selected: p.id == activeId,
                onTap: () =>
                    Navigator.of(context)
                        .pop<ProfileSheetPick>(ProfileSheetSwitch(p.id)),
              )
          else if (profiles.hasError)
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: ConsolarrSpacing.sm,
              ),
              child: Text(l10n.profilesLoadErrorMessage),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: ConsolarrSpacing.sm),
              child: SkeletonBox(height: 48),
            ),
          const Divider(height: ConsolarrSpacing.lg),
          ProfileOptionTile(
            label: l10n.shellProfileManage,
            onTap: () =>
                Navigator.of(context)
                    .pop<ProfileSheetPick>(const ProfileSheetManage()),
          ),
          const SizedBox(height: ConsolarrSpacing.md),
        ],
      ),
    );
  }
}
