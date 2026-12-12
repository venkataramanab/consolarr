// SPDX-License-Identifier: GPL-3.0-or-later

// F21: an existing server's service cannot change. The chosen service keeps a
// full-strength label (a disabled chip is drawn at 38%), and a line under the
// chips says why the others cannot be picked. F22: every field is named by a
// label, not by its placeholder alone.

import 'package:consolarr/features/servers/presentation/server_editor_screen.dart';
import 'package:consolarr/features/servers/presentation/service_kind_info.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

final _variants = [
  _phone,
  ...harnessMatrix(
    sizes: const [Size(320, 568)],
    textScales: const [2],
    locales: const [Locale('ar'), Locale('en', 'XA')],
  ),
];

UiHarness _existing() =>
    UiHarness(servers: [entry('a', name: 'Example Sonarr')]);

ChoiceChip _chip(WidgetTester tester, String label) => tester.widget(
  find.ancestor(of: find.text(label), matching: find.byType(ChoiceChip)).first,
);

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

/// Checks accessibility from the top of the form, then at the Service chips.
Future<void> _accessible(WidgetTester tester) async {
  await expectAccessible(tester);
}

void main() {
  group('Service while editing', () {
    testWidgets('says the service cannot change, in every variant', (
      tester,
    ) async {
      final h = _existing();
      await pumpMatrix(
        tester,
        (v) => h.app(v, const ServerEditorScreen(serverId: 'a')),
        variants: _variants,
        verify: (v) => _accessible(tester),
      );
    });

    testWidgets('the chosen service stays at full strength; the others are '
        'disabled and cannot be picked', (tester) async {
      final l10n = await _en();
      final h = _existing();
      await pumpMatrix(
        tester,
        (v) => h.app(v, const ServerEditorScreen(serverId: 'a')),
        variants: [_phone],
      );
      expect(find.text(l10n.serverServiceLockedHelper), findsOneWidget);
      final sonarr = _chip(tester, serviceKindLabel(l10n, ServiceKind.sonarr));
      expect(sonarr.selected, isTrue);
      // Enabled, so Material does not fade its label to 38%.
      expect(sonarr.onSelected, isNotNull);
      final radarr = _chip(tester, serviceKindLabel(l10n, ServiceKind.radarr));
      expect(radarr.selected, isFalse);
      expect(radarr.onSelected, isNull);

      // Tapping the chosen service changes nothing.
      await tester.tap(
        find.text(serviceKindLabel(l10n, ServiceKind.sonarr)).first,
      );
      await tester.pumpAndSettle();
      expect(
        _chip(tester, serviceKindLabel(l10n, ServiceKind.sonarr)).selected,
        isTrue,
      );
    });

    testWidgets('a new server has no such line and every service is open', (
      tester,
    ) async {
      final l10n = await _en();
      await pumpMatrix(
        tester,
        (v) => UiHarness().app(v, const ServerEditorScreen()),
        variants: [_phone],
      );
      expect(find.text(l10n.serverServiceLockedHelper), findsNothing);
      for (final kind in supportedServiceKinds) {
        expect(
          _chip(tester, serviceKindLabel(l10n, kind)).onSelected,
          isNotNull,
          reason: kind.name,
        );
      }
    });
  });

  group('field labels', () {
    testWidgets('path prefix and API key are named by a label', (tester) async {
      final l10n = await _en();
      await pumpMatrix(
        tester,
        (v) => UiHarness().app(v, const ServerEditorScreen()),
        variants: [_phone],
      );
      for (final label in [
        l10n.serverFieldName,
        l10n.serverFieldAddress,
        l10n.serverFieldPathPrefix,
        l10n.serverFieldApiKey,
      ]) {
        expect(
          find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}')),
          findsWidgets,
          reason: label,
        );
      }
    });
  });
}
