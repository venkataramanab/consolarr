// SPDX-License-Identifier: GPL-3.0-or-later

// Library with Radarr stopped after the library loaded: opening the screen
// (or showing it again) checks the server, so the offline banner appears
// without a pull to refresh.

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/library_page.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _pad = EdgeInsets.fromLTRB(16, 60, 16, 88);
const _unreachable = AppError(ErrorCategory.networkUnreachable);

/// 0: the library loads with no page shown; 1: the page, visible;
/// 2: the same page, hidden (an unselected section).
final _mode = ValueNotifier<int>(0);

Widget _host() => ValueListenableBuilder<int>(
  valueListenable: _mode,
  builder: (context, mode, _) => mode == 0
      ? Consumer(
          builder: (context, ref, _) {
            ref.watch(movieLibraryProvider);
            return const SizedBox.shrink();
          },
        )
      : TickerMode(
          enabled: mode == 1,
          child: const LibraryPage(padding: _pad),
        ),
);

void _stopServer(FakeRadarrApi api) => api
  ..systemStatusResult = const Result.err(_unreachable)
  ..moviesResult = const Result<List<RadarrMovie>>.err(_unreachable);

Future<void> _loadWithoutPage(WidgetTester tester, FakeRadarrApi api) async {
  _mode.value = 0;
  await pumpMatrix(tester, (v) => radarrApp(v, api, _host()), variants: phone);
}

void main() {
  testWidgets('opening Library after the server stopped shows the offline '
      'banner over the loaded posters, with no refresh', (tester) async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    await _loadWithoutPage(tester, api);
    _stopServer(api);
    final fetches = api.moviesCalls;

    _mode.value = 1;
    await tester.pumpAndSettle();

    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.byType(PosterCard), findsWidgets);
    expect(api.moviesCalls, fetches, reason: 'the check is the status call');
    await expectAccessible(tester);
  });

  testWidgets('showing Library again (section switch) checks again', (
    tester,
  ) async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    await _loadWithoutPage(tester, api);
    _mode.value = 1;
    await tester.pumpAndSettle();
    expect(find.byType(OfflineBanner), findsNothing);

    _mode.value = 2;
    await tester.pumpAndSettle();
    _stopServer(api);
    final checks = api.statusCalls;
    _mode.value = 1;
    await tester.pumpAndSettle();

    expect(api.statusCalls, checks + 1);
    expect(find.byType(OfflineBanner), findsOneWidget);
  });

  testWidgets('a hidden Library does not check', (tester) async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    await _loadWithoutPage(tester, api);
    final checks = api.statusCalls;
    _mode.value = 2;
    await tester.pumpAndSettle();
    expect(api.statusCalls, checks);
  });
}
