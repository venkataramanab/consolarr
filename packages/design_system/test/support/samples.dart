// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

const longText =
    'An extraordinarily long title that keeps going and going well past any '
    'reasonable width so that wrapping and ellipsis are exercised properly';

const fingerprintSample =
    'AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:'
    'AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89';

/// Named widgets, each pumped under the whole harness matrix.
Map<String, Widget Function()> componentSamples() => {
  'GlassBar': () =>
      const GlassBar(padding: EdgeInsets.all(12), child: Text(longText)),
  'FloatingNavBar': () => Align(
    alignment: Alignment.bottomCenter,
    child: FloatingNavBar(
      selectedIndex: 1,
      onSelected: (_) {},
      destinations: const [
        FloatingNavDestination(
          icon: Icons.tv_outlined,
          selectedIcon: Icons.tv,
          label: 'Series library',
        ),
        FloatingNavDestination(
          icon: Icons.download_outlined,
          selectedIcon: Icons.download,
          label: 'Torrents and downloads',
          badge: Icon(Icons.circle, size: 8),
        ),
        FloatingNavDestination(
          icon: Icons.dns_outlined,
          selectedIcon: Icons.dns,
          label: 'Servers',
        ),
      ],
    ),
  ),
  'FloatingNavBar (primary action)': sampleBarWithAction,
  'FloatingNavBar (actions)': sampleActionBar,
  'GlassDrawer': () => SizedBox(
    height: 520,
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: GlassDrawer(
        label: 'Main menu',
        sections: sampleDrawerSections(),
        header: sampleDrawerHeader,
        footer: sampleDrawerFooter(),
      ),
    ),
  ),
  'GlassDrawer (long labels)': () => SizedBox(
    height: 520,
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: GlassDrawer(
        label: longText,
        sections: [
          NavDrawerSection(
            title: longText,
            items: [
              NavDrawerItem(
                icon: Icons.tv_outlined,
                selectedIcon: Icons.tv,
                label: longText,
                semanticsHint: '2 alerts',
                badge: const Icon(Icons.circle, size: 8),
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    ),
  ),
  'PosterCard': () => Padding(
    padding: const EdgeInsets.all(16),
    child: SizedBox(
      width: 120,
      child: PosterCard(
        title: longText,
        subtitle: longText,
        badges: const [
          StatusChip(label: 'Continuing', icon: Icons.play_arrow),
          StatusChip(label: 'Monitored', icon: Icons.bookmark),
        ],
        onTap: () {},
      ),
    ),
  ),
  'PosterBadge': () => const Padding(
    padding: EdgeInsets.all(16),
    child: Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        PosterBadge(
          icon: Icons.error_outline,
          tone: StatusTone.warning,
          label: longText,
        ),
        PosterBadge(
          icon: Icons.local_movies_outlined,
          tone: StatusTone.info,
          semanticsLabel: 'In cinemas',
        ),
      ],
    ),
  ),
  'MediaListTile': () => Padding(
    padding: const EdgeInsets.all(16),
    child: MediaListTile(
      title: longText,
      metadata: const [longText, '2021', 'Network'],
      leading: const ArtworkPlaceholder(),
      trailing: const StatusChip(label: 'Ended', icon: Icons.stop),
      onTap: () {},
    ),
  ),
  'ProgressFillRow': () => Padding(
    padding: const EdgeInsets.all(16),
    child: ProgressFillRow(
      title: longText,
      progress: 0.42,
      state: ProgressRowState.active,
      stateIcon: Icons.arrow_downward,
      stateLabel: 'Downloading',
      progressLabel: '42%',
      semanticsLabel: 'Downloading, 42 percent',
      details: const ['12.5 MB/s', '1h 20m left', 'Ratio 0.5', '4.2 GB'],
      onTap: () {},
    ),
  ),
  'StatusChip': () => const Padding(
    padding: EdgeInsets.all(16),
    child: StatusChip(
      label: longText,
      icon: Icons.check_circle,
      tone: StatusTone.success,
      details: longText,
      initiallyExpanded: true,
    ),
  ),
  'BusyIndicator': () => const Padding(
    padding: EdgeInsets.all(16),
    child: Column(
      children: [
        BusyIndicator(semanticLabel: 'Loading'),
        BusyIndicator.linear(semanticLabel: 'Computing'),
      ],
    ),
  ),
  'SkeletonBox': () => const Padding(
    padding: EdgeInsets.all(16),
    child: Column(
      children: [
        SkeletonBox(height: 24),
        SizedBox(height: 8),
        SkeletonBox(width: 200, height: 24),
      ],
    ),
  ),
  'EmptyState': () => EmptyState(
    icon: Icons.tv_off,
    headline: longText,
    message: longText,
    actionLabel: 'Add a server with a long label',
    onAction: () {},
  ),
  'ConfirmDialog': () => const ConfirmDialog(
    title: longText,
    message: longText,
    cancelLabel: 'Cancel',
    confirmLabel: 'Delete everything',
  ),
  'ErrorState': () => ErrorState(
    headline: longText,
    message: longText,
    hint: longText,
    retryLabel: 'Try again',
    onRetry: () {},
    secondaryLabel: 'Edit server',
    onSecondary: () {},
  ),
  'OfflineBanner': () => Padding(
    padding: const EdgeInsets.all(16),
    child: OfflineBanner(
      message: longText,
      ageText: longText,
      retryLabel: 'Reconnect',
      onRetry: () {},
    ),
  ),
  'CertificateTrustSheet (first use)': () =>
      _trustSheet(CertificateSheetVariant.firstUse),
  'CertificateTrustSheet (mismatch)': () =>
      _trustSheet(CertificateSheetVariant.mismatch),
  'CertificateTrustSheet (expired)': () =>
      _trustSheet(CertificateSheetVariant.expired),
  'ArtworkPlaceholder': () => const Padding(
    padding: EdgeInsets.all(16),
    child: SizedBox(width: 120, height: 180, child: ArtworkPlaceholder()),
  ),
  'MeasuredBarHeight': () => MeasuredBarHeight(
    height: ValueNotifier<double>(0),
    child: const GlassBar(padding: EdgeInsets.all(12), child: Text(longText)),
  ),
  'SecretTextField': () => const Padding(
    padding: EdgeInsets.all(16),
    child: SecretTextField(
      label: 'API key',
      showTooltip: 'Show',
      hideTooltip: 'Hide',
      helperText: 'Stored securely on this device',
    ),
  ),
  'SecretTextField (long)': () => const Padding(
    padding: EdgeInsets.all(16),
    child: SecretTextField(
      label: longText,
      showTooltip: 'Show',
      hideTooltip: 'Hide',
      helperText: longText,
    ),
  ),

  'GlassSheet': () => SizedBox(
    height: 560,
    child: GlassSheet(
      title: longText,
      closeLabel: 'Close',
      toggleDetentLabel: 'Expand or collapse',
      detents: const GlassSheetDetents(initialFull: true),
      child: const Text(longText),
    ),
  ),
  'NestedMenu': () => Padding(
    padding: const EdgeInsets.all(16),
    child: NestedMenu(
      semanticsLabel: 'More actions',
      items: [
        const NestedMenuItem(label: longText, icon: Icons.sort),
        NestedMenuItem(
          label: 'Sort by',
          icon: Icons.sort,
          children: [NestedMenuItem(label: 'Title', onSelected: () {})],
        ),
        NestedMenuItem(
          label: 'Delete',
          icon: Icons.delete_outline,
          destructive: true,
          onSelected: () {},
        ),
        const NestedMenuItem(
          label: 'Search',
          icon: Icons.search,
          enabled: false,
          disabledReason: longText,
        ),
      ],
    ),
  ),
  'SortSheet': () => Padding(
    padding: const EdgeInsets.all(16),
    child: SortSheet<int>(
      title: 'Sort',
      showTitle: true,
      options: const [
        SortOption(key: 0, label: longText),
        SortOption(key: 1, label: 'Added'),
      ],
      selected: 0,
      ascending: true,
      ascendingLabel: 'Ascending',
      descendingLabel: 'Descending',
      saveAsDefaultLabel: 'Save as default for this list',
      applyLabel: 'Apply',
      onApply: (_, _, _) {},
    ),
  ),
  'FilterSheet': () => Padding(
    padding: const EdgeInsets.all(16),
    child: FilterSheet(
      title: 'Filter',
      activeCount: 2,
      activeCountLabel: '2 filters active',
      selection: const FilterSelection({
        'status': {'continuing'},
        'tags': {'a'},
      }),
      sections: const [
        FilterSection(
          id: 'status',
          label: 'Status',
          multiSelect: false,
          chips: [
            FilterChoice(id: 'continuing', label: 'Continuing'),
            FilterChoice(id: 'ended', label: longText),
          ],
        ),
        FilterSection(
          id: 'tags',
          label: 'Tags',
          chips: [
            FilterChoice(id: 'a', label: 'Tag A'),
            FilterChoice(id: 'b', label: 'Tag B'),
          ],
        ),
      ],
      clearAllLabel: 'Clear all',
      saveAsDefaultLabel: 'Save as default for this list',
      applyLabel: 'Apply',
      onApply: (_, _) {},
      onClear: () {},
    ),
  ),
  'SelectionBar': () => Padding(
    padding: const EdgeInsets.all(16),
    child: SelectionBar(
      selectedCount: 3,
      countLabel: '3 selected of a very long list of items',
      exitLabel: 'Exit selection',
      selectAllLabel: 'Select all',
      onExit: () {},
      onSelectAll: () {},
      actions: [
        SelectionAction(icon: Icons.pause, label: 'Pause', onPressed: () {}),
        SelectionAction(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onPressed: () {},
        ),
      ],
    ),
  ),
  'StagedReveal': () => const StagedReveal(
    revealKey: 'sample',
    order: 1,
    child: Padding(padding: EdgeInsets.all(16), child: Text(longText)),
  ),
  'SettingsSection': () => Padding(
    padding: const EdgeInsets.all(16),
    child: SettingsSection(
      title: longText,
      footer: longText,
      children: [
        SettingsRow(
          title: longText,
          subtitle: longText,
          icon: Icons.language,
          value: longText,
          onTap: () {},
        ),
        SwitchRow(
          title: longText,
          subtitle: longText,
          icon: Icons.lock_outline,
          value: true,
          onChanged: (_) {},
        ),
        ChoiceSheetRow<int>(
          title: 'Theme',
          icon: Icons.palette_outlined,
          closeLabel: 'Close',
          options: const [
            ChoiceOption(value: 0, label: 'Dark'),
            ChoiceOption(value: 1, label: longText, hint: 'Hint'),
          ],
          selected: 1,
          onSelected: (_) {},
        ),
      ],
    ),
  ),
  'SettingsRow (disabled)': () => Padding(
    padding: const EdgeInsets.all(16),
    child: SettingsRow(title: longText, enabled: false, onTap: () {}),
  ),
  'SwitchRow (off, disabled)': () => const Padding(
    padding: EdgeInsets.all(16),
    child: SwitchRow(title: longText, value: false, onChanged: null),
  ),
};

/// The drawer's destinations: the top-level services, one selected.
List<NavDrawerSection> sampleDrawerSections({
  int selected = 1,
  void Function(String label)? onTap,
}) {
  const names = ['Dashboard', 'Sonarr', 'Radarr', 'Torrents', 'Settings'];
  const icons = [
    (Icons.space_dashboard_outlined, Icons.space_dashboard),
    (Icons.tv_outlined, Icons.tv),
    (Icons.local_movies_outlined, Icons.local_movies),
    (Icons.download_outlined, Icons.download),
    (Icons.settings_outlined, Icons.settings),
  ];
  NavDrawerItem item(int i) => NavDrawerItem(
    icon: icons[i].$1,
    selectedIcon: icons[i].$2,
    label: names[i],
    selected: i == selected,
    onTap: () => onTap?.call(names[i]),
  );
  return [
    NavDrawerSection(items: [for (var i = 0; i < 4; i++) item(i)]),
    NavDrawerSection(title: 'App', items: [item(4)]),
  ];
}

/// The drawer's optional slots: an app name and a profile footer.
const sampleDrawerHeader = Padding(
  padding: EdgeInsets.fromLTRB(24, 16, 24, 8),
  child: Text('Consolarr'),
);

Widget sampleDrawerFooter() => SettingsRow(
  title: 'Home server',
  subtitle: 'Connected',
  icon: Icons.dns_outlined,
  onTap: () {},
);

/// A short bar: four sections and the primary "Add" action.
Widget sampleBarWithAction({
  List<String> labels = const ['Library', 'Calendar', 'Queue', 'Missing'],
  int selected = 0,
  String? groupLabel,
  VoidCallback? onAdd,
}) => Align(
  alignment: Alignment.bottomCenter,
  child: FloatingNavBar(
    selectedIndex: selected,
    onSelected: (_) {},
    groupLabel: groupLabel,
    destinations: [
      for (final (i, l) in labels.indexed)
        FloatingNavDestination(
          icon: [
            Icons.tv_outlined,
            Icons.calendar_month_outlined,
            Icons.downloading_outlined,
            Icons.search_off_outlined,
          ][i % 4],
          selectedIcon: [
            Icons.tv,
            Icons.calendar_month,
            Icons.downloading,
            Icons.search_off,
          ][i % 4],
          label: l,
        ),
    ],
    primaryAction: FloatingNavAction(
      icon: Icons.add,
      label: 'Add',
      onPressed: onAdd ?? () {},
    ),
  ),
);

/// An action-only bar (Torrents): Limits and the primary Add.
Widget sampleActionBar({VoidCallback? onLimits, VoidCallback? onAdd}) => Align(
  alignment: Alignment.bottomCenter,
  child: FloatingNavBar.actions(
    groupLabel: 'Torrent actions',
    actions: [
      FloatingNavAction(
        icon: Icons.speed,
        label: 'Limits',
        onPressed: onLimits ?? () {},
      ),
      FloatingNavAction(
        icon: Icons.add,
        label: 'Add',
        primary: true,
        onPressed: onAdd ?? () {},
      ),
    ],
  ),
);

CertificateTrustSheet _trustSheet(CertificateSheetVariant variant) =>
    CertificateTrustSheet(
      variant: variant,
      title: 'Certificate changed',
      serverName: longText,
      explanation: longText,
      warning: longText,
      fingerprintLabel: 'SHA-256 fingerprint',
      fingerprint: fingerprintSample,
      previousFingerprintLabel: 'Previously trusted',
      previousFingerprint: fingerprintSample,
      subjectLabel: 'Subject',
      subject: longText,
      issuerLabel: 'Issuer',
      issuer: longText,
      validityLabel: 'Valid',
      validity: 'Jan 1, 2026 to Jan 1, 2027',
      acceptLabel: 'Trust the new certificate',
      rejectLabel: 'Cancel',
      onAccept: () {},
      onReject: () {},
    );
