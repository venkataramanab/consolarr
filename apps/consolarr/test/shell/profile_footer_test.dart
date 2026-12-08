// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show CheckedState;

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:consolarr/features/shell/presentation/profile_sheet.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart' show isolate;
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

const _builtIn = ConnectionProfile(
  id: defaultProfileId,
  name: '',
  sortOrder: 0,
);
const _work = ConnectionProfile(id: 'p-work', name: 'Work', sortOrder: 1);

/// A long English name mixed with Arabic, built from code points so no literal
/// bidirectional text sits in the source.
final _mixed =
    'Home ${String.fromCharCodes([0x645, 0x646, 0x632, 0x644, 0x64a])} '
    'with a very long descriptive name 123';

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
}

Future<void> _openSheet(WidgetTester tester) async {
  // The footer's name row, not the manage row.
  await tester.tap(
    find.descendant(
      of: find.byType(NavDrawerProfileFooter),
      matching: find.byIcon(Icons.unfold_more),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _sheet => find.byType(GlassSheet);

void main() {
  testWidgets('the footer is shown with a single profile, named Default', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    final footer = find.byType(NavDrawerProfileFooter);
    expect(footer, findsOneWidget);
    expect(
      find.descendant(of: footer, matching: find.text('Default')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: footer, matching: find.text('Manage profiles')),
      findsOneWidget,
    );
  });

  testWidgets('with several profiles the footer names the active one', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, profiles: [_builtIn, _work], activeProfile: _work.id),
    );
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    final footer = find.byType(NavDrawerProfileFooter);
    expect(
      find.descendant(of: footer, matching: find.text(isolate('Work'))),
      findsOneWidget,
    );
    expect(
      find.descendant(of: footer, matching: find.text('Default')),
      findsNothing,
    );
  });

  testWidgets('a long, mixed direction name is isolated and ellipsized', (
    tester,
  ) async {
    final mixed = ConnectionProfile(id: 'p-mixed', name: _mixed, sortOrder: 1);
    for (final v in [phone, ...fullMatrix.take(3)]) {
      await tester.pumpWidget(const SizedBox());
      applyVariantView(tester, v);
      await tester.pumpWidget(
        shellApp(v, profiles: [_builtIn, mixed], activeProfile: mixed.id),
      );
      await tester.pumpAndSettle();
      await _openDrawer(tester);
      final text = find.descendant(
        of: find.byType(NavDrawerProfileFooter),
        matching: find.text(isolate(_mixed)),
      );
      expect(text, findsOneWidget, reason: v.label);
      final widget = tester.widget<Text>(text);
      expect(widget.maxLines, 1);
      expect(widget.overflow, TextOverflow.ellipsis);
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isTrue,
        reason: '${v.label}: the name is cut, not wrapped',
      );
    }
  });

  testWidgets('the sheet lists every profile with radio semantics', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, profiles: [_builtIn, _work], activeProfile: _work.id),
    );
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    await _openSheet(tester);
    expect(_sheet, findsOneWidget);

    SemanticsNode row(String text) => tester.getSemantics(
      find.descendant(of: _sheet, matching: find.text(text)),
    );
    final work = row(isolate('Work'));
    final builtIn = row('Default');
    expect(work.flagsCollection.isChecked, CheckedState.isTrue);
    expect(builtIn.flagsCollection.isChecked, CheckedState.isFalse);
    expect(work.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
    expect(builtIn.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
    expect(work.flagsCollection.isButton, isTrue);
    // "Manage profiles" is a plain action row, not part of the group.
    expect(
      row('Manage profiles').flagsCollection.isInMutuallyExclusiveGroup,
      isFalse,
    );
    handle.dispose();
  });

  testWidgets('footer and sheet: full matrix, no overflow and accessible', (
    tester,
  ) async {
    final mixed = ConnectionProfile(id: 'p-mixed', name: _mixed, sortOrder: 2);
    await pumpMatrix(
      tester,
      (v) => shellApp(
        v,
        servers: allServers,
        profiles: [_builtIn, _work, mixed],
        activeProfile: mixed.id,
      ),
      variants: fullMatrix,
      verify: (v) async {
        await _openDrawer(tester);
        expect(find.byType(NavDrawerProfileFooter), findsOneWidget);
        await expectAccessible(tester);
        await _openSheet(tester);
        expect(_sheet, findsOneWidget);
        await expectAccessible(tester);
        // Close the sheet, then the drawer.
        final navigator = Navigator.of(
          tester.element(_sheet),
          rootNavigator: true,
        );
        navigator.pop();
        await tester.pumpAndSettle();
        navigator.pop();
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('managing profiles slides the drawer out, then removes it', (
    tester,
  ) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(shellApp(phone));
    await tester.pumpAndSettle();
    await _openDrawer(tester);
    final footer = find.byType(NavDrawerProfileFooter);
    await tester.tap(
      find.descendant(of: footer, matching: find.text('Manage profiles')),
    );
    // Popped, not removed: the exit animation is still running.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(footer, findsOneWidget);
    await tester.pumpAndSettle();
    expect(footer, findsNothing);
  });

  test('the sheet pick types carry only an id', () {
    expect(const ProfileSheetSwitch('x').profileId, 'x');
    expect(const ProfileSheetManage(), isA<ProfileSheetPick>());
  });
}
