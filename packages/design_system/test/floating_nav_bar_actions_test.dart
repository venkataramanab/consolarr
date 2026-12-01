// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';
import 'support/nav_bar_checks.dart';
import 'support/samples.dart';

const _en = ['Library', 'Calendar', 'Queue', 'Missing'];
const _ar = ['المكتبة', 'التقويم', 'الطابور', 'المفقودة'];

/// The real pseudo-locale output: the merged en_XA strings that codegen
/// writes, not hand-typed look-alikes.
final List<String> _xa = () {
  final file = File('../l10n/lib/arb/app_en_XA.arb');
  if (!file.existsSync()) {
    throw StateError('Run the l10n codegen first: no merged en_XA ARB');
  }
  final arb = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return [
    for (final k in [
      'radarrTabLibrary',
      'radarrTabCalendar',
      'radarrTabQueue',
      'radarrTabMissing',
    ])
      arb[k] as String,
  ];
}();

/// The rule for a bar with a primary action: icons only (names kept in the
/// semantics) is allowed at 320dp in en_XA, a synthetic stress locale about
/// 40% longer than real text, and at 320dp x2.0 in ar. Every other variant,
/// in every locale, shows all labels whole at or above the 10.5sp floor.
bool _iconsOnlyAllowed(HarnessVariant v) =>
    v.size.width == 320 &&
    (v.locale.countryCode == 'XA' ||
        (v.textScale == 2.0 && v.locale.languageCode == 'ar'));

HarnessVariant _v(
  Size size,
  double scale,
  String lang, {
  Brightness brightness = Brightness.dark,
  String? country,
}) => HarnessVariant(
  size: size,
  textScale: scale,
  locale: Locale(lang, country),
  brightness: brightness,
);

Widget _host(HarnessVariant v, Widget child, {A11yVariant? a11y}) =>
    hostApp(v, child, a11y: a11y ?? A11yVariant.normal, scroll: false);

List<String> _labelsFor(HarnessVariant v) => v.locale.languageCode == 'ar'
    ? _ar
    : (v.locale.countryCode == 'XA' ? _xa : _en);

void main() {
  group('bar with a primary action', () {
    testWidgets('full matrix: no overflow, accessible, labels all or none', (
      tester,
    ) async {
      await pumpMatrix(
        tester,
        (v) => _host(v, sampleBarWithAction(labels: _labelsFor(v))),
        verify: (v) async {
          final labels = _labelsFor(v);
          final shown = [
            for (final l in labels)
              if (find.text(l).evaluate().isNotEmpty) l,
          ];
          expect(
            shown.length,
            _iconsOnlyAllowed(v) ? anyOf(0, labels.length) : labels.length,
            reason: 'labels must all be whole in $v',
          );
          for (final l in shown) {
            expect(
              tester
                  .renderObject<RenderParagraph>(find.text(l))
                  .didExceedMaxLines,
              isFalse,
              reason: '$l cut in $v',
            );
          }
          await expectAccessible(tester);
        },
      );
    });

    for (final c in [
      (const Size(360, 800), 1.0, 'en', _en),
      (const Size(360, 800), 1.15, 'en', _en),
      (const Size(360, 800), 1.0, 'ar', _ar),
    ]) {
      testWidgets(
        '${c.$1.width.toInt()}dp ${c.$3} x${c.$2}: four sections plus Add, '
        'labels whole',
        (tester) async {
          final v = _v(c.$1, c.$2, c.$3);
          applyVariantView(tester, v);
          await tester.pumpWidget(_host(v, sampleBarWithAction(labels: c.$4)));
          await tester.pump();
          expectAllLabelsWhole(tester, c.$4);
          // The labels fit in what the action leaves: none of them runs
          // under it, and a 4dp gap separates the last from the button.
          final add = tester.getRect(find.byIcon(Icons.add));
          final rtl = c.$3 == 'ar';
          final rects = [for (final l in c.$4) paintedRect(tester, l)];
          for (final r in rects) {
            expect(
              rtl ? r.left - add.right : add.left - r.right,
              greaterThanOrEqualTo(4 - 0.01),
              reason: 'a label is closer than 4dp to the action',
            );
          }
          expectNoFrameworkExceptions(tester);
        },
      );
    }

    testWidgets('320dp x1.0 en_XA: icons only, names kept in semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final v = _v(const Size(320, 568), 1, 'en', country: 'XA');
      applyVariantView(tester, v);
      await tester.pumpWidget(_host(v, sampleBarWithAction(labels: _xa)));
      await tester.pump();
      for (final l in _xa) {
        expect(find.text(l), findsNothing, reason: l);
        final node = tester.getSemantics(find.bySemanticsLabel(l));
        expect(node.label, l);
        expect(node.tooltip, isEmpty, reason: '$l would be read twice');
      }
      expectNoFrameworkExceptions(tester);
      handle.dispose();
    });

    testWidgets('320dp x1.0 ar: four sections plus Add, labels whole', (
      tester,
    ) async {
      final v = _v(const Size(320, 568), 1, 'ar');
      applyVariantView(tester, v);
      await tester.pumpWidget(_host(v, sampleBarWithAction(labels: _ar)));
      await tester.pump();
      expectAllLabelsWhole(tester, _ar);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('the action keeps a gap to the bar end and its 48dp target', (
      tester,
    ) async {
      for (final lang in ['en', 'ar']) {
        final v = _v(const Size(360, 800), 1, lang);
        applyVariantView(tester, v);
        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey(lang),
            child: _host(v, sampleBarWithAction(labels: _labelsFor(v))),
          ),
        );
        await tester.pump();
        final bar = tester.getRect(find.byType(GlassBar));
        final target = tester.getRect(
          find
              .ancestor(
                of: find.byIcon(Icons.add),
                matching: find.byType(SizedBox),
              )
              .first,
        );
        expect(target.shortestSide, greaterThanOrEqualTo(48), reason: lang);
        final button = tester.getRect(
          find
              .ancestor(
                of: find.byIcon(Icons.add),
                matching: find.byType(Material),
              )
              .first,
        );
        final inset = lang == 'ar'
            ? button.left - bar.left
            : bar.right - button.right;
        // The bar's own padding is 2dp: the circle sits 2dp inside its
        // target so that it does not touch the rounded end.
        expect(inset, greaterThanOrEqualTo(4 - 0.01), reason: lang);
      }
    });

    testWidgets(
      'the action is the trailing button: right in LTR, left in RTL',
      (tester) async {
        for (final lang in ['en', 'ar']) {
          final v = _v(const Size(360, 800), 1, lang);
          applyVariantView(tester, v);
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey(lang),
              child: _host(v, sampleBarWithAction(labels: _labelsFor(v))),
            ),
          );
          await tester.pump();
          final add = tester.getCenter(find.byIcon(Icons.add));
          final first = tester.getCenter(find.text(_labelsFor(v).first));
          expect(add.dx > first.dx, lang == 'en', reason: lang);
        }
      },
    );

    testWidgets('the action is a button, never selected; one section is', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final v = _v(const Size(360, 800), 1, 'en');
      applyVariantView(tester, v);
      var added = 0;
      await tester.pumpWidget(
        _host(v, sampleBarWithAction(selected: 2, onAdd: () => added++)),
      );
      await tester.pump();
      for (final (i, l) in _en.indexed) {
        final node = tester.getSemantics(find.text(l));
        expect(
          node.flagsCollection.isSelected,
          i == 2 ? Tristate.isTrue : Tristate.isFalse,
          reason: l,
        );
        expect(node.flagsCollection.isButton, isTrue);
      }
      final add = tester.getSemantics(find.bySemanticsLabel('Add'));
      expect(add.flagsCollection.isButton, isTrue);
      expect(add.flagsCollection.isSelected, Tristate.none);
      expect(add.label, 'Add');
      expect(add.tooltip, isEmpty, reason: 'would be read twice');
      // 48dp targets: sections and the action.
      for (final label in [..._en, 'Add']) {
        final size = tester.getSemantics(find.bySemanticsLabel(label)).rect;
        expect(size.width, greaterThanOrEqualTo(48), reason: label);
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
      await tester.tap(find.byIcon(Icons.add));
      expect(added, 1);
      handle.dispose();
    });

    testWidgets('large touch targets: the action grows to 56dp', (
      tester,
    ) async {
      final v = _v(const Size(412, 915), 1, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _host(v, sampleBarWithAction(), a11y: A11yVariant.large),
      );
      await tester.pump();
      final button = find.ancestor(
        of: find.byIcon(Icons.add),
        matching: find.byType(SizedBox),
      );
      expect(tester.getSize(button.first).shortestSide, 56);
      await expectAccessible(tester);
    });

    testWidgets('a group label names the bar for screen readers', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final v = _v(const Size(360, 800), 1, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _host(v, sampleBarWithAction(groupLabel: 'Series sections')),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Series sections'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('without a group label no extra node is added', (tester) async {
      final handle = tester.ensureSemantics();
      final v = _v(const Size(360, 800), 1, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(_host(v, sampleBarWithAction()));
      await tester.pump();
      expect(find.bySemanticsLabel('Series sections'), findsNothing);
      handle.dispose();
    });
  });

  group('width', () {
    testWidgets('never wider than 560dp, centred', (tester) async {
      for (final width in [412.0, 600.0, 900.0]) {
        final v = _v(Size(width, 800), 1, 'en');
        applyVariantView(tester, v);
        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey(width),
            child: _host(v, sampleBarWithAction()),
          ),
        );
        await tester.pump();
        final bar = tester.getRect(find.byType(GlassBar));
        expect(bar.width, lessThanOrEqualTo(560), reason: '$width');
        expect(bar.center.dx, closeTo(width / 2, 0.01), reason: '$width');
        if (width >= 600) expect(bar.width, 560);
        expectNoFrameworkExceptions(tester);
      }
    });

    testWidgets('a wide bar keeps whole labels and the action', (tester) async {
      final v = _v(const Size(900, 600), 2, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(_host(v, sampleBarWithAction()));
      await tester.pump();
      expectAllLabelsWhole(tester, _en);
    });
  });

  group('action-only bar', () {
    testWidgets('full matrix: no overflow, accessible, never selected', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpMatrix(
        tester,
        (v) => _host(v, sampleActionBar()),
        verify: (v) async {
          for (final l in ['Limits', 'Add']) {
            final node = tester.getSemantics(find.bySemanticsLabel(l));
            expect(node.flagsCollection.isButton, isTrue, reason: '$l $v');
            expect(node.flagsCollection.isSelected, Tristate.none);
            final rect = node.rect;
            expect(rect.width, greaterThanOrEqualTo(48), reason: '$l $v');
            expect(rect.height, greaterThanOrEqualTo(48), reason: '$l $v');
          }
          await expectAccessible(tester);
        },
      );
      handle.dispose();
    });

    testWidgets('each action runs its own callback', (tester) async {
      final v = _v(const Size(360, 800), 1, 'en');
      applyVariantView(tester, v);
      final log = <String>[];
      await tester.pumpWidget(
        _host(
          v,
          sampleActionBar(
            onLimits: () => log.add('limits'),
            onAdd: () => log.add('add'),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Limits'));
      await tester.tap(find.text('Add'));
      expect(log, ['limits', 'add']);
      expect(find.text('Limits'), findsOneWidget);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('the primary action is filled, the other is not', (
      tester,
    ) async {
      final v = _v(const Size(360, 800), 1, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(_host(v, sampleActionBar()));
      await tester.pump();
      BoxDecoration decorationOf(IconData icon) =>
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: find.byIcon(icon),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      expect(decorationOf(Icons.add).color, isNotNull);
      expect(decorationOf(Icons.speed).color, isNull);
    });

    testWidgets('long names shrink to the floor, then icons only', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final v = _v(const Size(320, 568), 2, 'en');
      applyVariantView(tester, v);
      await tester.pumpWidget(
        _host(
          v,
          Align(
            alignment: Alignment.bottomCenter,
            child: FloatingNavBar.actions(
              actions: [
                for (final l in [
                  'Speed limits and schedules',
                  'Add a torrent',
                  'Pause everything',
                ])
                  FloatingNavAction(
                    icon: Icons.circle,
                    label: l,
                    onPressed: () {},
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Add a torrent'), findsNothing);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Add a torrent')).label,
        'Add a torrent',
      );
      expectNoFrameworkExceptions(tester);
      handle.dispose();
    });
  });

  group('debug asserts', () {
    test('selectedIndex in range, actions not empty when given', () {
      const dest = FloatingNavDestination(
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv,
        label: 'A',
      );
      expect(
        () => FloatingNavBar(
          destinations: const [dest],
          selectedIndex: 1,
          onSelected: (_) {},
        ),
        throwsAssertionError,
      );
      expect(
        () => FloatingNavBar(
          destinations: const [dest],
          selectedIndex: -2,
          onSelected: (_) {},
        ),
        throwsAssertionError,
      );
      expect(
        () => FloatingNavBar(
          destinations: const [dest],
          selectedIndex: 0,
          onSelected: (_) {},
        ),
        returnsNormally,
      );
      expect(
        () => FloatingNavBar.actions(actions: const []),
        throwsAssertionError,
      );
    });
  });
}
