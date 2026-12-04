// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:consolarr/features/torrents/presentation/torrent_list_screen.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// The real torrent screen inside the real shell and bar: Add lives in the
/// bottom bar only; the top bar keeps its menu.
void main() {
  testWidgets('Add is offered once, in the bottom bar', (tester) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/torrents',
        servers: allServers,
        overrides: [
          torrentPollIntervalProvider.overrideWithValue(
            const Duration(days: 1),
          ),
        ],
        destinations: stubDestinations(
          screen: (d) =>
              d.id == 'torrents' ? const TorrentListScreen() : stubScreen(d.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bar = find.byType(FloatingNavBar);
    expect(bar, findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.text('Add')),
      findsOneWidget,
    );
    // Nothing outside the bottom bar adds a torrent.
    expect(find.widgetWithIcon(IconButton, Icons.add), findsNothing);
    expect(find.byTooltip('Add torrent'), findsNothing);
    // The top bar's other items stay.
    expect(find.byTooltip('More options'), findsOneWidget);

    await tester.tap(find.descendant(of: bar, matching: find.text('Add')));
    await tester.pumpAndSettle();
    expect(find.text('Magnet link or torrent URL'), findsOneWidget);

    // Leave nothing running: unmount the app.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
