// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/presentation/metadata_screen.dart';
import 'package:consolarr/features/settings/presentation/settings_screen.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'metadata_support.dart';
import 'screens_support.dart';

/// Tall enough that the whole (lazy) list is built.
const _tall = HarnessVariant(
  size: Size(412, 3200),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

Future<void> _pump(
  WidgetTester tester,
  MetadataHarness h, {
  HarnessVariant v = _tall,
  Widget home = const MetadataScreen(),
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(h.app(v, home));
  await tester.pumpAndSettle();
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

/// The settings page is a lazy list: scroll the target into the built range.
Future<Finder> _see(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  // A lazy list re-estimates its extent while it builds: settle, then make
  // the target fully visible.
  // (Not `pumpAndSettle`: a running spinner never settles.)
  await tester.pump(const Duration(milliseconds: 100));
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 100));
  return target;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(await _see(tester, target));
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(await _see(tester, find.byType(TextField)), text);
  await tester.pump();
}

void main() {
  group('the switch', () {
    testWidgets('is off by default, the token controls are off, nothing is '
        'requested', (tester) async {
      final l10n = await _en();
      final h = MetadataHarness();
      await _pump(tester, h);
      expect(h.screens.base.store.values, isEmpty);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text(l10n.enhancedMetadataLeavesOff), findsOneWidget);
      // Every host is named before anything can be turned on.
      for (final host in MetadataHosts.all) {
        expect(find.textContaining(host, findRichText: true), findsWidgets);
      }
      expect(
        tester
            .widget<ButtonStyleButton>(_button(l10n.enhancedMetadataTestToken))
            .onPressed,
        isNull,
      );
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(h.requests, isEmpty);
    });

    testWidgets('says that off keeps the token and Remove token deletes it', (
      tester,
    ) async {
      final l10n = await _en();
      for (final enabled in [false, true]) {
        final h = MetadataHarness(enabled: enabled, token: tokenCanary());
        await _pump(tester, h);
        expect(find.text(l10n.enhancedMetadataTokenKept), findsOneWidget);
      }
    });

    testWidgets('turning it on stores the choice; no request, no token read', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness();
      await _pump(tester, h);
      await tester.tap(find.text(l10n.enhancedMetadataSwitchTitle));
      await tester.pumpAndSettle();
      expect(
        _container(tester).read(settingsProvider).enhancedMetadata,
        isTrue,
      );
      expect(h.requests, isEmpty);
      expect(find.text(l10n.enhancedMetadataLeavesOff), findsNothing);
      expect(find.text(l10n.enhancedMetadataTokenStatusNone), findsOneWidget);
    });

    testWidgets('a failed write keeps it off', (tester) async {
      final l10n = await _en();
      final store = FailingWriteSettingsStore()..failWrites = true;
      final h = MetadataHarness(store: store);
      await _pump(tester, h);
      await tester.tap(find.text(l10n.enhancedMetadataSwitchTitle));
      await tester.pumpAndSettle();
      expect(
        _container(tester).read(settingsProvider).enhancedMetadata,
        isFalse,
      );
    });
  });

  group('the token', () {
    testWidgets('save stores it under the reserved key, clears the field', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true);
      final t = tokenCanary();
      await _pump(tester, h);
      await _type(tester, '  $t ');
      await _tap(tester, _button(l10n.enhancedMetadataSaveToken));
      await tester.pumpAndSettle();
      expect(await h.secrets.read(TmdbToken.secretKey), t);
      expect(TmdbToken.secretKey, startsWith('app/'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text(l10n.enhancedMetadataTokenStatusSaved), findsOneWidget);
      expect(find.text(l10n.enhancedMetadataTokenSaved), findsOneWidget);
      // Saving makes no request by itself.
      expect(h.requests, isEmpty);
    });

    testWidgets('text that cannot be a token is refused and not stored', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true);
      await _pump(tester, h);
      await _type(tester, 'not a token');
      await _tap(tester, _button(l10n.enhancedMetadataSaveToken));
      await tester.pumpAndSettle();
      expect(find.text(l10n.enhancedMetadataTokenInvalid), findsOneWidget);
      expect(await h.secrets.read(TmdbToken.secretKey), isNull);
      // Test with the same text: refused locally, nothing sent.
      await _tap(tester, _button(l10n.enhancedMetadataTestToken));
      await tester.pumpAndSettle();
      expect(h.requests, isEmpty);
    });

    testWidgets('remove deletes it and the status reads "no token"', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true, token: tokenCanary());
      await _pump(tester, h);
      expect(find.text(l10n.enhancedMetadataTokenStatusSaved), findsOneWidget);
      await _tap(tester, _button(l10n.enhancedMetadataRemoveToken));
      await tester.pumpAndSettle();
      expect(await h.secrets.read(TmdbToken.secretKey), isNull);
      expect(find.text(l10n.enhancedMetadataTokenStatusNone), findsOneWidget);
      expect(_button(l10n.enhancedMetadataRemoveToken), findsNothing);
    });

    testWidgets('the saved token is never shown or put in the field', (
      tester,
    ) async {
      final t = tokenCanary();
      final h = MetadataHarness(enabled: true, token: t);
      await _pump(tester, h);
      expect(find.textContaining(t, findRichText: true), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });

    testWidgets('typed text is masked until the reveal toggle', (tester) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true);
      await _pump(tester, h);
      await _type(tester, tokenCanary());
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await _tap(tester, find.byTooltip(l10n.enhancedMetadataTokenShow));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isFalse,
      );
    });
  });

  group('Test token', () {
    testWidgets('accepted: one GET to the authentication route, the token '
        'only in the header', (tester) async {
      final l10n = await _en();
      final t = tokenCanary();
      final h = MetadataHarness(enabled: true, token: t);
      await _pump(tester, h);
      await _tap(tester, _button(l10n.enhancedMetadataTestToken));
      await tester.pumpAndSettle();
      expect(find.text(l10n.enhancedMetadataTestOk), findsOneWidget);
      final r = h.requests.single;
      expect(r.method, 'GET');
      expect(r.uri.host, MetadataHosts.tmdbApi);
      expect(r.uri.path, '/3/authentication');
      expect(r.headers['Authorization'], 'Bearer $t');
      expect(r.uri.toString(), isNot(contains(t)));
    });

    testWidgets('401: rejected, and the status says so', (tester) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true, token: tokenCanary())
        ..answer = (_) => tmdbJson({'success': false}, 401);
      await _pump(tester, h);
      await _tap(tester, _button(l10n.enhancedMetadataTestToken));
      await tester.pumpAndSettle();
      expect(find.text(l10n.enhancedMetadataTestRejected), findsOneWidget);
      expect(
        find.text(l10n.enhancedMetadataTokenStatusRejected),
        findsOneWidget,
      );
    });

    testWidgets('a server error is "could not be reached", not "rejected"', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness(enabled: true, token: tokenCanary())
        ..answer = (_) => tmdbJson({}, 503);
      await _pump(tester, h);
      await _tap(tester, _button(l10n.enhancedMetadataTestToken));
      await tester.pumpAndSettle();
      expect(find.text(l10n.enhancedMetadataTestUnavailable), findsOneWidget);
      expect(find.text(l10n.enhancedMetadataTokenStatusSaved), findsOneWidget);
    });

    testWidgets('typed text is tested without being saved', (tester) async {
      final l10n = await _en();
      final typed = tokenCanary('t');
      final h = MetadataHarness(enabled: true);
      await _pump(tester, h);
      await _type(tester, typed);
      await _tap(tester, _button(l10n.enhancedMetadataTestToken));
      await tester.pumpAndSettle();
      expect(h.requests.single.headers['Authorization'], 'Bearer $typed');
      expect(await h.secrets.read(TmdbToken.secretKey), isNull);
    });

    testWidgets('with the switch off the button is off and nothing is sent', (
      tester,
    ) async {
      final l10n = await _en();
      final h = MetadataHarness(token: tokenCanary());
      await _pump(tester, h);
      expect(
        tester
            .widget<ButtonStyleButton>(_button(l10n.enhancedMetadataTestToken))
            .onPressed,
        isNull,
      );
      // And the provider refuses even when asked directly.
      final r = await _container(tester)
          .read(tmdbTokenProvider.notifier)
          .test();
      expect(r, TmdbTokenCheck.unavailable);
      expect(h.requests, isEmpty);
    });
  });

  group('the hub row', () {
    Future<void> row(
      WidgetTester tester,
      MetadataHarness h,
      String Function(AppLocalizations) value,
    ) async {
      final l10n = await _en();
      await _pump(tester, h, home: const Scaffold(body: SettingsScreen()));
      await _see(tester, find.text(l10n.settingsEnhancedMetadataRow));
      expect(find.text(value(l10n)), findsWidgets);
    }

    testWidgets(
      'off',
      (tester) =>
          row(tester, MetadataHarness(), (l) => l.enhancedMetadataValueOff),
    );

    testWidgets(
      'on, token needed',
      (tester) => row(
        tester,
        MetadataHarness(enabled: true),
        (l) => l.enhancedMetadataValueNeedsToken,
      ),
    );

    testWidgets(
      'on, token saved',
      (tester) => row(
        tester,
        MetadataHarness(enabled: true, token: tokenCanary()),
        (l) => l.enhancedMetadataValueOn,
      ),
    );

    testWidgets('off does not read the secret store', (tester) async {
      final h = MetadataHarness(token: tokenCanary());
      await _pump(tester, h, home: const Scaffold(body: SettingsScreen()));
      expect(
        h.secrets.reads,
        isEmpty,
        reason: 'the hub must not touch the keystore while the setting is off',
      );
    });
  });

  group('accessible in every state across the full matrix', () {
    Future<void> states(
      WidgetTester tester,
      MetadataHarness Function() make, {
      Future<void> Function(AppLocalizations l10n)? act,
    }) async {
      await pumpMatrix(
        tester,
        (v) => make().app(v, const MetadataScreen()),
        verify: (v) async {
          // The labels of this variant's own language.
          final l10n = await AppLocalizations.delegate.load(v.locale);
          if (act != null) {
            await act(l10n);
            await tester.pumpAndSettle();
          }
          await expectAccessible(tester);
          // The rest of the lazy list, below the first screenful.
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -3000),
          );
          await tester.pumpAndSettle();
          await expectAccessible(tester);
        },
      );
    }

    testWidgets('off', (tester) => states(tester, MetadataHarness.new));

    testWidgets(
      'on, no token',
      (tester) => states(tester, () => MetadataHarness(enabled: true)),
    );

    testWidgets(
      'on, token saved',
      (tester) => states(
        tester,
        () => MetadataHarness(enabled: true, token: tokenCanary()),
      ),
    );

    testWidgets(
      'on, token rejected by TMDB (status)',
      (tester) => states(
        tester,
        () =>
            MetadataHarness(enabled: true, token: tokenCanary())
              ..answer = (_) => tmdbJson({}, 401),
        act: (l10n) async {
          await _tap(tester, _button(l10n.enhancedMetadataTestToken));
        },
      ),
    );

    testWidgets(
      'test accepted',
      (tester) => states(
        tester,
        () => MetadataHarness(enabled: true, token: tokenCanary()),
        act: (l10n) async {
          await _tap(tester, _button(l10n.enhancedMetadataTestToken));
        },
      ),
    );

    testWidgets(
      'test could not reach TMDB',
      (tester) => states(
        tester,
        () =>
            MetadataHarness(enabled: true, token: tokenCanary())
              ..answer = (_) => tmdbJson({}, 500),
        act: (l10n) async {
          await _tap(tester, _button(l10n.enhancedMetadataTestToken));
        },
      ),
    );

    testWidgets(
      'invalid text typed',
      (tester) => states(
        tester,
        () => MetadataHarness(enabled: true),
        act: (l10n) async {
          await _type(tester, 'nope nope nope');
          await _tap(tester, _button(l10n.enhancedMetadataSaveToken));
        },
      ),
    );

    testWidgets(
      'token typed and revealed',
      (tester) => states(
        tester,
        () => MetadataHarness(enabled: true),
        act: (l10n) async {
          await _type(tester, tokenCanary());
          await _tap(tester, find.byTooltip(l10n.enhancedMetadataTokenShow));
        },
      ),
    );

    testWidgets('testing in progress', (tester) async {
      // One request that stays open per variant, released at its end.
      final open = <Completer<ResponseBody>>[];
      addTearDown(() {
        for (final c in open) {
          if (!c.isCompleted) c.complete(tmdbJson({'success': true}));
        }
      });
      await pumpMatrix(
        tester,
        (v) {
          final hold = Completer<ResponseBody>();
          open.add(hold);
          return (MetadataHarness(
            enabled: true,
            token: tokenCanary(),
          )..answer = (_) => hold.future).app(v, const MetadataScreen());
        },
        verify: (v) async {
          final l10n = await AppLocalizations.delegate.load(v.locale);
          await _tap(tester, _button(l10n.enhancedMetadataTestToken));
          await _see(tester, find.text(l10n.enhancedMetadataTesting));
          expect(find.text(l10n.enhancedMetadataTesting), findsWidgets);
          await tester.pump();
          await expectAccessible(tester);
          open.last.complete(tmdbJson({'success': true}));
          await tester.pumpAndSettle();
        },
      );
    });
  });
}
