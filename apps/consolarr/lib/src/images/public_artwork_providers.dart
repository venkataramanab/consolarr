// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether Enhanced metadata is on (SET-16): the user's own stored choice.
/// **Off by default**, and off until the stored settings have been read (after
/// the first frame), so nothing public can be requested before the app knows
/// the choice. Also off when the settings could not be read (fail closed).
final enhancedMetadataEnabledProvider = Provider<bool>(
  (ref) => ref.watch(
    settingsProvider.select(
      (s) => s.loaded && !s.loadFailed && s.enhancedMetadata,
    ),
  ),
);

/// The client for one public host, created on first use (never while the
/// setting is off) and closed with the app.
///
/// It comes from `SecureHttpClientFactory.createPublic`, so it has no pin, no
/// server header and refuses every other host. Its only interceptor is the
/// request log, which writes closed route words (`routeShape`).
final publicClientProvider = Provider.family<Dio, PublicHost>((ref, host) {
  final dio = ref.watch(secureHttpClientFactoryProvider).createPublic(host);
  dio.interceptors.add(
    LoggingInterceptor(ref.read(loggerProvider), publicHost: host),
  );
  ref.onDispose(() => dio.close(force: true));
  return dio;
});

/// The source of public artwork, or `null` while the setting is off. Code
/// that wants a public image asks this and gets nothing by default.
final publicArtworkSourceProvider = Provider<PublicArtworkSource?>((ref) {
  if (!ref.watch(enhancedMetadataEnabledProvider)) return null;
  return PublicArtworkSource((host) => ref.read(publicClientProvider(host)));
});
