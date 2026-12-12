// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/presentation/calendar_page.dart';
import 'package:consolarr/features/radarr/presentation/library_page.dart';
import 'package:consolarr/features/radarr/presentation/missing_page.dart';
import 'package:consolarr/features/radarr/presentation/queue_page.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The screens of Radarr's bottom bar sections (NAV-03): one per section, each
/// in the same frame, a top bar over the section's page.
///
/// The sections are routes of the service's nested shell, so the shell keeps
/// each one's state (scroll position, filter, sort) while another is shown.
/// A section does not report `screen_viewed` itself: the shell reports one
/// per entry into a section (`AppSection.screen`).
///
/// This is the pattern a service with sections copies: a frame that owns the
/// top bar, and a screen per section that only says its title and which page
/// it holds.
class RadarrSectionFrame extends StatelessWidget {
  const RadarrSectionFrame({
    required this.title,
    required this.page,
    super.key,
  });

  /// The section's own name in the top bar.
  final String Function(AppLocalizations l10n) title;

  /// The section's page; it pads its scrollable with the given insets.
  final Widget Function(EdgeInsets padding) page;

  @override
  Widget build(BuildContext context) => FloatingTopBarScaffold(
    title: title(context.l10n),
    bodyBuilder: (context, padding) => Material(
      type: MaterialType.transparency,
      child: _BuiltWhenShown(builder: () => page(padding)),
    ),
  );
}

/// The movie library, the service root.
class RadarrLibraryScreen extends StatelessWidget {
  const RadarrLibraryScreen({super.key});

  @override
  Widget build(BuildContext context) => RadarrSectionFrame(
    title: (l10n) => l10n.radarrTitle,
    page: (padding) => LibraryPage(padding: padding),
  );
}

/// Release dates.
class RadarrCalendarScreen extends StatelessWidget {
  const RadarrCalendarScreen({super.key});

  @override
  Widget build(BuildContext context) => RadarrSectionFrame(
    title: (l10n) => l10n.radarrCalendarTitle,
    page: (padding) => CalendarPage(padding: padding),
  );
}

/// Active downloads. It polls while it is the visible section.
class RadarrQueueScreen extends StatelessWidget {
  const RadarrQueueScreen({super.key});

  @override
  Widget build(BuildContext context) => RadarrSectionFrame(
    title: (l10n) => l10n.radarrQueueTitle,
    page: (padding) => QueuePage(padding: padding),
  );
}

/// Missing and upcoming movies.
class RadarrMissingScreen extends StatelessWidget {
  const RadarrMissingScreen({super.key});

  @override
  Widget build(BuildContext context) => RadarrSectionFrame(
    title: (l10n) => l10n.radarrMissingTitle,
    page: (padding) => MissingPage(padding: padding),
  );
}

/// Builds [builder] the first time its place is on screen, and from then on
/// keeps it. A section that a pushed page covers from the start (a link to
/// one movie) is under tickers that are off, so it stays empty and makes no
/// request of its own; it builds when the page above is gone.
class _BuiltWhenShown extends StatefulWidget {
  const _BuiltWhenShown({required this.builder});

  final Widget Function() builder;

  @override
  State<_BuiltWhenShown> createState() => _BuiltWhenShownState();
}

class _BuiltWhenShownState extends State<_BuiltWhenShown> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    // Reads the inherited value, so this rebuilds when the place is shown.
    _shown = _shown || TickerMode.valuesOf(context).enabled;
    return _shown ? widget.builder() : const SizedBox.shrink();
  }
}
