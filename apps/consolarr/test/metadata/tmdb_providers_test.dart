// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/data/settings_store.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/tmdb_client.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/storage/pinned_markers.dart';
import 'package:consolarr/src/storage/secure_storage_reset.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../settings/metadata_support.dart';

/// A secret store whose reads and deletes can be made to fail.
class _FlakySecrets extends InMemorySecretStore {
  _FlakySecrets([super.initial]);

  bool failReads = false;
  bool failDeletes = false;

  @override
  Future<String?> read(String key) async {
    if (failReads) throw const SecretStoreUnavailable();
    return super.read(key);
  }

  @override
  Future<void> delete(String key) async {
    if (failDeletes) throw const SecretStoreUnavailable();
    return super.delete(key);
  }
}

/// Holds back every request that carries [heldToken] until [release] is
/// called, then refuses it (401). Other requests are answered at once.
class _GatedAdapter implements HttpClientAdapter {
  _GatedAdapter(this.heldToken);

  final String heldToken;
  final Completer<void> _gate = Completer<void>();
  int held = 0;

  void release() => _gate.complete();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if ('${options.headers['Authorization']}'.contains(heldToken)) {
      held++;
      await _gate.future;
      return tmdbJson({}, 401);
    }
    return tmdbJson({'cast': <Object>[], 'results': <Object>[]});
  }

  @override
  void close({bool force = false}) {}
}

class _Done extends FirstFrameDone {
  @override
  bool build() => true;
}

void main() {
  late AppDatabase db;
  late List<RequestOptions> requests;

  setUp(() {
    db = AppDatabase.memory();
    requests = [];
  });
  tearDown(() => db.close());

  ProviderContainer make({
    required _FlakySecrets secrets,
    bool enabled = true,
    ResponseBody Function(RequestOptions)? answer,
    HttpClientAdapter? adapter,
  }) {
    final dio = Dio(BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbApi}'))
      ..httpClientAdapter =
          adapter ??
          StubAdapter((o) {
            requests.add(o);
            return answer?.call(o) ?? tmdbJson({'success': true});
          });
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        secretStoreProvider.overrideWithValue(secrets),
        settingsStoreProvider.overrideWithValue(
          InMemorySettingsStore({
            if (enabled) SettingsKeys.enhancedMetadata: '1',
          }),
        ),
        firstFrameDoneProvider.overrideWith(_Done.new),
        tmdbClientProvider.overrideWith(
          (ref) => ref.watch(enhancedMetadataEnabledProvider)
              ? TmdbClient(
                  dio: dio,
                  readToken: () => secrets.read(TmdbToken.secretKey),
                  runner: inlineRunner,
                )
              : null,
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> loaded(ProviderContainer c) async {
    c.read(settingsProvider);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  group('the setting', () {
    test(
      'is off until the stored choice is read, and off by default',
      () async {
        final c = make(secrets: _FlakySecrets(), enabled: false);
        expect(c.read(enhancedMetadataEnabledProvider), isFalse);
        await loaded(c);
        expect(c.read(enhancedMetadataEnabledProvider), isFalse);
      },
    );

    test('is on only after the stored "on" has been read', () async {
      final c = make(secrets: _FlakySecrets());
      expect(
        c.read(enhancedMetadataEnabledProvider),
        isFalse,
        reason: 'defaults apply until the first read has finished',
      );
      await loaded(c);
      expect(c.read(enhancedMetadataEnabledProvider), isTrue);
    });

    test('switching it off removes the client at once', () async {
      final c = make(secrets: _FlakySecrets());
      await loaded(c);
      expect(c.read(tmdbClientProvider), isNotNull);
      await c.read(settingsProvider.notifier).setEnhancedMetadata(false);
      expect(c.read(tmdbClientProvider), isNull);
    });
  });

  group('the token status', () {
    test('reads none, saved and unreadable', () async {
      final t = tokenCanary();
      final none = make(secrets: _FlakySecrets());
      expect(await none.read(tmdbTokenProvider.future), TmdbTokenStatus.none);
      final saved = make(secrets: _FlakySecrets({TmdbToken.secretKey: t}));
      expect(await saved.read(tmdbTokenProvider.future), TmdbTokenStatus.saved);
      final broken = _FlakySecrets({TmdbToken.secretKey: t})..failReads = true;
      expect(
        await make(secrets: broken).read(tmdbTokenProvider.future),
        TmdbTokenStatus.none,
        reason: '"cannot tell" must read as "token needed"',
      );
    });

    test('a stored value that cannot be a token reads as none', () async {
      final c = make(secrets: _FlakySecrets({TmdbToken.secretKey: 'x y'}));
      expect(await c.read(tmdbTokenProvider.future), TmdbTokenStatus.none);
    });

    test(
      'save trims and stores under the reserved key; remove deletes',
      () async {
        final secrets = _FlakySecrets();
        final c = make(secrets: secrets);
        final n = c.read(tmdbTokenProvider.notifier);
        await c.read(tmdbTokenProvider.future);
        final t = tokenCanary();
        expect(await n.save('  $t\n'), isTrue);
        expect(await secrets.read('app/tmdb_token'), t);
        expect(c.read(tmdbTokenProvider).value, TmdbTokenStatus.saved);
        expect(await n.save('bad value'), isFalse);
        expect(await secrets.read('app/tmdb_token'), t, reason: 'unchanged');
        await n.remove();
        expect(await secrets.read('app/tmdb_token'), isNull);
        expect(c.read(tmdbTokenProvider).value, TmdbTokenStatus.none);
      },
    );

    test(
      'a failed delete still reads as saved (the next read tells)',
      () async {
        final secrets = _FlakySecrets({TmdbToken.secretKey: tokenCanary()});
        final c = make(secrets: secrets);
        await c.read(tmdbTokenProvider.future);
        secrets.failDeletes = true;
        await c.read(tmdbTokenProvider.notifier).remove();
        secrets.failDeletes = false;
        expect(await c.read(tmdbTokenProvider.future), TmdbTokenStatus.saved);
      },
    );

    test('a rejected token stays rejected until a new one is saved', () async {
      final c = make(
        secrets: _FlakySecrets({TmdbToken.secretKey: tokenCanary()}),
      );
      await loaded(c);
      final n = c.read(tmdbTokenProvider.notifier);
      await c.read(tmdbTokenProvider.future);
      n.markRejected(n.generation);
      expect(c.read(tmdbTokenProvider).value, TmdbTokenStatus.rejected);
      await n.save(tokenCanary('n'));
      expect(c.read(tmdbTokenProvider).value, TmdbTokenStatus.saved);
    });

    test('a slow test cannot undo a newer save', () async {
      final secrets = _FlakySecrets({TmdbToken.secretKey: tokenCanary()});
      final c = make(secrets: secrets, answer: (_) => tmdbJson({}, 401));
      await loaded(c);
      final n = c.read(tmdbTokenProvider.notifier);
      await c.read(tmdbTokenProvider.future);
      final test = n.test();
      await n.save(tokenCanary('n'));
      expect(await test, TmdbTokenCheck.rejected);
      expect(
        c.read(tmdbTokenProvider).value,
        TmdbTokenStatus.saved,
        reason: 'the 401 was for the token that was replaced meanwhile',
      );
    });
  });

  group('Reset secure storage', () {
    test('removes the token; the setting then reads "token needed"', () async {
      final secrets = _FlakySecrets({TmdbToken.secretKey: tokenCanary()});
      final c = make(secrets: secrets);
      await loaded(c);
      expect(await c.read(tmdbTokenProvider.future), TmdbTokenStatus.saved);

      await SecureStorageReset(
        secrets: secrets,
        markers: DriftPinnedMarkers(db),
        db: db,
      ).reset();
      // What `confirmAndResetSecureStorage` does after a reset.
      c.invalidate(tmdbTokenProvider);

      expect(await secrets.read(TmdbToken.secretKey), isNull);
      expect(await c.read(tmdbTokenProvider.future), TmdbTokenStatus.none);
      // The switch itself is the user's choice and stays; with no token no
      // authenticated request is made.
      expect(c.read(enhancedMetadataEnabledProvider), isTrue);
      final extras = await c.read(
        tmdbSeriesExtrasProvider((tmdbId: 1399, tvdbId: null)).future,
      );
      expect(extras.status, TmdbExtrasStatus.needsToken);
      expect(requests, isEmpty);
    });
  });

  group('series extras', () {
    test('off: nothing is read and nothing is sent', () async {
      final secrets = _FlakySecrets({TmdbToken.secretKey: tokenCanary()});
      final c = make(secrets: secrets, enabled: false);
      await loaded(c);
      final e = await c.read(
        tmdbSeriesExtrasProvider((tmdbId: 1399, tvdbId: 5)).future,
      );
      expect(e.status, TmdbExtrasStatus.off);
      expect(requests, isEmpty);
    });

    test(
      'ids that cannot exist give an empty, ready answer with no request',
      () async {
        final c = make(
          secrets: _FlakySecrets({TmdbToken.secretKey: tokenCanary()}),
        );
        await loaded(c);
        final e = await c.read(
          tmdbSeriesExtrasProvider((tmdbId: 0, tvdbId: -3)).future,
        );
        expect(e.status, TmdbExtrasStatus.ready);
        expect(e.hasContent, isFalse);
        expect(requests, isEmpty);
      },
    );

    test('a find that knows no series is ready and empty', () async {
      final c = make(
        secrets: _FlakySecrets({TmdbToken.secretKey: tokenCanary()}),
        answer: (_) => tmdbJson({'tv_results': <Object>[]}),
      );
      await loaded(c);
      final e = await c.read(
        tmdbSeriesExtrasProvider((tmdbId: null, tvdbId: 77)).future,
      );
      expect(e.status, TmdbExtrasStatus.ready);
      expect(e.hasContent, isFalse);
      expect(requests.map((r) => r.uri.path), ['/3/find/77']);
    });

    test(
      'a refusal for the replaced token does not reject the new one',
      () async {
        final old = tokenCanary();
        final gated = _GatedAdapter(old);
        final c = make(
          secrets: _FlakySecrets({TmdbToken.secretKey: old}),
          adapter: gated,
        );
        await loaded(c);
        final n = c.read(tmdbTokenProvider.notifier);
        await c.read(tmdbTokenProvider.future);
        final sub = c.listen(
          tmdbSeriesExtrasProvider((tmdbId: 5, tvdbId: null)),
          (_, _) {},
        );
        addTearDown(sub.close);
        for (var i = 0; i < 10 && gated.held == 0; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(
          gated.held,
          greaterThan(0),
          reason: 'the old lookup is in flight',
        );

        await n.save(tokenCanary('n'));
        gated.release();
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(
          c.read(tmdbTokenProvider).value,
          TmdbTokenStatus.saved,
          reason: 'the 401 was for the token that was replaced meanwhile',
        );
      },
    );

    test('one of the two lists failing still shows the other', () async {
      final c = make(
        secrets: _FlakySecrets({TmdbToken.secretKey: tokenCanary()}),
        answer: (o) => o.uri.path.endsWith('/videos')
            ? tmdbJson({}, 500)
            : tmdbJson({
                'cast': [
                  {'name': 'Only Cast'},
                ],
              }),
      );
      await loaded(c);
      final e = await c.read(
        tmdbSeriesExtrasProvider((tmdbId: 5, tvdbId: null)).future,
      );
      expect(e.status, TmdbExtrasStatus.ready);
      expect(e.cast.single.name, 'Only Cast');
      expect(e.trailerKey, isNull);
    });
  });
}
