// SPDX-License-Identifier: GPL-3.0-or-later

// F12: the Add movie search field is named by a label, not by its
// placeholder alone, for screen readers and once text is typed.

import 'package:consolarr/features/radarr/presentation/add_movie_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

void main() {
  testWidgets('the search field has a label in every variant', (tester) async {
    await pumpMatrix(
      tester,
      (v) => radarrApp(v, FakeRadarrApi(), const AddMovieScreen()),
      variants: [...phone, ...stress],
      verify: (v) => expectAccessible(tester),
    );
  });

  testWidgets('the label names the field and the hint stays an example', (
    tester,
  ) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await pumpMatrix(
      tester,
      (v) => radarrApp(v, FakeRadarrApi(), const AddMovieScreen()),
      variants: phone,
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.labelText, l10n.radarrAddSearchLabel);
    expect(field.decoration?.hintText, l10n.radarrAddSearchHint);
    expect(
      find.bySemanticsLabel(
        RegExp('^${RegExp.escape(l10n.radarrAddSearchLabel)}'),
      ),
      findsOneWidget,
    );
  });
}
