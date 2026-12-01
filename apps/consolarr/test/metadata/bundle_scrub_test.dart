// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/settings/application/diagnostics_providers.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/features/settings/presentation/diagnostics_preview_screen.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../settings/screens_support.dart';

/// Defence in depth: nothing logs the TMDB token, but if a line ever did, the
/// shared bundle would still not show it, because the saved token is a known
/// value of the scrubber (like a server credential).
void main() {
  for (final on in [true, false]) {
    testWidgets('a saved TMDB token is scrubbed from the shared diagnostics '
        'text with Enhanced metadata ${on ? 'on' : 'off'}', (tester) async {
      final token = 'zq${'k3' * 9}x${DateTime.now().microsecondsSinceEpoch}';
      final h = ScreenHarness(
        stored: {
          SettingsKeys.diagnosticsEnabled: '1',
          if (on) SettingsKeys.enhancedMetadata: '1',
        },
      );
      applyVariantView(tester, wide);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...h.overrides,
            secretStoreProvider.overrideWithValue(
              InMemorySecretStore({TmdbToken.secretKey: token}),
            ),
          ],
          child: harnessApp(wide, const DiagnosticsPreviewScreen()),
        ),
      );
      final c = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      // A line that (wrongly) carries the token, in a shape no pattern rule
      // would catch.
      c.read(diagnosticsLogProvider)
        ..level = LogLevel.debug
        ..add(LogLevel.info, 'unexpected value $token end');
      c.invalidate(diagnosticsBundleProvider);
      await tester.pumpAndSettle();
      final text = c.read(diagnosticsBundleProvider).requireValue.text;
      expect(text, contains('unexpected value'));
      expect(text, isNot(contains(token)));
    });
  }
}
