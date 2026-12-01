// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Shell-provided chrome that screens inside a branch pick up automatically:
/// the menu button that opens the navigation drawer ([leading]) and the
/// server switcher button (NAV-02). `FloatingTopBarScaffold` renders [leading]
/// before the title and prepends [switcher] to its actions.
///
/// A screen pumped without the shell sees neither, so its tests and goldens
/// do not change.
class ShellChrome extends InheritedWidget {
  const ShellChrome({
    required this.switcher,
    required super.child,
    this.leading,
    super.key,
  });

  final Widget? switcher;

  /// The menu button.
  final Widget? leading;

  static ShellChrome? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellChrome>();

  @override
  bool updateShouldNotify(ShellChrome oldWidget) =>
      oldWidget.switcher != switcher || oldWidget.leading != leading;
}
