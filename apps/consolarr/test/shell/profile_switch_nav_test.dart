// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// Widget state that a profile switch must drop (like a search box).
class _Draft extends StatefulWidget {
  const _Draft(this.born);

  final void Function() born;

  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.born();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _controller);
}

void main() {
  testWidgets('a profile switch lands on the dashboard through the router '
      'and drops section widget state', (tester) async {
    var born = 0;
    late GoRouter router;
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/sonarr',
        servers: allServers,
        destinations: stubDestinations(
          screen: (d) => FloatingTopBarScaffold(
            title: 'Screen ${d.id}',
            bodyBuilder: (context, padding) =>
                d.id == 'sonarr' ? _Draft(() => born++) : const SizedBox(),
          ),
        ),
        onRouter: (r) => router = r,
        // The seam B2 left: the switcher asks the router to go to the root.
        overrides: [routerProvider.overrideWith((ref) => router)],
      ),
    );
    await tester.pumpAndSettle();
    expect(born, 1);
    await tester.enterText(find.byType(TextField), 'draft text');
    // A page pushed inside the service, to be gone on the next visit.
    router.push('/sonarr/inner');
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.read(profileNavigatorProvider).goToRoot();
    container.read(profileEpochProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/');
    expect(find.text('Screen home'), findsWidgets);

    // Back to the service through the drawer: its root, with fresh state.
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/sonarr');
    expect(born, 2, reason: 'the old page state was dropped');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('without a switch the service keeps its state and location', (
    tester,
  ) async {
    var born = 0;
    late GoRouter router;
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/sonarr',
        servers: allServers,
        destinations: stubDestinations(
          screen: (d) => FloatingTopBarScaffold(
            title: 'Screen ${d.id}',
            bodyBuilder: (context, padding) =>
                d.id == 'sonarr' ? _Draft(() => born++) : const SizedBox(),
          ),
        ),
        onRouter: (r) => router = r,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kept');
    router.go('/');
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series'));
    await tester.pumpAndSettle();
    expect(born, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'kept',
    );
  });
}
