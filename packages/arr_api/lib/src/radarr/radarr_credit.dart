// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/src/arr_common.dart';
import 'package:arr_api/src/json_read.dart';

/// The most cast entries kept per movie.
const radarrMaxCast = 24;

/// One member of a movie's cast, from the user's own Radarr
/// (`GET api/v3/credit?movieId={id}`).
///
/// [images] holds the server routes of the headshot (and the third-party
/// `remoteUrl` the server got it from, untrusted: see [ArrImage]). The
/// name and character are plain text.
class RadarrCredit {
  const RadarrCredit({
    required this.name,
    this.character,
    this.order = 0,
    this.images = const [],
  });

  /// `null` for a crew entry or a row without a name.
  static RadarrCredit? tryParse(Map<String, Object?> json) {
    if (JsonRead.string(json, 'type') != 'cast') return null;
    final name = JsonRead.string(json, 'personName')?.trim();
    if (name == null || name.isEmpty) return null;
    final character = JsonRead.string(json, 'character')?.trim();
    return RadarrCredit(
      name: name,
      character: character == null || character.isEmpty ? null : character,
      order: JsonRead.intOrNull(json, 'order') ?? 0,
      images: [
        for (final i in JsonRead.list(json, 'images'))
          if (JsonRead.map(i) case final m?) ArrImage.fromJson(m),
      ],
    );
  }

  final String name;
  final String? character;
  final int order;
  final List<ArrImage> images;

  /// Omits the name: a person's name is not for logs.
  @override
  String toString() => 'RadarrCredit()';
}

/// Parses the body of `GET api/v3/credit`: cast only, in billing order, up to
/// [radarrMaxCast]. Damaged rows are skipped; a body that is not an array is
/// a [FormatException].
List<RadarrCredit> parseRadarrCast(Object? decoded) {
  if (decoded is! List) throw const FormatException('expected a JSON array');
  final cast = <RadarrCredit>[];
  for (final row in decoded) {
    final map = JsonRead.map(row);
    if (map == null) continue;
    final credit = RadarrCredit.tryParse(map);
    if (credit != null) cast.add(credit);
  }
  // Stable by the server's order (Dart's sort is not stable, so tie on index).
  final indexed = [for (var i = 0; i < cast.length; i++) (i, cast[i])]
    ..sort((a, b) {
      final byOrder = a.$2.order.compareTo(b.$2.order);
      return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
    });
  return [for (final e in indexed.take(radarrMaxCast)) e.$2];
}
