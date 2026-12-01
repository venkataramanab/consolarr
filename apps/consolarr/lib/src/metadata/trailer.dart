// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';

/// The only shape of a video id the app builds a link from.
final _trailerId = RegExp(r'^[A-Za-z0-9_-]{6,32}$');

/// The trailer URL for a YouTube [id], or null when the id is not plausible.
/// The host comes from `ExternalHosts`, so a launcher check accepts it.
Uri? trailerUri(String? id) => id == null || !_trailerId.hasMatch(id)
    ? null
    : Uri.https(ExternalHosts.youtube, '/watch', {'v': id});
