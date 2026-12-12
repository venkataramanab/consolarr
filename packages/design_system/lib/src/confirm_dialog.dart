// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/src/roles_context.dart';
import 'package:material_ui/material_ui.dart';

/// A confirmation for an action that cannot be undone (delete, remove).
///
/// Focus starts on Cancel, so Enter or a stray key press never confirms.
/// The confirm action is drawn in the error colour, and its label must name
/// the action ("Delete"), so the danger is never shown by colour alone.
/// [content] replaces [message] when the dialog needs more than text (for
/// example, options); it pops `true` through [ConfirmDialog.confirm].
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    required this.title,
    required this.cancelLabel,
    required this.confirmLabel,
    this.message,
    this.content,
    this.onConfirm,
    super.key,
  }) : assert(
         message == null || content == null,
         'Give message or content, not both',
       );

  final String title;
  final String? message;
  final Widget? content;
  final String cancelLabel;
  final String confirmLabel;

  /// Called instead of popping `true` when set.
  final VoidCallback? onConfirm;

  /// Closes the dialog with `true`.
  static void confirm(BuildContext context) => Navigator.of(context).pop(true);

  @override
  Widget build(BuildContext context) {
    final error = context.roles.error;
    final body = content ?? (message == null ? null : Text(message!));
    return AlertDialog(
      title: Text(title),
      content: body,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: error,
            overlayColor: error,
          ),
          onPressed: onConfirm ?? () => confirm(context),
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
