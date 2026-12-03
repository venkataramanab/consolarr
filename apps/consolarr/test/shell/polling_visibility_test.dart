// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/shared/polling/poll_visibility.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// Which probes have a running timer, by name.
final Set<String> _running = {};

/// A poller as the screens write it: a timer that runs only while
/// `PollVisibility` says the widget is visible.
class _Poller extends ConsumerStatefulWidget {
  const _Poller(this.name);

  final String name;

  @override
  ConsumerState<_Poller> createState() => _PollerState();
}

class _PollerState extends ConsumerState<_Poller>
    with WidgetsBindingObserver, PollVisibility<_Poller> {
  Timer? _timer;

  void _sync() {
    if (isVisible) {
      _timer ??= Timer.periodic(const Duration(seconds: 5), (_) {});
      _running.add(widget.name);
    } else {
      _timer?.cancel();
      _timer = null;
      _running.remove(widget.name);
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void onVisibilityChanged({required bool visible}) => _sync();

  @override
  void dispose() {
    _timer?.cancel();
    _running.remove(widget.name);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('Poller ${widget.name}');
}

Widget _page(String name) => FloatingTopBarScaffold(
  title: name,
  bodyBuilder: (context, padding) => _Poller(name),
);

/// A test switch behind `appLockedProvider`.
class _Lock extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final _lockProvider = NotifierProvider<_Lock, bool>(_Lock.new);

Future<GoRouter> _pump(WidgetTester tester, String location) async {
  _running.clear();
  late GoRouter router;
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      location: location,
      servers: allServers,
      destinations: stubDestinations(
        screen: (d) => _page(d.id),
        sections: {
          'sonarr': twoSections('/sonarr', page: (id) => _page('sonarr_$id')),
        },
      ),
      overrides: [
        appLockedProvider.overrideWith((ref) => ref.watch(_lockProvider)),
      ],
      onRouter: (r) => router = r,
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('a hidden section cancels its timer and a shown one starts it', (
    tester,
  ) async {
    final router = await _pump(tester, '/sonarr');
    expect(_running, {'sonarr_one'});
    router.go('/sonarr/two');
    await tester.pumpAndSettle();
    expect(_running, {'sonarr_two'});
    router.go('/sonarr');
    await tester.pumpAndSettle();
    expect(_running, {'sonarr_one'});
  });

  testWidgets('another service cancels the timer of the one that is hidden', (
    tester,
  ) async {
    final router = await _pump(tester, '/sonarr');
    router.go('/torrents');
    await tester.pumpAndSettle();
    expect(_running, {'torrents'});
    router.go('/');
    await tester.pumpAndSettle();
    expect(_running, {'home'});
    // Back in the first service, its section polls again.
    router.go('/sonarr');
    await tester.pumpAndSettle();
    expect(_running, {'sonarr_one'});
  });

  testWidgets('a pushed page in the shell cancels the timer under it', (
    tester,
  ) async {
    final router = await _pump(tester, '/torrents');
    expect(_running, {'torrents'});
    router.push('/torrents/inner');
    await tester.pumpAndSettle();
    expect(_running, isEmpty);
    router.pop();
    await tester.pumpAndSettle();
    expect(_running, {'torrents'});
  });

  testWidgets('a full-screen page above the shell cancels the timer', (
    tester,
  ) async {
    final router = await _pump(tester, '/torrents');
    router.push('/torrents/full');
    await tester.pumpAndSettle();
    expect(_running, isEmpty);
    router.pop();
    await tester.pumpAndSettle();
    expect(_running, {'torrents'});
  });

  testWidgets('the open drawer leaves the page visible, so it keeps polling', (
    tester,
  ) async {
    await _pump(tester, '/torrents');
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(_running, {'torrents'});
  });

  testWidgets('a locked app cancels the timer and unlocking restarts it', (
    tester,
  ) async {
    await _pump(tester, '/torrents');
    final container = ProviderScope.containerOf(
      tester.element(find.text('Poller torrents')),
    );
    container.read(_lockProvider.notifier).set(true);
    await tester.pump();
    expect(_running, isEmpty);
    container.read(_lockProvider.notifier).set(false);
    await tester.pump();
    expect(_running, {'torrents'});
  });
}
