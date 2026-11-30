// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/src/json_read.dart';
import 'package:core/core.dart';

/// Artwork kinds the app uses (shared by Sonarr and Radarr).
enum ArrImageType { poster, banner, fanart, cover, headshot, unknown }

ArrImageType _imageType(String? v) => switch (v) {
  'poster' => ArrImageType.poster,
  'banner' => ArrImageType.banner,
  'fanart' => ArrImageType.fanart,
  'cover' => ArrImageType.cover,
  'headshot' => ArrImageType.headshot,
  _ => ArrImageType.unknown,
};

/// One artwork reference.
///
/// [url] is the server-relative route the app loads through the user's own
/// server. [remoteUrl] is the third-party address the server itself got the
/// image from; it is **untrusted text** and is never requested by itself:
/// only the opt-in public image path may use it, and only after
/// `MetadataHosts.imageUri` accepted it (see `publicArtworkUriFor`).
class ArrImage {
  const ArrImage({required this.type, this.url, this.remoteUrl});

  factory ArrImage.fromJson(Map<String, Object?> json) => ArrImage(
    type: _imageType(JsonRead.string(json, 'coverType')),
    url: JsonRead.string(json, 'url'),
    remoteUrl: JsonRead.string(json, 'remoteUrl'),
  );

  final ArrImageType type;
  final String? url;

  /// The server's third-party source of the image, as sent. Untrusted.
  final String? remoteUrl;

  /// The cache format. [remoteUrl] is left out on purpose: a third-party
  /// address is never written to disk (the cache only serves server routes).
  Map<String, Object?> toJson() => {'coverType': type.name, 'url': url};

  /// Equality is the cached identity (type and route): [remoteUrl] is not
  /// cached, so a model read back from the cache equals the one it came from.
  @override
  bool operator ==(Object other) =>
      other is ArrImage && other.type == type && other.url == url;

  @override
  int get hashCode => Object.hash(type, url);
}

/// A quality profile (`/qualityprofile`): choose one when adding media.
class ArrQualityProfile {
  const ArrQualityProfile({required this.id, required this.name});

  factory ArrQualityProfile.fromJson(Map<String, Object?> json) =>
      ArrQualityProfile(
        id: JsonRead.requiredInt(json, 'id'),
        name: JsonRead.requiredString(json, 'name'),
      );

  final int id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is ArrQualityProfile && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// A root folder (`/rootfolder`): where media is stored.
class ArrRootFolder {
  const ArrRootFolder({required this.id, required this.path, this.freeSpace});

  factory ArrRootFolder.fromJson(Map<String, Object?> json) => ArrRootFolder(
    id: JsonRead.requiredInt(json, 'id'),
    path: JsonRead.requiredString(json, 'path'),
    freeSpace: JsonRead.intOrNull(json, 'freeSpace'),
  );

  final int id;

  /// Server-side path (plain text).
  final String path;

  /// Free bytes, when the server reports it.
  final int? freeSpace;

  @override
  bool operator ==(Object other) =>
      other is ArrRootFolder &&
      other.id == id &&
      other.path == path &&
      other.freeSpace == freeSpace;

  @override
  int get hashCode => Object.hash(id, path, freeSpace);
}

/// A tag (`/tag`).
class ArrTag {
  const ArrTag({required this.id, required this.label});

  factory ArrTag.fromJson(Map<String, Object?> json) => ArrTag(
    id: JsonRead.requiredInt(json, 'id'),
    label: JsonRead.requiredString(json, 'label'),
  );

  final int id;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is ArrTag && other.id == id && other.label == label;

  @override
  int get hashCode => Object.hash(id, label);
}

/// Parses an array body of [parse]d rows, skipping malformed rows (see
/// [parseRowsTolerant]). Throws [FormatException] for a non-array body.
ParsedRows<T> parseArrList<T>(
  Object? decoded,
  T Function(Map<String, Object?> json) parse,
) {
  if (decoded is! List) throw const FormatException('expected a JSON array');
  return parseRowsTolerant(
    decoded,
    (e) => parse(
      JsonRead.map(e) ?? (throw const FormatException('expected an object')),
    ),
  );
}
