// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/presentation/server_form_controller.dart';
import 'package:consolarr/features/servers/presentation/service_kind_info.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

String? _issueText(AppLocalizations l10n, FieldIssue? issue) => switch (issue) {
  null => null,
  FieldIssue.nameRequired => l10n.serverErrorNameRequired,
  FieldIssue.addressRequired => l10n.serverErrorAddressRequired,
  FieldIssue.addressInvalid => l10n.serverErrorAddressInvalid,
  FieldIssue.addressCredentials => l10n.serverErrorAddressCredentials,
  FieldIssue.addressQuery => l10n.serverErrorAddressQuery,
  FieldIssue.addressPort => l10n.serverErrorAddressPort,
  FieldIssue.addressNonAscii => l10n.serverErrorAddressNonAscii,
  FieldIssue.prefixInvalid => l10n.serverErrorPrefixInvalid,
  FieldIssue.headerInvalid => l10n.serverErrorHeaderInvalid,
  FieldIssue.secretsReenter => l10n.serverErrorSecretsReenter,
  FieldIssue.apiKeyRequired => l10n.serverErrorApiKeyRequired,
  FieldIssue.proxyLoginRequired => l10n.serverErrorProxyLoginRequired,
};

// 12px helper/error text fails the contrast guideline on the card tones, so
// the form uses the 15px body styles.
TextStyle? _helperStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium;

TextStyle? _errorStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.error);

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: ConsolarrSpacing.section,
      bottom: ConsolarrSpacing.sm,
    ),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

/// Fields the user sets for the service type picker, name and address.
/// Used by the editor and, in parts, by onboarding.
class ServerFormFields extends StatelessWidget {
  const ServerFormFields({
    required this.controller,
    required this.onRevealChanged,
    this.showKindPicker = true,
    super.key,
  });

  final ServerFormController controller;

  /// Reports every secret field's reveal state (drives the window secure flag).
  final void Function(Object field, bool revealed) onRevealChanged;

  final bool showKindPicker;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final issues = controller.validate();
        final c = controller;
        final keepHint = c.hasStoredSecrets ? l10n.serverSecretKeepHint : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showKindPicker) ...[
              _SectionHeading(l10n.serverSectionService),
              Wrap(
                spacing: ConsolarrSpacing.sm,
                runSpacing: ConsolarrSpacing.sm,
                children: [
                  for (final kind in supportedServiceKinds)
                    ChoiceChip(
                      avatar: Icon(serviceKindIcon(kind), size: 18),
                      label: Text(serviceKindLabel(l10n, kind)),
                      selected: c.kind == kind,
                      // A saved server keeps its service. Its own chip stays
                      // enabled (a disabled chip's label is drawn at 38%,
                      // below 4.5:1) and picks nothing new; the others are
                      // disabled, and the line below says why.
                      onSelected: !c.isEditing
                          ? (_) => c.setKind(kind)
                          : c.kind == kind
                          ? (_) {}
                          : null,
                    ),
                ],
              ),
              if (c.isEditing)
                Padding(
                  padding: const EdgeInsets.only(top: ConsolarrSpacing.sm),
                  child: Text(
                    l10n.serverServiceLockedHelper,
                    style: _helperStyle(context),
                  ),
                ),
              const SizedBox(height: ConsolarrSpacing.md),
            ],
            TextField(
              controller: c.name,
              textInputAction: TextInputAction.next,
              onTap: () => c.touch('name'),
              onChanged: (_) => c.touch('name'),
              decoration: InputDecoration(
                helperStyle: _helperStyle(context),
                errorStyle: _errorStyle(context),
                labelText: l10n.serverFieldName,
                errorText: c.shows('name')
                    ? _issueText(l10n, issues.name)
                    : null,
                errorMaxLines: 4,
                border: const OutlineInputBorder(),
              ),
            ),
            _SectionHeading(l10n.serverSectionAddress),
            TextField(
              controller: c.address,
              // A URL is left to right in every locale; only this field.
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => c.touch('address'),
              decoration: InputDecoration(
                helperStyle: _helperStyle(context),
                errorStyle: _errorStyle(context),
                labelText: l10n.serverFieldAddress,
                hintText: l10n.serverFieldAddressHint,
                errorText: c.shows('address')
                    ? _issueText(l10n, issues.address)
                    : null,
                errorMaxLines: 4,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: ConsolarrSpacing.md),
            TextField(
              controller: c.pathPrefix,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              onChanged: (_) => c.touch('prefix'),
              decoration: InputDecoration(
                helperStyle: _helperStyle(context),
                errorStyle: _errorStyle(context),
                // A widget, not `labelText`, so a long label wraps at large
                // text scales instead of ending in an ellipsis.
                label: Text(l10n.serverFieldPathPrefix, softWrap: true),
                helperText: l10n.serverPathPrefixHelper,
                helperMaxLines: 4,
                errorText: c.shows('prefix')
                    ? _issueText(l10n, issues.prefix)
                    : null,
                errorMaxLines: 4,
                border: const OutlineInputBorder(),
              ),
            ),
            _SectionHeading(l10n.serverSectionAuth),
            // Sonarr and Radarr have one mode (the API key): no chips to pick.
            if (authModesFor(c.kind).length > 1)
              Wrap(
                spacing: ConsolarrSpacing.sm,
                runSpacing: ConsolarrSpacing.sm,
                children: [
                  for (final mode in authModesFor(c.kind))
                    ChoiceChip(
                      label: Text(authModeLabel(l10n, mode)),
                      selected: c.authMode == mode,
                      onSelected: (_) => c.setAuthMode(mode),
                    ),
                ],
              ),
            if (c.hasLegacyArrAuth)
              Padding(
                padding: const EdgeInsets.only(bottom: ConsolarrSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const ExcludeSemantics(
                      child: Icon(Icons.info_outline, size: 20),
                    ),
                    const SizedBox(width: ConsolarrSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.serverLegacyArrAuthNotice(
                          serviceKindLabel(l10n, c.kind),
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            if (c.originChanged)
              Padding(
                padding: const EdgeInsets.only(bottom: ConsolarrSpacing.sm),
                child: Text(
                  issues.secrets != null && c.shows('secrets')
                      ? l10n.serverErrorSecretsReenter
                      : l10n.serverSecretReenterHint,
                  style: issues.secrets != null && c.shows('secrets')
                      ? _errorStyle(context)
                      : Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            const SizedBox(height: ConsolarrSpacing.md),
            if (c.authMode == AuthMode.apiKey)
              SecretTextField(
                label: l10n.serverFieldApiKey,
                showTooltip: l10n.serverSecretShow,
                hideTooltip: l10n.serverSecretHide,
                controller: c.apiKey,
                helperText:
                    keepHint ??
                    (c.kind.isArr
                        ? l10n.serverApiKeyHelper(
                            serviceKindLabel(l10n, c.kind),
                          )
                        : null),
                errorText: c.kind.isArr && c.shows('apiKey')
                    ? _issueText(l10n, issues.apiKey)
                    : null,
                onChanged: (_) => c.touch('apiKey'),
                onRevealChanged: (v) => onRevealChanged(c.apiKey, v),
              ),
            if (c.kind.isArr) ...[
              const SizedBox(height: ConsolarrSpacing.sm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.serverProxyLoginTitle),
                subtitle: Text(
                  l10n.serverProxyLoginHelper(serviceKindLabel(l10n, c.kind)),
                  style: _helperStyle(context),
                ),
                value: c.proxyLogin,
                onChanged: c.setProxyLogin,
              ),
            ],
            if (c.authMode == AuthMode.basic || c.proxyLogin) ...[
              TextField(
                controller: c.username,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                onChanged: (_) => c.touch('proxy'),
                decoration: InputDecoration(
                  helperStyle: _helperStyle(context),
                  errorStyle: _errorStyle(context),
                  labelText: l10n.serverFieldUsername,
                  helperText: keepHint,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: ConsolarrSpacing.md),
              SecretTextField(
                label: l10n.serverFieldPassword,
                showTooltip: l10n.serverSecretShow,
                hideTooltip: l10n.serverSecretHide,
                controller: c.password,
                helperText: keepHint,
                errorText: c.proxyLogin && c.shows('proxy')
                    ? _issueText(l10n, issues.proxyLogin)
                    : null,
                onChanged: (_) => c.touch('proxy'),
                onRevealChanged: (v) => onRevealChanged(c.password, v),
              ),
            ],
            _SectionHeading(l10n.serverSectionHeaders),
            Text(
              l10n.serverHeadersHelper,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (c.shows('headers') && issues.headers != null)
              Padding(
                padding: const EdgeInsets.only(top: ConsolarrSpacing.xs),
                child: Text(
                  _issueText(l10n, issues.headers)!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            for (var i = 0; i < c.headers.length; i++)
              _HeaderRow(
                key: ObjectKey(c.headers[i]),
                field: c.headers[i],
                onRemove: () => c.removeHeader(i),
                onRevealChanged: (v) => onRevealChanged(c.headers[i], v),
                onNameChanged: () => c.touch('headers'),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: c.headers.length >= ServerProfile.maxHeaders
                    ? null
                    : c.addHeader,
                icon: const Icon(Icons.add),
                label: Text(l10n.serverHeaderAdd),
              ),
            ),
            _SectionHeading(l10n.serverSectionSecurity),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.serverCleartextTitle),
              value: c.allowCleartext,
              onChanged: c.setAllowCleartext,
            ),
            if (c.allowCleartext || c.addressIsHttp)
              Padding(
                padding: const EdgeInsets.only(bottom: ConsolarrSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const ExcludeSemantics(
                      child: Icon(Icons.warning_amber_rounded, size: 20),
                    ),
                    const SizedBox(width: ConsolarrSpacing.sm),
                    Expanded(
                      child: Text(
                        c.addressIsHttp && !c.allowCleartext
                            ? l10n.serverCleartextNeeded
                            : l10n.serverCleartextRisk,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.field,
    required this.onRemove,
    required this.onRevealChanged,
    required this.onNameChanged,
    super.key,
  });

  final HeaderField field;
  final VoidCallback onRemove;
  final ValueChanged<bool> onRevealChanged;
  final VoidCallback onNameChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: ConsolarrSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              children: [
                TextField(
                  controller: field.name,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => onNameChanged(),
                  decoration: InputDecoration(
                    helperStyle: _helperStyle(context),
                    errorStyle: _errorStyle(context),
                    labelText: l10n.serverHeaderName,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: ConsolarrSpacing.sm),
                SecretTextField(
                  label: l10n.serverHeaderValue,
                  showTooltip: l10n.serverSecretShow,
                  hideTooltip: l10n.serverSecretHide,
                  controller: field.value,
                  onRevealChanged: onRevealChanged,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.serverHeaderRemove,
            icon: const Icon(Icons.delete_outline),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
