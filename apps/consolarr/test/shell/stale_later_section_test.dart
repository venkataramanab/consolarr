// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

late GoRouter _router;

/// Two sections; the second has a child page.
List<AppSection> _sections() {
  final base = twoSections('/sonarr');
  final two = base[1];
  return [
    base[0],
    AppSection(
      id: two.id,
      path: two.path,
      icon: two.icon,
      selectedIcon: two.selectedIcon,
      label: two.label,
      builder: two.builder,
      children: [
        GoRoute(
          path: 'deep',
          builder: (context, state) => stubScreen('Deep two'),
        ),
      ],
    ),
  ];
}

/// After a profile switch, a link straight into a later section shows its
/// root, which holds nothing of the earlier profile: a page pushed there must
/// survive leaving the section and coming back.
void main() {
  testWidgets('entering a later section by a link after a profile switch '
      'keeps a page pushed under the new profile', (tester) async {
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/sonarr',
        servers: allServers,
        destinations: stubDestinations(sections: {'sonarr': _sections()}),
        onRouter: (r) => _router = r,
        overrides: [routerProvider.overrideWith((ref) => _router)],
      ),
    );
    await tester.pumpAndSettle();
    _router.go('/');
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.read(profileEpochProvider.notifier).bump();
    await tester.pumpAndSettle();

    _router.go('/sonarr/two');
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/two');

    unawaited(_router.push<void>('/sonarr/two/deep'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section one'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/two/deep');
    expect(find.text('Deep two'), findsWidgets);
  });
}
