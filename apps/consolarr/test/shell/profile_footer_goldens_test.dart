// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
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

// An Arabic name built from code points, so no bidirectional text sits in
// the source.
final _arabicName = String.fromCharCodes([0x645, 0x646, 0x632, 0x644, 0x64a]);

const _work = ConnectionProfile(id: 'p-work', name: 'Work', sortOrder: 1);
final _home = ConnectionProfile(id: 'p-home', name: _arabicName, sortOrder: 2);

/// The drawer (and, with [sheet], the profile sheet on top of it) with the
/// profiles of a test.
Future<void> _golden(
  WidgetTester tester,
  HarnessVariant v,
  String file, {
  List<ConnectionProfile>? profiles,
  String? active,
  bool sheet = false,
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(
    shellApp(
      v,
      servers: allServers,
      location: '/sonarr',
      profiles: profiles,
      activeProfile: active,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
  if (sheet) {
    await tester.tap(
      find.descendant(
        of: find.byType(NavDrawerProfileFooter),
        matching: find.byIcon(Icons.unfold_more),
      ),
    );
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
  const builtIn = ConnectionProfile(
    id: defaultProfileId,
    name: '',
    sortOrder: 0,
  );
  final several = [builtIn, _work, _home];

  testWidgets('golden: footer with several profiles (en, dark, 360x800)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.dark),
      'footer_several_en_dark_360x800.png',
      profiles: several,
      active: _work.id,
    );
  });

  testWidgets('golden: profile sheet (en, dark, 360x800)', (tester) async {
    await _golden(
      tester,
      _v(phone, 'en', Brightness.dark),
      'profile_sheet_en_dark_360x800.png',
      profiles: several,
      active: _work.id,
      sheet: true,
    );
  });

  testWidgets('golden: profile sheet (ar, light, 320x568)', (tester) async {
    await _golden(
      tester,
      _v(small, 'ar', Brightness.light),
      'profile_sheet_ar_light_320x568.png',
      profiles: several,
      active: _home.id,
      sheet: true,
    );
  });

  testWidgets('golden: profile sheet (ar, light, 320x568, scale 2.0)', (
    tester,
  ) async {
    await _golden(
      tester,
      _v(small, 'ar', Brightness.light, 2),
      'profile_sheet_ar_light_320x568_x2.png',
      profiles: several,
      active: _home.id,
      sheet: true,
    );
  });
}
