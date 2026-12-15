import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

const near = 1e-9;

Matcher closePoint(double x, double y) => predicate<CanvasPoint>(
  (p) => (p.x - x).abs() < near && (p.y - y).abs() < near,
  'close to ($x, $y)',
);

void main() {
  group('screen and canvas points', () {
    test('screen = canvas * zoom + pan, and back', () {
      const v = CanvasViewport(pan: CanvasPoint(100, 50), zoom: 2);
      expect(v.toScreen(const CanvasPoint(10, 20)), closePoint(120, 90));
      expect(v.toCanvas(const CanvasPoint(120, 90)), closePoint(10, 20));
    });

    test('round trip at many zooms and pans', () {
      for (final z in [0.1, 0.37, 1.0, 2.5, 3.0]) {
        for (final pan in const [CanvasPoint(0, 0), CanvasPoint(-333, 71)]) {
          final v = CanvasViewport(pan: pan, zoom: z);
          const p = CanvasPoint(-12.5, 400.25);
          final back = v.toCanvas(v.toScreen(p));
          expect(back, closePoint(p.x, p.y));
        }
      }
    });

    test('visible part of the canvas', () {
      const v = CanvasViewport(pan: CanvasPoint(-100, -200), zoom: 0.5);
      expect(v.visible(800, 600), const CanvasRect(200, 400, 1800, 1600));
    });

    test('saved view round trip', () {
      const v = CanvasViewport(pan: CanvasPoint(3, 4), zoom: 1.5);
      expect(CanvasViewport.fromView(v.toView()), v);
    });
  });

  group('pan', () {
    test('moves by screen pixels at any zoom', () {
      const v = CanvasViewport(pan: CanvasPoint(10, 10), zoom: 3);
      final w = v.panBy(5, -20);
      expect(w.pan, const CanvasPoint(15, -10));
      expect(w.zoom, 3);
      // The canvas point under the pointer moves with the pointer.
      final before = v.toScreen(const CanvasPoint(7, 7));
      final after = w.toScreen(const CanvasPoint(7, 7));
      expect(after.x - before.x, 5);
      expect(after.y - before.y, -20);
    });
  });

  group('zoom', () {
    test('keeps the canvas point under the pointer still', () {
      const v = CanvasViewport(pan: CanvasPoint(40, -30), zoom: 0.8);
      const focus = CanvasPoint(321, 123);
      final under = v.toCanvas(focus);
      for (final factor in [1.1, 1 / 1.1, 2.0, 0.5]) {
        final w = v.zoomBy(factor, focus, min: 0.1, max: 3);
        expect(w.toScreen(under), closePoint(focus.x, focus.y));
        expect(w.zoom, closeTo(0.8 * factor, near));
      }
    });

    test('is clamped to the range, still around the pointer', () {
      const v = CanvasViewport(zoom: 2.9);
      const focus = CanvasPoint(200, 100);
      final under = v.toCanvas(focus);
      final w = v.zoomBy(2, focus, min: 0.1, max: 3);
      expect(w.zoom, 3);
      expect(w.toScreen(under), closePoint(200, 100));
      expect(v.zoomTo(0.01, focus, min: 0.1, max: 3).zoom, 0.1);
    });

    test('steps: n steps in then n out comes back', () {
      const v = CanvasViewport(pan: CanvasPoint(5, 5), zoom: 1);
      const f = CanvasPoint(50, 60);
      final inThree = v.zoomSteps(3, f, step: 1.1, min: 0.1, max: 3);
      expect(inThree.zoom, closeTo(1.331, near));
      final back = inThree.zoomSteps(-3, f, step: 1.1, min: 0.1, max: 3);
      expect(back.zoom, closeTo(1, near));
      expect(back.pan, closePoint(5, 5));
    });
  });

  group('fit', () {
    test('centres the content with padding and the smaller scale', () {
      const content = CanvasRect(0, 0, 1000, 500);
      final v = CanvasViewport.fit(content, 600, 600, min: 0.1, max: 3);
      // Width decides: (600 - 80) / 1000.
      expect(v.zoom, closeTo(0.52, near));
      expect(v.toScreen(content.center), closePoint(300, 300));
      final shown = v.visible(600, 600);
      expect(shown.left, lessThanOrEqualTo(0));
      expect(shown.right, greaterThanOrEqualTo(1000));
    });

    test('does not blow a small graph above 100%', () {
      const content = CanvasRect(10, 10, 60, 40);
      final v = CanvasViewport.fit(content, 800, 600, min: 0.1, max: 3);
      expect(v.zoom, 1);
      expect(v.toScreen(content.center), closePoint(400, 300));
    });

    test('a single point or no content', () {
      final one = CanvasViewport.fit(
        const CanvasRect(5, 5, 5, 5),
        800,
        600,
        min: 0.1,
        max: 3,
      );
      expect(one.zoom, 1);
      expect(one.toScreen(const CanvasPoint(5, 5)), closePoint(400, 300));
      expect(
        CanvasViewport.fit(null, 800, 600, min: 0.1, max: 3),
        const CanvasViewport(),
      );
    });

    test('a huge graph stops at the smallest zoom', () {
      const content = CanvasRect(0, 0, 100000, 100000);
      expect(CanvasViewport.fit(content, 800, 600, min: 0.1, max: 3).zoom, 0.1);
    });

    test('box around points', () {
      expect(CanvasRect.around(const []), isNull);
      expect(
        CanvasRect.around(const [
          CanvasPoint(3, -1),
          CanvasPoint(-2, 8),
          CanvasPoint(0, 0),
        ]),
        const CanvasRect(-2, -1, 3, 8),
      );
    });
  });

  group('grid', () {
    test('at 100% the grid spacing is used as is', () {
      final g = GridLevel.at(1, 20);
      expect(g.minorSpacing, 20);
      expect(g.majorSpacing, 100);
      expect(g.minorOpacity, 1);
    });

    test('zoomed far out, lines thin out and never crowd', () {
      for (var z = 0.05; z <= 3; z *= 1.07) {
        final g = GridLevel.at(z, 20);
        expect(g.minorSpacing * z, greaterThanOrEqualTo(8));
        if (g.minorSpacing > 20) {
          // Doubled only as far as needed.
          expect(g.minorSpacing * z, lessThan(16 + near));
        }
        expect(g.majorSpacing, g.minorSpacing * 5);
      }
      expect(GridLevel.at(0.1, 20).minorSpacing, 80);
    });

    test('minor lines fade in smoothly, no jumps', () {
      expect(GridLevel.at(0.4, 20).minorOpacity, 0); // exactly 8 px apart
      expect(GridLevel.at(0.6, 20).minorOpacity, closeTo(0.5, near));
      expect(GridLevel.at(0.8, 20).minorOpacity, 1);
    });
  });

  group('canvas settings', () {
    test('defaults match the settings table', () {
      final p = CanvasPrefs.fromStore(SettingsStore(coreSettings));
      expect(p, const CanvasPrefs());
      expect(p.zoomMin, 0.1);
      expect(p.zoomMax, 3);
      expect(p.zoomStep, 1.1);
      expect(p.gridSpacing, 20);
      expect(p.dragStyle, DragStyle.pan);
    });

    test('can be changed, and bad values are refused', () {
      final s = SettingsStore(coreSettings);
      expect(
        s.change('canvas.zoom_step', 1.25, author: Author.owner).status,
        'done',
      );
      expect(
        s.change('canvas.zoom_max', 500, author: Author.owner).status,
        'done',
      );
      expect(
        s.change('canvas.drag_style', 'select', author: Author.owner).status,
        'done',
      );
      final p = CanvasPrefs.fromStore(s);
      expect(p.zoomStep, 1.25);
      expect(p.zoomMax, 5);
      expect(p.dragStyle, DragStyle.select);
      expect(
        s.change('canvas.zoom_step', 3, author: Author.owner).status,
        'bad_value',
      );
      expect(
        s.change('canvas.zoom_min', 4, author: Author.owner).status,
        'bad_value',
      );
      expect(
        s.change('canvas.drag_style', 'scroll', author: Author.owner).status,
        'bad_value',
      );
    });

    test('an agent may change them directly (ordinary settings)', () {
      final s = SettingsStore(coreSettings);
      expect(
        s
            .change(
              'canvas.grid_spacing',
              40,
              author: Author.mcp('claude-code'),
            )
            .status,
        'done',
      );
      expect(CanvasPrefs.fromStore(s).gridSpacing, 40);
    });
  });
}
