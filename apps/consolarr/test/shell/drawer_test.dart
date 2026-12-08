// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show Tristate;

import 'package:core/core.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

Finder _inDrawer(Finder f) =>
    find.descendant(of: find.byType(GlassDrawer), matching: f);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
}

/// The labels of the drawer's entries, in order (the profile footer has its
/// own tests).
List<String> _entries(WidgetTester tester) => [
  for (final e in _inDrawer(find.byType(Text)).evaluate())
    if (!_inFooter(e))
      if ((e.widget as Text).data case final text?) text,
];

bool _inFooter(Element e) {
  var inside = false;
  e.visitAncestorElements((a) {
    if (a.widget is NavDrawerProfileFooter) inside = true;
    return !inside;
  });
  return inside;
}

bool _selected(WidgetTester tester, String label) =>
    tester
        .getSemantics(_inDrawer(find.text(label)))
        .flagsCollection
        .isSelected ==
    Tristate.isTrue;

void main() {
  testWidgets('lists only the configured services, Dashboard first and '
      'Settings last', (tester) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, servers: [server('a', ServiceKind.sonarr)]),
    );
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_entries(tester), ['Consolarr', 'Dashboard', 'Series', 'Settings']);
  });

  testWidgets('every configured service shows; torrents for any client', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone, servers: allServers));
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_entries(tester), [
      'Consolarr',
      'Dashboard',
      'Series',
      'Movies',
      'Torrents',
      'Settings',
    ]);
  });

  testWidgets('with no server there is an Add server entry', (tester) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone));
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_entries(tester), [
      'Consolarr',
      'Dashboard',
      'Add server',
      'Settings',
    ]);
  });

  testWidgets('Servers has no entry of its own and is not in the drawer', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone, servers: allServers));
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_inDrawer(find.text('Servers')), findsNothing);
  });

  testWidgets('only the current destination is selected', (tester) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, location: '/radarr', servers: allServers),
    );
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_selected(tester, 'Movies'), isTrue);
    for (final other in ['Dashboard', 'Series', 'Torrents', 'Settings']) {
      expect(_selected(tester, other), isFalse, reason: other);
    }
    handle.dispose();
  });

  testWidgets('while Servers is open the drawer highlights Settings', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, location: '/servers', servers: allServers),
    );
    await tester.pumpAndSettle();
    await _open(tester);
    expect(_selected(tester, 'Settings'), isTrue);
    for (final other in ['Dashboard', 'Series', 'Movies', 'Torrents']) {
      expect(_selected(tester, other), isFalse, reason: other);
    }
    handle.dispose();
  });

  testWidgets('an entry opens its destination and closes the drawer', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone, servers: allServers));
    await tester.pumpAndSettle();
    await _open(tester);
    await tester.tap(_inDrawer(find.text('Series')));
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing);
    expect(find.text('Screen sonarr'), findsOneWidget);
  });

  testWidgets('the menu button is a labelled button of at least 48 dp', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone));
    await tester.pumpAndSettle();
    expect(menuButton, findsOneWidget);
    final size = tester.getSize(menuButton);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    final node = tester.getSemantics(menuButton);
    expect(node.tooltip.isNotEmpty ? node.tooltip : node.label, 'Open menu');
    expect(node.flagsCollection.isButton, isTrue);
    handle.dispose();
  });

  testWidgets('after a touch open and close, focus is back on the menu '
      'button', (tester) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone, servers: allServers));
    await tester.pumpAndSettle();
    // A tap does not focus a button by itself.
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('menuButton'));
    await _open(tester);
    expect(find.byType(GlassDrawer), findsOneWidget);
    // Close by the barrier, as a touch user does.
    await tester.tapAt(const Offset(350, 400));
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsNothing);
    final focus = tester.widget<IconButton>(menuButton).focusNode!;
    expect(focus.hasPrimaryFocus, isTrue);
    // Flutter reports the focused node to the platform, which moves
    // accessibility focus to it (TalkBack follows input focus).
    expect(
      tester.getSemantics(menuButton).flagsCollection.isFocused,
      Tristate.isTrue,
    );
    handle.dispose();
  });

  testWidgets('full matrix with servers: no overflow and accessible', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => shellApp(v, servers: allServers),
      variants: fullMatrix,
      verify: (v) async {
        await tester.tap(menuButton);
        await tester.pumpAndSettle();
        expect(find.byType(GlassDrawer), findsOneWidget);
        await expectAccessible(tester);
        await tester.tapAt(
          Offset(
            tester.view.physicalSize.width / tester.view.devicePixelRatio - 8,
            40,
          ),
        );
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('full matrix without servers: no overflow and accessible', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      shellApp,
      variants: fullMatrix,
      verify: (v) async {
        await tester.tap(menuButton);
        await tester.pumpAndSettle();
        expect(find.byType(GlassDrawer), findsOneWidget);
        await expectAccessible(tester);
        await tester.tapAt(
          Offset(
            tester.view.physicalSize.width / tester.view.devicePixelRatio - 8,
            40,
          ),
        );
        await tester.pumpAndSettle();
      },
    );
  });
}
