// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';

const _en = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

/// The stress variant: narrow, large text, right to left, light.
const _ar = HarnessVariant(
  size: Size(320, 568),
  textScale: 2,
  locale: Locale('ar'),
  brightness: Brightness.light,
);

final _profiles = [
  profileOf(defaultProfileId, '', 0),
  profileOf('work', 'Work', 1),
  profileOf('c', arabicName, 2),
];

Future<void> _pump(WidgetTester tester, HarnessVariant v) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(
    ProfilesEnv.withScope(
      v,
      const Scaffold(body: ProfilesScreen()),
      fakeProfileState(
        profiles: _profiles,
        active: 'work',
        startup: const FixedProfile('c'),
        counts: const {defaultProfileId: 4, 'work': 1},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openDelete(WidgetTester tester, {required bool drop}) async {
  final l10n = AppLocalizations.of(tester.element(find.byType(ProfilesScreen)));
  final button = find.byTooltip(l10n.profilesDelete('Work'));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
  if (drop) {
    await tester.tap(find.text(l10n.profilesDeleteDropOption));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('golden: profiles list (en, dark, 360x800)', (tester) async {
    await _pump(tester, _en);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/profiles_list_en_dark_360x800.png'),
    );
  });

  testWidgets('golden: profiles list (ar, light, 320x568, text x2)', (
    tester,
  ) async {
    await _pump(tester, _ar);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/profiles_list_ar_light_320x568_x2.png'),
    );
  });

  testWidgets('golden: delete dialog, move servers (en, dark, 360x800)', (
    tester,
  ) async {
    await _pump(tester, _en);
    await _openDelete(tester, drop: false);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/profiles_delete_move_en_dark_360x800.png'),
    );
  });

  testWidgets('golden: delete dialog, delete servers (en, dark, 360x800)', (
    tester,
  ) async {
    await _pump(tester, _en);
    await _openDelete(tester, drop: true);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/profiles_delete_drop_en_dark_360x800.png'),
    );
  });
}
