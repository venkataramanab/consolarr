// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/tmdb_client.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the app knows about the user's TMDB token. The token itself is never
/// in a provider: it stays in the secret store and is read for each request.
enum TmdbTokenStatus {
  /// None saved (or the secret store cannot be read): "token needed".
  none,

  /// Saved and not refused so far.
  saved,

  /// TMDB answered 401 for the saved token during this app session. No more
  /// authenticated requests are made until a new token is saved.
  rejected,
}

/// The closed result of "Test token".
enum TmdbTokenCheck { ok, rejected, unavailable }

/// The saved token's status. Read when a screen first needs it (the settings
/// screen, or a detail screen with Enhanced metadata on), never at start-up.
class TmdbTokenNotifier extends AsyncNotifier<TmdbTokenStatus> {
  /// Bumped by every change of the saved token, so a slow test of an older
  /// value cannot overwrite what a newer save or removal decided.
  int _generation = 0;

  @override
  Future<TmdbTokenStatus> build() async {
    try {
      final stored = await ref
          .watch(secretStoreProvider)
          .read(TmdbToken.secretKey);
      return TmdbToken.normalize(stored) == null
          ? TmdbTokenStatus.none
          : TmdbTokenStatus.saved;
    } on Object {
      // "Cannot tell" is "token needed": nothing is requested.
      return TmdbTokenStatus.none;
    }
  }

  /// Stores [raw] (trimmed, if it looks like a token). Returns whether it was
  /// stored. A refused value is not stored and nothing is requested.
  Future<bool> save(String raw) async {
    final token = TmdbToken.normalize(raw);
    if (token == null) return false;
    final generation = ++_generation;
    try {
      await ref.read(secretStoreProvider).write(TmdbToken.secretKey, token);
    } on Object {
      return false;
    }
    if (!ref.mounted || generation != _generation) return false;
    state = const AsyncData(TmdbTokenStatus.saved);
    ref.invalidate(tmdbSeriesExtrasProvider);
    return true;
  }

  /// Deletes the saved token.
  Future<void> remove() async {
    final generation = ++_generation;
    try {
      await ref.read(secretStoreProvider).delete(TmdbToken.secretKey);
    } on Object {
      // Still reads as saved if the delete failed; the next read tells.
      ref.invalidateSelf();
      return;
    }
    if (!ref.mounted || generation != _generation) return;
    state = const AsyncData(TmdbTokenStatus.none);
    ref.invalidate(tmdbSeriesExtrasProvider);
  }

  /// The current change counter of the saved token. A caller takes it before
  /// it first uses the token and hands it back to [markRejected].
  int get generation => _generation;

  /// A request with the saved token was refused (401): stop using it. Does
  /// nothing when the token was saved or removed since [forGeneration] was
  /// taken: the refusal was for a value that is gone.
  void markRejected(int forGeneration) {
    if (!ref.mounted || forGeneration != _generation) return;
    if (state.value == TmdbTokenStatus.saved) {
      state = const AsyncData(TmdbTokenStatus.rejected);
    }
  }

  /// One authenticated request: is [typed] (or, when null, the saved token)
  /// accepted? Only while Enhanced metadata is on; otherwise nothing is sent
  /// and the result is [TmdbTokenCheck.unavailable].
  Future<TmdbTokenCheck> test({String? typed}) async {
    final client = ref.read(tmdbClientProvider);
    if (client == null) return TmdbTokenCheck.unavailable;
    final generation = _generation;
    final candidate = typed == null ? null : TmdbToken.normalize(typed);
    if (typed != null && candidate == null) return TmdbTokenCheck.rejected;
    final result = await client.validateToken(token: candidate);
    if (!ref.mounted) return TmdbTokenCheck.unavailable;
    if (result.isOk) {
      if (typed == null &&
          generation == _generation &&
          state.value == TmdbTokenStatus.rejected) {
        state = const AsyncData(TmdbTokenStatus.saved);
        ref.invalidate(tmdbSeriesExtrasProvider);
      }
      return TmdbTokenCheck.ok;
    }
    if (result.failure == TmdbFailure.rejected) {
      if (typed == null) markRejected(generation);
      return TmdbTokenCheck.rejected;
    }
    return TmdbTokenCheck.unavailable;
  }
}

final tmdbTokenProvider =
    AsyncNotifierProvider<TmdbTokenNotifier, TmdbTokenStatus>(
      TmdbTokenNotifier.new,
    );

/// The TMDB API client, or `null` while Enhanced metadata is off. Nothing
/// that talks to `api.themoviedb.org` can exist while the setting is off, and
/// its public client is created only when this is first read with it on.
final tmdbClientProvider = Provider<TmdbClient?>((ref) {
  if (!ref.watch(enhancedMetadataEnabledProvider)) return null;
  final secrets = ref.watch(secretStoreProvider);
  return TmdbClient(
    dio: ref.watch(publicClientProvider(PublicHost.tmdbApi)),
    readToken: () => secrets.read(TmdbToken.secretKey),
  );
});

/// Why a series shows no TMDB cast or trailer, or that it does.
enum TmdbExtrasStatus {
  /// The setting is off: nothing is shown and nothing was requested.
  off,

  /// On, but no token is saved: nothing was requested to the API host.
  needsToken,

  /// TMDB refused the token.
  rejected,

  /// Could not be loaded (offline, TMDB error); server data only.
  unavailable,

  /// Loaded (the lists may still be empty).
  ready,
}

/// Cast and trailer of one series from TMDB.
class TmdbSeriesExtras {
  const TmdbSeriesExtras(this.status, {this.cast = const [], this.trailerKey});

  final TmdbExtrasStatus status;
  final List<TmdbCastMember> cast;

  /// A YouTube video key (validated); build the address with `trailerUri`.
  final String? trailerKey;

  bool get hasContent => cast.isNotEmpty || trailerKey != null;
}

/// The series a lookup is for: ids from the user's server, either may be
/// absent. A record, so it is a value key.
typedef TmdbSeriesIds = ({int? tmdbId, int? tvdbId});

/// Series cast and trailer from TMDB. **Lazy**: runs only while a series
/// detail screen watches it, and does nothing (no request, no secret read)
/// while the setting is off.
///
/// A TMDB id from the server is used as it is; otherwise the TVDB id is
/// mapped with the documented find-by-external-id call. With no token, or
/// after a 401, it returns a status and makes no (further) request.
final tmdbSeriesExtrasProvider = FutureProvider.autoDispose
    .family<TmdbSeriesExtras, TmdbSeriesIds>((ref, ids) async {
      if (!ref.watch(enhancedMetadataEnabledProvider)) {
        return const TmdbSeriesExtras(TmdbExtrasStatus.off);
      }
      // Read, not watched: a refused token is marked while this still runs,
      // and that must not restart the lookup. Changes of the token itself
      // (saved, removed) invalidate the lookups explicitly.
      final tokens = ref.read(tmdbTokenProvider.notifier);
      final generation = tokens.generation;
      final token = await ref.read(tmdbTokenProvider.future);
      if (!ref.mounted) return const TmdbSeriesExtras(TmdbExtrasStatus.off);
      if (token == TmdbTokenStatus.none) {
        return const TmdbSeriesExtras(TmdbExtrasStatus.needsToken);
      }
      if (token == TmdbTokenStatus.rejected) {
        return const TmdbSeriesExtras(TmdbExtrasStatus.rejected);
      }
      final client = ref.read(tmdbClientProvider);
      if (client == null) {
        return const TmdbSeriesExtras(TmdbExtrasStatus.off);
      }

      // Taken before any await: a 401 must stop the token being used again
      // even when the screen was left while the request was in flight, but
      // only the token it was sent with (see the generation above).
      TmdbSeriesExtras refused() {
        tokens.markRejected(generation);
        return const TmdbSeriesExtras(TmdbExtrasStatus.rejected);
      }

      var id = TmdbId.valid(ids.tmdbId) ? ids.tmdbId : null;
      if (id == null && TmdbId.valid(ids.tvdbId)) {
        final found = await client.tvIdForTvdb(ids.tvdbId!);
        if (found.failure == TmdbFailure.rejected) return refused();
        if (!found.isOk) {
          return const TmdbSeriesExtras(TmdbExtrasStatus.unavailable);
        }
        id = found.value;
      }
      if (id == null) return const TmdbSeriesExtras(TmdbExtrasStatus.ready);

      final results = await Future.wait([
        client.tvCast(id),
        client.tvTrailerKey(id),
      ]);
      final cast = results[0] as TmdbResult<List<TmdbCastMember>>;
      final trailer = results[1] as TmdbResult<String?>;
      if (cast.failure == TmdbFailure.rejected ||
          trailer.failure == TmdbFailure.rejected) {
        return refused();
      }
      if (!cast.isOk && !trailer.isOk) {
        return const TmdbSeriesExtras(TmdbExtrasStatus.unavailable);
      }
      return TmdbSeriesExtras(
        TmdbExtrasStatus.ready,
        cast: cast.value ?? const [],
        trailerKey: trailer.value,
      );
    });
