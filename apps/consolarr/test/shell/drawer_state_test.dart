// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:core/core.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// The texts of the drawer's header and entries (the profile footer has its
/// own tests).
List<String> _labels(WidgetTester tester) => [
  for (final e
      in find
          .descendant(of: find.byType(GlassDrawer), matching: find.byType(Text))
          .evaluate())
    if (!_inFooter(e))
      if ((e.widget as Text).data case final text?) text,
];

bool _inFooter(Element e) {
  var inside = false;
  e.visitAncestorElements((a) {
    if (a.widget is NavDrawerProfileFooter) inside = true;
    return !inside;
  });
  return inside;
}

Future<void> _open(
  WidgetTester tester,
  AsyncValue<List<ServerEntry>> servers,
) async {
  applyVariantView(tester, phone);
  await tester.pumpWidget(shellApp(phone, serversAsync: servers));
  await tester.pumpAndSettle();
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
}

final _known = [server('a', ServiceKind.sonarr)];
const _failure = AppError(ErrorCategory.serverError);

/// A server list that had data, then reloads or fails like the real one; the
/// previous data is kept by Riverpod itself.
class _Servers extends AsyncNotifier<List<ServerEntry>> {
  @override
  Future<List<ServerEntry>> build() async => _known;

  void reload() => state = const AsyncLoading();

  void fail() => state = AsyncError(_failure, StackTrace.empty);
}

final _serversProvider = AsyncNotifierProvider<_Servers, List<ServerEntry>>(
  _Servers.new,
);

Future<void> _openAfter(
  WidgetTester tester,
  void Function(_Servers servers) change,
) async {
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      serversOverride: uiServersProvider.overrideWith(
        (ref) => ref.watch(_serversProvider),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(Scaffold).first),
  );
  change(container.read(_serversProvider.notifier));
  await tester.pumpAndSettle();
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
}

class _Lock extends Notifier<bool> {
  @override
  bool build() => false;

  set locked(bool value) => state = value;
}

void main() {
  testWidgets('while the servers load, the drawer offers no Add server and no '
      'services', (tester) async {
    await _open(tester, const AsyncLoading());
    expect(_labels(tester), ['Consolarr', 'Dashboard', 'Settings']);
  });

  testWidgets('while the servers reload, the drawer keeps the last ones', (
    tester,
  ) async {
    await _openAfter(tester, (n) => n.reload());
    expect(_labels(tester), ['Consolarr', 'Dashboard', 'Series', 'Settings']);
  });

  testWidgets('after a failed read with no data, no Add server', (
    tester,
  ) async {
    await _open(
      tester,
      AsyncError<List<ServerEntry>>(_failure, StackTrace.empty),
    );
    expect(_labels(tester), ['Consolarr', 'Dashboard', 'Settings']);
  });

  testWidgets('after a failed read, the drawer keeps the last services', (
    tester,
  ) async {
    await _openAfter(tester, (n) => n.fail());
    expect(_labels(tester), ['Consolarr', 'Dashboard', 'Series', 'Settings']);
  });

  testWidgets('a loaded empty list still offers Add server', (tester) async {
    await _open(tester, const AsyncData(<ServerEntry>[]));
    expect(_labels(tester), contains('Add server'));
  });

  testWidgets('locking closes the drawer itself, not a route above it', (
    tester,
  ) async {
    final lock = NotifierProvider<_Lock, bool>(_Lock.new);
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        servers: _known,
        overrides: [appLockedProvider.overrideWith((ref) => ref.watch(lock))],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    final drawer = find.byType(GlassDrawer);
    expect(drawer, findsOneWidget);
    final navigator = Navigator.of(tester.element(drawer), rootNavigator: true);

    // Something else lands on the same navigator above the open drawer.
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => const Text('Above the drawer')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Above the drawer'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.text('Above the drawer')),
    );
    container.read(lock.notifier).locked = true;
    await tester.pumpAndSettle();
    expect(find.text('Above the drawer'), findsOneWidget, reason: 'not popped');

    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing, reason: 'drawer was closed');
  });

  testWidgets('locking the app closes an open drawer, and it stays closed '
      'after unlock', (tester) async {
    final lock = NotifierProvider<_Lock, bool>(_Lock.new);
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        servers: _known,
        overrides: [appLockedProvider.overrideWith((ref) => ref.watch(lock))],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(GlassDrawer)),
    );
    container.read(lock.notifier).locked = true;
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing);

    container.read(lock.notifier).locked = false;
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing);
    // The shell is usable again: the drawer opens once more.
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsOneWidget);
  });

  testWidgets('locking before the drawer has built still closes it', (
    tester,
  ) async {
    final lock = NotifierProvider<_Lock, bool>(_Lock.new);
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        servers: _known,
        overrides: [appLockedProvider.overrideWith((ref) => ref.watch(lock))],
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    // The tap pushes the drawer route; nothing has built it yet.
    await tester.tap(menuButton);
    expect(find.byType(GlassDrawer), findsNothing);
    container.read(lock.notifier).locked = true;
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing, reason: 'closed at once');

    container.read(lock.notifier).locked = false;
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing);
    // The state was reset: the drawer opens again.
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsOneWidget);
  });

  testWidgets('a quick unlock before the drawer builds leaves it open', (
    tester,
  ) async {
    final lock = NotifierProvider<_Lock, bool>(_Lock.new);
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        servers: _known,
        overrides: [appLockedProvider.overrideWith((ref) => ref.watch(lock))],
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    await tester.tap(menuButton);
    container.read(lock.notifier).locked = true;
    // The frame that builds the drawer runs the lock's listener; the app is
    // unlocked again right after that frame, before the close it scheduled.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => container.read(lock.notifier).locked = false,
    );
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsOneWidget);
  });
}
