// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/shell/presentation/shell_chrome.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

int _builds = 0;

/// Counts its builds; depends on the shell's chrome like every screen with a
/// `FloatingTopBarScaffold` does.
class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) {
    ShellChrome.maybeOf(context);
    _builds++;
    return const Text('Probe');
  }
}

void main() {
  testWidgets('pushing and popping a page does not rebuild the screens under '
      'the shell chrome', (tester) async {
    late GoRouter router;
    _builds = 0;
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/sonarr',
        servers: allServers,
        destinations: stubDestinations(
          screen: (d) => d.id == 'sonarr' ? const _Probe() : stubScreen(d.id),
        ),
        onRouter: (r) => router = r,
      ),
    );
    await tester.pumpAndSettle();
    final first = _builds;
    expect(first, greaterThan(0));

    router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    expect(_builds, first);
  });
}
