// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr_play/main.dart' as app;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('play app launches and shows the home screen', (tester) async {
    app.main();
    // The app lock keeps the content offstage until the stored settings have
    // loaded, which is real (not frame-scheduled) async work: pumpAndSettle
    // returns before it finishes. Wait for the home screen, bounded.
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (find.byType(Scaffold).evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpAndSettle();
    expect(find.byType(Scaffold), findsWidgets);
  });
}
