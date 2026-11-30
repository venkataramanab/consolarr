// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Indeterminate progress indicators loop forever and ignore reduce-motion.
/// `BusyIndicator` (design_system) is the only place allowed to build one.
/// A determinate indicator (one with a `value:` that is not the literal
/// `null`) does not loop and is fine; `value: null` is indeterminate.
final _constructor = RegExp(
  r'\b(CircularProgressIndicator|LinearProgressIndicator|'
  r'RefreshProgressIndicator|CupertinoActivityIndicator)\s*(\.\w+)?\s*\(',
);

/// A `value:` argument that is anything but a literal `null` (parenthesised or
/// not).
final _determinate = RegExp(r'\bvalue\s*:\s*(?![(\s]*null\b)\S');

/// The call arguments starting at the `(` at [open], up to its match.
String _arguments(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final c = source[i];
    if (c == '(') depth++;
    if (c == ')' && --depth == 0) return source.substring(open, i + 1);
  }
  return source.substring(open);
}

bool _isIdentifierChar(String c) => RegExp(r'[A-Za-z0-9_$]').hasMatch(c);

/// The index after the string literal that opens at [start] (a quote, or the
/// `r` of a raw string): single, double, triple and raw strings, and the
/// code in `${...}` interpolations, which may hold strings of their own.
int _skipString(String s, int start) {
  var i = start;
  final raw = s[i] == 'r';
  if (raw) i++;
  final quote = s[i];
  final triple = s.startsWith(quote * 3, i);
  final closing = triple ? quote * 3 : quote;
  i += closing.length;
  while (i < s.length) {
    if (!raw && s[i] == r'\') {
      i += 2;
    } else if (s.startsWith(closing, i)) {
      return i + closing.length;
    } else if (!triple && s[i] == '\n') {
      return i; // an unterminated single-line string ends with its line
    } else if (!raw && s.startsWith(r'${', i)) {
      i = _skipInterpolation(s, i + 2);
    } else {
      i++;
    }
  }
  return s.length;
}

/// The index after the `}` that closes an interpolation whose body starts at
/// [start].
int _skipInterpolation(String s, int start) {
  var depth = 1;
  var i = start;
  while (i < s.length && depth > 0) {
    final c = s[i];
    if (c == '{') {
      depth++;
      i++;
    } else if (c == '}') {
      depth--;
      i++;
    } else if (c == "'" || c == '"') {
      i = _skipString(s, i);
    } else {
      i++;
    }
  }
  return i;
}

/// [source] without comments, and with the text of every string literal
/// emptied: `value: /* c */ null` reads as `value: null`, a commented-out
/// `value: 0.4` cannot hide an indeterminate indicator, and a `//`, a `)` or a
/// `value:` inside a string (`'see https://x'`) neither eats code nor counts.
String _withoutComments(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final c = source[i];
    if (source.startsWith('//', i)) {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
    } else if (source.startsWith('/*', i)) {
      var depth = 0;
      do {
        if (source.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (source.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      } while (depth > 0 && i < source.length);
      out.write(' ');
    } else if (c == "'" ||
        c == '"' ||
        (c == 'r' &&
            i + 1 < source.length &&
            (source[i + 1] == "'" || source[i + 1] == '"') &&
            (i == 0 || !_isIdentifierChar(source[i - 1])))) {
      i = _skipString(source, i);
      out.write("''");
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// Locations of raw indeterminate indicators in [source].
List<int> rawIndeterminate(String source) {
  final code = _withoutComments(source);
  return [
    for (final m in _constructor.allMatches(code))
      if (!_determinate.hasMatch(_arguments(code, m.end - 1))) m.start,
  ];
}

void main() {
  test(
    'the detector flags indeterminate and spares determinate indicators',
    () {
      expect(rawIndeterminate('const CircularProgressIndicator()'), isNotEmpty);
      expect(
        rawIndeterminate('LinearProgressIndicator(minHeight: 2)'),
        isNotEmpty,
      );
      expect(rawIndeterminate('CupertinoActivityIndicator()'), isNotEmpty);
      expect(
        rawIndeterminate('CircularProgressIndicator(value: 0.4)'),
        isEmpty,
      );
      expect(rawIndeterminate('BusyIndicator(semanticLabel: null)'), isEmpty);
      // A literal null is indeterminate, however it is written.
      for (final src in [
        'CircularProgressIndicator(value: null)',
        'CircularProgressIndicator(value:null)',
        'LinearProgressIndicator(value : null, minHeight: 2)',
        'CircularProgressIndicator(value: (null))',
        'CircularProgressIndicator(value:\n  null,\n)',
        // Comments between the name and the value do not hide the null.
        'CircularProgressIndicator(value: /* c */ null)',
        'CircularProgressIndicator(value: /* a */ /* b */ (null))',
        'CircularProgressIndicator(value: // c\n    null)',
        'CircularProgressIndicator(/* c */ value: null)',
        // A commented-out determinate value does not count.
        'CircularProgressIndicator(/* value: 0.4 */)',
        'CircularProgressIndicator(// value: 0.4\n)',
        // A `//` inside a string is not a comment: it must not eat the `)`.
        "CircularProgressIndicator(semanticsLabel: 'see https://x', "
            'color: null);\nCircularProgressIndicator(value: 0.4);',
        'CircularProgressIndicator(semanticsLabel: "https://x")',
        "CircularProgressIndicator(semanticsLabel: 'a // b')",
        "CircularProgressIndicator(semanticsLabel: r'https://x\\')",
        "CircularProgressIndicator(semanticsLabel: \'\'\'\nhttps://x\n\'\'\')",
        r"CircularProgressIndicator(semanticsLabel: '${a('//')} //')",
        // A `value:` inside a string is text, not an argument.
        "CircularProgressIndicator(semanticsLabel: 'value: 0.4')",
        // A string holding a `)` does not end the arguments early.
        "CircularProgressIndicator(semanticsLabel: ')', value: null)",
      ]) {
        expect(rawIndeterminate(src), isNotEmpty, reason: src);
      }
      // Anything else is a determinate value (a variable may be non-null).
      for (final src in [
        'CircularProgressIndicator(value: progress)',
        'LinearProgressIndicator(value: nullable ?? 0)',
        'CircularProgressIndicator(value: nullCount)',
        'CircularProgressIndicator(value: /* c */ progress)',
        "CircularProgressIndicator(semanticsLabel: 'https://x', value: 0.4)",
      ]) {
        expect(rawIndeterminate(src), isEmpty, reason: src);
      }
    },
  );

  test('no raw indeterminate progress indicator outside design_system', () {
    final root = Directory('../..');
    final offenders = <String>[];
    for (final top in ['apps', 'packages']) {
      for (final entity in Directory(
        '${root.path}/$top',
      ).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final p = entity.path;
        if (p.contains('/design_system/') ||
            p.contains('/test/') ||
            p.contains('/integration_test/') ||
            p.contains('/.dart_tool/') ||
            p.contains('/build/') ||
            p.contains('/generated/')) {
          continue;
        }
        if (rawIndeterminate(entity.readAsStringSync()).isNotEmpty) {
          offenders.add(p);
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'use BusyIndicator from design_system instead',
    );
  });
}
