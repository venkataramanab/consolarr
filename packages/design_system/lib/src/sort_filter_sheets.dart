// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:design_system/src/glass_sheet.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/settings_rows.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:material_ui/material_ui.dart';

/// One way to sort a list: a [key] the feature understands and its [label].
@immutable
class SortOption<K> {
  const SortOption({required this.key, required this.label});

  final K key;
  final String label;
}

/// Content of a sort sheet: the options (one selected), the direction and an
/// explicit "save as default" switch (defaults are saved only on request).
/// Put it in [showGlassSheet] (the sheet supplies the title bar; [title]
/// names the group for screen readers and is shown when [showTitle]).
///
/// ```dart
/// showGlassSheet<void>(
///   context: context,
///   title: l10n.sortTitle,
///   closeLabel: l10n.commonClose,
///   builder: (context) => SortSheet<MySort>(
///     title: l10n.sortTitle,
///     options: [SortOption(key: MySort.title, label: l10n.sortByTitle)],
///     selected: current,
///     ascending: true,
///     ascendingLabel: l10n.ascending,
///     descendingLabel: l10n.descending,
///     saveAsDefaultLabel: l10n.saveAsDefault,
///     applyLabel: l10n.apply,
///     onApply: (key, ascending, saveAsDefault) { /* ... */ },
///   ),
/// );
/// ```
class SortSheet<K> extends StatefulWidget {
  const SortSheet({
    required this.title,
    required this.options,
    required this.selected,
    required this.ascending,
    required this.ascendingLabel,
    required this.descendingLabel,
    required this.saveAsDefaultLabel,
    required this.applyLabel,
    required this.onApply,
    this.showTitle = false,
    this.saveAsDefault = false,
    this.scrollController,
    this.discardPrompt,
    super.key,
  });

  final String title;
  final List<SortOption<K>> options;
  final K selected;
  final bool ascending;
  final String ascendingLabel;
  final String descendingLabel;
  final String saveAsDefaultLabel;
  final String applyLabel;
  final void Function(K key, bool ascending, bool saveAsDefault) onApply;

  /// Show [title] as a heading inside the content.
  final bool showTitle;

  /// Initial state of the "save as default" switch.
  final bool saveAsDefault;

  /// The sheet's scroll controller (from [showGlassSheet]'s `scrollBuilder`).
  /// Given, the options scroll and Apply is pinned below them when the sheet
  /// is tall enough (a short sheet scrolls Apply after the last row);
  /// omitted, everything is one plain column.
  final ScrollController? scrollController;

  /// When set, closing the sheet with unapplied choices first asks this
  /// "Discard changes?" question.
  final DiscardPrompt? discardPrompt;

  @override
  State<SortSheet<K>> createState() => _SortSheetState<K>();
}

class _SortSheetState<K> extends State<SortSheet<K>> with _DiscardGuard {
  late K _key = widget.selected;
  late bool _ascending = widget.ascending;
  late bool _save = widget.saveAsDefault;

  @override
  DiscardPrompt? get _prompt => widget.discardPrompt;

  @override
  bool get _isDirty =>
      _key != widget.selected ||
      _ascending != widget.ascending ||
      _save != widget.saveAsDefault;

  void _edit(VoidCallback change) {
    setState(change);
    _reportDirty();
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final touch = TouchTargets.of(context).minimum;
    return _SheetFrame(
      title: widget.title,
      controller: widget.scrollController,
      applyLabel: widget.applyLabel,
      onApply: () => widget.onApply(_key, _ascending, _save),
      children: [
        if (widget.showTitle)
          Semantics(
            header: true,
            child: Text(widget.title, style: theme.textTheme.titleMedium),
          ),
        for (final o in widget.options)
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: o.key == _key,
            button: true,
            label: o.label,
            excludeSemantics: true,
            onTap: () => _edit(() => _key = o.key),
            child: InkWell(
              onTap: () => _edit(() => _key = o.key),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: touch),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(o.label, style: theme.textTheme.bodyLarge),
                    ),
                    const SizedBox(width: ConsolarrSpacing.md),
                    Icon(
                      o.key == _key
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: o.key == _key ? roles.accent : roles.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: ConsolarrSpacing.md),
        SegmentedButton<bool>(
          showSelectedIcon: true,
          style: SegmentedButton.styleFrom(minimumSize: Size(0, touch)),
          segments: [
            ButtonSegment(
              value: true,
              label: Text(widget.ascendingLabel),
              icon: const Icon(Icons.arrow_upward),
            ),
            ButtonSegment(
              value: false,
              label: Text(widget.descendingLabel),
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
          selected: {_ascending},
          onSelectionChanged: (s) => _edit(() => _ascending = s.first),
        ),
        const SizedBox(height: ConsolarrSpacing.sm),
        SwitchRow(
          title: widget.saveAsDefaultLabel,
          value: _save,
          onChanged: (v) => _edit(() => _save = v),
        ),
      ],
    );
  }
}

/// Lays out sheet content with an Apply button ([applyLabel], [onApply]).
/// Inline (no [controller]) it is one plain column. Inside a [showGlassSheet]
/// `scrollBuilder` it scrolls on the sheet's controller, and the Apply footer
/// clears the system bar and gesture zone: pinned below the content while
/// that leaves at least two rows of it visible, otherwise (landscape, large
/// text) scrolled with the content after the last row, so nothing is ever
/// out of reach under it.
class _SheetFrame extends StatefulWidget {
  const _SheetFrame({
    required this.title,
    required this.controller,
    required this.children,
    required this.applyLabel,
    required this.onApply,
  });

  final String title;
  final ScrollController? controller;
  final List<Widget> children;
  final String applyLabel;
  final VoidCallback onApply;

  @override
  State<_SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<_SheetFrame> {
  /// The footer moves in and out of the scroll view as the sheet's height
  /// changes; keyed, it is moved rather than rebuilt, so Apply keeps its
  /// keyboard focus.
  final _footerKey = GlobalKey();

  /// The largest horizontal padding a [FilledButton] puts around its label
  /// (Material 3, at the default text size; it shrinks as text grows). Using
  /// the largest leaves the least room, so the estimate is never too short.
  static const _buttonPadding = 24.0;

  /// The footer's height at this width and text size: the Apply label is
  /// laid out with the button's text style and the context's [TextScaler]
  /// (linear or not), so a label that wraps at large text is counted.
  double _footerHeight(BuildContext context, double width, double touch) {
    final theme = Theme.of(context);
    final style =
        theme.filledButtonTheme.style?.textStyle?.resolve(const {}) ??
        theme.textTheme.labelLarge;
    final painter = TextPainter(
      text: TextSpan(text: widget.applyLabel, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    )..layout(maxWidth: math.max(0, width - 2 * _buttonPadding));
    final button = math.max(touch, painter.height);
    painter.dispose();
    return button + 2 * ConsolarrSpacing.md + glassSheetBottomInset(context);
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final scrolling = widget.controller;
    final touch = TouchTargets.of(context).minimum;
    final footer = FilledButton(
      style: FilledButton.styleFrom(minimumSize: Size(0, touch)),
      onPressed: widget.onApply,
      child: Text(widget.applyLabel),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.title,
      child: scrolling == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...widget.children,
                const SizedBox(height: ConsolarrSpacing.md),
                footer,
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                const bodyPadding = EdgeInsets.fromLTRB(
                  ConsolarrSpacing.lg,
                  ConsolarrSpacing.sm,
                  ConsolarrSpacing.lg,
                  ConsolarrSpacing.md,
                );
                final footerBox = DecoratedBox(
                  key: _footerKey,
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: roles.track)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      ConsolarrSpacing.lg,
                      ConsolarrSpacing.md,
                      ConsolarrSpacing.lg,
                      ConsolarrSpacing.md + glassSheetBottomInset(context),
                    ),
                    child: footer,
                  ),
                );
                // A pinned footer needs room left above it for at least two
                // rows of content. On a short sheet (landscape, large text)
                // it would leave the list no height at all, with "Save as
                // default" out of reach under it: the footer then scrolls
                // with the content, after the last row.
                final footerHeight = _footerHeight(
                  context,
                  constraints.maxWidth - 2 * ConsolarrSpacing.lg,
                  touch,
                );
                final pinned =
                    constraints.maxHeight - footerHeight >= 2 * touch;
                // One scroll view, always at the same place in the tree:
                // dragging the sheet changes its height and so where the
                // footer goes, and a scroll view rebuilt mid-drag would lose
                // its position and let go of the sheet's drag.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        controller: scrolling,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: bodyPadding,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: widget.children,
                              ),
                            ),
                            if (!pinned) footerBox,
                          ],
                        ),
                      ),
                    ),
                    if (pinned) footerBox,
                  ],
                );
              },
            ),
    );
  }
}

/// Reports a sheet's unapplied edits to the enclosing [GlassSheet].
mixin _DiscardGuard<T extends StatefulWidget> on State<T> {
  GlassSheetGuard? _sheetGuard;

  DiscardPrompt? get _prompt;
  bool get _isDirty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sheetGuard = GlassSheetScope.maybeOf(context);
  }

  /// Call after every edit (inside or right after `setState`).
  void _reportDirty() {
    final prompt = _prompt;
    if (prompt == null) return;
    _sheetGuard?.update(
      dirty: _isDirty,
      confirm: () => confirmDiscard(context, prompt),
    );
  }

  @override
  void dispose() {
    _sheetGuard?.clear();
    super.dispose();
  }
}

/// One selectable value of a [FilterSection].
@immutable
class FilterChoice {
  const FilterChoice({required this.id, required this.label});

  final String id;
  final String label;
}

/// Alias of [FilterChoice]: the name the stand-in filter sheets used.
typedef FilterChipOption = FilterChoice;

/// A group of chips: pick one ([multiSelect] false) or several.
@immutable
class FilterSection {
  const FilterSection({
    required this.id,
    required this.label,
    required this.chips,
    this.multiSelect = true,
  });

  final String id;
  final String label;
  final List<FilterChoice> chips;
  final bool multiSelect;
}

/// The chosen chip ids per section id. Immutable.
@immutable
class FilterSelection {
  const FilterSelection([this._byId = const {}]);

  final Map<String, Set<String>> _byId;

  /// No filter.
  static const FilterSelection empty = FilterSelection();

  /// The chips chosen in [sectionId].
  Set<String> of(String sectionId) => _byId[sectionId] ?? const {};

  /// Chips chosen across all sections: the "active filters" count.
  int get count => _byId.values.fold(0, (n, s) => n + s.length);

  bool get isEmpty => count == 0;

  /// A copy with [chipId] of [section] toggled (single-select sections
  /// replace their choice).
  FilterSelection toggled(FilterSection section, String chipId) {
    final current = {...of(section.id)};
    if (current.contains(chipId)) {
      current.remove(chipId);
    } else if (section.multiSelect) {
      current.add(chipId);
    } else {
      current
        ..clear()
        ..add(chipId);
    }
    return FilterSelection({
      for (final e in _byId.entries)
        if (e.key != section.id) e.key: e.value,
      if (current.isNotEmpty) section.id: current,
    });
  }

  @override
  bool operator ==(Object other) =>
      other is FilterSelection &&
      other._byId.length == _byId.length &&
      _byId.entries.every((e) {
        final o = other._byId[e.key];
        return o != null &&
            o.length == e.value.length &&
            o.containsAll(e.value);
      });

  @override
  int get hashCode => Object.hashAllUnordered(
    _byId.entries.map(
      (e) => Object.hash(e.key, Object.hashAllUnordered(e.value)),
    ),
  );
}

/// Content of a filter sheet: sections of chips, the active-filter count,
/// "clear all", an explicit "save as default" switch and Apply. Put it in
/// [showGlassSheet].
///
/// ```dart
/// showGlassSheet<void>(
///   context: context,
///   title: l10n.filterTitle,
///   closeLabel: l10n.commonClose,
///   builder: (context) => FilterSheet(
///     title: l10n.filterTitle,
///     sections: [
///       FilterSection(
///         id: 'status',
///         label: l10n.status,
///         multiSelect: false,
///         chips: [FilterChoice(id: 'ended', label: l10n.ended)],
///       ),
///     ],
///     activeCount: selection.count,
///     selection: selection,
///     clearAllLabel: l10n.clearAll,
///     saveAsDefaultLabel: l10n.saveAsDefault,
///     applyLabel: l10n.apply,
///     onApply: (selection, saveAsDefault) { /* ... */ },
///     onClear: () { /* ... */ },
///   ),
/// );
/// ```
///
/// [activeCount] is the number of filters currently applied to the list
/// (shown beside the title and spoken as [activeCountLabel]); [selection] is
/// the initial chip state. The sheet edits a draft; nothing changes until
/// [onApply]. "Clear all" empties the draft and calls [onClear].
class FilterSheet extends StatefulWidget {
  const FilterSheet({
    required this.title,
    required this.sections,
    required this.activeCount,
    required this.clearAllLabel,
    required this.saveAsDefaultLabel,
    required this.applyLabel,
    required this.onApply,
    required this.onClear,
    this.selection = FilterSelection.empty,
    this.activeCountLabel,
    this.saveAsDefault = false,
    this.scrollController,
    this.discardPrompt,
    super.key,
  });

  final String title;
  final List<FilterSection> sections;
  final int activeCount;
  final String clearAllLabel;
  final String saveAsDefaultLabel;
  final String applyLabel;
  final void Function(FilterSelection selection, bool saveAsDefault) onApply;
  final VoidCallback onClear;

  /// The applied selection the draft starts from.
  final FilterSelection selection;

  /// Localized, plural-aware text for [activeCount] ("3 filters active");
  /// defaults to the bare number.
  final String? activeCountLabel;
  final bool saveAsDefault;

  /// The sheet's scroll controller (see [SortSheet.scrollController]).
  final ScrollController? scrollController;

  /// When set, closing with unapplied choices asks this question first.
  final DiscardPrompt? discardPrompt;

  @override
  State<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<FilterSheet> with _DiscardGuard {
  late FilterSelection _draft = widget.selection;
  late bool _save = widget.saveAsDefault;

  @override
  DiscardPrompt? get _prompt => widget.discardPrompt;

  @override
  bool get _isDirty =>
      _draft != widget.selection || _save != widget.saveAsDefault;

  void _edit(VoidCallback change) {
    setState(change);
    _reportDirty();
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final touch = TouchTargets.of(context).minimum;
    final countText =
        widget.activeCountLabel ??
        MaterialLocalizations.of(context).formatDecimal(widget.activeCount);
    return _SheetFrame(
      title: widget.title,
      controller: widget.scrollController,
      applyLabel: widget.applyLabel,
      onApply: () => widget.onApply(_draft, _save),
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                label: countText,
                excludeSemantics: true,
                child: Row(
                  children: [
                    if (widget.activeCount > 0)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: roles.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: ConsolarrSpacing.sm,
                            vertical: ConsolarrSpacing.xxs,
                          ),
                          child: Text(
                            MaterialLocalizations.of(context)
                                .formatDecimal(widget.activeCount),
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: roles.onAccent,
                            ),
                          ),
                        ),
                      ),
                    if (widget.activeCount > 0 &&
                        widget.activeCountLabel != null) ...[
                      const SizedBox(width: ConsolarrSpacing.sm),
                      Flexible(
                        child: Text(
                          widget.activeCountLabel!,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: Size(touch, touch)),
              onPressed: () {
                _edit(() => _draft = FilterSelection.empty);
                widget.onClear();
              },
              child: Text(widget.clearAllLabel),
            ),
          ],
        ),
        for (final section in widget.sections) ...[
          const SizedBox(height: ConsolarrSpacing.md),
          Semantics(
            header: true,
            child: Text(section.label, style: theme.textTheme.labelLarge),
          ),
          const SizedBox(height: ConsolarrSpacing.sm),
          Wrap(
            spacing: ConsolarrSpacing.sm,
            runSpacing: ConsolarrSpacing.sm,
            children: [
              for (final chip in section.chips)
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: touch),
                  child: FilterChip(
                    label: Text(chip.label),
                    selected: _draft.of(section.id).contains(chip.id),
                    showCheckmark: true,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) =>
                        _edit(() => _draft = _draft.toggled(section, chip.id)),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: ConsolarrSpacing.md),
        SwitchRow(
          title: widget.saveAsDefaultLabel,
          value: _save,
          onChanged: (v) => _edit(() => _save = v),
        ),
      ],
    );
  }
}
