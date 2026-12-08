// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/presentation/profile_widgets.dart';
import 'package:consolarr/features/settings/presentation/settings_page.dart';
import 'package:consolarr/src/providers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// The value of the startup choice that means "the profile used last".
const _startupLast = 'last';

/// Profiles (SRV-16): separate groups of servers, so data of one group never
/// shows up in another. List, add, rename, reorder with buttons, the startup
/// choice, delete and switch.
///
/// Every change of the active profile goes through `ProfileSwitcher`. Profile
/// names are user text: shown isolated and ellipsized, never logged and never
/// part of an analytics event.
class ProfilesScreen extends ConsumerWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profiles = ref.watch(profilesProvider);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final padding = EdgeInsets.fromLTRB(
      ConsolarrSpacing.gutter,
      ConsolarrSpacing.md,
      ConsolarrSpacing.gutter,
      ConsolarrSpacing.lg + bottom,
    );
    return ScreenTracker(
      screen: ScreenName.settingsProfiles,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.profilesTitle)),
        body: SafeArea(
          bottom: false,
          child: profiles.when(
            loading: () => ListView.separated(
              physics: const NeverScrollableScrollPhysics(),
              padding: padding,
              itemCount: 3,
              separatorBuilder: (_, _) =>
                  const SizedBox(height: ConsolarrSpacing.md),
              itemBuilder: (_, _) => const SkeletonBox(height: 120),
            ),
            error: (e, _) => Padding(
              padding: padding,
              child: ErrorState(
                headline: l10n.profilesLoadErrorHeadline,
                message: l10n.profilesLoadErrorMessage,
                retryLabel: l10n.serversRetry,
                onRetry: () => ref.invalidate(profilesProvider),
              ),
            ),
            data: (list) => _ProfilesBody(profiles: list, padding: padding),
          ),
        ),
      ),
    );
  }
}

class _ProfilesBody extends ConsumerStatefulWidget {
  const _ProfilesBody({required this.profiles, required this.padding});

  final List<ConnectionProfile> profiles;
  final EdgeInsets padding;

  @override
  ConsumerState<_ProfilesBody> createState() => _ProfilesBodyState();
}

class _ProfilesBodyState extends ConsumerState<_ProfilesBody> {
  List<ConnectionProfile> get profiles => widget.profiles;
  EdgeInsets get padding => widget.padding;

  /// A delete is under way (reading, asking, switching, deleting): a second
  /// tap meanwhile would open a second dialog for the same profile.
  bool _deleting = false;

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _move(int from, int delta) async {
    final to = from + delta;
    if (to < 0 || to >= profiles.length) return false;
    final ids = [for (final p in profiles) p.id];
    ids.insert(to, ids.removeAt(from));
    // Read before the await: the screen can go away while storage works.
    final repo = ref.read(connectionProfileRepositoryProvider);
    final failed = context.l10n.profilesActionFailed;
    try {
      await repo.reorder(ids);
    } on Object {
      _say(failed);
      return false;
    }
    return true;
  }

  Future<void> _setStartup(String choice) async {
    // Read before the await: the screen can go away while storage works.
    final repo = ref.read(connectionProfileRepositoryProvider);
    final tracker = ref.read(eventTrackerProvider);
    final failed = context.l10n.profilesActionFailed;
    try {
      await repo.setStartupMode(
        choice == _startupLast ? const LastUsedProfile() : FixedProfile(choice),
      );
      unawaited(
        tracker.track(
          SettingsStartupProfileChangedEvent(
            mode: choice == _startupLast
                ? StartupModeParam.last
                : StartupModeParam.fixed,
          ),
        ),
      );
    } on Object {
      _say(failed);
    }
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(connectionProfileRepositoryProvider);
    final tracker = ref.read(eventTrackerProvider);
    final name = await showProfileNameDialog(
      context,
      title: l10n.profilesNewTitle,
      confirmLabel: l10n.profilesNameCreate,
    );
    if (name == null) return;
    final result = await repo.create(name);
    if (result.isErr) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.profilesActionFailed)),
      );
    } else {
      unawaited(tracker.track(const ServersProfileCreatedEvent()));
    }
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    ConnectionProfile profile,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(connectionProfileRepositoryProvider);
    final tracker = ref.read(eventTrackerProvider);
    final name = await showProfileNameDialog(
      context,
      title: l10n.profilesRenameTitle,
      confirmLabel: l10n.profilesNameSave,
      initial: profile.name,
    );
    if (name == null) return;
    final result = await repo.rename(profile.id, name);
    if (result.isErr) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.profilesActionFailed)),
      );
    } else {
      unawaited(tracker.track(const ServersProfileRenamedEvent()));
    }
  }

  Future<void> _switch(
    BuildContext context,
    WidgetRef ref,
    ConnectionProfile profile,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await ref.read(profileSwitcherProvider).switchTo(profile.id);
    final ok =
        result == ProfileSwitchResult.switched ||
        result == ProfileSwitchResult.alreadyActive ||
        result == ProfileSwitchResult.superseded;
    if (!ok) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.profilesActionFailed)),
      );
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ConnectionProfile profile,
  ) async {
    if (_deleting) return;
    _deleting = true;
    try {
      await _deleteFlow(context, ref, profile);
    } finally {
      _deleting = false;
    }
  }

  /// Deleting the active profile is two steps through `ProfileSwitcher`:
  /// switch to the profile the user will land in, then delete. If the app
  /// locks in between, the switch has happened and the delete is refused (a
  /// delete is never deferred): the user is in another profile, the profile
  /// and its servers are untouched, and the message says so.
  Future<void> _deleteFlow(
    BuildContext context,
    WidgetRef ref,
    ConnectionProfile profile,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(connectionProfileRepositoryProvider);
    final int servers;
    final ConnectionProfile active;
    try {
      servers = (await repo.loadServerCounts())[profile.id] ?? 0;
      active = await repo.loadActive();
    } on Object {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.profilesActionFailed)),
      );
      return;
    }
    if (!context.mounted) return;
    final others = [
      for (final p in profiles)
        if (p.id != profile.id) p,
    ];
    if (others.isEmpty) return; // The last profile is never deleted.
    final how = await showProfileDeleteDialog(
      context,
      profile: profile,
      others: others,
      servers: servers,
      isActive: active.id == profile.id,
    );
    // The screen can be gone while the dialog was open.
    if (how == null || !mounted) return;

    final switcher = ref.read(profileSwitcherProvider);
    // The active profile is left first, through the switcher: images are
    // cleared, the epoch bumps and the app shows the dashboard root before
    // any server of the old profile goes (its connections are closed by then).
    var switchedFirst = false;
    if (active.id == profile.id) {
      final fallback = switch (how) {
        MoveServersTo(:final profileId) => profileId,
        DeleteServers() => others.first.id,
      };
      final switched = await switcher.switchTo(
        fallback,
        source: ProfileSwitchSourceParam.delete,
      );
      if (switched != ProfileSwitchResult.switched &&
          switched != ProfileSwitchResult.alreadyActive) {
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.profilesActionFailed)),
        );
        return;
      }
      switchedFirst = true;
    }
    final outcome = await switcher.deleteProfile(profile.id, how);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(switch (outcome) {
          ProfileDeleteOutcome.deleted => l10n.profilesDeleted,
          ProfileDeleteOutcome.locked when switchedFirst =>
            l10n.profilesDeleteLockedAfterSwitch,
          _ => l10n.profilesActionFailed,
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = ref.watch(activeProfileProvider);
    final counts = ref.watch(profileServerCountsProvider);
    final startup = ref.watch(profileStartupModeProvider);
    final countMap = counts.hasValue ? counts.requireValue : null;
    final activeId = active.hasValue ? active.requireValue.id : null;
    final roles = context.roles;
    final theme = Theme.of(context);

    final startupKey = startup.when(
      data: (mode) => switch (mode) {
        LastUsedProfile() => _startupLast,
        FixedProfile(:final profileId) => profileId,
      },
      loading: () => _startupLast,
      error: (_, _) => _startupLast,
    );

    return ListView(
      padding: padding,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: ConsolarrSpacing.sm,
            bottom: ConsolarrSpacing.sm,
          ),
          child: Semantics(
            header: true,
            container: true,
            child: Text(
              l10n.profilesListHeading,
              style: theme.textTheme.labelLarge?.copyWith(
                color: roles.textSecondary,
              ),
            ),
          ),
        ),
        for (var i = 0; i < profiles.length; i++)
          _ProfileRow(
            key: ValueKey('profile-row-${profiles[i].id}'),
            profile: profiles[i],
            index: i,
            count: profiles.length,
            isActive: profiles[i].id == activeId,
            servers: countMap == null ? null : (countMap[profiles[i].id] ?? 0),
            onMove: (delta) => _move(i, delta),
            onSwitch: () => _switch(context, ref, profiles[i]),
            onRename: () => _rename(context, ref, profiles[i]),
            onDelete: () => _delete(context, ref, profiles[i]),
          ),
        Material(
          color: roles.card,
          borderRadius: ConsolarrRadii.card,
          clipBehavior: Clip.antiAlias,
          child: SettingsRow(
            title: l10n.profilesAdd,
            icon: Icons.add,
            onTap: () => _add(context, ref),
          ),
        ),
        if (profiles.length == 1)
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: ConsolarrSpacing.sm,
              end: ConsolarrSpacing.sm,
              top: ConsolarrSpacing.sm,
            ),
            child: Text(
              l10n.profilesLastNote,
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: ConsolarrSpacing.section),
        SettingsSection(
          title: l10n.profilesStartupSection,
          footer: l10n.profilesStartupFooter,
          children: [
            ChoiceSheetRow<String>(
              title: l10n.profilesStartupTitle,
              icon: Icons.play_circle_outline,
              closeLabel: l10n.settingsClose,
              enabled: startup.hasValue,
              options: [
                ChoiceOption(
                  value: _startupLast,
                  label: l10n.profilesStartupLast,
                ),
                for (final p in profiles)
                  ChoiceOption(value: p.id, label: profileTitle(l10n, p)),
              ],
              selected: startupKey,
              onSelected: _setStartup,
            ),
          ],
        ),
      ],
    );
  }
}

class _ProfileRow extends StatefulWidget {
  const _ProfileRow({
    required this.profile,
    required this.index,
    required this.count,
    required this.isActive,
    required this.servers,
    required this.onMove,
    required this.onSwitch,
    required this.onRename,
    required this.onDelete,
    super.key,
  });

  final ConnectionProfile profile;
  final int index;
  final int count;
  final bool isActive;

  /// `null` while the counts are not known.
  final int? servers;
  final Future<bool> Function(int delta) onMove;
  final VoidCallback onSwitch;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_ProfileRow> createState() => _ProfileRowState();
}

class _ProfileRowState extends State<_ProfileRow> {
  final FocusNode _up = FocusNode(debugLabel: 'profile move up');
  final FocusNode _down = FocusNode(debugLabel: 'profile move down');

  /// The direction of a move this row asked for and that has not landed yet.
  int? _pending;

  @override
  void dispose() {
    _up.dispose();
    _down.dispose();
    super.dispose();
  }

  Future<void> _move(int delta) async {
    _pending = delta;
    final moved = await widget.onMove(delta);
    if (!mounted) return;
    if (!moved) _pending = null;
  }

  @override
  void didUpdateWidget(_ProfileRow old) {
    super.didUpdateWidget(old);
    final delta = _pending;
    if (delta == null || old.index == widget.index) return;
    _pending = null;
    // After the frame that shows the new order: put the focus back on the
    // button that was used (the other one when this end of the list was
    // reached and it is disabled now), and tell screen readers where the
    // profile went.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final atTop = widget.index == 0;
      final atBottom = widget.index == widget.count - 1;
      final node = delta < 0 ? (atTop ? _down : _up) : (atBottom ? _up : _down);
      node.requestFocus();
      final l10n = context.l10n;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          l10n.profilesMovedAnnouncement(
            profileNameArg(l10n, widget.profile),
            widget.index + 1,
            widget.count,
          ),
          Directionality.of(context),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final p = widget.profile;
    final name = profileNameArg(l10n, p);
    final many = widget.count > 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: ConsolarrSpacing.md),
      child: Material(
        color: context.roles.card,
        borderRadius: ConsolarrRadii.card,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ConsolarrSpacing.lg,
            vertical: ConsolarrSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ExcludeSemantics(child: Icon(Icons.folder_outlined)),
                  const SizedBox(width: ConsolarrSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profileTitle(l10n, p),
                          key: const ValueKey('profile-title'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        if (widget.servers != null)
                          Text(
                            l10n.profilesServerCount(widget.servers!),
                            style: theme.textTheme.bodyMedium,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: ConsolarrSpacing.sm),
              Wrap(
                spacing: ConsolarrSpacing.xs,
                runSpacing: ConsolarrSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.isActive)
                    StatusChip(
                      label: l10n.profilesActiveBadge,
                      icon: Icons.check,
                      tone: StatusTone.info,
                    )
                  else
                    TextButton(
                      key: ValueKey('profile-switch-${p.id}'),
                      onPressed: widget.onSwitch,
                      child: Text(
                        l10n.profilesSwitch,
                        semanticsLabel: l10n.profilesSwitchLabel(name),
                      ),
                    ),
                  if (many) ...[
                    IconButton(
                      focusNode: _up,
                      tooltip: l10n.profilesMoveUp(name),
                      icon: const Icon(Icons.arrow_upward),
                      onPressed: widget.index == 0 ? null : () => _move(-1),
                    ),
                    IconButton(
                      focusNode: _down,
                      tooltip: l10n.profilesMoveDown(name),
                      icon: const Icon(Icons.arrow_downward),
                      onPressed: widget.index == widget.count - 1
                          ? null
                          : () => _move(1),
                    ),
                  ],
                  IconButton(
                    tooltip: l10n.profilesRename(name),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: widget.onRename,
                  ),
                  if (many)
                    IconButton(
                      tooltip: l10n.profilesDelete(name),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: widget.onDelete,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for a profile name. Returns the checked name (trimmed, 1 to
/// [maxProfileNameLength] characters, no control characters) or `null` when
/// cancelled. A refused name keeps the dialog open and says why.
Future<String?> showProfileNameDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) =>
      _NameDialog(title: title, confirmLabel: confirmLabel, initial: initial),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initial,
  });

  final String title;
  final String confirmLabel;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  ProfileNameProblem? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final check = checkProfileName(_controller.text);
    if (check.name == null) {
      setState(() => _problem = check.problem);
      return;
    }
    Navigator.of(context).pop(check.name);
  }

  String? _message(AppLocalizations l10n) => switch (_problem) {
    null => null,
    ProfileNameProblem.empty => l10n.profilesNameEmpty,
    ProfileNameProblem.tooLong => l10n.profilesNameTooLong(
      maxProfileNameLength,
    ),
    ProfileNameProblem.controlCharacter => l10n.profilesNameInvalid,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        // Once a problem was shown, it follows what the user types.
        onChanged: (text) {
          if (_problem != null) {
            setState(() => _problem = checkProfileName(text).problem);
          }
        },
        decoration: InputDecoration(
          labelText: l10n.profilesNameLabel,
          errorText: _message(l10n),
          errorMaxLines: 3,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.settingsCancel),
        ),
        TextButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// Asks what happens to the servers of [profile] when it is deleted. Returns
/// the choice, or `null` when cancelled. A profile without servers gets a
/// plain confirmation; otherwise the servers are moved to a chosen profile or
/// deleted with it, and the second choice spells out that their keys,
/// passwords and certificate pins go too.
Future<ProfileDeletion?> showProfileDeleteDialog(
  BuildContext context, {
  required ConnectionProfile profile,
  required List<ConnectionProfile> others,
  required int servers,
  required bool isActive,
}) => showDialog<ProfileDeletion>(
  context: context,
  builder: (context) => _DeleteDialog(
    profile: profile,
    others: others,
    servers: servers,
    isActive: isActive,
  ),
);

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({
    required this.profile,
    required this.others,
    required this.servers,
    required this.isActive,
  });

  final ConnectionProfile profile;
  final List<ConnectionProfile> others;
  final int servers;
  final bool isActive;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _move = true;
  late String _target = widget.others.first.id;

  ConnectionProfile get _targetProfile =>
      widget.others.firstWhere((p) => p.id == _target);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final hasServers = widget.servers > 0;
    // The profile the app shows once this one is gone.
    final fallback = hasServers && _move ? _targetProfile : widget.others.first;
    return AlertDialog(
      scrollable: true,
      title: Text(
        l10n.profilesDeleteTitle(profileNameArg(l10n, widget.profile)),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasServers
                ? l10n.profilesDeleteBodyServers(widget.servers)
                : l10n.profilesDeleteBodyEmpty,
          ),
          if (hasServers) ...[
            const SizedBox(height: ConsolarrSpacing.sm),
            ProfileOptionTile(
              label: l10n.profilesDeleteMoveOption,
              hint: l10n.profilesDeleteMoveHint,
              selected: _move,
              onTap: () => setState(() => _move = true),
            ),
            if (_move)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: ConsolarrSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.profilesDeleteMoveTarget,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    for (final p in widget.others)
                      ProfileOptionTile(
                        label: profileTitle(l10n, p),
                        selected: p.id == _target,
                        onTap: () => setState(() => _target = p.id),
                      ),
                  ],
                ),
              ),
            ProfileOptionTile(
              label: l10n.profilesDeleteDropOption,
              hint: l10n.profilesDeleteDropWarning,
              selected: !_move,
              onTap: () => setState(() => _move = false),
            ),
          ],
          if (widget.isActive) ...[
            const SizedBox(height: ConsolarrSpacing.sm),
            Text(
              l10n.profilesDeleteActiveNote(profileNameArg(l10n, fallback)),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.settingsCancel),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: () => Navigator.of(context).pop(
            hasServers && _move
                ? MoveServersTo(_target)
                : (hasServers
                      ? const DeleteServers()
                      // No servers: either way nothing is moved or deleted.
                      : MoveServersTo(widget.others.first.id)),
          ),
          child: Text(l10n.profilesDeleteConfirm),
        ),
      ],
    );
  }
}
