// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show ImageFilter;

import 'package:design_system/src/blur_levels.dart';
import 'package:design_system/src/color_roles.dart';
import 'package:design_system/src/effects.dart';
import 'package:design_system/src/motion.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

/// The two heights of a [showGlassSheet]: a peek (about half the screen) and
/// the full height. The user drags between them; the handle also toggles
/// them for anyone who cannot drag.
@immutable
class GlassSheetDetents {
  const GlassSheetDetents({
    this.peekFraction = 0.5,
    this.fullFraction = 0.92,
    this.initialFull = false,
  }) : assert(
         peekFraction > 0 && peekFraction <= fullFraction && fullFraction <= 1,
       );

  /// A sheet that only has its full height.
  const GlassSheetDetents.fullOnly() : this(peekFraction: 0.92);

  /// Opens at the peek detent (about half the screen).
  static const GlassSheetDetents peek = GlassSheetDetents();

  /// Opens at the full detent.
  static const GlassSheetDetents full = GlassSheetDetents(initialFull: true);

  /// Fraction of the screen height at the peek detent.
  final double peekFraction;

  /// Fraction of the screen height at the full detent.
  final double fullFraction;

  /// Open at [fullFraction] instead of [peekFraction].
  final bool initialFull;

  /// Whether there is nothing to toggle between.
  bool get isSingle => peekFraction >= fullFraction;
}

/// Shows a bottom sheet with Consolarr's conventions (NAV-11): a visible
/// drag handle plus a close button, peek/full detents, keyboard-safe, never
/// traps focus (Escape and the close button always dismiss it), frosted glass
/// with a solid fallback under reduced transparency or on low-end devices,
/// and a short interruptible rise that is skipped under reduced motion.
///
/// Parameters are already-localized strings; the design system has no l10n.
///
/// ```dart
/// final picked = await showGlassSheet<int>(
///   context: context,
///   title: l10n.sortTitle,
///   closeLabel: l10n.commonClose,
///   builder: (context) => MyOptions(onPick: (v) => Navigator.pop(context, v)),
/// );
/// ```
///
/// Give exactly one body:
///
/// * [builder] for a short body: it scrolls inside the sheet's own scroll
///   view (do not add one of your own);
/// * [scrollBuilder] for a long, lazy list: the body is rendered unwrapped and
///   receives the sheet's [ScrollController], so a `ListView.builder` stays
///   lazy and dragging its content still moves the sheet between detents.
///
/// [toggleDetentLabel] (optional) names the handle's tap action; it defaults
/// to the design system's own "Expand or collapse" text for the locale. The
/// sheet opens on the **root** navigator, above the floating nav bar, so it
/// survives tab switches and the bar cannot be tapped through the scrim.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required String title,
  required String closeLabel,
  WidgetBuilder? builder,
  GlassSheetScrollBuilder? scrollBuilder,
  GlassSheetDetents detents = const GlassSheetDetents(),
  String? toggleDetentLabel,
}) {
  assert(
    (builder == null) != (scrollBuilder == null),
    'Give exactly one of builder and scrollBuilder.',
  );
  final effects = ConsolarrEffects.of(context);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    // The sheet's own DraggableScrollableSheet moves and closes it; the route's
    // drag would pop it behind the "Discard changes?" guard's back. The
    // handle's own drag runs the guard (see `_releaseHandle`).
    enableDrag: false,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    sheetAnimationStyle: effects.animate
        ? const AnimationStyle(
            duration: ConsolarrMotion.standard,
            reverseDuration: ConsolarrMotion.fast,
            curve: ConsolarrMotion.enterCurve,
            reverseCurve: ConsolarrMotion.exitCurve,
          )
        : AnimationStyle.noAnimation,
    builder: (sheetContext) => GlassSheet(
      title: title,
      closeLabel: closeLabel,
      detents: detents,
      toggleDetentLabel: toggleDetentLabel,
      scrollBuilder: scrollBuilder,
      child: builder == null ? null : Builder(builder: builder),
    ),
  );
}

/// Builds a [showGlassSheet] body that scrolls with the sheet: attach
/// [ScrollController] to the list.
typedef GlassSheetScrollBuilder = Widget Function(
  BuildContext context,
  ScrollController controller,
);

/// Words of the "Discard changes?" confirmation a sheet shows when it is
/// dismissed with unapplied edits. Already localized by the caller.
@immutable
class DiscardPrompt {
  const DiscardPrompt({
    required this.title,
    required this.message,
    required this.discardLabel,
    required this.keepEditingLabel,
  });

  final String title;
  final String message;
  final String discardLabel;
  final String keepEditingLabel;
}

/// Lets sheet content tell its [GlassSheet] that it holds unapplied edits.
///
/// While [dirty] every way of closing the sheet (close button, Escape,
/// system Back, a tap on the scrim, dragging it down) first awaits
/// [confirm]; the sheet closes only when that returns true. The content
/// sets it through [GlassSheetScope.maybeOf].
class GlassSheetGuard extends ChangeNotifier {
  bool _dirty = false;
  Future<bool> Function()? _confirm;

  /// Whether the content has edits that closing would drop.
  bool get dirty => _dirty;

  /// Asks the user; true means "close anyway".
  Future<bool> confirm() async => await _confirm?.call() ?? true;

  /// Updates the state; notifies only on a real change of [dirty].
  void update({required bool dirty, Future<bool> Function()? confirm}) {
    _confirm = confirm;
    if (_dirty == dirty) return;
    _dirty = dirty;
    notifyListeners();
  }

  /// Clears the guard without notifying (the content is being disposed).
  void clear() {
    _dirty = false;
    _confirm = null;
  }
}

/// Provides the enclosing [GlassSheet]'s [GlassSheetGuard] to its content.
class GlassSheetScope extends InheritedWidget {
  const GlassSheetScope({required this.guard, required super.child, super.key});

  final GlassSheetGuard guard;

  /// The guard of the sheet around [context], or null outside a sheet.
  static GlassSheetGuard? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GlassSheetScope>()?.guard;

  @override
  bool updateShouldNotify(GlassSheetScope oldWidget) =>
      guard != oldWidget.guard;
}

/// The bottom inset a sheet's last control must clear: the system bar or the
/// gesture zone, whichever is taller. Sheets are not wrapped in a bottom
/// `SafeArea` (they reach the screen edge), so content adds this itself.
///
/// While the keyboard is up the sheet already sits above it (it adds the
/// keyboard's height itself), so the inset is 0 then.
double glassSheetBottomInset(BuildContext context) {
  final media = MediaQuery.of(context);
  if (media.viewInsets.bottom > 0) return 0;
  return [
    media.viewPadding.bottom,
    media.padding.bottom,
    media.systemGestureInsets.bottom,
  ].reduce((a, b) => a > b ? a : b);
}

/// Shows the confirmation for [prompt]; true means discard.
Future<bool> confirmDiscard(BuildContext context, DiscardPrompt prompt) async {
  final discard = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialog) => AlertDialog(
      title: Text(prompt.title),
      content: Text(prompt.message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(prompt.keepEditingLabel),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(prompt.discardLabel),
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// The translucent tint a glass sheet lays over its blurred backdrop.
///
/// Sheets carry long body text, so the tint is stronger than a bar's
/// (`ConsolarrBlur.sheetTintOpacity`): text keeps WCAG AA (4.5:1) even over
/// the worst-case backdrop, pure black or pure white.
Color glassSheetTint(ConsolarrColorRoles roles) =>
    roles.raised.withValues(alpha: ConsolarrBlur.sheetTintOpacity);

/// The default handle label, in the languages the app ships. The design
/// system has no l10n; pass `toggleDetentLabel` for anything else.
String _defaultToggleLabel(BuildContext context) =>
    Localizations.maybeLocaleOf(context)?.languageCode == 'ar'
    ? '\u062a\u0648\u0633\u064a\u0639 \u0623\u0648 \u0637\u064a \u0627\u0644\u0646\u0627\u0641\u0630\u0629'
    : 'Expand or collapse';

/// The sheet surface used by [showGlassSheet]; exposed so tests and previews
/// can render it without a route.
class GlassSheet extends StatefulWidget {
  const GlassSheet({
    required this.title,
    required this.closeLabel,
    this.child,
    this.scrollBuilder,
    this.detents = const GlassSheetDetents(),
    this.toggleDetentLabel,
    super.key,
  }) : assert(
         (child == null) != (scrollBuilder == null),
         'Give exactly one of child and scrollBuilder.',
       );

  final String title;
  final String closeLabel;

  /// A short body, scrolled by the sheet.
  final Widget? child;

  /// A long body that uses the sheet's scroll controller.
  final GlassSheetScrollBuilder? scrollBuilder;
  final GlassSheetDetents detents;
  final String? toggleDetentLabel;

  @override
  State<GlassSheet> createState() => _GlassSheetState();
}

class _GlassSheetState extends State<GlassSheet> {
  final DraggableScrollableController _controller =
      DraggableScrollableController();
  final GlassSheetGuard _guard = GlassSheetGuard();
  bool _asking = false;

  /// The sheet is on its way out: nothing may snap it back any more.
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onExtent);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onExtent)
      ..dispose();
    _guard.dispose();
    super.dispose();
  }

  /// With unapplied edits the drag no longer closes the sheet by itself; at
  /// the bottom of its travel it asks, then closes or springs back.
  void _onExtent() {
    if (!_guard.dirty || _asking || !_controller.isAttached) return;
    if (_controller.size > widget.detents.peekFraction / 2 + 0.01) return;
    _asking = true;
    _guard
        .confirm()
        .then((close) async {
          if (!mounted) return;
          if (close) {
            _closing = true;
            Navigator.of(context).pop();
          } else if (_controller.isAttached) {
            final target = widget.detents.initialFull
                ? widget.detents.fullFraction
                : widget.detents.peekFraction;
            if (ConsolarrEffects.of(context).animate) {
              await _controller.animateTo(
                target,
                duration: ConsolarrMotion.standard,
                curve: ConsolarrMotion.standardCurve,
              );
            } else {
              _controller.jumpTo(target);
            }
          }
        })
        .whenComplete(() => _asking = false);
  }

  /// The handle follows the finger: the sheet moves with a slow drag too.
  void _dragHandle(DragUpdateDetails details) {
    if (!_controller.isAttached || _closing) return;
    final size = _controller.size - _controller.pixelsToSize(details.delta.dy);
    _controller.jumpTo(
      size.clamp(widget.detents.peekFraction / 2, widget.detents.fullFraction),
    );
  }

  /// A drag or fling on the handle ends: a fling down closes (through the
  /// guard, like Back), a fling up opens the sheet fully, and a slow release
  /// closes when the sheet was pulled well below its lowest detent, else it
  /// snaps to the nearest detent.
  Future<void> _releaseHandle(DragEndDetails details) async {
    if (!_controller.isAttached || _closing) return;
    final velocity = details.primaryVelocity ?? 0;
    final detents = widget.detents;
    // The fling's direction decides first: a fling up from low down must
    // open the sheet, not close it for being below the lowest detent.
    if (velocity > 300) {
      await _dismiss();
    } else if (velocity < -300) {
      await (detents.isSingle ? _snap() : _moveTo(detents.fullFraction));
    } else if (_controller.size < detents.peekFraction * 0.75) {
      await _dismiss();
    } else {
      await _snap();
    }
  }

  /// Closes like Back: at once without edits, else after the confirmation,
  /// and back to a detent when the user keeps editing.
  Future<void> _dismiss() async {
    if (!_guard.dirty) {
      _closing = true;
      Navigator.of(context).pop();
      return;
    }
    if (_asking) return; // the drag itself already reached the prompt
    await _closeAsked(false, null);
    if (mounted && !_closing) await _snap();
  }

  /// The detent nearest to the current size.
  Future<void> _snap() {
    final detents = widget.detents;
    final middle = (detents.peekFraction + detents.fullFraction) / 2;
    return _moveTo(
      detents.isSingle || _controller.size < middle
          ? detents.peekFraction
          : detents.fullFraction,
    );
  }

  Future<void> _moveTo(double target) async {
    if (!_controller.isAttached) return;
    if (ConsolarrEffects.of(context).animate) {
      await _controller.animateTo(
        target,
        duration: ConsolarrMotion.standard,
        curve: ConsolarrMotion.standardCurve,
      );
    } else {
      _controller.jumpTo(target);
    }
  }

  /// Back, the scrim and the close button end up here while edits are open.
  Future<void> _closeAsked(bool didPop, Object? result) async {
    if (didPop || _asking) return;
    _asking = true;
    try {
      final close = await _guard.confirm();
      if (close && mounted) {
        _closing = true;
        Navigator.of(context).pop();
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _toggle() async {
    if (!_controller.isAttached || widget.detents.isSingle) return;
    final atFull = _controller.size >= widget.detents.fullFraction - 0.01;
    final target = atFull
        ? widget.detents.peekFraction
        : widget.detents.fullFraction;
    final animate = ConsolarrEffects.of(context).animate;
    if (animate) {
      await _controller.animateTo(
        target,
        duration: ConsolarrMotion.standard,
        curve: ConsolarrMotion.standardCurve,
      );
    } else {
      _controller.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final detents = widget.detents;
    final glass = ConsolarrEffects.of(context).useGlass;
    final touch = TouchTargets.of(context).minimum;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    const radius = BorderRadius.vertical(
      top: Radius.circular(ConsolarrRadii.lg),
    );

    final handle = Semantics(
      key: const ValueKey('glass-sheet-handle'),
      button: !detents.isSingle,
      label: detents.isSingle
          ? null
          : (widget.toggleDetentLabel ?? _defaultToggleLabel(context)),
      excludeSemantics: true,
      onTap: detents.isSingle ? null : _toggle,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: detents.isSingle ? null : _toggle,
        onVerticalDragUpdate: _dragHandle,
        onVerticalDragEnd: _releaseHandle,
        child: SizedBox(
          // A 48dp target around the 4dp visual handle.
          height: 48,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: roles.textTertiary,
                borderRadius: ConsolarrRadii.chip,
              ),
              child: const SizedBox(width: 40, height: 4),
            ),
          ),
        ),
      ),
    );

    final header = Padding(
      padding: const EdgeInsetsDirectional.only(
        start: ConsolarrSpacing.lg,
        end: ConsolarrSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                widget.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
          IconButton(
            tooltip: widget.closeLabel,
            constraints: BoxConstraints.tightFor(width: touch, height: touch),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );

    Widget surface(Widget child) {
      if (!glass) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: roles.raised,
            borderRadius: radius,
            border: Border.all(color: roles.track),
          ),
          child: ClipRRect(borderRadius: radius, child: child),
        );
      }
      return ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: ConsolarrBlur.medium,
            sigmaY: ConsolarrBlur.medium,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: glassSheetTint(roles),
              borderRadius: radius,
              border: Border.all(color: roles.track.withValues(alpha: 0.6)),
            ),
            child: child,
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: FocusTraversalGroup(
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: widget.title,
          child: GlassSheetScope(
            guard: _guard,
            child: ListenableBuilder(
              listenable: _guard,
              builder: (context, _) => PopScope(
                canPop: !_guard.dirty,
                onPopInvokedWithResult: _closeAsked,
                child: AnimatedPadding(
                  duration: ConsolarrEffects.of(context).animate
                      ? ConsolarrMotion.fast
                      : Duration.zero,
                  padding: EdgeInsets.only(bottom: keyboard),
                  child: DraggableScrollableSheet(
                    controller: _controller,
                    shouldCloseOnMinExtent: !_guard.dirty,
                    expand: false,
                    initialChildSize: detents.initialFull
                        ? detents.fullFraction
                        : detents.peekFraction,
                    // Dragging below the peek detent dismisses the sheet.
                    minChildSize: detents.peekFraction / 2,
                    maxChildSize: detents.fullFraction,
                    snap: !detents.isSingle,
                    snapSizes: detents.isSingle
                        ? null
                        : [detents.peekFraction, detents.fullFraction],
                    builder: (context, scrollController) => surface(
                      LayoutBuilder(
                        builder: (context, constraints) => Column(
                          children: [
                            // Dragged down to its smallest size on a short
                            // screen (90 dp in landscape), the sheet can be
                            // shorter than its handle and header: they keep
                            // their size and are cut off at its edge instead
                            // of overflowing.
                            ClipRect(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight,
                                ),
                                child: OverflowBox(
                                  alignment: Alignment.topCenter,
                                  maxHeight: double.infinity,
                                  fit: OverflowBoxFit.deferToChild,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [handle, header],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: widget.scrollBuilder != null
                                  ? widget.scrollBuilder!(
                                      context,
                                      scrollController,
                                    )
                                  : SingleChildScrollView(
                                      controller: scrollController,
                                      padding: EdgeInsets.fromLTRB(
                                        ConsolarrSpacing.lg,
                                        ConsolarrSpacing.sm,
                                        ConsolarrSpacing.lg,
                                        ConsolarrSpacing.xl +
                                            glassSheetBottomInset(context),
                                      ),
                                      child: widget.child,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
