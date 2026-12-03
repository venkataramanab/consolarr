// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/add_movie_screen.dart';
import 'package:consolarr/features/radarr/presentation/library_page.dart';
import 'package:consolarr/features/radarr/radarr_routes.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';
import 'sections_support.dart';
import 'support.dart';

const _phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

const _interval = Duration(seconds: 10);

late GoRouter _router;
late RecordingAnalytics _analytics;

FakeRadarrApi _api() =>
    FakeRadarrApi(moviesResult: Result.ok(fakeMovies(60)))
      ..queueResult = Result.ok([fakeQueueItem(1, movieId: 1)]);

Future<FakeRadarrApi> _open(
  WidgetTester tester, {
  String location = radarrRoute,
  FakeRadarrApi? api,
  HarnessVariant variant = _phone,
}) async {
  final fake = api ?? _api();
  _analytics = RecordingAnalytics();
  applyVariantView(tester, variant);
  await tester.pumpWidget(
    sectionsApp(
      variant,
      fake,
      location: location,
      analytics: _analytics,
      onRouter: (r) => _router = r,
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

Future<void> _tapSection(WidgetTester tester, String label) async {
  await tester.tap(barItem(label));
  await tester.pumpAndSettle();
}

String get _path => _router.state.uri.path;

List<Object> _radarrScreens() => [
  for (final p in _analytics.parameters)
    if ('${p['screen']}'.startsWith('radarr_')) p['screen']!,
];

/// The vertical scroll offset of the library list.
double _libraryOffset(WidgetTester tester) {
  final scrollables = find.descendant(
    of: find.byType(LibraryPage),
    matching: find.byType(Scrollable),
  );
  var best = 0.0;
  for (final e in scrollables.evaluate()) {
    final state = (e as StatefulElement).state as ScrollableState;
    if (axisDirectionToAxis(state.axisDirection) == Axis.vertical &&
        state.position.pixels > best) {
      best = state.position.pixels;
    }
  }
  return best;
}

void main() {
  // Semantics must be on before the first frame, so the tree is built.
  late SemanticsHandle semantics;
  setUp(() => semantics = SemanticsBinding.instance.ensureSemantics());
  tearDown(() => semantics.dispose());

  group('routes', () {
    testWidgets('the sections sit at the service root and under it', (
      tester,
    ) async {
      expect(
        [for (final s in radarrDestination.sections) s.id],
        ['library', 'calendar', 'queue', 'missing'],
      );
      expect(
        [for (final s in radarrDestination.sections) s.path],
        ['/radarr', '/radarr/calendar', '/radarr/queue', '/radarr/missing'],
      );
    });

    for (final (path, label) in [
      ('/radarr', 'Library'),
      ('/radarr/calendar', 'Calendar'),
      ('/radarr/queue', 'Queue'),
      ('/radarr/missing', 'Missing'),
    ]) {
      testWidgets('$path opens the $label section', (tester) async {
        await _open(tester, location: path);
        expect(_path, path);
        expect(_selectedLabels(tester), [label]);
      });
    }

    testWidgets('the movie and add links keep working above the sections', (
      tester,
    ) async {
      await _open(tester, location: '/radarr/movie/7');
      expect(find.byType(FloatingNavBar), findsNothing);
      unawaited(_router.push<void>('/radarr/add?term=x'));
      await tester.pumpAndSettle();
      expect(find.byType(AddMovieScreen), findsOneWidget);
    });

    testWidgets('an unknown section id falls back to the first section', (
      tester,
    ) async {
      final sections = radarrDestination.sections;
      expect(sectionIndexForId(sections, 'history'), 0);
      expect(sectionIndexForId(sections, null), 0);
      expect(sectionIndexForId(sections, 'queue'), 2);
      expect(radarrSectionLocation('history'), '/radarr');
      expect(radarrSectionLocation(null), '/radarr');
      expect(radarrSectionLocation('../x'), '/radarr');
      expect(radarrSectionLocation('queue'), '/radarr/queue');
      expect(sectionIndexForPath(sections, '/radarr/history'), 0);
    });

    testWidgets('back from a later section goes to the first, then home', (
      tester,
    ) async {
      await _open(tester);
      await _tapSection(tester, 'Queue');
      expect(_path, '/radarr/queue');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_path, '/radarr');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_path, '/');
    });
  });

  group('section state', () {
    testWidgets('scroll position and the search text survive a visit to '
        'another section', (tester) async {
      await _open(tester);
      await tester.enterText(find.byType(TextField).first, 'Movie');
      await tester.pump(searchDebounce * 2);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(LibraryPage), const Offset(0, -600));
      await tester.pumpAndSettle();
      final offset = _libraryOffset(tester);
      expect(offset, greaterThan(100));

      await _tapSection(tester, 'Calendar');
      await _tapSection(tester, 'Queue');
      await _tapSection(tester, 'Library');

      expect(_libraryOffset(tester), offset);
      // The toolbar scrolled away with the list: bring it back.
      await tester.drag(find.byType(LibraryPage), const Offset(0, 3000));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'Movie',
      );
    });

    testWidgets('a profile switch drops the state of every section', (
      tester,
    ) async {
      await _open(tester);
      await tester.enterText(find.byType(TextField).first, 'Movie');
      await tester.pump(searchDebounce * 2);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(LibraryPage)),
      );
      container.read(profileEpochProvider.notifier).bump();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
    });
  });

  group('queue polling', () {
    testWidgets('polls while the queue section is visible', (tester) async {
      final api = await _open(tester, location: '/radarr/queue');
      final first = api.queueCalls;
      expect(first, greaterThan(0));
      await tester.pump(_interval);
      expect(api.queueCalls, first + 1);
      await tester.pump(_interval);
      expect(api.queueCalls, first + 2);
    });

    /// Hides the queue, waits a time that is not a multiple of the interval,
    /// then shows it again. A timer that only skips while hidden would tick
    /// again within the interval of the return; a cancelled one starts a full
    /// interval from it.
    Future<void> expectCancelled(
      WidgetTester tester,
      FakeRadarrApi api, {
      required Future<void> Function() hide,
      required Future<void> Function() show,
    }) async {
      final before = api.queueCalls;
      await hide();
      await tester.pump(_interval * 6 + const Duration(seconds: 3));
      expect(api.queueCalls, before, reason: 'no request while hidden');
      await show();
      expect(api.queueCalls, before, reason: 'nothing fires on return');
      await tester.pump(_interval - const Duration(seconds: 1));
      expect(
        api.queueCalls,
        before,
        reason: 'the timer was cancelled: a full interval from the return',
      );
      await tester.pump(const Duration(seconds: 2));
      expect(api.queueCalls, before + 1, reason: 'resumes when shown');
    }

    testWidgets('another section hides it', (tester) async {
      final api = await _open(tester, location: '/radarr/queue');
      await expectCancelled(
        tester,
        api,
        hide: () => _tapSection(tester, 'Calendar'),
        show: () => _tapSection(tester, 'Queue'),
      );
    });

    testWidgets('another service hides it', (tester) async {
      final api = await _open(tester, location: '/radarr/queue');
      await expectCancelled(
        tester,
        api,
        hide: () async {
          _router.go('/');
          await tester.pumpAndSettle();
        },
        show: () async {
          _router.go('/radarr/queue');
          await tester.pumpAndSettle();
        },
      );
    });

    testWidgets('a pushed route hides it', (tester) async {
      final api = await _open(tester, location: '/radarr/queue');
      await expectCancelled(
        tester,
        api,
        hide: () async {
          unawaited(_router.push<void>('/radarr/add'));
          await tester.pumpAndSettle();
        },
        show: () async {
          _router.pop();
          await tester.pumpAndSettle();
        },
      );
    });

    testWidgets('the lock hides it', (tester) async {
      final api = await _open(tester, location: '/radarr/queue');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingNavBar)),
      );
      await expectCancelled(
        tester,
        api,
        hide: () async {
          container.read(lockSwitchProvider.notifier).locked = true;
          await tester.pumpAndSettle();
        },
        show: () async {
          container.read(lockSwitchProvider.notifier).locked = false;
          await tester.pumpAndSettle();
        },
      );
    });
  });

  group('screen_viewed', () {
    testWidgets('one per section entry, none from the pages themselves', (
      tester,
    ) async {
      await _open(tester);
      expect(_radarrScreens(), ['radarr_library']);
      await _tapSection(tester, 'Calendar');
      await _tapSection(tester, 'Queue');
      await _tapSection(tester, 'Missing');
      await _tapSection(tester, 'Library');
      await _tapSection(tester, 'Queue');
      expect(_radarrScreens(), [
        'radarr_library',
        'radarr_calendar',
        'radarr_queue',
        'radarr_missing',
        'radarr_library',
        'radarr_queue',
      ]);
    });

    testWidgets('a link into a later section reports that section once', (
      tester,
    ) async {
      await _open(tester, location: '/radarr/missing');
      expect(_radarrScreens(), ['radarr_missing']);
    });
  });

  group('the bar', () {
    testWidgets('Add is the trailing button and opens the add flow', (
      tester,
    ) async {
      await _open(tester);
      final add = addButton;
      expect(add, findsOneWidget);
      expect(
        _barSemantics(tester, 'Add movie'),
        matchesSemantics(
          label: 'Add movie',
          isButton: true,
          hasTapAction: true,
          hasEnabledState: false,
        ),
      );
      expect(tester.getSize(add).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.byType(AddMovieScreen), findsOneWidget);
      expect(find.byType(FloatingNavBar), findsNothing);
    });

    testWidgets('the top bar no longer holds Add', (tester) async {
      await _open(tester);
      expect(
        find.byType(IconButton).evaluate().where((e) {
          final w = e.widget as IconButton;
          return w.tooltip == 'Add movie';
        }),
        isEmpty,
      );
    });

    testWidgets('Add stays in the bar on every section', (tester) async {
      await _open(tester);
      for (final label in sectionLabels) {
        await _tapSection(tester, label);
        expect(addButton, findsOneWidget, reason: label);
      }
    });

    testWidgets('no server: no Add', (tester) async {
      applyVariantView(tester, _phone);
      await tester.pumpWidget(
        sectionsApp(_phone, FakeRadarrApi(), includeContext: false),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FloatingNavBar), findsOneWidget);
      expect(addButton, findsNothing);
      expect(barItem('Library'), findsOneWidget);
    });

    testWidgets('an error: no Add', (tester) async {
      applyVariantView(tester, _phone);
      await tester.pumpWidget(
        sectionsApp(
          _phone,
          FakeRadarrApi(),
          includeContext: false,
          extra: [
            radarrContextProvider.overrideWith(
              (ref) async => throw const AppError(ErrorCategory.authFailed),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(addButton, findsNothing);
      expect(barItem('Queue'), findsOneWidget);
    });

    testWidgets('while loading: no Add, then Add', (tester) async {
      final gate = Completer<void>();
      final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
      applyVariantView(tester, _phone);
      await tester.pumpWidget(
        sectionsApp(
          _phone,
          api,
          includeContext: false,
          extra: [
            radarrContextProvider.overrideWith((ref) async {
              await gate.future;
              return contextFor(api);
            }),
          ],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(addButton, findsNothing);
      expect(barItem('Library'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(addButton, findsOneWidget);
    });

    testWidgets('the bar makes no request of its own', (tester) async {
      final api = await _open(tester, location: '/radarr/calendar');
      expect(addButton, findsOneWidget);
      expect(api.moviesCalls, 0, reason: 'the bar does not load the library');
    });

    testWidgets('labels are visible at 360x800, and only the open section '
        'is selected', (tester) async {
      await _open(tester);
      for (final label in sectionLabels) {
        expect(barItem(label), findsOneWidget, reason: label);
        final r = tester.getRect(barItem(label));
        expect(
          tester.getRect(find.byType(FloatingNavBar)).contains(r.topLeft),
          isTrue,
        );
        expect(
          tester.getRect(find.byType(FloatingNavBar)).contains(r.bottomRight),
          isTrue,
          reason: '$label is fully inside the bar',
        );
      }
      expect(_selectedLabels(tester), ['Library']);
      await _tapSection(tester, 'Missing');
      expect(_selectedLabels(tester), ['Missing']);
    });

    testWidgets('full matrix: no overflow, accessible, one selected', (
      tester,
    ) async {
      await pumpMatrix(
        tester,
        (v) => sectionsApp(v, _api()),
        variants: harnessMatrix(sizes: const [Size(320, 568), Size(412, 915)]),
        verify: (v) async {
          await expectAccessible(tester);
          expect(_selectedLabels(tester), isNotEmpty, reason: v.label);
          expect(_selectedLabels(tester), hasLength(1), reason: v.label);
          final iconsOnly =
              v.size.width == 320 &&
              ((v.locale == const Locale('en', 'XA')) ||
                  (v.locale.languageCode == 'ar' && v.textScale == 2));
          if (!iconsOnly) {
            // Names visible as text everywhere else.
            expect(
              find.descendant(
                of: find.byType(FloatingNavBar),
                matching: find.byType(Text),
              ),
              findsNWidgets(4),
              reason: v.label,
            );
          }
        },
      );
    });
  });
}

/// The semantics node of the bar entry named [label].
SemanticsNode _barSemantics(WidgetTester tester, String label) {
  final found = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    if (node.label == label) found.add(node);
    node.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  expect(found, hasLength(1), reason: label);
  return found.single;
}

/// The labels of the bar's entries that semantics report as selected: the
/// selected nodes that lie inside the bar (filter chips elsewhere do not
/// count).
List<String> _selectedLabels(WidgetTester tester) {
  final bar = tester.getRect(find.byType(FloatingNavBar));
  final out = <String>[];
  Rect globalRect(SemanticsNode node) {
    var rect = node.rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      final t = n.transform;
      if (t != null) rect = MatrixUtils.transformRect(t, rect);
    }
    return rect;
  }

  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.flagsCollection.isSelected == Tristate.isTrue &&
        bar.contains(globalRect(node).center)) {
      out.add(data.label);
    }
    node.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}
