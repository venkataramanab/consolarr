// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui';

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// Phone in landscape and a tablet in portrait: no new layout mode (the rail
/// and two panes come later), only no breakage. Each screen: no overflow,
/// accessible, the bar at most 560dp wide and centred, the drawer's width
/// rule.
const _sizes = [Size(915, 412), Size(800, 1280)];

final _variants = harnessMatrix(
  sizes: _sizes,
  textScales: const [1.0, 2.0],
  locales: const [Locale('en'), Locale('ar')],
  brightnesses: const [Brightness.dark],
);

void _expectBar(WidgetTester tester, HarnessVariant v) {
  final bar = find.byType(FloatingNavBar);
  expect(bar, findsOneWidget, reason: v.label);
  // The pill inside the bar's full-width slot.
  final pill = find.descendant(of: bar, matching: find.byType(GlassBar));
  expect(pill, findsOneWidget, reason: v.label);
  final rect = tester.getRect(pill);
  expect(
    rect.width,
    lessThanOrEqualTo(floatingNavBarMaxWidth),
    reason: v.label,
  );
  // Centred: the same room on both sides.
  expect(rect.left, closeTo(v.size.width - rect.right, 0.5), reason: v.label);
}

void main() {
  testWidgets('Dashboard: no overflow and accessible', (tester) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, location: '/', servers: allServers),
      variants: _variants,
      verify: (v) => expectAccessible(tester),
    );
  });

  testWidgets('a service with sections: bar at most 560dp and centred', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, location: '/sonarr', servers: allServers),
      variants: _variants,
      verify: (v) async {
        _expectBar(tester, v);
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('a service with two sections, second one: same rules', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(
        v,
        location: '/sonarr/two',
        servers: allServers,
        destinations: stubDestinations(
          sections: {'sonarr': twoSections('/sonarr')},
        ),
      ),
      variants: _variants,
      verify: (v) async {
        _expectBar(tester, v);
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('Torrents bar: at most 560dp and centred', (tester) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, location: '/torrents', servers: allServers),
      variants: _variants,
      verify: (v) async {
        _expectBar(tester, v);
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('Settings: no overflow and accessible', (tester) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, location: '/settings', servers: allServers),
      variants: _variants,
      verify: (v) => expectAccessible(tester),
    );
  });

  testWidgets('the drawer is the smaller of 320dp and the width minus 56dp, '
      'at the start edge', (tester) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, location: '/sonarr', servers: allServers),
      variants: _variants,
      verify: (v) async {
        await tester.tap(menuButton);
        await tester.pumpAndSettle();
        expectNoFrameworkExceptions(tester, context: v.label);
        final drawer = find.byType(GlassDrawer);
        expect(drawer, findsOneWidget, reason: v.label);
        final rect = tester.getRect(drawer);
        expect(
          rect.width,
          math.min(glassDrawerMaxWidth, v.size.width - glassDrawerBarrierGap),
          reason: v.label,
        );
        if (v.isRtl) {
          expect(rect.right, v.size.width, reason: v.label);
        } else {
          expect(rect.left, 0, reason: v.label);
        }
        await expectAccessible(tester);
        await tester.tapAt(Offset(v.isRtl ? 4 : v.size.width - 4, 4));
        await tester.pumpAndSettle();
      },
    );
  });
}
