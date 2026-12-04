// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/data/profile_scope.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/connection_profile_repository.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/storage/pinned_markers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:l10n/l10n.dart' show isolate;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart' show RecordingAnalytics;

class RecordingNavigator implements ProfileNavigator {
  int roots = 0;

  /// Runs on every return to the root (a switch just completed), for tests
  /// that need something to happen between a switch and what follows it.
  void Function()? onRoot;

  @override
  void goToRoot() {
    roots++;
    onRoot?.call();
  }
}

/// A lock the test can engage while the app runs.
class LockFlag extends Notifier<bool> {
  @override
  bool build() => false;

  void lock({required bool on}) => state = on;
}

final lockFlagProvider = NotifierProvider<LockFlag, bool>(LockFlag.new);

/// Records which profile was active each time a server was deleted: a delete
/// of the active profile must switch first, so the profile being deleted is
/// never the active one when its servers go.
class SpyServers extends DriftServerRepository {
  SpyServers({
    required super.db,
    required super.secrets,
    required super.cache,
    required this.activeAtDelete,
  }) : _scope = ProfileScope(db);

  final ProfileScope _scope;
  final List<String> activeAtDelete;
  final List<String> deleted = [];

  @override
  Future<void> delete(String id) async {
    activeAtDelete.add(await _scope.activeId());
    deleted.add(id);
    return super.delete(id);
  }
}

final _canaryKey = List.filled(8, 'k').join();

/// Real storage (in-memory database, secret and pin stores) with the real
/// repositories and switcher; only the router, the image cache and the network
/// are replaced. Profile names, servers and pins are what the tests inspect.
class ProfilesEnv {
  final AppDatabase db = AppDatabase.memory();
  final InMemorySecretStore secrets = InMemorySecretStore();
  // The app's own pin store: pins live in the secret store, with markers in
  // the database, which is what deleting a server must clear.
  late final PinStore pins = MarkedPinStore(
    SecretBackedPinStore(secrets),
    DriftPinnedMarkers(db),
  );
  final RecordingNavigator navigator = RecordingNavigator();
  final ImageCache images = ImageCache();
  final RecordingAnalytics analytics = RecordingAnalytics();
  final DiagnosticsLog log = DiagnosticsLog()
    ..enabled = true
    ..level = LogLevel.debug;

  /// The active profile each time a server was deleted.
  final List<String> activeAtDelete = [];
  SpyServers? servers;
  bool locked = false;

  List<Override> get overrides => [
    databaseProvider.overrideWithValue(db),
    secretStoreProvider.overrideWithValue(secrets),
    pinStoreProvider.overrideWithValue(pins),
    profileNavigatorProvider.overrideWithValue(navigator),
    profileImageCacheProvider.overrideWithValue(images),
    appLockedProvider.overrideWith(
      (ref) => ref.watch(lockFlagProvider) || locked,
    ),
    analyticsProvider.overrideWithValue(analytics),
    loggerProvider.overrideWithValue(
      AppLogger(diagnostics: log, sink: (_, _) {}),
    ),
    serverRepositoryProvider.overrideWith(
      (ref) => servers = SpyServers(
        db: ref.watch(databaseProvider),
        secrets: ref.watch(secretStoreProvider),
        cache: ref.watch(payloadCacheProvider),
        activeAtDelete: activeAtDelete,
      ),
    ),
    // Health checks never reach a network in these tests.
    serverHealthProvider.overrideWith(
      (ref, id) => Completer<ServerHealth>().future,
    ),
  ];

  Widget app(HarnessVariant variant, Widget home) =>
      withScope(variant, home, overrides);

  static Widget withScope(
    HarnessVariant variant,
    Widget home,
    List<Override> overrides,
  ) => ProviderScope(
    retry: (_, _) => null,
    overrides: overrides,
    child: harnessApp(
      variant,
      ConsolarrEffectsScope(reduceMotion: true, child: home),
    ),
  );

  /// Runs storage work in the test body. The in-memory database finishes
  /// through microtasks, so it needs no real time (and `runAsync` would
  /// deadlock with the streams the screen listens to).
  static Future<T> real<T>(WidgetTester tester, Future<T> Function() body) =>
      body();

  /// The stored profiles, in order (a plain query: a stream's first value
  /// needs the clock to move, a query does not).
  Future<List<ConnectionProfile>> storedProfiles() async => [
    for (final r
        in await (db.select(db.connectionProfileRows)..orderBy([
              (r) => OrderingTerm.asc(r.sortOrder),
              (r) => OrderingTerm.asc(r.id),
            ]))
            .get())
      ConnectionProfile(id: r.id, name: r.name, sortOrder: r.sortOrder),
  ];

  Future<String> activeId() => ProfileScope(db).activeId();

  /// The stored startup choice, read like the repository does.
  Future<ProfileStartupMode> startupMode() async {
    final row = await (db.select(
      db.appStateRows,
    )..where((r) => r.key.equals(ProfileStateKeys.startup))).getSingleOrNull();
    final value = row?.value;
    if (value == null || value == ProfileStateKeys.startupLast) {
      return const LastUsedProfile();
    }
    final exists = (await storedProfiles()).any((p) => p.id == value);
    return exists ? FixedProfile(value) : const LastUsedProfile();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

  Future<void> close() => db.close();

  /// Ends a widget test: unmounts the tree, lets drift's stream cleanup timer
  /// run, then closes the database in real time (closing it under the test
  /// clock never completes).
  void disposeAfter(WidgetTester tester) => addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 5));
    await tester.runAsync(close);
  });
}

/// Creates a profile and returns its id.
Future<String> addProfileTo(ProviderContainer c, String name) async =>
    (await c.read(connectionProfileRepositoryProvider).create(name))
        .valueOrNull!
        .id;

/// Saves a server (with an API key) into the active profile.
Future<ServerEntry> addServerTo(
  ProviderContainer c,
  String host, {
  String? name,
  String? apiKey,
}) async =>
    (await c
            .read(serverRepositoryProvider)
            .save(
              ServerDraft(
                name: name ?? 'Server $host',
                kind: ServiceKind.sonarr,
                address: 'https://$host.example',
                credentials: ServerCredentials(apiKey: apiKey ?? _canaryKey),
              ),
            ))
        .valueOrNull!;

/// Writes a TOFU pin for [server] and returns its key.
Future<PinKey> pinFor(PinStore pins, ServerEntry server) async {
  final key = PinKey(
    profileId: server.profile.id,
    host: server.profile.baseUri.host,
    port: server.profile.baseUri.port == 0 ? 443 : server.profile.baseUri.port,
  );
  final pin = CertificateFingerprint.parse(List.filled(32, 'ab').join());
  await pins.write(
    key,
    pin,
    UserPinConfirmation.userAccepted(key: key, fingerprint: pin),
  );
  return key;
}

/// Collects what screen readers are told, until the test ends.
List<String> captureAnnouncements(WidgetTester tester) {
  final said = <String>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
    SystemChannels.accessibility,
    (message) async {
      final m = message as Map;
      if (m['type'] == 'announce') {
        said.add((m['data'] as Map)['message'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger
        .setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          null,
        ),
  );
  return said;
}

/// Fixed provider values for the state matrix (no storage involved).
List<Override> fakeProfileState({
  required List<ConnectionProfile> profiles,
  String? active,
  ProfileStartupMode startup = const LastUsedProfile(),
  Map<String, int> counts = const {},
  bool loading = false,
  bool error = false,
  Stream<List<ConnectionProfile>> Function()? source,
}) => [
  profilesProvider.overrideWith(
    (ref) => source != null
        ? source()
        : loading
        ? StreamController<List<ConnectionProfile>>().stream
        : error
        ? Stream<List<ConnectionProfile>>.error(StateError('read failed'))
        : Stream.value(profiles),
  ),
  activeProfileProvider.overrideWith(
    (ref) => Stream.value(
      profiles.firstWhere(
        (p) => p.id == (active ?? profiles.first.id),
        orElse: () => profiles.first,
      ),
    ),
  ),
  profileStartupModeProvider.overrideWith((ref) => Stream.value(startup)),
  profileServerCountsProvider.overrideWith((ref) => Stream.value(counts)),
  profileSwitcherProvider.overrideWith(
    (ref) => throw StateError('the matrix never switches'),
  ),
  analyticsProvider.overrideWithValue(RecordingAnalytics()),
  connectionProfileRepositoryProvider.overrideWithValue(
    ReadOnlyProfiles(
      profiles,
      active ?? (profiles.isEmpty ? defaultProfileId : profiles.first.id),
      counts,
    ),
  ),
];

/// A repository that only answers the reads the delete dialog makes; every
/// write is a test failure (the matrix never changes anything).
class ReadOnlyProfiles implements ConnectionProfileRepository {
  ReadOnlyProfiles(this.profiles, this.active, this.counts);

  final List<ConnectionProfile> profiles;
  final String active;
  final Map<String, int> counts;

  @override
  Future<ConnectionProfile> loadActive() async =>
      profiles.firstWhere((p) => p.id == active);

  @override
  Future<List<ConnectionProfile>> loadAll() async => profiles;

  @override
  Future<Map<String, int>> loadServerCounts() async => counts;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('the matrix only reads: ${invocation.memberName}');
}

ConnectionProfile profileOf(String id, String name, int order) =>
    ConnectionProfile(id: id, name: name, sortOrder: order);

/// An Arabic name and an English one, built from code points so no literal
/// bidirectional text sits in the source.
final arabicName = String.fromCharCodes([
  0x645,
  0x646,
  0x632,
  0x644,
  0x64a,
]); // "my home" in Arabic
const englishName = 'Home';

/// The `Text` data a profile name is shown as: isolated, user text.
String shown(String name) => isolate(name);

/// Moves the test clock until [future] completes (what a tap's
/// `pumpAndSettle` does for work the UI started), then returns its value.
Future<T> settle<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  T? value;
  Object? error;
  unawaited(
    future.then<void>(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e) {
        error = e;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 200 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  if (!done) fail('the future did not complete');
  if (error != null) throw error!;
  return value as T;
}
