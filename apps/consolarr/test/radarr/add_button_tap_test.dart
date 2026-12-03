// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/presentation/add_movie_screen.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:consolarr/features/radarr/radarr_routes.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';
import '../servers/ui/support.dart';

/// The real shell, the real Radarr destination (with its child routes) and
/// stubs for the others.
Widget _app(HarnessVariant v, FakeRadarrApi api) {
  final destinations = [
    for (final d in appDestinations)
      if (d.id == 'radarr')
        radarrDestination
      else
        AppDestination(
          id: d.id,
          route: d.route,
          icon: d.icon,
          selectedIcon: d.selectedIcon,
          label: d.label,
          kinds: d.kinds,
          builder: (context, state) => const SizedBox(),
        ),
  ];
  final router = buildRouter(
    initialLocation: radarrRoute,
    destinations: destinations,
  );
  addTearDown(router.dispose);
  return ProviderScope(
    overrides: [
      uiServersProvider.overrideWithValue(
        AsyncData([entry('a', kind: ServiceKind.radarr, name: 'Example a')]),
      ),
      ...radarrOverrides(api),
    ],
    child: harnessApp(
      v,
      ConsolarrEffectsScope(
        reduceMotion: true,
        child: Router<Object>(
          routerDelegate: router.routerDelegate,
          routeInformationParser: router.routeInformationParser,
          routeInformationProvider: router.routeInformationProvider,
          backButtonDispatcher: RootBackButtonDispatcher(),
        ),
      ),
    ),
  );
}

/// The bar's Add button: it appears once the Radarr connection has resolved.
Finder get _plus => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.byWidgetPredicate(
    (w) => w is Tooltip && w.message == 'Add movie',
  ),
);

const _phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

void main() {
  FakeRadarrApi api() => FakeRadarrApi(moviesResult: Result.ok(fakeMovies(12)));

  testWidgets('the first tap on "+" opens Add, on the very first frame too', (
    tester,
  ) async {
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, api()));
    // The connection resolves in the first frames: the library is still
    // loading and the bar has not been measured yet.
    await tester.pump();
    await tester.pump();
    expect(find.byType(AddMovieScreen), findsNothing);
    expect(_plus, findsOneWidget);
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    expect(find.byType(AddMovieScreen), findsOneWidget);
  });

  testWidgets('the first tap works while the search field has the focus', (
    tester,
  ) async {
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, api()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.tap(_plus);
    await tester.pumpAndSettle();
    expect(find.byType(AddMovieScreen), findsOneWidget);
  });

  testWidgets('a quick double tap opens one Add screen, not two', (
    tester,
  ) async {
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, api()));
    await tester.pumpAndSettle();
    await tester.tap(_plus);
    await tester.pump(const Duration(milliseconds: 30));
    // The second tap lands on whatever is on top; it must not push again.
    await tester.tap(_plus, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AddMovieScreen), findsOneWidget);
    // One back press returns to the library.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AddMovieScreen), findsNothing);
    expect(find.byType(RadarrLibraryScreen), findsOneWidget);
  });

  testWidgets('"+" is a 48dp button that nothing covers, in every variant', (
    tester,
  ) async {
    for (final v in harnessMatrix()) {
      applyVariantView(tester, v);
      await tester.pumpWidget(
        KeyedSubtree(key: ValueKey(v.label), child: _app(v, api())),
      );
      await tester.pumpAndSettle();
      final plus = find.descendant(
        of: find.byType(FloatingNavBar),
        matching: find.byIcon(Icons.add),
      );
      expect(plus, findsOneWidget, reason: v.label);
      expect(plus.hitTestable(), findsOneWidget, reason: v.label);
      final size = tester.getSize(
        find.ancestor(of: plus, matching: find.byType(Tooltip)).first,
      );
      expect(size.shortestSide, greaterThanOrEqualTo(48), reason: v.label);
    }
  });
}
