// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/sonarr/application/sonarr_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The grid or list switch, a top bar button of the library section. (Add is
/// the bottom bar's primary action, not a top bar button.)
class LibraryViewModeButton extends ConsumerWidget {
  const LibraryViewModeButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final isGrid = ref.watch(viewModeProvider) == LibraryViewMode.grid;
    return IconButton(
      tooltip: isGrid
          ? l10n.sonarrSwitchToListTooltip
          : l10n.sonarrSwitchToGridTooltip,
      icon: Icon(isGrid ? Icons.view_list_outlined : Icons.grid_view),
      onPressed: () => ref
          .read(viewModeProvider.notifier)
          .set(isGrid ? LibraryViewMode.list : LibraryViewMode.grid),
    );
  }
}
