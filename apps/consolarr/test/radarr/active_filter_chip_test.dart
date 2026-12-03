// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/domain/library_query.dart';
import 'package:consolarr/features/radarr/presentation/library_page.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _cases = <(MovieFilter, String, String)>[
  (MovieFilter(file: FileFilter.downloaded), 'file', 'Downloaded'),
  (MovieFilter(file: FileFilter.missing), 'file', 'Missing'),
  (MovieFilter(monitored: MonitoredFilter.monitored), 'monitored', 'Monitored'),
  (
    MovieFilter(monitored: MonitoredFilter.unmonitored),
    'monitored',
    'Unmonitored',
  ),
];

void main() {
  testWidgets('chip text is the chosen value, not the section name', (
    tester,
  ) async {
    late AppLocalizations l10n;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            l10n = AppLocalizations.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    for (final (filter, id, value) in _cases) {
      expect(
        filterChipText(l10n, id, filter, const {}, const {}),
        value,
        reason: '$id in $filter',
      );
    }
  });

  testWidgets('screen: chip shows the value and is announced as '
      '"Filter: <value>, remove"', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (filter, id, value) in _cases) {
      final api = FakeRadarrApi(
        moviesResult: Result.ok([fakeMovie(1, hasFile: false), fakeMovie(2)]),
      );
      const v = HarnessVariant(
        size: Size(360, 800),
        textScale: 1,
        locale: Locale('en'),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(radarrApp(v, api, const RadarrLibraryScreen()));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(RadarrLibraryScreen)),
      );
      await container.read(libraryQueryProvider.notifier).setFilter(filter);
      await tester.pumpAndSettle();
      final chip = find.byKey(ValueKey('active-filter-$id'));
      expect(chip, findsOneWidget, reason: value);
      expect(
        find.descendant(of: chip, matching: find.text(value)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip, matching: find.text('File')),
        findsNothing,
      );
      expect(find.byTooltip('Filter: $value, remove'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
    handle.dispose();
  });

  testWidgets('every chip value across the matrix: no overflow, accessible, '
      'value present in ar and en_XA', (tester) async {
    for (final (filter, _, _) in _cases) {
      final api = FakeRadarrApi(
        moviesResult: Result.ok([fakeMovie(1, hasFile: false), fakeMovie(2)]),
      );
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const RadarrLibraryScreen()),
        variants: [...phone, ...stress],
        verify: (v) async {
          final container = ProviderScope.containerOf(
            tester.element(find.byType(RadarrLibraryScreen)),
          );
          await container.read(libraryQueryProvider.notifier).setFilter(filter);
          await tester.pumpAndSettle();
          expectNoFrameworkExceptions(tester, context: v.label);
          await expectAccessible(tester);
        },
      );
    }
  });
}
