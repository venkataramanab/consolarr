// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/shell/presentation/service_shell.dart';
import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

class _Never extends TorrentListNotifier {
  @override
  Future<TorrentListState> build() => Completer<TorrentListState>().future;
}

class _Failing extends TorrentListNotifier {
  @override
  Future<TorrentListState> build() async =>
      throw const AppError(ErrorCategory.serverError);
}

class _Offline extends TorrentListNotifier {
  @override
  Future<TorrentListState> build() async => const TorrentsData(
    torrents: [],
    offlineError: AppError(ErrorCategory.networkUnreachable),
  );
}

/// A loaded list a test can replace, like a poll does.
class _Polled extends TorrentListNotifier {
  @override
  Future<TorrentListState> build() async => const TorrentsData(torrents: []);

  void poll(TorrentListState next) => state = AsyncData(next);
}

Future<void> _pump(
  WidgetTester tester,
  TorrentListNotifier Function() list,
) async {
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      location: '/torrents',
      servers: allServers,
      torrentList: list,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, list) in <(String, TorrentListNotifier Function())>[
    ('loading', _Never.new),
    ('failing', _Failing.new),
    ('offline', _Offline.new),
  ]) {
    testWidgets('while the list is $name the bar offers no dead button', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, list);
      expect(find.byType(FloatingNavBar), findsNothing);
      expect(find.bySemanticsLabel('Limits'), findsNothing);
      expect(find.bySemanticsLabel('Add'), findsNothing);
      semantics.dispose();
    });
  }

  testWidgets('a loaded list shows the bar, and the buttons work', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, LoadedTorrentList.new);
    expect(find.byType(FloatingNavBar), findsOneWidget);
    expect(find.bySemanticsLabel('Limits'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Limits')),
      matchesSemantics(label: 'Limits', isButton: true, hasTapAction: true),
    );
    await tester.tap(find.bySemanticsLabel('Limits'));
    await tester.pumpAndSettle();
    // The sheet opened above the bar.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Disposing the sheet's streams schedules a zero-length timer.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
    semantics.dispose();
  });

  testWidgets('the bar appears when the list loads and goes when it fails', (
    tester,
  ) async {
    await _pump(tester, _Polled.new);
    expect(find.byType(FloatingNavBar), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ServiceShell)),
    );
    (container.read(torrentListProvider.notifier) as _Polled).poll(
      const TorrentsData(
        torrents: [],
        offlineError: AppError(ErrorCategory.networkUnreachable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FloatingNavBar), findsNothing);
  });

  testWidgets('a poll that keeps the list usable does not rebuild the '
      'service frame', (tester) async {
    await _pump(tester, _Polled.new);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ServiceShell)),
    );
    var rebuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is ServiceShell) rebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    final notifier = container.read(torrentListProvider.notifier) as _Polled;
    for (var i = 0; i < 3; i++) {
      notifier.poll(TorrentsData(torrents: const [], fetchedAt: DateTime(i)));
      await tester.pump();
    }
    expect(rebuilds, 0);
  });
}
