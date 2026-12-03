// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_section.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shell_support.dart';

void main() {
  final sections = twoSections('/svc');

  test('an unknown, empty or malformed section id is the first section', () {
    expect(sectionIndexForId(sections, 'two'), 1);
    expect(sectionIndexForId(sections, 'one'), 0);
    for (final raw in [
      null,
      '',
      'three',
      'TWO',
      ' two',
      'two ',
      '../two',
      'two/../one',
      '1two',
      'x' * 400,
    ]) {
      expect(sectionIndexForId(sections, raw), 0, reason: '$raw');
    }
  });

  test('the section of a path is the longest matching prefix', () {
    expect(sectionIndexForPath(sections, '/svc'), 0);
    expect(sectionIndexForPath(sections, '/svc/series/3'), 0);
    expect(sectionIndexForPath(sections, '/svc/two'), 1);
    expect(sectionIndexForPath(sections, '/svc/two/detail'), 1);
    // A path that merely starts with the same letters is not in the section.
    expect(sectionIndexForPath(sections, '/svc/twofold'), 0);
    expect(sectionIndexForPath(sections, '/elsewhere'), 0);
    expect(sectionIndexForPath(const [], '/svc'), -1);
  });
}
