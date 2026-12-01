// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';

/// The "Discard changes?" question of a sort or filter sheet, in the current
/// language. Patterns: dismissing a sheet with unapplied choices asks first
/// (see `docs/patterns.md`, section 9).
DiscardPrompt discardPromptFor(AppLocalizations l10n) => DiscardPrompt(
  title: l10n.sheetDiscardTitle,
  message: l10n.sheetDiscardMessage,
  discardLabel: l10n.sheetDiscardConfirm,
  keepEditingLabel: l10n.sheetKeepEditing,
);
