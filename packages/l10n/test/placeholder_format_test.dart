// SPDX-License-Identifier: GPL-3.0-or-later

// One numeral system per locale. An int/num/double placeholder without a
// `format` renders through Dart's `toString` (Western digits even in `ar`), while dates
// and formatted counts follow the locale (Arabic-Indic digits in `ar`). Every
// numeric or date placeholder (int, num, double, DateTime) therefore declares
// a format so all of them localize.
// Values where grouping would change the meaning (ports, ids, resolutions) are
// String placeholders filled through `AppLocalizations.plainInt`.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/src/merge.dart';
import 'l10n_keys_test.dart' show findRepoRoot;

const _formatted = {'int', 'num', 'double', 'DateTime'};

/// `key.placeholder` of every int, num, double or DateTime placeholder in
/// [arb] that has no `format`.
List<String> missingFormats(Map<String, Object?> arb) {
  final missing = <String>[];
  for (final e in arb.entries) {
    if (!e.key.startsWith('@') || e.value is! Map<String, Object?>) continue;
    final placeholders = (e.value! as Map<String, Object?>)['placeholders'];
    if (placeholders is! Map<String, Object?>) continue;
    for (final p in placeholders.entries) {
      final meta = p.value! as Map<String, Object?>;
      if (_formatted.contains(meta['type']) &&
          (meta['format'] as String?)?.isNotEmpty != true) {
        missing.add('${e.key}.${p.key}');
      }
    }
  }
  return missing;
}

void main() {
  test('the check sees every numeric and date type, not only int and num', () {
    Map<String, Object?> arb(String type, [String? format]) => {
      '@k': {
        'placeholders': {
          'p': {'type': type, 'format': ?format},
        },
      },
    };
    for (final type in ['int', 'num', 'double', 'DateTime']) {
      expect(missingFormats(arb(type)), ['@k.p'], reason: type);
      expect(missingFormats(arb(type, '')), ['@k.p'], reason: type);
      expect(missingFormats(arb(type, 'x')), isEmpty, reason: type);
    }
    expect(missingFormats(arb('String')), isEmpty);
  });

  final root = findRepoRoot();
  for (final dir in featureL10nDirs(root)) {
    final feature = dir.parent.path.split('/').last;
    for (final locale in sourceLocales) {
      test(
        '$feature/$locale: numeric and date placeholders declare a format',
        () {
          final arb = readArb(File('${dir.path}/app_$locale.arb'));
          expect(missingFormats(arb), isEmpty);
        },
      );
    }
  }
}
