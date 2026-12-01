// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show Tristate;

import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';
import 'support/samples.dart';

const _labels = ['Dashboard', 'Sonarr', 'Radarr', 'Torrents', 'Settings'];

HarnessVariant _v({
  Size size = const Size(360, 800),
  double scale = 1,
  String lang = 'en',
  Brightness brightness = Brightness.dark,
}) => HarnessVariant(
  size: size,
  textScale: scale,
  locale: Locale(lang),
  brightness: brightness,
);

/// The surface alone, at the start of a full-height parent.
Widget _surface(HarnessVariant v, {A11yVariant? a11y, bool solid = false}) =>
    hostApp(
      v,
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: GlassDrawer(
          label: 'Main menu',
          sections: sampleDrawerSections(),
          header: sampleDrawerHeader,
          footer: sampleDrawerFooter(),
        ),
      ),
      a11y: a11y ?? A11yVariant.normal,
      scroll: false,
      reduceTransparency: solid,
    );

/// A page with a menu button that opens the drawer on the root navigator.
Widget _page(
  HarnessVariant v, {
  FocusNode? menuFocus,
  List<String>? tapped,
  A11yVariant? a11y,
  bool solid = false,
  int selected = 1,
}) => hostApp(
  v,
  Align(
    alignment: AlignmentDirectional.topStart,
    child: Builder(
      builder: (context) => IconButton(
        focusNode: menuFocus,
        tooltip: 'Menu',
        icon: const Icon(Icons.menu),
        onPressed: () => showGlassDrawer(
          context: context,
          label: 'Main menu',
          closeLabel: 'Close menu',
          sections: sampleDrawerSections(
            selected: selected,
            onTap: tapped?.add,
          ),
          header: sampleDrawerHeader,
          footer: sampleDrawerFooter(),
        ),
      ),
    ),
  ),
  a11y: a11y ?? A11yVariant.normal,
  scroll: false,
  reduceTransparency: solid,
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.menu));
  await tester.pumpAndSettle();
}

void main() {
  group('surface across the full matrix', () {
    testWidgets('no overflow and accessible in every variant', (tester) async {
      await pumpMatrix(
        tester,
        _surface,
        verify: (v) async {
          // Every row is at least a touch target and shows its label whole.
          for (final l in _labels) {
            expect(find.text(l), findsOneWidget, reason: '$l in $v');
          }
          await expectAccessible(tester);
        },
      );
    });

    testWidgets('large touch targets: rows are at least 56dp', (tester) async {
      final handle = tester.ensureSemantics();
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_surface(v, a11y: A11yVariant.large));
      await tester.pumpAndSettle();
      for (final l in _labels) {
        expect(
          tester.getSemantics(find.bySemanticsLabel(l)).rect.height,
          greaterThanOrEqualTo(56),
          reason: l,
        );
      }
      await expectAccessible(tester);
      handle.dispose();
    });

    testWidgets('high contrast is accessible', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _surface(v, a11y: A11yVariant.highContrastVariant),
      );
      await tester.pumpAndSettle();
      await expectAccessible(tester);
    });
  });

  group('rows', () {
    testWidgets('48dp targets, in every size and scale', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMatrix(
        tester,
        _surface,
        variants: harnessMatrix(locales: const [Locale('en')]),
        verify: (v) async {
          for (final l in _labels) {
            final rect = tester.getSemantics(find.bySemanticsLabel(l)).rect;
            expect(rect.height, greaterThanOrEqualTo(48), reason: '$l $v');
            expect(rect.width, greaterThanOrEqualTo(48), reason: '$l $v');
          }
        },
      );
      handle.dispose();
    });

    testWidgets('exactly one row is announced as selected', (tester) async {
      final handle = tester.ensureSemantics();
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_surface(v));
      await tester.pumpAndSettle();
      for (final (i, l) in _labels.indexed) {
        final node = tester.getSemantics(find.bySemanticsLabel(l));
        expect(
          node.flagsCollection.isSelected,
          i == 1 ? Tristate.isTrue : Tristate.isFalse,
          reason: l,
        );
        expect(node.flagsCollection.isButton, isTrue, reason: l);
        // The name only: never a hint that says "selected".
        expect(node.hint, isEmpty, reason: l);
      }
      handle.dispose();
    });

    testWidgets('selected shows by icon and weight, not colour alone', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_surface(v));
      await tester.pumpAndSettle();
      // Icon: filled for the selected row, outlined for the others.
      expect(find.byIcon(Icons.tv), findsOneWidget);
      expect(find.byIcon(Icons.tv_outlined), findsNothing);
      expect(find.byIcon(Icons.local_movies_outlined), findsOneWidget);
      // Weight.
      FontWeight? weight(String l) =>
          tester.widget<Text>(find.text(l)).style?.fontWeight;
      expect(weight('Sonarr'), FontWeight.w700);
      expect(weight('Radarr'), FontWeight.w400);
      // Indicator: an outline around the selected row only.
      Color? border(String l) {
        final box = find
            .ancestor(of: find.text(l), matching: find.byType(DecoratedBox))
            .evaluate()
            .map((e) => (e.widget as DecoratedBox).decoration)
            .whereType<BoxDecoration>()
            .firstWhere((d) => d.border != null);
        return (box.border! as Border).top.color;
      }

      expect(border('Sonarr')!.a, 1);
      expect(border('Radarr')!.a, 0);
    });

    testWidgets('a long label wraps instead of being cut', (tester) async {
      final v = _v(size: const Size(320, 568), scale: 2);
      applyVariantView(tester, v);
      await tester.pumpWidget(
        hostApp(
          v,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlassDrawer(
              label: 'Menu',
              sections: [
                NavDrawerSection(
                  items: [
                    NavDrawerItem(
                      icon: Icons.tv_outlined,
                      selectedIcon: Icons.tv,
                      label: longText,
                      onTap: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),
          scroll: false,
        ),
      );
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderBox>(find.text(longText));
      expect(paragraph.size.height, greaterThan(100));
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('titled section is announced as a header', (tester) async {
      final handle = tester.ensureSemantics();
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_surface(v));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('App')).flagsCollection.isHeader,
        isTrue,
      );
      handle.dispose();
    });
  });

  group('geometry', () {
    for (final c in [
      (const Size(320, 568), 264.0),
      (const Size(360, 800), 304.0),
      (const Size(412, 915), 320.0),
      (const Size(700, 900), 320.0),
    ]) {
      testWidgets('${c.$1.width.toInt()}dp wide screen: drawer is ${c.$2}dp', (
        tester,
      ) async {
        final v = _v(size: c.$1);
        applyVariantView(tester, v);
        await tester.pumpWidget(_page(v));
        await _open(tester);
        final rect = tester.getRect(find.byType(GlassDrawer));
        expect(rect.width, c.$2);
        expect(rect.height, c.$1.height);
        expect(rect.left, 0);
      });
    }

    testWidgets('RTL opens from the right edge', (tester) async {
      final v = _v(lang: 'ar');
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      final rect = tester.getRect(find.byType(GlassDrawer));
      expect(rect.right, 360);
      expect(rect.width, 304);
    });

    testWidgets('the footer stays pinned while the rows scroll', (
      tester,
    ) async {
      final v = _v(size: const Size(320, 568), scale: 2);
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      final footer = find.text('Home server');
      expect(footer, findsOneWidget);
      final before = tester.getRect(footer);
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(footer), before);
      // Pinned at the bottom of the screen, fully visible.
      expect(before.bottom, lessThanOrEqualTo(568));
    });

    testWidgets('the footer is optional', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(
        hostApp(
          v,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlassDrawer(label: 'Menu', sections: sampleDrawerSections()),
          ),
          scroll: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home server'), findsNothing);
      expect(find.text('Sonarr'), findsOneWidget);
    });
  });

  group('route', () {
    testWidgets('opens on the root navigator with route semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      expect(find.byType(GlassDrawer), findsOneWidget);
      expect(find.bySemanticsLabel('Main menu'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Main menu'))
            .flagsCollection
            .namesRoute,
        isTrue,
      );
      handle.dispose();
    });

    testWidgets('system back dismisses it', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsNothing);
    });

    testWidgets('Escape dismisses it', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsNothing);
    });

    testWidgets('a tap on the barrier dismisses it, a tap inside does not', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      await tester.tapAt(const Offset(150, 700));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsOneWidget);
      // The 56dp strip beside the drawer.
      await tester.tapAt(const Offset(340, 400));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsNothing);
    });

    testWidgets('RTL: the barrier is the strip on the left', (tester) async {
      final v = _v(lang: 'ar');
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      await tester.tapAt(const Offset(20, 400));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsNothing);
    });

    testWidgets('the barrier is named for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      expect(find.bySemanticsLabel('Close menu'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('focus moves into the drawer and returns to the menu button', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      final menu = FocusNode(debugLabel: 'menu');
      addTearDown(menu.dispose);
      await tester.pumpWidget(_page(v, menuFocus: menu));
      menu.requestFocus();
      await tester.pump();
      expect(menu.hasPrimaryFocus, isTrue);

      await _open(tester);
      final focused = FocusManager.instance.primaryFocus!;
      expect(focused, isNot(menu));
      expect(
        find.ancestor(
          of: find.byElementPredicate((e) => e == focused.context),
          matching: find.byType(GlassDrawer),
        ),
        findsOneWidget,
        reason: 'focus is inside the drawer',
      );
      // It lands on the selected row.
      expect(
        find.descendant(
          of: find.byElementPredicate((e) => e == focused.context),
          matching: find.text('Sonarr'),
        ),
        findsOneWidget,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsNothing);
      expect(menu.hasPrimaryFocus, isTrue);
    });

    testWidgets('a row closes the drawer, then runs its callback', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      final tapped = <String>[];
      await tester.pumpWidget(_page(v, tapped: tapped));
      await _open(tester);
      await tester.tap(find.text('Torrents'));
      await tester.pumpAndSettle();
      expect(tapped, ['Torrents']);
      expect(find.byType(GlassDrawer), findsNothing);
    });

    testWidgets('the keyboard moves between rows and activates one', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      final tapped = <String>[];
      await tester.pumpWidget(_page(v, tapped: tapped));
      await _open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tapped.length, 1);
      expect(tapped.single, isNot('Sonarr'));
    });

    testWidgets('open and close leave no exception under every variant', (
      tester,
    ) async {
      await pumpMatrix(
        tester,
        _page,
        variants: harnessMatrix(sizes: const [Size(320, 568)]),
        verify: (v) async {
          await _open(tester);
          expect(find.byType(GlassDrawer), findsOneWidget, reason: '$v');
          expectNoFrameworkExceptions(tester, context: v.label);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        },
      );
    });
  });

  group('transparency and motion', () {
    testWidgets('glass: the surface blurs what is behind it', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await _open(tester);
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('reduced transparency: solid, no blur', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v, solid: true));
      await _open(tester);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(GlassDrawer), findsOneWidget);
      await expectAccessible(tester);
    });

    testWidgets('solid surface is accessible across the matrix', (
      tester,
    ) async {
      await pumpMatrix(
        tester,
        (v) => hostApp(
          v,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlassDrawer(
              label: 'Main menu',
              sections: sampleDrawerSections(),
              header: sampleDrawerHeader,
              footer: sampleDrawerFooter(),
            ),
          ),
          scroll: false,
          reduceTransparency: true,
        ),
        verify: (v) async {
          expect(find.byType(BackdropFilter), findsNothing);
          await expectAccessible(tester);
        },
      );
    });

    testWidgets('motion: slides in from the start edge', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _page(v, a11y: const A11yVariant('motion', reduceMotion: false)),
      );
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final midway = tester.getRect(find.byType(GlassDrawer));
      expect(midway.left, lessThan(0), reason: 'still sliding in');
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GlassDrawer)).left, 0);
      expect(find.byType(SlideTransition), findsWidgets);
    });

    testWidgets('motion RTL: slides in from the right', (tester) async {
      final v = _v(lang: 'ar');
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _page(v, a11y: const A11yVariant('motion', reduceMotion: false)),
      );
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getRect(find.byType(GlassDrawer)).right, greaterThan(360));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GlassDrawer)).right, 360);
    });

    testWidgets('reduced motion: it fades in place, never moves', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(_page(v));
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final rect = tester.getRect(find.byType(GlassDrawer));
      expect(rect.left, 0, reason: 'no slide');
      final fade = tester.widget<FadeTransition>(
        find
            .ancestor(
              of: find.byType(GlassDrawer),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(fade.opacity.value, inInclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GlassDrawer)).left, 0);
    });
  });

  group('review fixes', () {
    testWidgets('a vetoed pop leaves the drawer open and runs no callback', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      final tapped = <String>[];
      await tester.pumpWidget(_page(v, tapped: tapped));
      await _open(tester);
      final veto = _Veto();
      addTearDown(veto.dispose);
      final route = ModalRoute.of(tester.element(find.byType(GlassDrawer)))!;
      route.registerPopEntry(veto);
      await tester.tap(find.text('Torrents'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDrawer), findsOneWidget);
      expect(tapped, isEmpty);
      route.unregisterPopEntry(veto);
    });

    testWidgets('standalone: a tap runs the callback, pops nothing', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      final tapped = <String>[];
      var popped = false;
      await tester.pumpWidget(
        hostApp(
          v,
          PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) => popped = true,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassDrawer(
                label: 'Main menu',
                sections: sampleDrawerSections(onTap: tapped.add),
              ),
            ),
          ),
          a11y: A11yVariant.normal,
          scroll: false,
        ),
      );
      await tester.tap(find.text('Torrents'));
      await tester.pumpAndSettle();
      expect(tapped, ['Torrents']);
      expect(popped, isFalse, reason: 'the host page was popped');
      expect(find.byType(GlassDrawer), findsOneWidget);
    });

    testWidgets('standalone: Escape does not pop the enclosing page', (
      tester,
    ) async {
      final v = _v();
      applyVariantView(tester, v);
      var popped = false;
      await tester.pumpWidget(
        hostApp(
          v,
          PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) => popped = true,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassDrawer(
                label: 'Main menu',
                sections: sampleDrawerSections(),
              ),
            ),
          ),
          a11y: A11yVariant.normal,
          scroll: false,
        ),
      );
      await tester.tap(find.text('Torrents'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popped, isFalse);
    });

    testWidgets('the barrier colour comes from the roles, darker in high '
        'contrast', (tester) async {
      Future<Color?> barrier(A11yVariant a11y) async {
        final v = _v();
        applyVariantView(tester, v);
        await tester.pumpWidget(
          KeyedSubtree(
            key: UniqueKey(),
            child: _page(v, a11y: a11y),
          ),
        );
        await _open(tester);
        final color = ModalRoute.of(tester.element(find.byType(GlassDrawer)))!
            .barrierColor;
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        return color;
      }

      final normal = await barrier(A11yVariant.normal);
      final high = await barrier(A11yVariant.highContrastVariant);
      expect(normal, ConsolarrColorRoles.dark.scrim);
      expect(high, ConsolarrColorRoles.darkHighContrast.scrim);
      expect(high!.a, greaterThan(normal!.a));
    });

    testWidgets('debug asserts: one selected row at most', (tester) async {
      final v = _v();
      applyVariantView(tester, v);
      await tester.pumpWidget(
        hostApp(
          v,
          GlassDrawer(
            label: 'Main menu',
            sections: [
              ...sampleDrawerSections(selected: 1),
              ...sampleDrawerSections(selected: 2),
            ],
          ),
          a11y: A11yVariant.normal,
          scroll: false,
        ),
      );
      expect(tester.takeException(), isAssertionError);
    });
  });
}

class _Veto extends PopEntry<Object?> {
  final _can = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get canPopNotifier => _can;

  void dispose() => _can.dispose();
}
