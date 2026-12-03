// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/cast_row.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The cast of one movie from the user's own Radarr (`api/v3/credit`),
/// with headshots. Lazy: only while a movie detail screen watches it.
///
/// A photo the server can serve stays on the server. One that only its
/// cookie-only proxy route holds is loaded from the public image host, and
/// only while Enhanced metadata is on (see `artworkImage`); otherwise the
/// card shows a placeholder. Any failure gives no cast (the section is
/// hidden): the movie page never shows an error for it.
final movieCastProvider = FutureProvider.autoDispose
    .family<List<CastEntry>, int>((ref, movieId) async {
      final context = await ref.watch(radarrContextProvider.future);
      if (context == null) return const [];
      final result = await context.api.credits(movieId);
      if (!ref.mounted) return const [];
      final credits = result.valueOrNull;
      if (credits == null) return const [];
      final publicSource = ref.watch(publicArtworkSourceProvider);
      return [
        for (final c in credits)
          CastEntry(
            name: c.name,
            role: c.character,
            photo: _photo(context, publicSource, c),
          ),
      ];
    });

ImageProvider? _photo(
  RadarrContext context,
  PublicArtworkSource? publicSource,
  RadarrCredit credit,
) {
  final uri = context.api.creditPhotoUri(credit);
  if (uri == null) return null;
  return artworkImage(
    dio: context.dio,
    uri: uri,
    publicArtwork: publicSource?.forImages(
      credit.images,
      ArrImageType.headshot,
    ),
  );
}
