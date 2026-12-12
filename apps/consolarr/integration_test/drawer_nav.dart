// SPDX-License-Identifier: GPL-3.0-or-later

// Shared by the emulator tests: the service destinations (Series, Torrents,
// Movies) live in the navigation drawer, not in a bottom bar, so a test opens
// the drawer before it taps one.

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';

/// Opens the navigation drawer from the top bar's menu button and taps the
/// destination labelled [label] in it.
///
/// Pumps bounded frames instead of `pumpAndSettle`: the screens behind the
/// drawer (skeletons, torrent progress) may animate without end.
Future<void> openDrawerDestination(
  WidgetTester tester,
  AppLocalizations l10n,
  String label,
) async {
  final entry = find.descendant(
    of: find.byType(GlassDrawer),
    matching: find.text(label),
  );
  await tester.tap(find.byTooltip(l10n.shellMenuTooltip).first);
  await _pumpUntil(tester, entry);
  // Let the opening animation finish so the entry is where it is drawn.
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(entry.first);
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for $finder');
}
