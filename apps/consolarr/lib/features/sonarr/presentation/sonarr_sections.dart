// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:consolarr/features/sonarr/presentation/calendar/calendar_actions.dart';
import 'package:consolarr/features/sonarr/presentation/calendar/calendar_body.dart';
import 'package:consolarr/features/sonarr/presentation/library/library_actions.dart';
import 'package:consolarr/features/sonarr/presentation/library/library_body.dart';
import 'package:consolarr/features/sonarr/presentation/queue/queue_body.dart';
import 'package:consolarr/features/sonarr/presentation/wanted/wanted_body.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The route the add-server and "check settings" shortcuts open.
const _serversRoute = '/servers';

void _openServers(BuildContext context) =>
    GoRouter.maybeOf(context)?.go(_serversRoute);

/// The screens of Sonarr's bottom bar sections (NAV-03): one per section, each
/// in the same frame, a top bar over the section's body.
///
/// The sections are routes of the service's nested shell, so the shell keeps
/// each one's state (scroll position, filter, sort) while another is shown. A
/// section does not report `screen_viewed` itself: the shell reports one per
/// entry into a section (`AppSection.screen`).
class SonarrSectionFrame extends StatelessWidget {
  const SonarrSectionFrame({
    required this.body,
    this.actions = const [],
    super.key,
  });

  /// The section's body; it pads its scrollable with the given insets.
  final Widget Function(EdgeInsets padding) body;

  /// Top bar buttons of the section.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => FloatingTopBarScaffold(
    title: context.l10n.sonarrTitle,
    actions: actions,
    bodyBuilder: (context, padding) => Material(
      type: MaterialType.transparency,
      child: _BuiltWhenShown(builder: () => body(padding)),
    ),
  );
}

/// The series library, the service root.
class SonarrLibraryScreen extends StatelessWidget {
  const SonarrLibraryScreen({this.onOpenServers, super.key});

  /// Opens the servers screen. Defaults to `go('/servers')`.
  final VoidCallback? onOpenServers;

  @override
  Widget build(BuildContext context) => SonarrSectionFrame(
    actions: const [LibraryViewModeButton()],
    body: (padding) => LibraryBody(
      padding: padding,
      onOpenServers: (context) {
        final callback = onOpenServers;
        if (callback != null) {
          callback();
        } else {
          _openServers(context);
        }
      },
    ),
  );
}

/// Upcoming episodes.
class SonarrCalendarScreen extends StatelessWidget {
  const SonarrCalendarScreen({super.key});

  @override
  Widget build(BuildContext context) => SonarrSectionFrame(
    actions: const [CalendarActions()],
    body: (padding) =>
        CalendarBody(padding: padding, onOpenServers: _openServers),
  );
}

/// Active downloads. It polls while it is the visible section.
class SonarrQueueScreen extends StatelessWidget {
  const SonarrQueueScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      SonarrSectionFrame(body: (padding) => QueueBody(padding: padding));
}

/// Wanted, missing and upcoming episodes.
class SonarrMissingScreen extends StatelessWidget {
  const SonarrMissingScreen({super.key});

  @override
  Widget build(BuildContext context) => SonarrSectionFrame(
    body: (padding) =>
        WantedBody(padding: padding, onOpenServers: _openServers),
  );
}

/// Builds [builder] the first time its place is on screen, and from then on
/// keeps it. A section that a pushed page covers from the start (a link to
/// one series) is under tickers that are off, so it stays empty and makes no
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
