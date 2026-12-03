// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/settings/settings_paths.dart';
import 'package:consolarr/features/sonarr/presentation/detail/detail_info.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/cast_row.dart';
import 'package:consolarr/src/metadata/tmdb_client.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/metadata/trailer.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The ids a series is looked up by on TMDB: the ones the user's server gave.
TmdbSeriesIds tmdbIdsOf(SonarrSeriesDetail detail) =>
    (tmdbId: detail.tmdbId, tvdbId: detail.tvdbId);

/// Series cast and trailer from TMDB (Enhanced metadata).
///
/// Shows nothing while the setting is off (the default, and nothing was
/// requested), while loading, and when TMDB cannot be reached. With the
/// setting on but no usable token it shows one small hint that leads to the
/// setting; the server's own data is untouched either way.
class SeriesMetadataSection extends ConsumerWidget {
  const SeriesMetadataSection({
    required this.detail,
    required this.onOpenLink,
    super.key,
  });

  final SonarrSeriesDetail detail;
  final void Function(Uri uri) onOpenLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(tmdbSeriesExtrasProvider(tmdbIdsOf(detail)));
    // Riverpod keeps the previous value through a reload: check the state
    // first.
    if (async.isLoading || async.hasError) return const SizedBox.shrink();
    final extras = async.value;
    if (extras == null) return const SizedBox.shrink();
    return switch (extras.status) {
      TmdbExtrasStatus.off ||
      TmdbExtrasStatus.unavailable => const SizedBox.shrink(),
      TmdbExtrasStatus.needsToken || TmdbExtrasStatus.rejected => _Hint(
        rejected: extras.status == TmdbExtrasStatus.rejected,
      ),
      TmdbExtrasStatus.ready => _Loaded(extras: extras, onOpenLink: onOpenLink),
    };
  }
}

class _Loaded extends ConsumerWidget {
  const _Loaded({required this.extras, required this.onOpenLink});

  final TmdbSeriesExtras extras;
  final void Function(Uri uri) onOpenLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final source = ref.watch(publicArtworkSourceProvider);
    final entries = [
      for (final c in extras.cast)
        CastEntry(name: c.name, role: c.character, photo: _photo(source, c)),
    ];
    final trailer = trailerUri(extras.trailerKey);
    if (entries.isEmpty && trailer == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entries.isNotEmpty) ...[
          DetailHeading(l10n.castHeading),
          CastRow(entries: entries),
          const SizedBox(height: ConsolarrSpacing.section),
        ],
        if (trailer != null) ...[
          Semantics(
            button: true,
            label: l10n.trailerWatchSemantics,
            excludeSemantics: true,
            child: OutlinedButton.icon(
              onPressed: () => onOpenLink(trailer),
              icon: const Icon(Icons.play_circle_outline, size: 18),
              label: Text(l10n.trailerWatch),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(
                  ConsolarrSpacing.minTapTarget,
                  ConsolarrSpacing.minTapTarget,
                ),
              ),
            ),
          ),
          const SizedBox(height: ConsolarrSpacing.section),
        ],
      ],
    );
  }

  static ImageProvider? _photo(PublicArtworkSource? source, TmdbCastMember c) {
    final uri = c.photo;
    if (uri == null || source == null) return null;
    final art = source.forUri(uri);
    return art == null ? null : PublicNetworkImage(dio: art.dio, uri: art.uri);
  }
}

/// One small hint: what is missing, and a button to the setting.
class _Hint extends StatelessWidget {
  const _Hint({required this.rejected});

  final bool rejected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: ConsolarrSpacing.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ExcludeSemantics(child: Icon(Icons.info_outline, size: 18)),
              const SizedBox(width: ConsolarrSpacing.sm),
              Expanded(
                child: Text(
                  rejected
                      ? l10n.metadataHintRejected
                      : l10n.metadataHintNeedsToken,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () =>
                  GoRouter.maybeOf(context)?.push(SettingsPaths.metadata),
              child: Text(l10n.metadataHintAction),
            ),
          ),
        ],
      ),
    );
  }
}
