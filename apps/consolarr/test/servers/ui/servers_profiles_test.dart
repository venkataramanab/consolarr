// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/presentation/servers_list_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../../settings/profiles_support.dart';

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(ServersListScreen)));

/// Lets storage work and stream deliveries (which need the test clock to
/// move) finish, then settles the frames.
Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  ProfilesEnv env, {
  HarnessVariant variant = _v,
}) async {
  applyVariantView(tester, variant);
  env.disposeAfter(tester);
  await tester.pumpWidget(
    env.app(variant, const Scaffold(body: ServersListScreen())),
  );
  await _pumpAll(tester);
  return env.containerOf(tester);
}

void main() {
  group('header', () {
    testWidgets('names the active profile: "Default" for the built-in one, '
        'the isolated user text for a named one', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final l10n = _l10n(tester);
      expect(find.text(l10n.serversProfileLabel), findsOneWidget);
      expect(find.text(l10n.profileDefaultName), findsOneWidget);

      final work = await addProfileTo(c, arabicName);
      await c.read(connectionProfileRepositoryProvider).setActive(work);
      await _pumpAll(tester);
      expect(find.text(shown(arabicName)), findsOneWidget);
      expect(find.text(arabicName), findsNothing, reason: 'never raw');
      expect(find.text(l10n.profileDefaultName), findsNothing);
    });

    testWidgets('a long name is ellipsized, never overflows', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final name = List.filled(maxProfileNameLength, 'W').join();
      final id = await addProfileTo(c, name);
      await c.read(connectionProfileRepositoryProvider).setActive(id);
      await _pumpAll(tester);
      final text = tester.widget<Text>(
        find.byKey(const ValueKey('servers-profile-name')),
      );
      expect(text.data, shown(name));
      expect(text.overflow, TextOverflow.ellipsis);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('a new, empty profile shows the "none configured" call to '
        'action under its name', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      await addServerTo(c, 'home');
      final work = await addProfileTo(c, 'Work');
      await _pumpAll(tester);
      final l10n = _l10n(tester);
      expect(find.text(l10n.serversEmptyHeadline), findsNothing);

      await c.read(connectionProfileRepositoryProvider).setActive(work);
      await _pumpAll(tester);
      expect(find.text(shown('Work')), findsOneWidget);
      expect(find.text(l10n.serversEmptyHeadline), findsOneWidget);
      expect(find.text(l10n.serversEmptyAction), findsOneWidget);
      expectNoFrameworkExceptions(tester);
    });
  });

  group('servers belong to the active profile', () {
    testWidgets('a new server joins the active profile and shows only '
        'there', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final repo = c.read(connectionProfileRepositoryProvider);
      final work = await addProfileTo(c, 'Work');
      await repo.setActive(work);
      await _pumpAll(tester);
      final server = await addServerTo(c, 'work-box', name: 'Work Box');
      await _pumpAll(tester);
      expect(find.text('Work Box'), findsOneWidget);
      expect(server.connectionProfileId, work);

      await repo.setActive(defaultProfileId);
      await _pumpAll(tester);
      expect(find.text('Work Box'), findsNothing);
    });
  });

  group('Move to profile', () {
    testWidgets('is offered only when another profile exists', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final server = await addServerTo(c, 'one', name: 'One');
      await _pumpAll(tester);
      final l10n = _l10n(tester);
      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      expect(find.text(l10n.serverActionMoveToProfile), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await _pumpAll(tester);

      await addProfileTo(c, 'Work');
      await _pumpAll(tester);
      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      expect(find.text(l10n.serverActionMoveToProfile), findsOneWidget);
      expect(server.profile.id, isNotEmpty);
    });

    testWidgets('keeps the id, so its key and pin follow: nothing is entered '
        'or trusted again', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final repo = c.read(connectionProfileRepositoryProvider);
      final server = await addServerTo(c, 'one', name: 'One');
      final pinKey = await pinFor(env.pins, server);
      final before = await c
          .read(serverRepositoryProvider)
          .loadCredentials(server.profile);
      final work = await addProfileTo(c, 'Work');
      await _pumpAll(tester);
      final l10n = _l10n(tester);

      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serverActionMoveToProfile));
      await _pumpAll(tester);
      expect(find.text(l10n.serverMoveBody), findsOneWidget);
      await tester.tap(find.text(shown('Work')));
      await _pumpAll(tester);

      // Gone from this profile's list, with a confirmation.
      expect(find.text('One'), findsNothing);
      expect(find.text(l10n.serverMoved('Work')), findsOneWidget);

      final moved = await c
          .read(serverRepositoryProvider)
          .find(server.profile.id);
      expect(moved, isNotNull, reason: 'same id');
      expect(moved!.connectionProfileId, work);
      expect(moved.needsCredentials, isFalse, reason: 'no key to re-enter');
      final after = await c
          .read(serverRepositoryProvider)
          .loadCredentials(moved.profile);
      expect(after.apiKey, before.apiKey);
      expect(await env.pins.read(pinKey), isNotNull, reason: 'no re-trust');

      // In the other profile it is there, with no badge asking for a key.
      await repo.setActive(work);
      await _pumpAll(tester);
      expect(find.text('One'), findsOneWidget);
      expect(find.text(l10n.serverBadgeNeedsCredentials), findsNothing);
      expect(env.servers!.deleted, isEmpty);
    });

    testWidgets('cancel moves nothing', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final server = await addServerTo(c, 'one', name: 'One');
      await addProfileTo(c, 'Work');
      await _pumpAll(tester);
      final l10n = _l10n(tester);
      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serverActionMoveToProfile));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serversCancel));
      await _pumpAll(tester);
      final entry = await c
          .read(serverRepositoryProvider)
          .find(server.profile.id);
      expect(entry!.connectionProfileId, defaultProfileId);
      expect(find.text('One'), findsOneWidget);
    });
  });
}
