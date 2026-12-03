// SPDX-License-Identifier: GPL-3.0-or-later

// Security review follow-ups for the profile manager: one delete dialog at a
// time, no use of a gone screen after a dialog, failed writes say so, the
// wording for one server, and what a lock between "switch" and "delete" leaves.

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(ProfilesScreen)));

Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

Future<void> _pumpReal(WidgetTester tester, ProfilesEnv env) async {
  applyVariantView(tester, _v);
  env.disposeAfter(tester);
  await tester.pumpWidget(env.app(_v, const Scaffold(body: ProfilesScreen())));
  await _pumpAll(tester);
}

/// The screen over fixed state whose repository refuses every write.
Future<void> _pumpFailing(WidgetTester tester) async {
  applyVariantView(tester, _v);
  await tester.pumpWidget(
    ProfilesEnv.withScope(
      _v,
      const Scaffold(body: ProfilesScreen()),
      fakeProfileState(
        profiles: [
          profileOf(defaultProfileId, '', 0),
          profileOf('work', 'Work', 1),
        ],
        counts: const {},
      ),
    ),
  );
  await _pumpAll(tester);
}

void main() {
  testWidgets('a double tap on delete opens one dialog', (tester) async {
    final env = ProfilesEnv();
    await _pumpReal(tester, env);
    final c = env.containerOf(tester);
    await addProfileTo(c, 'Work');
    await _pumpAll(tester);
    final l10n = _l10n(tester);
    final button = find.byTooltip(l10n.profilesDelete('Work'));
    // Two taps before the first dialog could show (it waits for storage).
    await tester.tap(button);
    await tester.tap(button);
    await _pumpAll(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text(l10n.settingsCancel));
    await _pumpAll(tester);
    expect(find.byType(AlertDialog), findsNothing, reason: 'no second one');

    // After it closed, delete works again.
    await tester.tap(button);
    await _pumpAll(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('a screen that is gone while the dialog is open deletes '
      'nothing and throws nothing', (tester) async {
    final env = ProfilesEnv();
    await _pumpReal(tester, env);
    final c = env.containerOf(tester);
    await addProfileTo(c, 'Work');
    await _pumpAll(tester);
    final l10n = _l10n(tester);
    await tester.tap(find.byTooltip(l10n.profilesDelete('Work')));
    await _pumpAll(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    // The screen is replaced while the dialog stays on the navigator.
    await tester.pumpWidget(
      env.app(_v, const Scaffold(body: SizedBox.shrink())),
    );
    await tester.pump();
    await tester.tap(find.text(l10n.profilesDeleteConfirm));
    await _pumpAll(tester);
    expect(await env.storedProfiles(), hasLength(2), reason: 'not deleted');
    expectNoFrameworkExceptions(tester);
  });

  group('a refused write says so instead of an unhandled error', () {
    testWidgets('reordering', (tester) async {
      await _pumpFailing(tester);
      final l10n = _l10n(tester);
      await tester.tap(
        find.byTooltip(l10n.profilesMoveDown(l10n.profileDefaultName)),
      );
      await _pumpAll(tester);
      expect(find.text(l10n.profilesActionFailed), findsOneWidget);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('choosing the startup profile', (tester) async {
      await _pumpFailing(tester);
      final l10n = _l10n(tester);
      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(shown('Work')).last);
      await _pumpAll(tester);
      expect(find.text(l10n.profilesActionFailed), findsOneWidget);
      expectNoFrameworkExceptions(tester);
    });
  });

  group('wording', () {
    test('one server reads correctly in English', () async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(
        l10n.profilesDeleteBodyServers(1),
        isNot(contains('1 server. Choose what happens to them')),
      );
      expect(l10n.profilesDeleteBodyServers(1), contains('to it'));
      expect(l10n.profilesDeleteBodyServers(3), contains('3 servers'));
      expect(l10n.profilesDeleteBodyServers(3), contains('to them'));
    });

    test('Arabic has a zero, one, two, few and many form', () async {
      final l10n = await AppLocalizations.delegate.load(const Locale('ar'));
      final forms = {
        for (final n in [0, 1, 2, 3, 11, 100])
          n: l10n.profilesDeleteBodyServers(n),
      };
      expect(forms.values.toSet(), hasLength(forms.length));
      expect(forms[0], isNot(contains('0')));
    });
  });

  testWidgets('deleting the active profile is switch, then delete: a lock '
      'in between leaves the user switched, the profile kept, with a clear '
      'message', (tester) async {
    final env = ProfilesEnv();
    await _pumpReal(tester, env);
    final c = env.containerOf(tester);
    final work = await addProfileTo(c, 'Work');
    await c.read(connectionProfileRepositoryProvider).setActive(work);
    final server = await addServerTo(c, 'work-box');
    await _pumpAll(tester);
    final l10n = _l10n(tester);

    // The app locks right after the switch has completed.
    env.navigator.onRoot = () =>
        c.read(lockFlagProvider.notifier).lock(on: true);
    await tester.tap(find.byTooltip(l10n.profilesDelete('Work')));
    await _pumpAll(tester);
    await tester.tap(find.text(l10n.profilesDeleteDropOption));
    await _pumpAll(tester);
    await tester.tap(find.text(l10n.profilesDeleteConfirm));
    await _pumpAll(tester);

    expect(await env.activeId(), defaultProfileId, reason: 'switched');
    expect((await env.storedProfiles()).map((p) => p.id), contains(work));
    expect(env.servers!.deleted, isEmpty, reason: 'no server was deleted');
    expect(
      (await c.read(serverRepositoryProvider).find(server.profile.id)),
      isNotNull,
    );
    expect(find.text(l10n.profilesDeleteLockedAfterSwitch), findsOneWidget);
    expect(find.text(l10n.profilesActionFailed), findsNothing);
  });
}
