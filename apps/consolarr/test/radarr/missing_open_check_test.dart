// SPDX-License-Identifier: GPL-3.0-or-later

// Missing with Radarr stopped after the library loaded (emulator report on
// F19): opening the screen, showing it again or changing the segment checks
// the server, so the offline state shows without a pull to refresh, and
// "Nothing is missing" never shows before the server has answered.

import 'dart:async';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/missing_page.dart';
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
const _success = 'Nothing is missing';
const _savedCopy = 'No movies in the saved copy';

/// The status call can be held until the test answers it.
class _Api extends FakeRadarrApi {
  _Api(List<RadarrMovie> movies) : super(moviesResult: Result.ok(movies));
  Completer<Result<ArrSystemStatus>>? hold;
  @override
  Future<Result<ArrSystemStatus>> systemStatus() {
    final held = hold;
    if (held == null) return super.systemStatus();
    statusCalls++;
    return held.future;
  }

  void stop() => this
    ..systemStatusResult = const Result.err(_unreachable)
    ..moviesResult = const Result.err(_unreachable);
}

/// 0: the library loads with no page shown; 1: Missing, visible;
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
          child: const MissingPage(padding: _pad),
        ),
);

Future<void> _loaded(WidgetTester tester, _Api api) async {
  _mode.value = 0;
  await pumpMatrix(tester, (v) => radarrApp(v, api, _host()), variants: phone);
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('reopened after the server stopped: no success text while it '
      'checks, then the banner and the saved-copy text in every segment, '
      'with no refresh', (tester) async {
    final api = _Api([fakeMovie(1, title: 'Has File')]);
    await _loaded(tester, api);
    api
      ..stop()
      ..hold = Completer();
    final fetches = api.moviesCalls;

    _mode.value = 1;
    await _frames(tester);
    expect(find.text(_success), findsNothing, reason: 'not answered yet');

    api.hold!.complete(const Result.err(_unreachable));
    await tester.pumpAndSettle();
    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.text(_savedCopy), findsOneWidget);
    expect(find.text(_success), findsNothing);
    expect(api.moviesCalls, fetches, reason: 'the check is the status call');
    await expectAccessible(tester);

    api.hold = null;
    for (final scope in ['Upcoming', 'All missing']) {
      await tester.tap(find.text(scope));
      await tester.pumpAndSettle();
      expect(find.byType(OfflineBanner), findsOneWidget, reason: scope);
      expect(find.text(_success), findsNothing, reason: scope);
    }
  });

  testWidgets('online: the success text shows once the server answered', (
    tester,
  ) async {
    final api = _Api([fakeMovie(1, title: 'Has File')]);
    await _loaded(tester, api);
    api.hold = Completer();

    _mode.value = 1;
    await _frames(tester);
    expect(find.text(_success), findsNothing);

    api.hold!.complete(const Result.ok(ArrSystemStatus(version: '5.0')));
    await tester.pumpAndSettle();
    expect(find.text(_success), findsOneWidget);
    expect(find.byType(OfflineBanner), findsNothing);
    await expectAccessible(tester);
  });

  testWidgets('changing the segment checks the server again', (tester) async {
    final api = _Api([fakeMovie(1, title: 'Released Missing', hasFile: false)]);
    await _loaded(tester, api);
    _mode.value = 1;
    await tester.pumpAndSettle();
    expect(find.byType(OfflineBanner), findsNothing);

    api.stop();
    final checks = api.statusCalls;
    await tester.tap(find.text('Upcoming'));
    await tester.pumpAndSettle();
    expect(api.statusCalls, checks + 1);
    expect(find.byType(OfflineBanner), findsOneWidget);
  });

  testWidgets('hidden it does not check; shown again it does', (tester) async {
    final api = _Api([fakeMovie(1, title: 'Has File')]);
    await _loaded(tester, api);
    _mode.value = 2;
    await tester.pumpAndSettle();
    final checks = api.statusCalls;
    expect(find.text(_success), findsNothing);

    api.stop();
    _mode.value = 1;
    await tester.pumpAndSettle();
    expect(api.statusCalls, checks + 1);
    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.text(_success), findsNothing);
  });
}
