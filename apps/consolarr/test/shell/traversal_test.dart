// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// What a screen reader announces, in traversal order.
List<String> _announced(WidgetTester tester) {
  final out = <String>[];
  void walk(SemanticsNode node) {
    for (final text in [node.label, node.tooltip]) {
      if (text.isNotEmpty) out.add(text);
    }
    for (final child in node.debugListChildrenInOrder(
      DebugSemanticsDumpOrder.traversalOrder,
    )) {
      walk(child);
    }
  }

  var root = tester.getSemantics(menuButton);
  while (root.parent != null) {
    root = root.parent!;
  }
  walk(root);
  return out;
}

void main() {
  testWidgets('traversal: top bar with the menu button first, then the '
      'content, then the bottom bar', (tester) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, location: '/torrents', servers: allServers),
    );
    await tester.pumpAndSettle();
    final order = _announced(tester);
    final menu = order.indexOf('Open menu');
    final title = order.indexOf('Screen torrents');
    final content = order.indexWhere((t) => t.startsWith('Row 0 '));
    final limits = order.indexOf('Limits');
    final add = order.indexOf('Add');
    expect([menu, title, content, limits, add], everyElement(isNonNegative));
    expect(menu, lessThan(title), reason: 'the menu button leads the bar');
    expect(title, lessThan(content));
    expect(content, lessThan(limits));
    expect(limits, lessThan(add));
    handle.dispose();
  });

  testWidgets('the bar actions are announced as buttons, never selected', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(phone, location: '/torrents', servers: allServers),
    );
    await tester.pumpAndSettle();
    for (final label in ['Limits', 'Add']) {
      final node = tester.getSemantics(find.text(label));
      expect(node.flagsCollection.isButton, isTrue, reason: label);
      expect(node.flagsCollection.isSelected.name, isNot('isTrue'));
      expect(node.rect.height, greaterThanOrEqualTo(48), reason: label);
      expect(node.rect.width, greaterThanOrEqualTo(48), reason: label);
    }
    handle.dispose();
  });
}
