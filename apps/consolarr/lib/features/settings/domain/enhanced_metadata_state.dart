// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:l10n/l10n.dart';

/// The hub row's value for Enhanced metadata: closed, from the switch and the
/// token's status only.
String enhancedMetadataValue(
  AppLocalizations l10n, {
  required bool enabled,
  required TmdbTokenStatus? token,
}) {
  if (!enabled) return l10n.enhancedMetadataValueOff;
  return switch (token) {
    TmdbTokenStatus.saved => l10n.enhancedMetadataValueOn,
    TmdbTokenStatus.rejected => l10n.enhancedMetadataValueRejected,
    TmdbTokenStatus.none || null => l10n.enhancedMetadataValueNeedsToken,
  };
}
