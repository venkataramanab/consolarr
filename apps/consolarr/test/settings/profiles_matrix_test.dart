// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';

/// The profile manager under the full matrix: 320x568 and 412x915, locales
/// en / en_XA / ar, text scale 1.0 and 2.0, light and dark (24 variants per
/// state), with no overflow and the accessibility guidelines.
final _matrix = harnessMatrix(sizes: const [Size(320, 568), Size(412, 915)]);

final _long = List.filled(maxProfileNameLength, 'W').join();

Future<void> _screenAccessible(WidgetTester tester) async {
  await expectTapTargets(tester);
  await expectLabeledTapTargets(tester);
  await expectTextContrastWhileScrolling(tester);
}

void _state(String name, List<Override> Function() overrides) {
  testWidgets('$name: full matrix', (tester) async {
    expect(_matrix, hasLength(24));
    await pumpMatrix(
      tester,
      (v) => ProfilesEnv.withScope(
        v,
        const Scaffold(body: ProfilesScreen()),
        overrides(),
      ),
      variants: _matrix,
      verify: (v) => _screenAccessible(tester),
    );
  });
}

/// Opens the delete dialog of the profile named [name] and, for the "delete"
/// mode, selects it; runs the accessibility guidelines on the open dialog.
void _dialog(
  String name,
  List<Override> Function() overrides, {
  required String profile,
  required bool dropServers,
}) {
  testWidgets('$name: full matrix', (tester) async {
    await pumpMatrix(
      tester,
      (v) => ProfilesEnv.withScope(
        v,
        const Scaffold(body: ProfilesScreen()),
        overrides(),
      ),
      variants: _matrix,
      verify: (v) async {
        final l10n = AppLocalizations.of(
          tester.element(find.byType(ProfilesScreen)),
        );
        final delete = find.byTooltip(l10n.profilesDelete(profile));
        await tester.ensureVisible(delete);
        await tester.pumpAndSettle();
        await tester.tap(delete);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        await tester.pumpAndSettle();
        if (dropServers) {
          final drop = find.text(l10n.profilesDeleteDropOption);
          await tester.ensureVisible(drop);
          await tester.pumpAndSettle();
          await tester.tap(drop);
          await tester.pumpAndSettle();
        }
        expect(find.byType(AlertDialog), findsOneWidget);
        expectNoFrameworkExceptions(tester, context: v.label);
        await expectTapTargets(tester);
        await expectLabeledTapTargets(tester);
        await expectTextContrast(tester);
        final cancel = find.text(l10n.settingsCancel);
        await tester.ensureVisible(cancel);
        await tester.pumpAndSettle();
        await tester.tap(cancel);
        await tester.pumpAndSettle();
      },
    );
  });
}

List<ConnectionProfile> _two() => [
  profileOf(defaultProfileId, '', 0),
  profileOf('work', 'Work', 1),
];

void main() {
  _state(
    'one profile',
    () => fakeProfileState(
      profiles: [profileOf(defaultProfileId, '', 0)],
      counts: const {defaultProfileId: 3},
    ),
  );
  _state(
    'several profiles, a fixed startup profile',
    () => fakeProfileState(
      profiles: [
        profileOf(defaultProfileId, '', 0),
        profileOf('work', 'Work', 1),
        profileOf('travel', 'Travel', 2),
      ],
      active: 'work',
      startup: const FixedProfile('travel'),
      counts: const {defaultProfileId: 12, 'work': 1},
    ),
  );
  _state(
    'an empty profile',
    () => fakeProfileState(
      profiles: _two(),
      active: 'work',
      counts: const {defaultProfileId: 4},
    ),
  );
  _state(
    'long names',
    () => fakeProfileState(
      profiles: [
        profileOf(defaultProfileId, _long, 0),
        profileOf('b', '${List.filled(8, 'wide words').join(' ')}!', 1),
      ],
      active: 'b',
      startup: const FixedProfile('b'),
      counts: const {defaultProfileId: 1000, 'b': 1},
    ),
  );
  _state(
    'an Arabic name next to an English one (isolated in both UIs)',
    () => fakeProfileState(
      profiles: [
        profileOf(defaultProfileId, arabicName, 0),
        profileOf('b', englishName, 1),
        profileOf('c', '$englishName $arabicName 12', 2),
      ],
      counts: const {defaultProfileId: 2, 'b': 0, 'c': 7},
    ),
  );
  _state('loading', () => fakeProfileState(profiles: const [], loading: true));
  _state('error', () => fakeProfileState(profiles: const [], error: true));

  _dialog(
    'delete dialog, move mode',
    () => fakeProfileState(
      profiles: [..._two(), profileOf('c', arabicName, 2)],
      active: 'work',
      counts: const {'work': 3},
    ),
    profile: 'Work',
    dropServers: false,
  );
  _dialog(
    'delete dialog, delete mode (spells out keys, passwords and pins)',
    () => fakeProfileState(
      profiles: [..._two(), profileOf('c', arabicName, 2)],
      counts: const {'work': 3},
    ),
    profile: 'Work',
    dropServers: true,
  );
  _dialog(
    'delete dialog, a profile without servers',
    () => fakeProfileState(profiles: _two(), counts: const {}),
    profile: 'Work',
    dropServers: false,
  );
}
