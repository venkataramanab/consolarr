// SPDX-License-Identifier: GPL-3.0-or-later

/// The closed set of public metadata and image hosts the app may contact
/// **by itself**, and only when the opt-in "Enhanced metadata" setting is on
/// (off by default). Separate from the tap-only `ExternalHosts`, which the app
/// never contacts without a tap.
///
/// A public client (`SecureHttpClientFactory.createPublic`) is bound to
/// exactly one of these and refuses every other host before it connects.
enum PublicHost {
  /// The metadata API. The only host that may receive the user's own
  /// read-access token (an `Authorization: Bearer` header, never a URL).
  tmdbApi('tmdb_api', 'api.themoviedb.org'),

  /// Poster, backdrop and headshot files of the same service.
  tmdbImages('tmdb_images', 'image.tmdb.org'),

  /// Series artwork files.
  tvdbArtwork('tvdb_artwork', 'artworks.thetvdb.com');

  const PublicHost(this.code, this.host);

  /// Stable snake_case identifier, safe to log (no dot, slash or colon).
  final String code;

  /// The DNS name, lower case.
  final String host;

  /// The host that is exactly [name], or `null`.
  static PublicHost? byHostName(String name) {
    final lower = name.toLowerCase();
    for (final h in values) {
      if (h.host == lower) return h;
    }
    return null;
  }

  /// Whether this host serves image files (as opposed to the API).
  bool get servesImages => this != tmdbApi;
}

/// What the app may contact on its own, and what a remote URL from a server
/// must look like before the app will fetch it.
///
/// A server's `remoteUrl` is untrusted input: [imageUri] returns a URI only
/// for an `https` image file on one of the image hosts, with no credentials,
/// port, query or fragment, and a path of the known shape. Everything else is
/// `null`.
abstract final class MetadataHosts {
  static const tmdbApi = 'api.themoviedb.org';
  static const tmdbImages = 'image.tmdb.org';
  static const tvdbArtwork = 'artworks.thetvdb.com';

  /// All of them; the About statement and the README must name each one.
  static const all = <String>[tmdbApi, tmdbImages, tvdbArtwork];

  /// Image sizes of the image host: `w` and a width, `h` and a height, or
  /// `original` (the documented `/configuration` lists).
  static final _tmdbSize = RegExp(r'^(w\d{2,4}|h\d{3,4}|original)$');

  /// A file name: letters, digits, `_` and `-`, then an image extension.
  static final _fileName = RegExp(
    r'^[A-Za-z0-9_-]{1,128}\.(jpg|jpeg|png|webp)$',
  );

  /// One path segment of the TVDB artwork host. The exact layout there is not
  /// verified, so only the character set is checked.
  static final _tvdbSegment = RegExp(
    r'^[A-Za-z0-9_-]{1,128}(\.[A-Za-z0-9]{1,5})?$',
  );

  /// The host of [raw] as a [PublicHost] that serves images, and the https
  /// URI to fetch, or `null` when [raw] is not exactly that.
  static Uri? imageUri(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > 512) return null;
    final Uri uri;
    try {
      uri = Uri.parse(raw);
    } on FormatException {
      return null;
    }
    if (uri.scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) return null;
    if (uri.hasPort && uri.port != 443) return null;
    final host = PublicHost.byHostName(uri.host);
    if (host == null || !host.servesImages) return null;
    // Raw text that differs from its own normal form hides something
    // (a backslash, an encoded slash or dot, a second host after `@`).
    if (uri.path.contains('%') || uri.path.contains(r'\')) return null;
    final segments = uri.pathSegments;
    if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) return null;
    if (!_pathMatches(host, segments)) return null;
    return Uri(scheme: 'https', host: host.host, pathSegments: segments);
  }

  static bool _pathMatches(PublicHost host, List<String> segments) =>
      switch (host) {
        PublicHost.tmdbImages =>
          segments.length == 4 &&
              segments[0] == 't' &&
              segments[1] == 'p' &&
              _tmdbSize.hasMatch(segments[2]) &&
              _fileName.hasMatch(segments[3]),
        PublicHost.tvdbArtwork =>
          segments.length >= 2 &&
              segments.length <= 6 &&
              segments.every(_tvdbSegment.hasMatch) &&
              _fileName.hasMatch(segments.last),
        PublicHost.tmdbApi => false,
      };

  /// [uri] (an address [imageUri] accepted) with the `original` size of the
  /// image host swapped for [size], so a raster image is not downloaded at
  /// full resolution. The file path is unchanged.
  ///
  /// The image host serves `https://image.tmdb.org/t/p/{size}/{file}`; the
  /// sizes are listed by its `/configuration` call (see "Images Basics" on
  /// developer.themoviedb.org). Only `original` is swapped: an address that is
  /// already sized, any other host, and a [size] that is not one of the
  /// documented forms are returned as they are. [imageUri] never accepts an
  /// `.svg` file name (the docs say SVG is only served at `original`), so a
  /// vector logo is refused before it could be rewritten.
  static Uri sizedImageUri(Uri uri, String size) {
    if (uri.host.toLowerCase() != tmdbImages) return uri;
    if (size == 'original' || !_tmdbSize.hasMatch(size)) return uri;
    final segments = uri.pathSegments;
    if (segments.length != 4 || segments[2] != 'original') return uri;
    return uri.replace(pathSegments: [...segments]..[2] = size);
  }

  /// The sized headshot address for a TMDB `profile_path` (a `/file.jpg`
  /// string from the API's cast lists), or `null` when [profilePath] is not
  /// exactly one raster file name. The size is `w185`, a documented profile
  /// size of the image host (`/configuration`, "Images Basics").
  ///
  /// Built here, never taken as an address: an API answer cannot steer the
  /// host, the path layout or the size.
  static Uri? profileImageUri(String? profilePath) {
    if (profilePath == null ||
        profilePath.length < 2 ||
        profilePath.length > 200 ||
        !profilePath.startsWith('/')) {
      return null;
    }
    final file = profilePath.substring(1);
    if (!_fileName.hasMatch(file)) return null;
    return imageUri('https://$tmdbImages/t/p/w185/$file');
  }

  /// Whether [uri] may be requested by a client bound to [host]: https, that
  /// host, the default port and no credentials.
  static bool allowsRequest(PublicHost host, Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.toLowerCase() == host.host &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443);
}

/// The user's own TMDB read-access token (Enhanced metadata). It is a secret:
/// it lives only in the secret store and in one `Authorization: Bearer`
/// header to `api.themoviedb.org`.
abstract final class TmdbToken {
  /// The key it is stored under. The `app/` prefix is reserved for the app
  /// itself; a server id is 32 hex characters, so the two never collide.
  static const secretKey = 'app/tmdb_token';

  /// Token characters: what a JWT and an opaque key are made of.
  static final _shape = RegExp(r'^[A-Za-z0-9._~+/=-]{20,4096}$');

  /// [raw] trimmed, or `null` when it is not plausibly a token. Refuses
  /// whitespace and control characters inside it (header injection), quotes
  /// and non-ASCII text.
  static String? normalize(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    return _shape.hasMatch(t) ? t : null;
  }
}

/// A TMDB id taken from the user's server or from TMDB.
abstract final class TmdbId {
  /// Whether [id] can be a TMDB or TVDB id: a positive number.
  static bool valid(int? id) => id != null && id > 0;
}
