// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// The drawer has its own matrix in `drawer_test.dart`; this one runs the
/// shell around each kind of destination: 2 sizes x 2 text scales x 3
/// locales x 2 themes = 24 variants each.
void main() {
  for (final location in ['/', '/sonarr', '/torrents', '/servers']) {
    testWidgets('with servers at $location: full matrix, no overflow and '
        'accessible', (tester) async {
      await pumpMatrix(
        tester,
        (v) => shellApp(v, location: location, servers: allServers),
        variants: fullMatrix,
        verify: (v) => expectAccessible(tester),
      );
    });
  }

  testWidgets('without servers: full matrix, no overflow and accessible', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      shellApp,
      variants: fullMatrix,
      verify: (v) => expectAccessible(tester),
    );
  });
}
