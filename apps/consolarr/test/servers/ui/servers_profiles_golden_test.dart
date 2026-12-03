// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/presentation/servers_list_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _profiles = [
  ConnectionProfile(id: defaultProfileId, name: '', sortOrder: 0),
  ConnectionProfile(id: 'home', name: 'Home', sortOrder: 1),
  ConnectionProfile(id: 'guest', name: 'Guest', sortOrder: 2),
];

Future<void> _pump(WidgetTester tester, UiHarness h, HarnessVariant v) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(h.app(v, const Scaffold(body: ServersListScreen())));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('golden: servers list with the profile header (en, dark, '
      '360x800)', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    final h = UiHarness(
      profiles: _profiles,
      activeProfileId: 'home',
      servers: [
        entry('a', name: 'Example Sonarr', isStartup: true),
        entry(
          'b',
          name: 'Example qBittorrent',
          kind: ServiceKind.qbittorrent,
          address: 'http://192.0.2.10:8080',
          allowCleartext: true,
          sortOrder: 1,
        ),
      ],
      health: const {'a': ServerHealth.healthy, 'b': ServerHealth.unreachable},
    );
    await _pump(tester, h, v);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        'goldens/servers_list_profile_header_en_dark_360x800.png',
      ),
    );
  });

  testWidgets('golden: a new, empty profile keeps the call to action under '
      'its name (en, dark, 360x800)', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    final h = UiHarness(profiles: _profiles, activeProfileId: 'guest');
    await _pump(tester, h, v);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        'goldens/servers_list_empty_profile_en_dark_360x800.png',
      ),
    );
  });
}
