// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';
import 'support/samples.dart';

const _size = Size(360, 700);

HarnessVariant _variant(String lang, Brightness brightness) => HarnessVariant(
  size: _size,
  textScale: 1,
  locale: Locale(lang),
  brightness: brightness,
);

/// Placeholder page content, so the drawer's glass and scrim have something to
/// act on.
Widget _page(Widget bottom) => Stack(
  children: [
    Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 56),
          for (var i = 0; i < 6; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  SizedBox(width: 56, height: 80, child: ArtworkPlaceholder()),
                  SizedBox(width: 12),
                  Expanded(child: Text(longText, maxLines: 2)),
                ],
              ),
            ),
        ],
      ),
    ),
    bottom,
  ],
);

Future<void> _golden(
  WidgetTester tester,
  HarnessVariant v,
  Widget home,
  String file, {
  bool open = false,
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(hostApp(v, home, scroll: false));
  await tester.pumpAndSettle();
  if (open) {
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$file.png'),
  );
}

Widget _menuPage() => _page(
  Align(
    alignment: AlignmentDirectional.topStart,
    child: Builder(
      builder: (context) => IconButton(
        tooltip: 'Menu',
        icon: const Icon(Icons.menu),
        onPressed: () => showGlassDrawer(
          context: context,
          label: 'Main menu',
          closeLabel: 'Close menu',
          sections: sampleDrawerSections(),
          header: sampleDrawerHeader,
          footer: sampleDrawerFooter(),
        ),
      ),
    ),
  ),
);

void main() {
  for (final c in [
    ('dark_en', 'en', Brightness.dark),
    ('light_en', 'en', Brightness.light),
    ('dark_ar', 'ar', Brightness.dark),
    ('light_ar', 'ar', Brightness.light),
  ]) {
    testWidgets('golden: glass drawer ${c.$1}', (tester) async {
      await _golden(
        tester,
        _variant(c.$2, c.$3),
        _menuPage(),
        'glass_drawer_${c.$1}',
        open: true,
      );
    });
  }

  for (final c in [
    ('dark_en', 'en', Brightness.dark),
    ('light_en', 'en', Brightness.light),
    ('dark_ar', 'ar', Brightness.dark),
  ]) {
    testWidgets('golden: bar with a primary action ${c.$1}', (tester) async {
      final ar = c.$2 == 'ar';
      await _golden(
        tester,
        _variant(c.$2, c.$3),
        _page(
          sampleBarWithAction(
            labels: ar
                ? const ['المكتبة', 'التقويم', 'الطابور', 'المفقودة']
                : const ['Library', 'Calendar', 'Queue', 'Missing'],
          ),
        ),
        'nav_bar_action_${c.$1}',
      );
    });
  }

  for (final c in [
    ('dark_en', 'en', Brightness.dark),
    ('light_en', 'en', Brightness.light),
  ]) {
    testWidgets('golden: action-only bar ${c.$1}', (tester) async {
      await _golden(
        tester,
        _variant(c.$2, c.$3),
        _page(sampleActionBar()),
        'nav_bar_actions_only_${c.$1}',
      );
    });
  }
}
