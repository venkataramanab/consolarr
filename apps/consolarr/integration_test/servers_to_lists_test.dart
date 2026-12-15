// SPDX-License-Identifier: GPL-3.0-or-later

// Nightly emulator test against real Sonarr and qBittorrent containers (see
// tools/integration). Adds both servers through the app's own repository,
// opens both lists, then switches Sonarr to a second server reached through
// toxiproxy and runs one latency + drop scenario on it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:consolarr/consolarr.dart';
import 'package:consolarr/features/servers/application/server_connection.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/sonarr/application/sonarr_providers.dart';
import 'package:consolarr/features/sonarr/presentation/library/library_body.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'drawer_nav.dart';

const _host = String.fromEnvironment('IT_HOST');
const _sonarrPort = String.fromEnvironment('IT_SONARR_PORT');
const _qbitPort = String.fromEnvironment('IT_QBIT_PORT');
const _toxiSonarrPort = String.fromEnvironment('IT_TOXI_SONARR_PORT');
const _toxiApi = String.fromEnvironment('IT_TOXI_API');
const _sonarrKey = String.fromEnvironment('IT_SONARR_API_KEY');
const _qbitUser = String.fromEnvironment('IT_QBIT_USERNAME');
const _qbitPassword = String.fromEnvironment('IT_QBIT_PASSWORD');

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for $finder');
}

/// Pumps until [ready] holds, for at most [timeout]; the failure names what
/// [describe] reports at that point.
Future<void> _pumpUntilTrue(
  WidgetTester tester,
  bool Function() ready, {
  required FutureOr<String> Function() describe,
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (ready()) return;
  }
  fail('Timed out: ${await describe()}');
}

/// The series library as the test sees it, for a failure message.
String _libraryState(ProviderContainer container) {
  final state = container.read(seriesLibraryProvider);
  final value = state.value;
  final shown = switch (value) {
    LibraryData(:final snapshot) =>
      'data offline=${snapshot.offlineError?.category.name}',
    LibraryFailure(:final error) => 'failure ${error.category.name}',
    _ => '$value',
  };
  return 'loading=${state.isLoading} error=${state.hasError} $shown';
}

/// The port of the active Sonarr connection, for a failure message. A
/// rebuild that is still running or failed keeps the previous value, so the
/// state says which.
String _activeSonarr(ProviderContainer container) {
  final c = container.read(activeConnectionProvider(ServiceKind.sonarr));
  final profile = c.value?.profile;
  final failed = switch (c.error) {
    null => 'none',
    final AppError e => '${e.category.name} ${e.debugDetail}',
    final Object e => '${e.runtimeType}',
  };
  return 'active sonarr ${profile?.id ?? 'none'} port '
      '${profile?.baseUri.port} loading ${c.isLoading} error $failed';
}

/// When the shown series list was fetched, or null when none is shown.
DateTime? _fetchedAt(ProviderContainer container) {
  final value = container.read(seriesLibraryProvider).value;
  return value is LibraryData ? value.snapshot.fetchedAt : null;
}

/// A plain request through the proxy, outside the app: whether the toxics
/// in place let a Sonarr call through.
Future<String> _probeProxy() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(
      Uri.parse('http://$_host:$_toxiSonarrPort/api/v3/system/status'),
    );
    request.headers.set('X-Api-Key', _sonarrKey);
    final response = await request.close().timeout(const Duration(seconds: 10));
    await response.drain<void>();
    return 'answered ${response.statusCode}';
  } on Object catch (e) {
    return 'failed ${e.runtimeType}';
  } finally {
    client.close(force: true);
  }
}

/// Removes the toxic [name] from the Sonarr proxy, if it is there. Used in
/// tear-down, so a failed test does not leave the proxy faulty for the next
/// one; it never fails the test itself.
Future<void> _removeToxic(String name) async {
  final client = HttpClient();
  try {
    final request = await client.deleteUrl(
      Uri.parse('$_toxiApi/proxies/sonarr/toxics/$name'),
    );
    await (await request.close()).drain<void>();
  } on Object {
    // Already gone, or toxiproxy is down: nothing is left to clean.
  } finally {
    client.close();
  }
}

/// Calls the toxiproxy API; a refused call fails the test at once instead of
/// leaving the scenario without its fault.
Future<String> _toxiRequest(String method, String path, [Object? body]) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse('$_toxiApi$path'));
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      fail('toxiproxy $method answered ${response.statusCode}');
    }
    return text;
  } finally {
    client.close();
  }
}

/// Whether the series library is refreshing: its indicator spins (no value)
/// only while `onRefresh` runs; while dragging it shows a determinate value.
/// Indicators of other screens still in the tree do not count.
bool _refreshing() => find
    .descendant(
      of: find.byType(LibraryBody),
      matching: find.byType(RefreshProgressIndicator),
    )
    .evaluate()
    .map((e) => e.widget)
    .whereType<RefreshProgressIndicator>()
    .any((w) => w.value == null);

/// Pulls [target] down until a refresh actually starts (or [done] already
/// holds), at most [attempts] times. Returns how many pulls it took, or 0
/// when no pull started one.
Future<int> _pullToRefresh(
  WidgetTester tester,
  Finder target, {
  required bool Function() done,
  int attempts = 3,
}) async {
  for (var i = 1; i <= attempts; i++) {
    await tester.fling(target.first, const Offset(0, 400), 800);
    final end = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 50));
      if (_refreshing() || done()) return i;
    }
  }
  return 0;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('adds both servers and shows both lists, then survives a '
      'latency + connection-drop scenario', (tester) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ConsolarrApp(),
      ),
    );
    await tester.pumpAndSettle();

    final repo = container.read(serverRepositoryProvider);
    final sonarr = await repo.save(
      const ServerDraft(
        name: 'Example Sonarr',
        kind: ServiceKind.sonarr,
        address: 'http://$_host:$_sonarrPort',
        allowCleartext: true,
        credentials: ServerCredentials(apiKey: _sonarrKey),
      ),
    );
    expect(sonarr.isOk, isTrue);
    final qbit = await repo.save(
      const ServerDraft(
        name: 'Example qBittorrent',
        kind: ServiceKind.qbittorrent,
        address: 'http://$_host:$_qbitPort',
        authMode: AuthMode.basic,
        allowCleartext: true,
        credentials: ServerCredentials(
          username: _qbitUser,
          password: _qbitPassword,
        ),
      ),
    );
    expect(qbit.isOk, isTrue);
    await tester.pumpAndSettle();

    // Series library.
    await openDrawerDestination(tester, l10n, l10n.navSonarr);
    await _pumpUntil(tester, find.byType(PosterCard));
    expect(find.byType(PosterCard), findsWidgets);

    // Torrent list.
    await openDrawerDestination(tester, l10n, l10n.navTorrents);
    await _pumpUntil(tester, find.byType(ProgressFillRow));
    expect(find.byType(ProgressFillRow), findsWidgets);

    // Fault scenario through toxiproxy: switch Sonarr to a second server
    // reached through the proxy, then add latency, then drop the connection.
    final proxied = await repo.save(
      const ServerDraft(
        name: 'Example Sonarr via proxy',
        kind: ServiceKind.sonarr,
        address: 'http://$_host:$_toxiSonarrPort',
        allowCleartext: true,
        credentials: ServerCredentials(apiKey: _sonarrKey),
      ),
    );
    expect(proxied.isOk, isTrue);
    final proxiedId = proxied.valueOrNull!.profile.id;
    await repo.setActive(ServiceKind.sonarr, proxiedId);
    // The write itself took: the repository names the proxied server.
    expect(await repo.activeId(ServiceKind.sonarr), proxiedId);
    // The app follows without any screen being open on Sonarr.
    await _pumpUntilTrue(
      tester,
      () {
        final c = container.read(activeConnectionProvider(ServiceKind.sonarr));
        return c.hasValue && c.requireValue?.profile.id == proxiedId;
      },
      describe: () =>
          'not switched to the proxied server: '
          '${_activeSonarr(container)}',
    );
    final latencyAt = DateTime.now();
    // Registered before each toxic is added, so a failure anywhere below
    // still clears it.
    addTearDown(() => _removeToxic('latency'));
    await _toxiRequest('POST', '/proxies/sonarr/toxics', {
      'name': 'latency',
      'type': 'latency',
      'attributes': {'latency': 800},
    });
    await openDrawerDestination(tester, l10n, l10n.navSonarr);
    // The list shown was fetched before the latency; read it again so the
    // scenario starts from a list fetched through the slowed proxy.
    final libraryPosters = find.descendant(
      of: find.byType(LibraryBody),
      matching: find.byType(PosterCard),
    );
    await _pumpUntil(tester, libraryPosters);
    final latencyPulls = await _pullToRefresh(
      tester,
      libraryPosters,
      done: () => (_fetchedAt(container) ?? latencyAt).isAfter(latencyAt),
    );
    expect(latencyPulls, isNot(0), reason: 'a pull starts a slowed refresh');
    await _pumpUntilTrue(
      tester,
      () {
        final state = container.read(seriesLibraryProvider);
        final at = _fetchedAt(container);
        return !state.isLoading && at != null && at.isAfter(latencyAt);
      },
      describe: () =>
          'no list fetched through the latency: '
          '${_libraryState(container)}, ${_activeSonarr(container)}',
    );
    await _pumpUntil(tester, libraryPosters);
    final loadedAt = _fetchedAt(container)!;

    addTearDown(() => _removeToxic('drop'));
    await _toxiRequest('POST', '/proxies/sonarr/toxics', {
      'name': 'drop',
      'type': 'limit_data',
      'attributes': {'bytes': 0},
    });
    expect(
      await _toxiRequest('GET', '/proxies/sonarr/toxics'),
      contains('"drop"'),
      reason: 'the drop toxic is in place before the pull',
    );
    // Outside the app, the proxy now fails every call: otherwise the
    // scenario has no fault and the app cannot show one.
    final probe = await _probeProxy();
    expect(probe, startsWith('failed'), reason: 'proxy with drop: $probe');
    // Pull the library to refresh while the connection drops: the cached
    // list stays and the offline banner appears. A pull that only scrolls is
    // repeated, so a failure below is about the app, not the gesture.
    bool banner() => find
        .descendant(
          of: find.byType(LibraryBody),
          matching: find.byType(OfflineBanner),
        )
        .evaluate()
        .isNotEmpty;
    final pulls = await _pullToRefresh(tester, libraryPosters, done: banner);
    expect(pulls, isNot(0), reason: 'a pull starts a refresh');
    await _pumpUntilTrue(
      tester,
      banner,
      describe: () {
        final at = _fetchedAt(container);
        final refetched = at != null && at.isAfter(loadedAt);
        return 'no offline banner after $pulls pull(s), refresh running '
            '${_refreshing()}, list refetched $refetched; library: '
            '${_libraryState(container)}, ${_activeSonarr(container)}';
      },
    );
    expect(libraryPosters, findsWidgets);
  });
}
