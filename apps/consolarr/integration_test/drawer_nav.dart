// SPDX-License-Identifier: GPL-3.0-or-later

// Shared by the emulator tests: the service destinations (Series, Torrents,
// Movies) live in the navigation drawer, not in a bottom bar, so a test opens
// the drawer before it taps one.

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';

/// Opens the navigation drawer from the top bar's menu button and taps the
/// destination labelled [label] in it.
///
/// The drawer lists the services of the servers known when it opens. On a
/// device the database answers from another isolate, so a server saved just
/// before may not be in the list yet: the drawer is closed and opened again
/// until the entry is there, for up to [timeout].
///
/// Pumps bounded frames instead of `pumpAndSettle`: the screens behind the
/// drawer (skeletons, torrent progress) may animate without end.
Future<void> openDrawerDestination(
  WidgetTester tester,
  AppLocalizations l10n,
  String label, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final drawer = find.byType(GlassDrawer);
  final entry = find.descendant(of: drawer, matching: find.text(label));
  final end = DateTime.now().add(timeout);
  var seen = const <String?>[];
  while (DateTime.now().isBefore(end)) {
    await tester.tap(find.byTooltip(l10n.shellMenuTooltip).first);
    await _pumpFor(tester, drawer, const Duration(seconds: 5));
    // Let the opening animation finish so the entry is where it is drawn.
    await tester.pump(const Duration(milliseconds: 500));
    if (entry.evaluate().isNotEmpty) {
      await tester.tap(entry.first);
      await tester.pump(const Duration(milliseconds: 500));
      return;
    }
    seen = [
      for (final e
          in find
              .descendant(of: drawer, matching: find.byType(Text))
              .evaluate())
        (e.widget as Text).data,
    ];
    if (drawer.evaluate().isNotEmpty) {
      await Navigator.of(tester.element(drawer.first)).maybePop();
      await _pumpFor(tester, drawer, const Duration(seconds: 5), gone: true);
    }
    await tester.pump(const Duration(seconds: 1));
  }
  fail('No "$label" in the drawer; it showed $seen');
}

/// Pumps until [finder] finds something (or, with [gone], nothing), for at
/// most [limit].
Future<void> _pumpFor(
  WidgetTester tester,
  Finder finder,
  Duration limit, {
  bool gone = false,
}) async {
  final end = DateTime.now().add(limit);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty != gone) return;
  }
}
