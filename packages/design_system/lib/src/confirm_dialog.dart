// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/src/roles_context.dart';
import 'package:material_ui/material_ui.dart';

/// A confirmation for an action that cannot be undone (delete, remove).
///
/// Focus starts on Cancel, so Enter or a stray key press never confirms.
/// The confirm action is drawn in the error colour, and its label must name
/// the action ("Delete"), so the danger is never shown by colour alone.
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    required this.title,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.message,
    super.key,
  });

  final String title;
  final String message;
  final String cancelLabel;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    final error = context.roles.error;
    return AlertDialog(
      // A long warning at large text scrolls instead of being cut off; the
      // actions stay put.
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        TextButton(
          // The press overlay follows the foreground colour.
          style: TextButton.styleFrom(foregroundColor: error),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}

/// Shows a [ConfirmDialog]; true only when the user confirmed. Cancel, the
/// barrier and the back gesture all resolve false.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String cancelLabel,
  required String confirmLabel,
  bool useRootNavigator = true,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: useRootNavigator,
    builder: (context) => ConfirmDialog(
      title: title,
      message: message,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
  return confirmed ?? false;
}
