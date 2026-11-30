// SPDX-License-Identifier: GPL-3.0-or-later

// `resetOnError: true` makes the plugin delete every key and secret when a
// cipher error occurs. It is allowed in exactly one place, the user-confirmed
// "Reset secure storage" path, and nowhere else in `lib/`.
//
// The plugin's own default is `resetOnError: true`, so a bare
// `FlutterSecureStorage()` or `AndroidOptions()` would reset silently. Every
// `FlutterSecureStorage(` construction therefore has to pass `aOptions:` with
// an `AndroidOptions` that sets `resetOnError` explicitly.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _resetOnErrorTrue = RegExp(r'resetOnError\s*:\s*(?!false\b)[^,)\s]+');

String _withoutComments(String source) =>
    source.replaceAll(RegExp(r'//[^\n]*'), '');

/// Lines in [source] that set `resetOnError` to anything but a literal false.
List<String> riskyResetOnError(String source) {
  final code = _withoutComments(source);
  return [
    for (final m in _resetOnErrorTrue.allMatches(code))
      '${'\n'.allMatches(code.substring(0, m.start)).length + 1}: ${m.group(0)}',
  ];
}

/// The text between the parentheses opening at [open], or null if unbalanced.
String? _balanced(String code, int open) {
  var depth = 0;
  for (var i = open; i < code.length; i++) {
    final c = code[i];
    if (c == '(') depth++;
    if (c == ')' && --depth == 0) return code.substring(open + 1, i);
  }
  return null;
}

/// The `aOptions:` argument value in [args], up to the next top level comma.
String? _aOptionsValue(String args) {
  final m = RegExp(r'\baOptions\s*:\s*').firstMatch(args);
  if (m == null) return null;
  var depth = 0;
  for (var i = m.end; i < args.length; i++) {
    final c = args[i];
    if (c == '(') depth++;
    if (c == ')') depth--;
    if (c == ',' && depth == 0) return args.substring(m.end, i).trim();
  }
  return args.substring(m.end).trim();
}

/// Constructions in [source] that would fall back to the plugin default
/// `resetOnError: true`: a `FlutterSecureStorage(` without `aOptions:`, an
/// `aOptions:` that is not an `AndroidOptions(...)` (inline, or a name
/// declared as one in the same file), an `AndroidOptions(` without an explicit
/// `resetOnError:`, and any other `AndroidOptions` constructor or default.
List<String> implicitResetDefaults(String source) {
  final code = _withoutComments(source);
  int lineOf(int offset) =>
      '\n'.allMatches(code.substring(0, offset)).length + 1;
  final issues = <String>[];
  final declared = {
    for (final m in RegExp(
      r'\b(\w+)\s*=\s*(?:const\s+)?AndroidOptions\(',
    ).allMatches(code))
      m[1]!,
  };
  for (final m in RegExp(
    r'(?<![\w.])FlutterSecureStorage\s*(?:\.\s*new\s*)?\(',
  ).allMatches(code)) {
    final args = _balanced(code, m.end - 1) ?? '';
    final value = _aOptionsValue(args);
    final line = lineOf(m.start);
    if (value == null) {
      issues.add('$line: FlutterSecureStorage without aOptions');
    } else if (!value.startsWith(RegExp(r'(?:const\s+)?AndroidOptions\('))) {
      final name = value.split('.').last;
      if (!RegExp(r'^\w+$').hasMatch(name) || !declared.contains(name)) {
        issues.add('$line: aOptions is not an AndroidOptions construction');
      }
    }
  }
  for (final m in RegExp(
    r'\bAndroidOptions\b(\s*\.\s*\w+)?(\s*\()?',
  ).allMatches(code)) {
    final line = lineOf(m.start);
    final before = code.substring(0, m.start);
    if (RegExp(r'(?:class|import)\s+[^;\n]*$')
        .hasMatch(before.split('\n').last)) {
      continue;
    }
    if (m[1] != null) {
      issues.add('$line: AndroidOptions${m[1]!.trim()} is not explicit');
    } else if (m[2] != null) {
      final args = _balanced(code, m.end - 1) ?? '';
      if (!RegExp(r'\bresetOnError\s*:').hasMatch(args)) {
        issues.add('$line: AndroidOptions without resetOnError');
      }
    }
  }
  return issues;
}

void main() {
  test('the guard catches implicit resetOnError defaults', () {
    expect(implicitResetDefaults('FlutterSecureStorage()'), hasLength(1));
    expect(implicitResetDefaults('const FlutterSecureStorage()'), hasLength(1));
    expect(implicitResetDefaults('AndroidOptions()'), hasLength(1));
    expect(
      implicitResetDefaults('AndroidOptions(encryptedSharedPreferences: true)'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults('AndroidOptions.defaultOptions'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults('FlutterSecureStorage(aOptions: opts)'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults('FlutterSecureStorage(aOptions: AndroidOptions())'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults(
        'const o = AndroidOptions(resetOnError: false);\n'
        'FlutterSecureStorage(aOptions: o)\n'
        'FlutterSecureStorage(aOptions: C.o, iOptions: x)\n'
        'FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false))',
      ),
      isEmpty,
    );
    expect(implicitResetDefaults('// FlutterSecureStorage()\nfoo()'), isEmpty);
    // The constructor spelled `.new(` is the same construction.
    expect(implicitResetDefaults('FlutterSecureStorage.new()'), hasLength(1));
    expect(
      implicitResetDefaults('const FlutterSecureStorage . new ()'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults('FlutterSecureStorage.new(aOptions: x)'),
      hasLength(1),
    );
    expect(
      implicitResetDefaults(
        'FlutterSecureStorage.new(aOptions: AndroidOptions(resetOnError: false))',
      ),
      isEmpty,
    );
  });

  test('every FlutterSecureStorage in lib sets resetOnError explicitly', () {
    final hits = <String>[];
    for (final root in [Directory('lib'), Directory('../../packages')]) {
      if (!root.existsSync()) continue;
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.contains('/test/')) continue;
        for (final h in implicitResetDefaults(f.readAsStringSync())) {
          hits.add('${f.path}:$h');
        }
      }
    }
    expect(hits, isEmpty);
  });

  test('the matcher flags true and non-literal values, not false', () {
    expect(riskyResetOnError('AndroidOptions(resetOnError: false)'), isEmpty);
    expect(
      riskyResetOnError('AndroidOptions(resetOnError: true)'),
      hasLength(1),
    );
    expect(
      riskyResetOnError('AndroidOptions(resetOnError:true)'),
      hasLength(1),
    );
    expect(
      riskyResetOnError('AndroidOptions(resetOnError: flag)'),
      hasLength(1),
    );
  });

  test('resetOnError is only enabled in the confirmed reset path', () {
    final roots = [Directory('lib'), Directory('../../packages')];
    final hits = <String>[];
    for (final root in roots) {
      if (!root.existsSync()) continue;
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.contains('/test/')) continue;
        for (final h in riskyResetOnError(f.readAsStringSync())) {
          hits.add('${f.path}:$h');
        }
      }
    }
    expect(hits, [
      'lib/src/storage/flutter_secure_secret_store.dart:${_expectedLine()}',
    ]);
  });
}

String _expectedLine() {
  final src = File('lib/src/storage/flutter_secure_secret_store.dart')
      .readAsStringSync();
  final hit = riskyResetOnError(src).single;
  // Not just "one hit in that file": the one `true` must be the declaration of
  // the reset options, nothing else in the file.
  final line = int.parse(hit.split(':').first);
  expect(src.split('\n')[line - 1], contains('resetAndroidOptions'));
  return hit;
}
