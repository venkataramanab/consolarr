// SPDX-License-Identifier: GPL-3.0-or-later

// A profile action that is still waiting for storage when its row or screen
// goes away must finish quietly: no thrown error from a disposed `ref`, no
// false "failed" message, and the usage event is still sent.

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/presentation/servers_list_screen.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:core/core.dart';
import 'package:consolarr/src/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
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

/// Holds a write until the test lets it through.
class _Gate {
  Completer<void>? _held;

  /// From now on, the next writes wait.
  void hold() => _held = Completer<void>();

  /// Lets the waiting writes finish.
  void release() => _held?.complete();

  Future<void> get passed => _held?.future ?? Future<void>.value();
}

/// The real repository, except that writes wait at [gate] first, so a test
/// can dispose the screen while one is pending.
class _Gated extends DriftConnectionProfileRepository {
  _Gated({required super.db, required super.servers, required this.gate});

  final _Gate gate;

  @override
  Future<Result<ConnectionProfile>> create(String name) async {
    await gate.passed;
    return super.create(name);
  }

  @override
  Future<Result<ConnectionProfile>> rename(String id, String name) async {
    await gate.passed;
    return super.rename(id, name);
  }

  @override
  Future<void> setStartupMode(ProfileStartupMode mode) async {
    await gate.passed;
    return super.setStartupMode(mode);
  }

  @override
  Future<void> moveServer(String serverId, String profileId) async {
    await gate.passed;
    return super.moveServer(serverId, profileId);
  }
}

Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

List<String> _sent(ProfilesEnv env) => [
  for (var i = 0; i < env.analytics.events.length; i++)
    if (env.analytics.events[i] != 'servers_screen_viewed')
      '${env.analytics.events[i]} ${env.analytics.parameters[i]}',
];

void main() {
  late ProfilesEnv env;
  late _Gate gate;

  List<Override> overrides() => [
    ...env.overrides,
    connectionProfileRepositoryProvider.overrideWith(
      (ref) => _Gated(
        db: ref.watch(databaseProvider),
        servers: ref.watch(serverRepositoryProvider),
        gate: gate,
      ),
    ),
  ];

  /// Shows [screen]; [dispose] later swaps it for nothing **inside the same
  /// provider scope** (the screen goes, the app stays).
  Future<ProviderContainer> pump(WidgetTester tester, Widget screen) async {
    env = ProfilesEnv();
    gate = _Gate();
    env.disposeAfter(tester);
    applyVariantView(tester, _v);
    await tester.pumpWidget(
      ProfilesEnv.withScope(_v, Scaffold(body: screen), overrides()),
    );
    final c = env.containerOf(tester);
    c.read(firstFrameDoneProvider.notifier).markDone();
    await _pumpAll(tester);
    return c;
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(
      ProfilesEnv.withScope(_v, const Scaffold(body: SizedBox()), overrides()),
    );
    await tester.pump();
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(Scaffold).first));

  Future<void> finish(WidgetTester tester) async {
    gate.release();
    await _pumpAll(tester);
    expect(tester.takeException(), isNull);
  }

  testWidgets('creating a profile: screen closed while it is saved', (
    tester,
  ) async {
    await pump(tester, const ProfilesScreen());
    final t = l10n(tester);
    await tester.tap(find.text(t.profilesAdd));
    await _pumpAll(tester);
    await tester.enterText(find.byType(TextField), 'Work');
    gate.hold();
    await tester.tap(find.text(t.profilesNameCreate));
    await tester.pump();
    await dispose(tester);
    await finish(tester);
    expect(_sent(env), ['servers_profile_created {}']);
    expect(find.text(t.profilesActionFailed), findsNothing);
  });

  testWidgets('renaming a profile: screen closed while it is saved', (
    tester,
  ) async {
    final c = await pump(tester, const ProfilesScreen());
    await addProfileTo(c, 'Work');
    await _pumpAll(tester);
    final t = l10n(tester);
    await tester.tap(find.byTooltip(t.profilesRename('Work')));
    await _pumpAll(tester);
    await tester.enterText(find.byType(TextField), 'Travel');
    gate.hold();
    await tester.tap(find.text(t.profilesNameSave));
    await tester.pump();
    await dispose(tester);
    await finish(tester);
    expect(_sent(env), ['servers_profile_renamed {}']);
    expect(find.text(t.profilesActionFailed), findsNothing);
  });

  testWidgets('startup choice: screen closed while it is saved', (
    tester,
  ) async {
    final c = await pump(tester, const ProfilesScreen());
    await addProfileTo(c, 'Work');
    await _pumpAll(tester);
    final t = l10n(tester);
    await tester.tap(find.text(t.profilesStartupTitle));
    await _pumpAll(tester);
    gate.hold();
    await tester.tap(find.text(shown('Work')).last);
    await tester.pump();
    await dispose(tester);
    await finish(tester);
    expect(_sent(env), ['settings_startup_profile_changed {mode: fixed}']);
  });

  testWidgets('moving a server: row gone while it is moved', (tester) async {
    final c = await pump(tester, const ServersListScreen());
    await addServerTo(c, 'one', name: 'One');
    await addProfileTo(c, 'Work');
    await _pumpAll(tester);
    final t = l10n(tester);
    await tester.tap(find.byTooltip(t.serverMenuTooltip('One')));
    await _pumpAll(tester);
    await tester.tap(find.text(t.serverActionMoveToProfile));
    await _pumpAll(tester);
    gate.hold();
    await tester.tap(find.text(shown('Work')));
    await tester.pump();
    await dispose(tester);
    await finish(tester);
    expect(_sent(env), ['servers_moved_to_profile {service_kind: sonarr}']);
  });
}
