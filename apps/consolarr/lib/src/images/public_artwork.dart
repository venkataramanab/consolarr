// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arr_api/arr_api.dart'
    show ArrImage, ArrImageType, isMediaCoverProxyUri, publicArtworkUriFor;
import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:consolarr/src/images/secure_image_provider.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:security/security.dart';

/// The content types a public image may carry, each with the format its
/// bytes must have (JPEG, PNG, WebP, GIF). A response with any other type, or
/// none, is refused before the decoder; SVG and HTML are never images here.
const publicImageFormats = <String, ImageFormat>{
  'image/jpeg': ImageFormat.jpeg,
  'image/png': ImageFormat.png,
  'image/webp': ImageFormat.webp,
  'image/gif': ImageFormat.gif,
};

/// Whether [contentType] (parameters and case ignored) is an allowed image
/// type **and** [bytes] have the format that type names, so `image/png`
/// carrying JPEG bytes is refused, not decoded.
bool publicImageMatches(String? contentType, Uint8List bytes) {
  final type = contentType?.split(';').first.trim().toLowerCase();
  final expected = publicImageFormats[type];
  return expected != null && sniffImageFormat(bytes) == expected;
}

/// One image to fetch from a public image host: the client bound to that host
/// and the validated address. Built only by [PublicArtworkSource], which
/// exists only while Enhanced metadata is on.
class PublicArtwork {
  const PublicArtwork({required this.dio, required this.uri});

  /// A client from `SecureHttpClientFactory.createPublic`: it carries no
  /// server header and refuses every other host.
  final Dio dio;

  /// An https image file on an image host (see `MetadataHosts.imageUri`).
  final Uri uri;
}

/// Turns an image list into a [PublicArtwork], creating the public client
/// for its host only now.
///
/// There is no instance while the setting is off (see
/// `publicArtworkSourceProvider`), so nothing here can run, and no public
/// client exists, by default.
class PublicArtworkSource {
  const PublicArtworkSource(this._clientFor);

  final Dio Function(PublicHost host) _clientFor;

  /// The public image for [images] of [type], or `null` unless the server
  /// offers it only through its cookie-only proxy route and the address is on
  /// the image host list.
  PublicArtwork? forImages(List<ArrImage> images, ArrImageType type) {
    final uri = publicArtworkUriFor(images, type);
    if (uri == null) return null;
    final host = PublicHost.byHostName(uri.host);
    if (host == null || !host.servesImages) return null;
    return PublicArtwork(dio: _clientFor(host), uri: uri);
  }

  /// The public image at [address] (a headshot built from a TMDB cast list),
  /// or `null` unless it is an https image file on an image host.
  PublicArtwork? forUri(Uri address) {
    final uri = MetadataHosts.imageUri(address.toString());
    if (uri == null) return null;
    final host = PublicHost.byHostName(uri.host);
    if (host == null || !host.servesImages) return null;
    return PublicArtwork(dio: _clientFor(host), uri: uri);
  }
}

/// The image provider for one piece of artwork.
///
/// A [PublicNetworkImage] only when [publicArtwork] is given **and** the
/// server itself can serve no part of it (the address and every fallback are
/// the UI-only `MediaCoverProxy` route). Anything the server can serve stays a
/// [SecureNetworkImage], so the user's own server is always preferred and
/// there is no public request for an image it holds.
ImageProvider artworkImage({
  required Dio dio,
  required Uri uri,
  List<Uri> fallbackUris = const [],
  PublicArtwork? publicArtwork,
}) {
  final proxyOnly = [uri, ...fallbackUris].every(isMediaCoverProxyUri);
  if (publicArtwork != null && proxyOnly) {
    return PublicNetworkImage(dio: publicArtwork.dio, uri: publicArtwork.uri);
  }
  return SecureNetworkImage(dio: dio, uri: uri, fallbackUris: fallbackUris);
}

/// An image loaded from a public image host through a public client.
///
/// Everything it receives is untrusted: the address must be an image file on
/// an image host ([MetadataHosts.imageUri]), the response must have an image
/// content type **and** the magic bytes of that very type, and the size cap applies. Wrap it
/// in `ResizeImage` (or pass the `cacheWidth` of `PosterCard`) like any other
/// artwork, so it is decoded at display size.
class PublicNetworkImage extends ImageProvider<PublicNetworkImage> {
  const PublicNetworkImage({
    required this.dio,
    required this.uri,
    this.maxBytes = SecureNetworkImage.defaultMaxBytes,
  });

  final Dio dio;
  final Uri uri;
  final int maxBytes;

  @override
  Future<PublicNetworkImage> obtainKey(ImageConfiguration configuration) =>
      Future<PublicNetworkImage>.value(this);

  @override
  ImageStreamCompleter loadImage(
    PublicNetworkImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(key, decode),
    scale: 1,
    debugLabel: 'PublicNetworkImage',
  );

  static Future<ui.Codec> _load(
    PublicNetworkImage key,
    ImageDecoderCallback decode,
  ) async {
    // The client refuses other hosts as well; this stops the request before
    // it is even built.
    if (MetadataHosts.imageUri(key.uri.toString()) == null) {
      throw const FormatException('not a public image address');
    }
    final response = await key.dio.getUri<List<int>>(
      key.uri,
      options: Options(
        responseType: ResponseType.bytes,
        extra: {maxResponseBytesKey: key.maxBytes},
      ),
    );
    final data = response.data;
    final bytes = data == null ? Uint8List(0) : Uint8List.fromList(data);
    final contentType = response.headers
        .value(Headers.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (!publicImageMatches(contentType, bytes)) {
      LoggingInterceptor.of(key.dio)?.artworkRejected(
        response.requestOptions.uri,
        status: response.statusCode,
        contentType: contentType,
        isEmpty: bytes.isEmpty,
      );
      throw const FormatException('not a supported image');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is PublicNetworkImage &&
      identical(other.dio, dio) &&
      other.uri == uri;

  @override
  int get hashCode => Object.hash(identityHashCode(dio), uri);

  /// Omits the URI (it names a file of a title).
  @override
  String toString() => 'PublicNetworkImage()';
}
