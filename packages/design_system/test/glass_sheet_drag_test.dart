// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

/// A body that marks the sheet's guard dirty and answers the confirmation
/// with [discard].
class _Dirty extends StatefulWidget {
  const _Dirty({required this.discard, required this.asked});

  final bool discard;
  final void Function() asked;

  @override
  State<_Dirty> createState() => _DirtyState();
}

class _DirtyState extends State<_Dirty> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      GlassSheetScope.maybeOf(context)?.update(
        dirty: true,
        confirm: () async {
          widget.asked();
          return widget.discard;
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) => const Text('body');
}

/// A phone in landscape: 360 dp high, so the sheet's smallest size (half
/// the peek, 90 dp) is shorter than its handle and header (96 dp).
const _landscape = HarnessVariant(
  size: Size(640, 360),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

Future<void> _open(
  WidgetTester tester, {
  HarnessVariant variant = _v,
  bool dirty = false,
  bool discard = true,
  bool reduceMotion = true,
  void Function()? asked,
  GlassSheetDetents detents = const GlassSheetDetents(),
}) async {
  applyVariantView(tester, variant);
  await tester.pumpWidget(
    hostApp(
      variant,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showGlassSheet<void>(
            context: context,
            title: 'Sheet',
            closeLabel: 'Close',
            detents: detents,
            builder: (_) => dirty
                ? _Dirty(discard: discard, asked: asked ?? () {})
                : const Text('body'),
          ),
          child: const Text('open'),
        ),
      ),
      scroll: false,
      a11y: A11yVariant('motion', reduceMotion: reduceMotion),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

double _size(WidgetTester tester) => tester
    .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
    .controller!
    .size;

Finder get _handle => find.byKey(const ValueKey('glass-sheet-handle'));

/// A slow drag of the handle by [dy] dp, released after a pause (no fling).
Future<void> _slowDrag(WidgetTester tester, double dy) async {
  final gesture = await tester.startGesture(tester.getCenter(_handle));
  const steps = 10;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(0, dy / steps));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump(const Duration(milliseconds: 400));
  await gesture.up();
}

void main() {
  testWidgets('a slow drag on the handle moves the sheet', (tester) async {
    await _open(tester, detents: GlassSheetDetents.full);
    final start = _size(tester);
    final top = tester.getTopLeft(_handle).dy;
    final gesture = await tester.startGesture(tester.getCenter(_handle));
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Still held: the sheet follows the finger.
    // (the first 20dp are the touch slop that starts the drag)
    expect(tester.getTopLeft(_handle).dy, closeTo(top + 80, 4));
    expect(_size(tester), lessThan(start));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('released short of the threshold: snaps back, no prompt', (
    tester,
  ) async {
    var asked = 0;
    await _open(tester, dirty: true, asked: () => asked++);
    await tester.pump();
    final start = _size(tester);
    await _slowDrag(tester, 40);
    await tester.pumpAndSettle();
    expect(_size(tester), closeTo(start, 0.01));
    expect(asked, 0);
    expect(find.text('body'), findsOneWidget);
  });

  testWidgets('released past the threshold with changes: asks, and keeps the '
      'sheet when the user keeps editing', (tester) async {
    var asked = 0;
    await _open(tester, dirty: true, discard: false, asked: () => asked++);
    await tester.pump();
    final start = _size(tester);
    await _slowDrag(tester, 200);
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('body'), findsOneWidget);
    expect(_size(tester), closeTo(start, 0.01));
  });

  testWidgets('released past the threshold with changes: closes on discard', (
    tester,
  ) async {
    var asked = 0;
    await _open(tester, dirty: true, asked: () => asked++);
    await tester.pump();
    await _slowDrag(tester, 200);
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('body'), findsNothing);
  });

  testWidgets('released past the threshold without changes: closes at once, '
      'no prompt', (tester) async {
    await _open(tester);
    await _slowDrag(tester, 200);
    await tester.pumpAndSettle();
    expect(find.text('body'), findsNothing);
  });

  testWidgets('reduce motion: the snap back is immediate', (tester) async {
    await _open(tester);
    final start = _size(tester);
    await _slowDrag(tester, 40);
    await tester.pump();
    expect(_size(tester), closeTo(start, 0.001));
  });

  testWidgets('motion on: the snap back animates', (tester) async {
    await _open(tester, reduceMotion: false);
    final start = _size(tester);
    await _slowDrag(tester, 40);
    await tester.pump(const Duration(milliseconds: 20));
    expect(_size(tester), isNot(closeTo(start, 0.001)));
    await tester.pumpAndSettle();
    expect(_size(tester), closeTo(start, 0.01));
  });

  testWidgets('a fast fling down still closes', (tester) async {
    await _open(tester);
    await tester.fling(_handle, const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    expect(find.text('body'), findsNothing);
  });

  // A slow drag down to [down] dp below where the sheet rests, a pause, then
  // a quick fling up of 40 dp, timestamped so the release is a real fling
  // up (in few moves: the tracker keeps 20 samples, which must span more
  // than the touch slop). When the finger lifts, the sheet is still below
  // [threshold], where a slow release closes it.
  Future<void> lowThenFlingUp(
    WidgetTester tester,
    double down, {
    required double threshold,
  }) async {
    var t = Duration.zero;
    final gesture = await tester.startGesture(tester.getCenter(_handle));
    for (var moved = 0.0; moved < down + 20; moved += 10) {
      await gesture.moveBy(
        const Offset(0, 10),
        timeStamp: t += const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
    t += const Duration(milliseconds: 400);
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(
        const Offset(0, -5),
        timeStamp: t += const Duration(milliseconds: 4),
      );
    }
    await tester.pump();
    expect(_size(tester), lessThan(threshold), reason: 'low at release');
    await gesture.up(timeStamp: t);
  }

  testWidgets('a fling up from below the close threshold opens the sheet '
      'fully instead of closing it', (tester) async {
    await _open(tester);
    const detents = GlassSheetDetents();
    // 160 dp of 800 below the peek: under 0.75 of it, where a slow release
    // closes.
    await lowThenFlingUp(tester, 160, threshold: detents.peekFraction * 0.75);
    // Reduced motion: one frame, and the sheet is already there.
    await tester.pump();
    expect(_size(tester), closeTo(detents.fullFraction, 0.01));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsOneWidget, reason: 'still open');
    expect(_size(tester), closeTo(detents.fullFraction, 0.01));
  });

  testWidgets('a full-only sheet: a fling up from below the close threshold '
      'snaps it back open', (tester) async {
    const detents = GlassSheetDetents.fullOnly();
    await _open(tester, detents: detents);
    // 220 dp of 800 below full: under 0.75 of it.
    await lowThenFlingUp(tester, 220, threshold: detents.peekFraction * 0.75);
    // Reduced motion: one frame, and the sheet is already there.
    await tester.pump();
    expect(_size(tester), closeTo(detents.fullFraction, 0.01));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsOneWidget, reason: 'still open');
    expect(_size(tester), closeTo(detents.fullFraction, 0.01));
  });

  testWidgets('landscape phone: dragged down to its smallest size, the sheet '
      'clips its handle and header instead of overflowing', (tester) async {
    await _open(tester, variant: _landscape);
    final gesture = await tester.startGesture(tester.getCenter(_handle));
    // Past the touch slop: the drag starts here.
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    var smallest = 1.0;
    for (var i = 0; i < 40 && find.text('body').evaluate().isNotEmpty; i++) {
      await gesture.moveBy(const Offset(0, 8));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'step $i');
      if (find.text('body').evaluate().isNotEmpty) {
        smallest = _size(tester) < smallest ? _size(tester) : smallest;
      }
    }
    expect(
      smallest,
      closeTo(const GlassSheetDetents().peekFraction / 2, 0.01),
      reason: 'it reached its smallest size',
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('landscape phone: at the peek, the handle and header keep '
      'their full size', (tester) async {
    await _open(tester, variant: _landscape);
    expect(tester.getSize(_handle).height, 48);
    expect(find.byIcon(Icons.close).hitTestable(), findsOneWidget);
  });

  group('glassSheetBottomInset', () {
    Future<double> inset(
      WidgetTester tester, {
      required double keyboard,
    }) async {
      late double value;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            padding: const EdgeInsets.only(bottom: 24),
            viewPadding: const EdgeInsets.only(bottom: 24),
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: Builder(
            builder: (context) {
              value = glassSheetBottomInset(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return value;
    }

    testWidgets('clears the system bar when the keyboard is down', (
      tester,
    ) async {
      expect(await inset(tester, keyboard: 0), 24);
    });

    testWidgets('is 0 while the keyboard is up', (tester) async {
      expect(await inset(tester, keyboard: 300), 0);
    });
  });
}
