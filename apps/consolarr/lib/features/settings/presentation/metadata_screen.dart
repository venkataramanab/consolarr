// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/presentation/reveal_tracker.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/presentation/reset_secure_storage.dart';
import 'package:consolarr/features/settings/presentation/settings_page.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// Enhanced metadata (SET-16): the opt-in switch (off by default), the
/// user's own TMDB read access token and a plain statement of what leaves the
/// device. Everything here is explicit: nothing is requested until the switch
/// is on, and the token is requested with only when a series is opened or
/// "Test token" is tapped.
class MetadataScreen extends ConsumerStatefulWidget {
  const MetadataScreen({super.key});

  @override
  ConsumerState<MetadataScreen> createState() => _MetadataScreenState();
}

class _MetadataScreenState extends ConsumerState<MetadataScreen> {
  final _controller = TextEditingController();

  /// Keeps the window secure (no screenshots) while the token is revealed.
  late final RevealTracker _reveal;

  /// A test of the token is running.
  bool _checking = false;

  /// The last test result (cleared when the token changes).
  TmdbTokenCheck? _result;

  /// The typed text cannot be a token.
  bool _invalid = false;

  /// Bumped by every action that makes an older test result stale.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _reveal = RevealTracker(ref.read(secureScreenProvider));
  }

  @override
  void dispose() {
    _reveal.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _say(String message) {
    if (!mounted) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        Directionality.of(context),
      ),
    );
  }

  Future<void> _setEnabled(bool value) async {
    await ref.read(settingsProvider.notifier).setEnhancedMetadata(value);
    if (!mounted) return;
    setState(() {
      _result = null;
      _generation++;
    });
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (TmdbToken.normalize(_controller.text) == null) {
      setState(() => _invalid = true);
      return;
    }
    final text = _controller.text;
    final generation = ++_generation;
    final stored = await ref.read(tmdbTokenProvider.notifier).save(text);
    if (!mounted || generation != _generation) return;
    setState(() {
      _invalid = false;
      _result = null;
      if (stored) _controller.clear();
    });
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          stored
              ? l10n.enhancedMetadataTokenSaved
              : l10n.enhancedMetadataTokenSaveFailed,
        ),
      ),
    );
  }

  Future<void> _remove() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final generation = ++_generation;
    await ref.read(tmdbTokenProvider.notifier).remove();
    if (!mounted || generation != _generation) return;
    setState(() => _result = null);
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.enhancedMetadataTokenRemoved)),
    );
  }

  Future<void> _test() async {
    final l10n = context.l10n;
    final typed = _controller.text.trim();
    if (typed.isNotEmpty && TmdbToken.normalize(typed) == null) {
      setState(() => _invalid = true);
      return;
    }
    final generation = ++_generation;
    setState(() {
      _invalid = false;
      _checking = true;
      _result = null;
    });
    _say(l10n.enhancedMetadataTesting);
    final result = await ref
        .read(tmdbTokenProvider.notifier)
        .test(typed: typed.isEmpty ? null : typed);
    if (!mounted || generation != _generation) return;
    setState(() {
      _checking = false;
      _result = result;
    });
    _say(_resultText(l10n, result));
  }

  Future<void> _openHelp() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opened = await ref
        .read(externalActionsProvider)
        .openHttps(ExternalHosts.tmdbTokenHelp);
    if (!opened && mounted) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.aboutOpenFailed)));
    }
  }

  static String _resultText(AppLocalizations l10n, TmdbTokenCheck result) =>
      switch (result) {
        TmdbTokenCheck.ok => l10n.enhancedMetadataTestOk,
        TmdbTokenCheck.rejected => l10n.enhancedMetadataTestRejected,
        TmdbTokenCheck.unavailable => l10n.enhancedMetadataTestUnavailable,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final roles = context.roles;
    final enabled = ref.watch(
      settingsProvider.select((s) => s.enhancedMetadata),
    );
    // The token's status is read only now, when this screen is opened.
    final status = ref.watch(tmdbTokenProvider).value ?? TmdbTokenStatus.none;
    final hasSaved = status != TmdbTokenStatus.none;
    final typed = _controller.text.trim().isNotEmpty;
    final canTest = enabled && !_checking && (hasSaved || typed);

    final statusText = switch (status) {
      TmdbTokenStatus.none => l10n.enhancedMetadataTokenStatusNone,
      TmdbTokenStatus.saved => l10n.enhancedMetadataTokenStatusSaved,
      TmdbTokenStatus.rejected => l10n.enhancedMetadataTokenStatusRejected,
    };

    return SettingsPage(
      title: l10n.enhancedMetadataTitle,
      screen: ScreenName.settingsMetadata,
      children: [
        const SecureStorageUnavailableBanner(),
        SettingsSection(
          title: l10n.settingsEnhancedMetadataRow,
          children: [
            SwitchRow(
              title: l10n.enhancedMetadataSwitchTitle,
              subtitle: l10n.enhancedMetadataSwitchSubtitle,
              icon: Icons.cloud_outlined,
              value: enabled,
              onChanged: _setEnabled,
            ),
          ],
        ),
        _Heading(l10n.enhancedMetadataLeavesHeading),
        if (!enabled) _Paragraph(l10n.enhancedMetadataLeavesOff),
        _Paragraph(
          l10n.enhancedMetadataLeavesImages(
            MetadataHosts.tmdbImages,
            MetadataHosts.tvdbArtwork,
          ),
        ),
        _Paragraph(l10n.enhancedMetadataLeavesApi(MetadataHosts.tmdbApi)),
        _Paragraph(l10n.enhancedMetadataLeavesNever),
        const SizedBox(height: ConsolarrSpacing.md),
        _Heading(l10n.enhancedMetadataTokenHeading),
        _Paragraph(l10n.enhancedMetadataTokenKept),
        SecretTextField(
          label: l10n.enhancedMetadataTokenLabel,
          showTooltip: l10n.enhancedMetadataTokenShow,
          hideTooltip: l10n.enhancedMetadataTokenHide,
          controller: _controller,
          enabled: enabled,
          onRevealChanged: (v) => _reveal.update(this, v),
          helperText: l10n.enhancedMetadataTokenHelper(MetadataHosts.tmdbApi),
          errorText: _invalid ? l10n.enhancedMetadataTokenInvalid : null,
          onChanged: (_) => setState(() {
            _invalid = false;
            _result = null;
          }),
        ),
        const SizedBox(height: ConsolarrSpacing.sm),
        Text(
          statusText,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: status == TmdbTokenStatus.rejected
                ? theme.colorScheme.error
                : roles.textSecondary,
          ),
        ),
        const SizedBox(height: ConsolarrSpacing.md),
        Wrap(
          spacing: ConsolarrSpacing.sm,
          runSpacing: ConsolarrSpacing.sm,
          children: [
            FilledButton(
              onPressed: enabled && typed ? _save : null,
              child: Text(l10n.enhancedMetadataSaveToken),
            ),
            OutlinedButton(
              onPressed: canTest ? _test : null,
              child: Text(l10n.enhancedMetadataTestToken),
            ),
            if (hasSaved)
              TextButton(
                onPressed: _remove,
                child: Text(l10n.enhancedMetadataRemoveToken),
              ),
          ],
        ),
        Semantics(
          liveRegion: true,
          container: true,
          child: _checking
              ? Padding(
                  padding: const EdgeInsets.only(top: ConsolarrSpacing.md),
                  child: Row(
                    children: [
                      BusyIndicator(semanticLabel: null, size: 20),
                      const SizedBox(width: ConsolarrSpacing.sm),
                      Expanded(child: Text(l10n.enhancedMetadataTesting)),
                    ],
                  ),
                )
              : _result == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: ConsolarrSpacing.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          _result == TmdbTokenCheck.ok
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          color: _result == TmdbTokenCheck.ok
                              ? null
                              : theme.colorScheme.error,
                        ),
                      ),
                      const SizedBox(width: ConsolarrSpacing.sm),
                      Expanded(child: Text(_resultText(l10n, _result!))),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: ConsolarrSpacing.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _openHelp,
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(l10n.enhancedMetadataHelpLink),
          ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: ConsolarrSpacing.sm),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: ConsolarrSpacing.sm),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}
