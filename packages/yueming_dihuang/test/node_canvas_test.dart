import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

const center = Offset(400, 300);

Future<CanvasController> pumpCanvas(
  WidgetTester tester, {
  CanvasPrefs prefs = const CanvasPrefs(),
  CanvasRect? Function()? content,
}) async {
  final c = CanvasController(prefs: prefs, contentBounds: content);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: NodeCanvas(controller: c),
    ),
  );
  return c;
}

/// The canvas point under [screen] right now.
CanvasPoint under(CanvasController c, Offset screen) =>
    c.viewport.toCanvas(CanvasPoint(screen.dx, screen.dy));

Future<void> mouseDrag(
  WidgetTester tester,
  Offset from,
  Offset by, {
  int buttons = kPrimaryMouseButton,
}) async {
  final g = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
  );
  await g.moveBy(by / 2);
  await g.moveBy(by / 2);
  await g.up();
  await tester.pump();
}

Future<void> wheel(WidgetTester tester, Offset at, Offset delta) async {
  final p = TestPointer(1, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(p.hover(at));
  await tester.sendEventToBinding(p.scroll(delta));
  await tester.pump();
}

Future<void> focusCanvas(WidgetTester tester) async {
  // A click with no movement gives the canvas focus and moves nothing.
  final g = await tester.startGesture(
    const Offset(5, 5),
    kind: PointerDeviceKind.mouse,
  );
  await g.up();
  await tester.pump();
}

Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pump();
}

void main() {
  group('pan', () {
    testWidgets('left drag on empty canvas pans', (tester) async {
      final c = await pumpCanvas(tester);
      await mouseDrag(tester, center, const Offset(120, -40));
      expect(c.viewport.pan, const CanvasPoint(120, -40));
      expect(c.viewport.zoom, 1);
    });

    testWidgets('middle drag pans', (tester) async {
      final c = await pumpCanvas(tester);
      await mouseDrag(
        tester,
        center,
        const Offset(-30, 50),
        buttons: kMiddleMouseButton,
      );
      expect(c.viewport.pan, const CanvasPoint(-30, 50));
    });

    testWidgets('Ctrl+left drag does not pan (it will draw a selection box)', (
      tester,
    ) async {
      final c = await pumpCanvas(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await mouseDrag(tester, center, const Offset(100, 100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.viewport.pan, const CanvasPoint(0, 0));
    });

    testWidgets('one finger on a touch screen pans', (tester) async {
      final c = await pumpCanvas(tester);
      await tester.dragFrom(center, const Offset(60, 70));
      await tester.pump();
      // The touch slop does not apply: the canvas follows the finger exactly.
      expect(c.viewport.pan, const CanvasPoint(60, 70));
    });

    testWidgets('touchpad two-finger scroll pans', (tester) async {
      final c = await pumpCanvas(tester);
      final pad = TestPointer(2, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pad.panZoomStart(center));
      await tester.sendEventToBinding(
        pad.panZoomUpdate(center, pan: const Offset(25, -10)),
      );
      await tester.sendEventToBinding(
        pad.panZoomUpdate(center, pan: const Offset(50, -20)),
      );
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();
      expect(c.viewport.pan, const CanvasPoint(50, -20));
      expect(c.viewport.zoom, 1);
    });

    testWidgets('touchpad scroll events also pan, not zoom', (tester) async {
      final c = await pumpCanvas(tester);
      final pad = TestPointer(3, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pad.hover(center));
      await tester.sendEventToBinding(pad.scroll(const Offset(10, 20)));
      await tester.pump();
      expect(c.viewport.pan, const CanvasPoint(-10, -20));
      expect(c.viewport.zoom, 1);
    });

    testWidgets('the grab cursor shows while Space is held and while panning', (
      tester,
    ) async {
      await pumpCanvas(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: center);
      // A click with no movement gives the canvas focus.
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      MouseCursor cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1)!;
      expect(cursor(), SystemMouseCursors.basic);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(cursor(), SystemMouseCursors.grab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(cursor(), SystemMouseCursors.basic);
      await mouse.down(center);
      await mouse.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(cursor(), SystemMouseCursors.grabbing);
      await mouse.up();
      await tester.pump();
      expect(cursor(), SystemMouseCursors.basic);
      await mouse.removePointer();
    });
  });

  group('zoom', () {
    testWidgets('wheel zooms one step around the pointer', (tester) async {
      final c = await pumpCanvas(tester);
      const at = Offset(250, 120);
      final before = under(c, at);
      await wheel(tester, at, const Offset(0, -100));
      expect(c.viewport.zoom, closeTo(1.1, 1e-9));
      final after = under(c, at);
      expect(after.x, closeTo(before.x, 1e-9));
      expect(after.y, closeTo(before.y, 1e-9));
      await wheel(tester, at, const Offset(0, 100));
      expect(c.viewport.zoom, closeTo(1, 1e-9));
    });

    testWidgets('zoom stops at 10% and 300%', (tester) async {
      final c = await pumpCanvas(tester);
      for (var i = 0; i < 60; i++) {
        await wheel(tester, center, const Offset(0, -100));
      }
      expect(c.viewport.zoom, 3);
      for (var i = 0; i < 80; i++) {
        await wheel(tester, center, const Offset(0, 100));
      }
      expect(c.viewport.zoom, closeTo(0.1, 1e-9));
    });

    testWidgets('touchpad pinch zooms around the fingers', (tester) async {
      final c = await pumpCanvas(tester);
      const at = Offset(600, 200);
      final before = under(c, at);
      final pad = TestPointer(2, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 1.5));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 2));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();
      expect(c.viewport.zoom, closeTo(2, 1e-9));
      final after = under(c, at);
      expect(after.x, closeTo(before.x, 1e-9));
      expect(after.y, closeTo(before.y, 1e-9));
    });

    testWidgets('two-finger pinch on a touch screen zooms', (tester) async {
      final c = await pumpCanvas(tester);
      final a = await tester.startGesture(const Offset(300, 300));
      final b = await tester.startGesture(const Offset(500, 300));
      await b.moveTo(const Offset(700, 300));
      await a.up();
      await b.up();
      await tester.pump();
      // The fingers went from 200 to 400 px apart: twice the zoom.
      expect(c.viewport.zoom, closeTo(2, 1e-9));
    });

    testWidgets('keys: + and - step, 0 is 100%, . fits', (tester) async {
      final c = await pumpCanvas(
        tester,
        content: () => const CanvasRect(0, 0, 2000, 1000),
      );
      await focusCanvas(tester);
      final mid = under(c, center);
      await key(tester, LogicalKeyboardKey.equal);
      await key(tester, LogicalKeyboardKey.numpadAdd);
      expect(c.viewport.zoom, closeTo(1.21, 1e-9));
      // Keys zoom around the middle of the view.
      expect(under(c, center).x, closeTo(mid.x, 1e-9));
      await key(tester, LogicalKeyboardKey.minus);
      expect(c.viewport.zoom, closeTo(1.1, 1e-9));
      await key(tester, LogicalKeyboardKey.digit0);
      expect(c.viewport.zoom, 1);
      await key(tester, LogicalKeyboardKey.period);
      expect(c.viewport.zoom, closeTo(0.36, 1e-9)); // (800 - 80) / 2000
      final shown = c.viewport.visible(800, 600);
      expect(shown.left, lessThanOrEqualTo(0));
      expect(shown.right, greaterThanOrEqualTo(2000));
    });

    testWidgets('Ctrl with the zoom keys is left for the app', (tester) async {
      final c = await pumpCanvas(tester);
      await focusCanvas(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await key(tester, LogicalKeyboardKey.equal);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.viewport.zoom, 1);
    });

    testWidgets('fit with nothing on the canvas goes back to the origin', (
      tester,
    ) async {
      final c = await pumpCanvas(tester);
      await mouseDrag(tester, center, const Offset(300, 300));
      await focusCanvas(tester);
      await key(tester, LogicalKeyboardKey.period);
      expect(c.viewport, const CanvasViewport());
    });
  });

  group('zoom buttons', () {
    testWidgets('zoom in, level, zoom out, fit', (tester) async {
      final c = await pumpCanvas(
        tester,
        content: () => const CanvasRect(-500, -500, 500, 500),
      );
      expect(find.text('100%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dihuang-zoom-in')));
      await tester.pump();
      expect(find.text('110%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dihuang-zoom-level')));
      await tester.pump();
      expect(c.viewport.zoom, 1);
      await tester.tap(find.byKey(const ValueKey('dihuang-zoom-out')));
      await tester.pump();
      expect(find.text('91%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dihuang-fit')));
      await tester.pump();
      expect(c.viewport.zoom, closeTo(0.52, 1e-9)); // (600 - 80) / 1000
    });

    testWidgets('pressing a button does not pan the canvas', (tester) async {
      final c = await pumpCanvas(tester);
      final button = tester.getCenter(
        find.byKey(const ValueKey('dihuang-zoom-level')),
      );
      await mouseDrag(tester, button, const Offset(-50, -50));
      expect(c.viewport.pan, const CanvasPoint(0, 0));
    });
  });

  group('design-tool drag style', () {
    const select = CanvasPrefs(dragStyle: DragStyle.select);

    testWidgets('left drag does not pan', (tester) async {
      final c = await pumpCanvas(tester, prefs: select);
      await mouseDrag(tester, center, const Offset(80, 80));
      expect(c.viewport.pan, const CanvasPoint(0, 0));
    });

    testWidgets('Space+left drag and middle drag still pan', (tester) async {
      final c = await pumpCanvas(tester, prefs: select);
      await focusCanvas(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await mouseDrag(tester, center, const Offset(80, 0));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect(c.viewport.pan, const CanvasPoint(80, 0));
      await mouseDrag(
        tester,
        center,
        const Offset(0, 20),
        buttons: kMiddleMouseButton,
      );
      expect(c.viewport.pan, const CanvasPoint(80, 20));
    });

    testWidgets('wheel pans, Shift+wheel pans sideways, Ctrl+wheel zooms', (
      tester,
    ) async {
      final c = await pumpCanvas(tester, prefs: select);
      await wheel(tester, center, const Offset(0, 40));
      expect(c.viewport.pan, const CanvasPoint(0, -40));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await wheel(tester, center, const Offset(0, 30));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(c.viewport.pan, const CanvasPoint(-30, -40));
      expect(c.viewport.zoom, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await wheel(tester, center, const Offset(0, -100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(c.viewport.zoom, closeTo(1.1, 1e-9));
    });
  });

  group('settings', () {
    testWidgets('zoom step and range come from the settings', (tester) async {
      final s = SettingsStore(coreSettings);
      s.change('canvas.zoom_step', 1.5, author: Author.owner);
      s.change('canvas.zoom_max', 200, author: Author.owner);
      final c = await pumpCanvas(tester, prefs: CanvasPrefs.fromStore(s));
      await wheel(tester, center, const Offset(0, -100));
      expect(c.viewport.zoom, closeTo(1.5, 1e-9));
      await wheel(tester, center, const Offset(0, -100));
      expect(c.viewport.zoom, 2);
    });

    testWidgets('a narrower range pulls the current zoom in', (tester) async {
      final c = await pumpCanvas(tester);
      c.zoomTo(2.5);
      c.prefs = const CanvasPrefs(zoomMax: 2);
      await tester.pump();
      expect(c.viewport.zoom, 2);
      expect(find.text('200%'), findsOneWidget);
    });
  });

  group('grid', () {
    GridPainter painter(WidgetTester tester) =>
        tester
                .widget<CustomPaint>(find.byKey(const ValueKey('dihuang-grid')))
                .painter!
            as GridPainter;

    testWidgets('at 100%: a line every 20 px, every fifth major', (
      tester,
    ) async {
      await pumpCanvas(tester);
      final p = painter(tester);
      // 800 x 600 view: 41 + 31 lines, of which 9 + 7 are major.
      expect(p.lastMajorLines, 16);
      expect(p.lastMinorLines, 72 - 16);
    });

    testWidgets('zoomed far out the lines thin out', (tester) async {
      final c = await pumpCanvas(tester);
      c.zoomTo(0.1);
      await tester.pump();
      final p = painter(tester);
      expect(p.lastMinorLines + p.lastMajorLines, lessThan(200));
      expect(p.lastMajorLines, greaterThan(0));
    });
  });
}
