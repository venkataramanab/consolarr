// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/delete_movie_dialog.dart';
import 'package:consolarr/features/radarr/presentation/movie_detail_screen.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';
import 'switching.dart';

/// PR 6b: Delete movie from the detail screen's overflow menu.
void main() {
  RadarrMovie movie() => fakeMovie(7);
  final title = movie().title;

  FakeRadarrApi api() => FakeRadarrApi(moviesResult: Result.ok([movie()]));

  const en = HarnessVariant(
    size: Size(360, 800),
    textScale: 1,
    locale: Locale('en'),
    brightness: Brightness.dark,
  );

  /// A list screen with the detail pushed on top, so a pop is visible.
  Widget app(
    HarnessVariant v,
    FakeRadarrApi api, {
    MemoryPayloadCache? cache,
    List<Override> extra = const [],
  }) => radarrApp(
    v,
    api,
    cache: cache,
    extra: extra,
    includeContext: extra.isEmpty,
    Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const MovieDetailScreen(movieId: 7),
            ),
          ),
          child: const Text('list'),
        ),
      ),
    ),
  );

  Future<AppLocalizations> pumpDetail(
    WidgetTester tester,
    FakeRadarrApi api, {
    HarnessVariant v = en,
    MemoryPayloadCache? cache,
    List<Override> extra = const [],
  }) async {
    applyVariantView(tester, v);
    // Keyed per variant: a fresh navigator, no route or dialog left over.
    await tester.pumpWidget(
      KeyedSubtree(
        key: ValueKey(v.label),
        child: app(v, api, cache: cache, extra: extra),
      ),
    );
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    return AppLocalizations.delegate.load(v.locale);
  }

  Future<void> openDialog(WidgetTester tester, AppLocalizations l10n) async {
    await tester.tap(find.byTooltip(l10n.radarrMovieMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.radarrDeleteMovie));
    await tester.pumpAndSettle();
  }

  Finder inDialog(Finder f) =>
      find.descendant(of: find.byType(AlertDialog), matching: f);

  Finder deleteButton(AppLocalizations l10n) => inDialog(
    find.ancestor(
      of: find.text(l10n.radarrDeleteMovieConfirm),
      matching: find.byType(TextButton),
    ),
  );

  testWidgets('the menu opens a confirm: both options off, Cancel focused, '
      'Delete in the error colour', (tester) async {
    final l10n = await pumpDetail(tester, api());
    await openDialog(tester, l10n);
    expect(find.text(l10n.radarrDeleteMovieTitle(title)), findsOneWidget);
    final boxes = tester.widgetList<CheckboxListTile>(
      inDialog(find.byType(CheckboxListTile)),
    );
    expect(boxes, hasLength(2));
    expect(boxes.every((b) => b.value == false), isTrue);
    expect(find.text(l10n.radarrDeleteMovieFiles), findsOneWidget);
    expect(find.text(l10n.radarrDeleteMovieExclusion), findsOneWidget);
    final cancel = inDialog(find.text(l10n.radarrCancel));
    expect(Focus.of(tester.element(cancel)).hasFocus, isTrue);
    final del = tester.element(
      inDialog(find.text(l10n.radarrDeleteMovieConfirm)),
    );
    expect(DefaultTextStyle.of(del).style.color, del.roles.error);
  });

  testWidgets('Cancel deletes nothing and stays on the movie', (tester) async {
    final a = api();
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(inDialog(find.text(l10n.radarrCancel)));
    await tester.pumpAndSettle();
    expect(a.calls, isEmpty);
    expect(find.byType(MovieDetailScreen), findsOneWidget);
  });

  testWidgets('Delete with the defaults keeps files and adds no exclusion, '
      'then leaves the screen and says so', (tester) async {
    final a = api();
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(a.calls, ['delete 7 files=false exclusion=false']);
    expect(find.byType(MovieDetailScreen), findsNothing);
    expect(find.text('list'), findsOneWidget);
    expect(find.text(l10n.radarrMovieDeleted(title)), findsOneWidget);
  });

  testWidgets('ticked options are sent', (tester) async {
    final a = api();
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(find.text(l10n.radarrDeleteMovieFiles));
    await tester.tap(find.text(l10n.radarrDeleteMovieExclusion));
    await tester.pump();
    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(a.calls, ['delete 7 files=true exclusion=true']);
  });

  testWidgets('while deleting nothing can be pressed twice', (tester) async {
    final a = api()..deleteGate = Completer<void>();
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(deleteButton(l10n));
    await tester.pump();
    expect(find.text(l10n.radarrDeletingMovie), findsOneWidget);
    expect(tester.widget<TextButton>(deleteButton(l10n)).onPressed, isNull);
    final cancel = inDialog(
      find.ancestor(
        of: find.text(l10n.radarrCancel),
        matching: find.byType(TextButton),
      ),
    );
    expect(tester.widget<TextButton>(cancel).onPressed, isNull);
    expect(
      tester
          .widgetList<CheckboxListTile>(inDialog(find.byType(CheckboxListTile)))
          .every((b) => b.onChanged == null),
      isTrue,
    );
    await expectAccessible(tester);
    await tester.tap(deleteButton(l10n), warnIfMissed: false);
    // System Back cannot close the dialog mid-delete either: the request is
    // under way, and its outcome must be shown.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    final route = ModalRoute.of(tester.element(find.byType(AlertDialog)))!;
    expect(route.isActive, isTrue, reason: 'Back did not close the dialog');
    expect(route.isCurrent, isTrue);
    expect(find.text(l10n.radarrDeletingMovie), findsOneWidget);
    a.deleteGate!.complete();
    await tester.pumpAndSettle();
    expect(a.calls, hasLength(1));
    expect(find.byType(MovieDetailScreen), findsNothing);
    expect(find.text(l10n.radarrMovieDeleted(title)), findsOneWidget);
  });

  testWidgets('Back before confirming closes the dialog and sends nothing', (
    tester,
  ) async {
    final a = api();
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(find.text(l10n.radarrDeleteMovieFiles));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(a.calls, isEmpty);
    expect(find.byType(MovieDetailScreen), findsOneWidget);
    // Tapping outside does not dismiss it either way.
    await openDialog(tester, l10n);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(a.calls, isEmpty);
  });

  testWidgets('a failure stays in the dialog, says why, and can be retried', (
    tester,
  ) async {
    final a = api()
      ..deleteResult = const Result.err(AppError(ErrorCategory.serverError));
    final l10n = await pumpDetail(tester, a);
    await openDialog(tester, l10n);
    await tester.tap(find.text(l10n.radarrDeleteMovieFiles));
    await tester.pump();
    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(find.text(l10n.radarrDeleteMovieFailed), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(l10n.radarrMovieDeleted(title)), findsNothing);
    await expectAccessible(tester);

    a.deleteResult = const Result.ok(null);
    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(a.calls, [
      'delete 7 files=true exclusion=false',
      'delete 7 files=true exclusion=false',
    ], reason: 'the retry keeps the choices');
    expect(find.byType(MovieDetailScreen), findsNothing);
  });

  testWidgets('the server lookup fails while the dialog is open: it says '
      'so, and the dialog is not left busy', (tester) async {
    final a = api();
    final holder = ContextHolderProvider(
      () => ContextHolder(serverContext(a, 'srv1')),
    );
    final l10n = await pumpDetail(
      tester,
      a,
      extra: [
        radarrContextProvider.overrideWith((ref) async {
          final context = ref.watch(holder);
          if (context == null) {
            throw const AppError(
              ErrorCategory.authFailed,
              debugDetail: 'needs_credentials',
            );
          }
          return context;
        }),
      ],
    );
    await openDialog(tester, l10n);
    ProviderScope.containerOf(tester.element(find.byType(AlertDialog)))
        .read(holder.notifier)
        .activate(null);
    await tester.pumpAndSettle();

    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(a.calls, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(l10n.radarrDeletingMovie), findsNothing);
    expect(find.text(l10n.radarrDeleteMovieFailed), findsOneWidget);
    expect(
      tester.widget<TextButton>(deleteButton(l10n)).onPressed,
      isNotNull,
      reason: 'Delete can be tried again',
    );
    await expectAccessible(tester);
    // Not stuck: Cancel closes it.
    await tester.tap(inDialog(find.text(l10n.radarrCancel)));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a delete that throws leaves the dialog usable, never busy', (
    tester,
  ) async {
    applyVariantView(tester, en);
    var tries = 0;
    await tester.pumpWidget(
      harnessApp(
        en,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDeleteMovieDialog(
              context: context,
              movie: movie(),
              onConfirm: (_) async {
                tries++;
                throw StateError('lookup');
              },
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    final l10n = await AppLocalizations.delegate.load(en.locale);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(tries, 1);
    expect(find.text(l10n.radarrDeleteMovieFailed), findsOneWidget);
    expect(tester.widget<TextButton>(deleteButton(l10n)).onPressed, isNotNull);
    await expectAccessible(tester);
    await tester.tap(inDialog(find.text(l10n.radarrCancel)));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('offline: the menu explains instead of opening the dialog', (
    tester,
  ) async {
    final cache = MemoryPayloadCache();
    await cache.write(
      'srv1',
      'radarr.movie.7',
      jsonEncode(movie().toJson()),
      fixedNow.subtract(const Duration(minutes: 30)),
    );
    final a = api()
      ..movieResult = const Result.err(
        AppError(ErrorCategory.networkUnreachable),
      );
    final l10n = await pumpDetail(tester, a, cache: cache);
    await openDialog(tester, l10n);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l10n.radarrWritesDisabled), findsWidgets);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(a.calls, isEmpty);
    await expectAccessible(tester);
  });

  testWidgets('the menu and dialog are accessible across the stress variants', (
    tester,
  ) async {
    for (final v in [
      en,
      ...harnessMatrix(
        sizes: const [Size(320, 568)],
        textScales: const [2],
        locales: const [Locale('ar'), Locale('en', 'XA')],
      ),
    ]) {
      final l10n = await pumpDetail(tester, api(), v: v);
      await expectAccessible(tester);
      await openDialog(tester, l10n);
      expect(find.byType(AlertDialog), findsOneWidget, reason: '$v');
      await expectAccessible(tester);
    }
  });

  testWidgets('the server switched while the dialog was open: nothing is '
      'deleted on either server and the dialog says why', (tester) async {
    final a = api();
    // Movie 7 of srvB is another movie with the same id.
    final b = api();
    final holder = ContextHolderProvider(
      () => ContextHolder(serverContext(a, 'srvA')),
    );
    final l10n = await pumpDetail(
      tester,
      a,
      extra: [
        radarrContextProvider.overrideWith((ref) async => ref.watch(holder)),
      ],
    );
    await openDialog(tester, l10n);
    ProviderScope.containerOf(tester.element(find.byType(AlertDialog)))
        .read(holder.notifier)
        .activate(serverContext(b, 'srvB'));
    await tester.pumpAndSettle();

    await tester.tap(deleteButton(l10n));
    await tester.pumpAndSettle();
    expect(b.calls, isEmpty);
    expect(a.calls, isEmpty);
    expect(find.text(l10n.radarrDeleteMovieServerChanged), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(l10n.radarrMovieDeleted(title)), findsNothing);
    await expectAccessible(tester);
  });
}
