// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

HarnessVariant _v(
  Size size,
  String locale,
  Brightness brightness, [
  double scale = 1,
]) => HarnessVariant(
  size: size,
  textScale: scale,
  locale: Locale(locale),
  brightness: brightness,
);

Future<void> _golden(
  WidgetTester tester,
  HarnessVariant v,
  String file, {
  String location = '/',
  bool servers = true,
  bool drawer = false,
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(
    shellApp(v, location: location, servers: servers ? allServers : const []),
  );
  await tester.pumpAndSettle();
  if (drawer) {
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$file'),
  );
}

void main() {
  const phone = Size(360, 800);
  const small = Size(320, 568);

  testWidgets('golden: drawer (en, dark, 360x800)', (tester) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.dark),
      'drawer_en_dark_360x800.png',
      location: '/sonarr',
      drawer: true,
    );
  });

  testWidgets('golden: drawer (ar, light, 320x568)', (tester) async {
    await _golden(
      tester,
      _v(small, 'ar', Brightness.light),
      'drawer_ar_light_320x568.png',
      location: '/radarr',
      drawer: true,
    );
  });

  testWidgets('golden: drawer (ar, light, 320x568, scale 2.0)', (tester) async {
    await _golden(
      tester,
      _v(small, 'ar', Brightness.light, 2),
      'drawer_ar_light_320x568_x2.png',
      location: '/radarr',
      drawer: true,
    );
  });

  testWidgets('golden: shell with the Torrents action bar (en, dark)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.dark),
      'shell_torrents_bar_en_dark_360x800.png',
      location: '/torrents',
    );
  });

  testWidgets('golden: shell with the Torrents action bar (ar, dark, 2.0)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(small, 'ar', Brightness.dark, 2),
      'shell_torrents_bar_ar_dark_320x568_x2.png',
      location: '/torrents',
    );
  });

  testWidgets('golden: shell without servers, drawer open (en, light)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.light),
      'shell_no_servers_drawer_en_light_360x800.png',
      servers: false,
      drawer: true,
    );
  });

  testWidgets('golden: Dashboard at full height, no bar (en, dark)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.dark),
      'dashboard_full_height_en_dark_360x800.png',
    );
  });
}
