// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/shared/errors/connection_error_message.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// What the user chose in the delete movie dialog.
typedef DeleteMovieChoice = ({bool deleteFiles, bool addImportExclusion});

/// Opens the destructive confirm for deleting [movie] from Radarr.
///
/// Both options (delete the files, add an import list exclusion) start off
/// and say what they do in words. Focus starts on Cancel; Delete is drawn
/// in the error colour. [onConfirm] deletes and returns null on success or
/// the [AppError]; while it runs nothing can be pressed (no double submit),
/// and after a failure the reason is shown and Delete retries with the same
/// choices. Resolves to true once deleted.
Future<bool> showDeleteMovieDialog({
  required BuildContext context,
  required RadarrMovie movie,
  required Future<AppError?> Function(DeleteMovieChoice choice) onConfirm,
}) async {
  final deleted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        _DeleteMovieDialog(movie: movie, onConfirm: onConfirm),
  );
  return deleted ?? false;
}

class _DeleteMovieDialog extends StatefulWidget {
  const _DeleteMovieDialog({required this.movie, required this.onConfirm});

  final RadarrMovie movie;
  final Future<AppError?> Function(DeleteMovieChoice choice) onConfirm;

  @override
  State<_DeleteMovieDialog> createState() => _DeleteMovieDialogState();
}

class _DeleteMovieDialogState extends State<_DeleteMovieDialog> {
  bool _deleteFiles = false;
  bool _exclusion = false;
  bool _busy = false;
  AppError? _error;

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    AppError? error;
    try {
      error = await widget.onConfirm((
        deleteFiles: _deleteFiles,
        addImportExclusion: _exclusion,
      ));
    } on AppError catch (thrown) {
      error = thrown;
    } on Object {
      // Never left busy: the dialog cannot be closed while it is.
      error = const AppError(
        ErrorCategory.parseError,
        debugDetail: 'delete failed unexpectedly',
      );
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final roles = context.roles;
    final error = _error;
    final message = switch (error) {
      null => null,
      RadarrServerSwitchedError() => ErrorMessage(
        message: l10n.radarrDeleteMovieServerChanged,
        hint: l10n.radarrDeleteMovieServerChangedHint,
      ),
      _ => connectionErrorMessage(l10n, error, kind: ServiceKind.radarr),
    };
    // While deleting, Back cannot close the dialog: the request is under
    // way and its outcome (success or the reason it failed) must be shown.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(l10n.radarrDeleteMovieTitle(widget.movie.title)),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.radarrDeleteMovieBody),
            const SizedBox(height: ConsolarrSpacing.sm),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.radarrDeleteMovieFiles),
              subtitle: Text(l10n.radarrDeleteMovieFilesDetail),
              value: _deleteFiles,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _deleteFiles = v ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.radarrDeleteMovieExclusion),
              subtitle: Text(l10n.radarrDeleteMovieExclusionDetail),
              value: _exclusion,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _exclusion = v ?? false),
            ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: ConsolarrSpacing.md),
                child: Semantics(
                  liveRegion: true,
                  label: l10n.radarrDeletingMovie,
                  child: Row(
                    children: [
                      const BusyIndicator(semanticLabel: null),
                      const SizedBox(width: ConsolarrSpacing.sm),
                      Flexible(child: Text(l10n.radarrDeletingMovie)),
                    ],
                  ),
                ),
              ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: ConsolarrSpacing.md),
                child: Semantics(
                  liveRegion: true,
                  container: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.radarrDeleteMovieFailed,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: roles.error,
                        ),
                      ),
                      Text(message.message),
                      Text(message.hint),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(l10n.radarrCancel),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: roles.error,
              overlayColor: roles.error,
            ),
            onPressed: _busy ? null : _confirm,
            child: Text(l10n.radarrDeleteMovieConfirm),
          ),
        ],
      ),
    );
  }
}
