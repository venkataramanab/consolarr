// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

/// Records how often it is built and whether its tickers are enabled.
class _Probe extends StatefulWidget {
  const _Probe(this.name, this.log);

  final String name;
  final Map<String, bool> log;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) {
    widget.log[widget.name] = TickerMode.valuesOf(context).enabled;
    return Text('Probe ${widget.name}');
  }
}

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.light,
);

void main() {
  testWidgets('branches are created lazily; inactive ones have tickers off', (
    tester,
  ) async {
    final log = <String, bool>{};
    AppSection section(String id, String path) => AppSection(
      id: id,
      path: path,
      icon: Icons.tv_outlined,
      selectedIcon: Icons.tv,
      label: (l) => id,
      builder: (context, state) => _Probe(id, log),
    );
    final destinations = [
      AppDestination(
        id: 'home',
        route: '/',
        icon: Icons.home_outlined,
        selectedIcon: Icons.home,
        label: (l) => l.navDashboard,
        builder: (context, state) => _Probe('home', log),
      ),
      AppDestination(
        id: 'svc',
        route: '/svc',
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv,
        label: (l) => l.navSonarr,
        builder: (context, state) => const SizedBox.shrink(),
        sections: [section('one', '/svc'), section('two', '/svc/two')],
      ),
      AppDestination(
        id: 'other',
        route: '/other',
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv,
        label: (l) => l.navSettings,
        builder: (context, state) => _Probe('other', log),
      ),
    ];
    final router = buildRouter(
      initialLocation: '/svc',
      destinations: destinations,
    );
    addTearDown(router.dispose);
    applyVariantView(tester, _v);
    await tester.pumpWidget(
      ProviderScope(
        child: harnessApp(
          _v,
          Router<Object>(
            routerDelegate: router.routerDelegate,
            routeInformationParser: router.routeInformationParser,
            routeInformationProvider: router.routeInformationProvider,
            backButtonDispatcher: RootBackButtonDispatcher(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Only the open section of the open service is built.
    expect(log, {'one': true});

    router.go('/svc/two');
    await tester.pumpAndSettle();
    expect(log['two'], isTrue);
    expect(log['one'], isFalse, reason: 'hidden section: tickers off');
    expect(log.containsKey('home'), isFalse);
    expect(log.containsKey('other'), isFalse);

    router.go('/other');
    await tester.pumpAndSettle();
    expect(log['other'], isTrue);
    expect(log['two'], isFalse, reason: 'hidden service: tickers off');
    expect(log['one'], isFalse);
  });
}
