import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/domain/shape_geometry.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/presentation/lyrics_overlay_renderer.dart';
import 'package:worship_slides/src/features/praise/presentation/page_canvas.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_dialog.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_ribbon.dart';

// 3차 도형(기획 planning/ppt-element-import/plan-phase3.md): 회전·꾸밈(그라데이션·점선·그림자·선 끝) JSON,
// 끌어서 그리기·모양 바꾸기·회전 손잡이·회전 칸, custGeom 노란 손잡이.

const _style = ExportStyle(
  fontSize: 30,
  bibleFontSize: 30,
  backgroundColor: Color(0xFF1B1B1B),
  textColor: Colors.white,
  bibleTextColor: Colors.white,
  textPosition: VerticalTextPosition.bottom,
  bibleTextPosition: VerticalTextPosition.middle,
  lyricsTextAlign: HorizontalPosition.center,
  bibleTextAlign: HorizontalPosition.center,
  includeEnglishLyrics: true,
  englishTextColor: Color(0xFFFFF176),
  showSongTitle: true,
  showBibleTitle: false,
  titleFontSize: 14,
  bibleTitleFontSize: 14,
  titleTextColor: Colors.white,
  bibleTitleTextColor: Colors.white,
  titleHorizontalPosition: HorizontalPosition.right,
  titleVerticalPosition: VerticalTextPosition.bottom,
  bibleTitleHorizontalPosition: HorizontalPosition.right,
  bibleTitleVerticalPosition: VerticalTextPosition.bottom,
);

class _Harness {
  PageEditorResult? result;
}

Future<_Harness> _open(WidgetTester tester, List<PageElement> elements) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = _Harness();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            h.result = await showDialog<PageEditorResult>(
              context: context,
              builder: (_) => PageEditorDialog(
                elements: elements,
                background: const SlideBackground(color: Colors.black),
                style: _style,
                compose: (e, _) async => '/tmp/render.png',
                readClipboardImage: () async => null,
              ),
            );
          },
          child: const Text('열기'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
  return h;
}

Offset _point(WidgetTester t, Offset p) {
  final box = t.getRect(find.byType(PageCanvas));
  return box.topLeft + Offset(p.dx * box.width, p.dy * box.height);
}

Future<void> _confirm(WidgetTester t) async {
  await t.tap(find.text('확인'));
  await t.pumpAndSettle();
}

Future<Color> _pixelAt(ui.Image image, int x, int y) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final b = data!.buffer.asUint8List();
  final o = (y * image.width + x) * 4;
  return Color.fromARGB(b[o + 3], b[o], b[o + 1], b[o + 2]);
}

const _box = PageShapeElement(
  id: 's',
  rect: Rect.fromLTWH(0.2, 0.2, 0.2, 0.2),
  kind: PageShapeKind.rect,
  fill: Color(0xFFFF0000),
);

void main() {
  setUpAll(() {
    PresetShapes.loadFromString(
      File(PresetShapes.assetPath).readAsStringSync(),
    );
  });

  group('모델', () {
    test('꾸밈·회전 JSON 왕복, 기본값이면 키 없음', () {
      final shape = _box.copyWith(
        rot: 30,
        gradient: const PageGradient(
          stops: [(0, Color(0xFFFF0000)), (1, Color(0x800000FF))],
          angle: 90,
        ),
        dash: 'dash',
        shadow: const PageShadow(),
      );
      final json = shape.toJson();
      expect(json['rot'], 30);
      expect(json['dash'], 'dash');
      expect((json['fill_grad'] as Map)['stops'], hasLength(2));
      expect(json['shadow'], isA<Map>());
      final back = PageElement.fromJson(jsonDecode(jsonEncode(json)));
      expect(jsonEncode(back!.toJson()), jsonEncode(json));
      expect(back, shape);
      // 기본값이면 옛 JSON 과 같다.
      for (final key in ['rot', 'fill_grad', 'dash', 'shadow', 'head_end']) {
        expect(_box.toJson().containsKey(key), isFalse, reason: key);
      }
    });

    test('틀린 값: 모르는 점선·끝 모양은 버리고, 회전은 0~360, 선은 회전 없음', () {
      final json = {
        ..._box.toJson(),
        'rot': -30,
        'dash': 'zigzag',
        'head_end': 'banana',
      };
      final e = PageElement.fromJson(json) as PageShapeElement;
      expect(e.rot, 330);
      expect(e.dash, isNull);
      expect(e.headEnd ?? PageLineEnd.none, PageLineEnd.none);
      final line = PageElement.fromJson({
        ...const PageShapeElement(
          id: 'l',
          rect: Rect.fromLTWH(0.1, 0.5, 0.3, 0),
          kind: PageShapeKind.line,
          stroke: Colors.white,
        ).toJson(),
        'rot': 45,
      })!;
      expect(line.rot, 0);
    });

    test('화살표는 끝 모양이 없으면 삼각형, 선 끝 JSON 왕복', () {
      const arrow = PageShapeElement(
        id: 'a',
        rect: Rect.fromLTWH(0.1, 0.5, 0.3, 0),
        kind: PageShapeKind.arrow,
        stroke: Colors.white,
      );
      expect(arrow.effectiveTail, PageLineEnd.triangle);
      final both = arrow.copyWith(
        headEnd: PageLineEnd.oval,
        tailEnd: PageLineEnd.diamond,
      );
      final back = PageElement.fromJson(both.toJson())! as PageShapeElement;
      expect(back.headEnd, PageLineEnd.oval);
      expect(back.tailEnd, PageLineEnd.diamond);
    });

    test('돌린 바깥 상자(bounds): 90° 면 화면 폭·높이가 바뀐다', () {
      // 화면 384x216px 상자 → 90° 면 216x384px.
      final e = _box.copyWith(rect: const Rect.fromLTWH(0.4, 0.4, 0.2, 0.2));
      final b = e.copyWith(rot: 90).bounds;
      expect(b.center.dx, closeTo(0.5, 1e-9));
      expect(b.width * 1920, closeTo(216, 1e-6));
      expect(b.height * 1080, closeTo(384, 1e-6));
      expect(e.bounds, e.rect);
    });

    test('custGeom 의 노란 손잡이(ah)를 쓴다', () {
      final geom = PageGeometry.fromJson({
        'custom': {
          'av': [
            ['adj', 'val 25000'],
          ],
          'gd': <List<String>>[],
          'rect': ['l', 't', 'r', 'b'],
          'paths': [
            {
              'w': 0,
              'h': 0,
              'fill': 'norm',
              'stroke': true,
              'cmds': [
                ['M', 'l', 't'],
                ['L', 'r', 't'],
                ['L', 'r', 'b'],
                ['Z'],
              ],
            },
          ],
          'ah': [
            {'x': 'l', 'y': 't', 'adj_x': 'adj', 'min_x': 0, 'max_x': 50000},
          ],
        },
      });
      expect(geom, isNotNull);
      expect(geom!.handles, hasLength(1));
      expect(geom.handles.single.adjX, 'adj');
    });
  });

  group('편집 순수 함수', () {
    test('끌어서 그리기: 끈 상자·누르면 그 자리 가운데·Shift 정사각형·선은 45°', () {
      final base = newShape(const [], null, PageShapeKind.rect);
      final drawn = drawnShape(
        base,
        const Offset(0.6, 0.6),
        const Offset(0.1, 0.2),
        dragged: true,
      );
      expect(drawn.rect.left, closeTo(0.1, 1e-9));
      expect(drawn.rect.top, closeTo(0.2, 1e-9));
      expect(drawn.rect.right, closeTo(0.6, 1e-9));
      expect(drawn.rect.bottom, closeTo(0.6, 1e-9));
      expect(drawn.flipH, isFalse); // 면 도형은 뒤집지 않는다
      final clicked = drawnShape(
        base,
        const Offset(0.3, 0.3),
        const Offset(0.3, 0.3),
        dragged: false,
      );
      expect(clicked.rect.center.dx, closeTo(0.3, 1e-9));
      expect(clicked.rect.width, closeTo(base.rect.width, 1e-9));
      expect(clicked.rect.height, closeTo(base.rect.height, 1e-9));
      final square = drawnShape(
        base,
        const Offset(0.1, 0.1),
        const Offset(0.3, 0.2),
        dragged: true,
        keepRatio: true,
      );
      expect(square.rect.width * 16 / 9, closeTo(square.rect.height, 1e-9));
      final line = newShape(const [], null, PageShapeKind.line);
      final snapped = drawnShape(
        line,
        const Offset(0.2, 0.5),
        const Offset(0.5, 0.52),
        dragged: true,
        keepRatio: true,
      );
      expect(snapped.rect.height, closeTo(0, 1e-9)); // 가로로 붙는다
      final (a, b) = drawnShape(
        line,
        const Offset(0.5, 0.6),
        const Offset(0.2, 0.3),
        dragged: true,
      ).linePoints;
      expect(a, const Offset(0.5, 0.6));
      expect(b, const Offset(0.2, 0.3));
    });

    test('모양 바꾸기: 자리·서식·글 유지, 선 ↔ 면 도형은 안 바뀜', () {
      final from = _box.copyWith(text: '안녕', rot: 15);
      final star = changeShape(from, 'star5');
      expect(star.geometry!.preset, 'star5');
      expect(star.rect, from.rect);
      expect(star.text, '안녕');
      expect(star.rot, 15);
      expect(star.fill, from.fill);
      final back = changeShape(star, PageShapeKind.ellipse);
      expect(back.geometry, isNull);
      expect(back.kind, PageShapeKind.ellipse);
      expect(changeShape(from, PageShapeKind.line), from);
      expect(changeShape(from, 'bentConnector3'), from);
      final line = newShape(const [], null, PageShapeKind.line);
      expect(
        changeShape(line, 'bentConnector3').geometry!.preset,
        'bentConnector3',
      );
      expect(changeShape(line, PageShapeKind.rect), line);
    });

    test('도형 서식: 그라데이션·끝 색·점선·그림자·끝 모양', () {
      var e = applyShapeFormat(_box, 'gradient', 'down');
      expect(e.gradient!.angle, 90);
      expect(e.gradient!.stops.first.$2, _box.fill);
      e = applyShapeFormat(e, 'gradient_end', const Color(0xFF00FF00));
      expect(e.gradient!.stops.last.$2, const Color(0xFF00FF00));
      expect(applyShapeFormat(e, 'gradient', 'off').gradient, isNull);
      expect(applyShapeFormat(e, 'fill', Colors.blue).gradient, isNull);
      expect(applyShapeFormat(e, 'dash', 'sysDot').dash, 'sysDot');
      expect(applyShapeFormat(e, 'shadow', true).shadow, isNotNull);
      final line = newShape(const [], null, PageShapeKind.line);
      final arrow = applyShapeFormat(line, 'tail_end', PageLineEnd.stealth);
      expect(arrow.kind, PageShapeKind.arrow);
      expect(arrow.effectiveTail, PageLineEnd.stealth);
      // 선은 채우기·그라데이션이 없다.
      expect(applyShapeFormat(line, 'gradient', 'down').gradient, isNull);
    });

    test('돌린 도형 크기 바꾸기: 반대쪽 모서리가 화면에서 제자리', () {
      const size = Size(1920, 1080);
      const start = Rect.fromLTWH(0.4, 0.4, 0.2, 0.2);
      final next = Rect.fromLTWH(start.left, start.top, 0.3, 0.3);
      final fixed = keepRotatedAnchor(
        start,
        next,
        PageHandle.bottomRight,
        30,
        size,
      );
      Offset topLeft(Rect r) {
        final c = Offset(r.center.dx * 1920, r.center.dy * 1080);
        final p = Offset(r.left * 1920, r.top * 1080);
        return c + rotateOffset(p - c, 30);
      }

      expect((topLeft(fixed) - topLeft(start)).distance, lessThan(1e-6));
      expect(fixed.width, closeTo(next.width, 1e-9));
      expect(fixed.height, closeTo(next.height, 1e-9));
      expect(
        keepRotatedAnchor(start, next, PageHandle.bottomRight, 0, size),
        next,
      );
    });

    test('맞춤·범위 고르기는 돌린 바깥 상자 기준', () {
      final turned = _box.copyWith(
        id: 't',
        rect: const Rect.fromLTWH(0.4, 0.4, 0.2, 0.2),
        rot: 90,
      );
      final out = alignPageElements([turned], {'t'}, PageAlign.left);
      expect(out.single.bounds.left, closeTo(0, 1e-9));
      // 돌린 상자는 위아래로 길어져(384px → 위 0.322) y 0.33 범위에 걸린다(원래 상자는 0.4 부터).
      expect(
        pageElementsInRange([
          turned,
        ], const Rect.fromLTRB(0.4, 0.33, 0.6, 0.36)),
        ['t'],
      );
    });
  });

  testWidgets('굽기: 그라데이션 양 끝 색, 회전 도형은 돌린 자리에', (tester) async {
    await tester.runAsync(() async {
      const navy = Color(0xFF0B132B);
      final shot = await renderWidgetToImage(
        PageCanvas(
          backgroundColor: navy,
          elements: [
            // x 192~768, y 108~540 — 위 → 아래 빨강 → 파랑.
            _box.copyWith(
              id: 'g',
              rect: const Rect.fromLTWH(0.1, 0.1, 0.3, 0.4),
              gradient: const PageGradient(
                stops: [(0, Color(0xFFFF0000)), (1, Color(0xFF0000FF))],
                angle: 90,
              ),
            ),
            // 가로로 긴 막대(1152~1728 x 486~594)를 90° → 세로 막대(1386~1494 x 252~828).
            _box.copyWith(
              id: 'r',
              rect: const Rect.fromLTWH(0.6, 0.45, 0.3, 0.1),
              fill: Colors.white,
              rot: 90,
            ),
          ],
        ),
        const Size(PageCanvas.width, PageCanvas.height),
      );
      final top = await _pixelAt(shot, 480, 112);
      final bottom = await _pixelAt(shot, 480, 536);
      expect(top.r, greaterThan(0.9));
      expect(bottom.b, greaterThan(0.9));
      expect(await _pixelAt(shot, 1440, 300), Colors.white);
      expect(await _pixelAt(shot, 1200, 540), navy);
      shot.dispose();
    });
  });

  testWidgets('끌어서 그리기: 도형 고르고 끈 자리에, Esc 는 취소', (tester) async {
    final h = await _open(tester, const []);
    await tester.tap(find.byTooltip('도형 넣기'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-shape-ellipse')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-draw-overlay')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-draw-overlay')), findsNothing);

    await tester.tap(find.byTooltip('도형 넣기'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-shape-ellipse')));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(_point(tester, const Offset(0.2, 0.2)));
    await g.moveTo(_point(tester, const Offset(0.3, 0.3)));
    await g.moveTo(_point(tester, const Offset(0.5, 0.6)));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-draw-overlay')), findsNothing);
    await _confirm(tester);
    final shape = h.result!.elements.single as PageShapeElement;
    expect(shape.kind, PageShapeKind.ellipse);
    expect(shape.rect.left, closeTo(0.2, 0.005));
    expect(shape.rect.right, closeTo(0.5, 0.005));
    expect(shape.rect.bottom, closeTo(0.6, 0.005));
  });

  testWidgets('모양 바꾸기 메뉴 → 별, 회전 칸 → 45°', (tester) async {
    final h = await _open(tester, [_box.copyWith(text: '글')]);
    await tester.tapAt(_point(tester, const Offset(0.3, 0.3)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('도형 서식'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('모양 바꾸기 (자리·서식·글 유지)'));
    await tester.pumpAndSettle();
    // 면 도형이면 선 묶음은 없다.
    expect(find.byKey(const ValueKey('page-shape-line')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('page-geom-star5')));
    await tester.pumpAndSettle();
    final rot = find.widgetWithText(TextField, '회전 (°)');
    expect(rot, findsOneWidget);
    await tester.enterText(rot, '45');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await _confirm(tester);
    final shape = h.result!.elements.single as PageShapeElement;
    expect(shape.geometry!.preset, 'star5');
    expect(shape.text, '글');
    expect(shape.rect, _box.rect);
    expect(shape.rot, 45);
  });

  testWidgets('회전 손잡이: 오른쪽으로 끌면 90°, 끌어 옮기면 돌린 채로 화면 방향대로', (tester) async {
    final h = await _open(tester, [_box]);
    await tester.tapAt(_point(tester, const Offset(0.3, 0.3)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final handle = find.byKey(const ValueKey('page-rotate-handle'));
    expect(handle, findsOneWidget);
    final g = await tester.startGesture(tester.getCenter(handle));
    await g.moveTo(_point(tester, const Offset(0.4, 0.3)));
    await g.moveTo(_point(tester, const Offset(0.55, 0.3)));
    await g.up();
    await tester.pumpAndSettle();
    // 오른쪽으로 끌어 옮긴다(돌린 덮개 안 끌기는 화면 방향으로 되돌린다).
    await tester.dragFrom(
      _point(tester, const Offset(0.3, 0.3)),
      Offset(tester.getRect(find.byType(PageCanvas)).width * 0.1, 0),
    );
    await tester.pumpAndSettle();
    await _confirm(tester);
    final shape = h.result!.elements.single;
    expect(shape.rot, closeTo(90, 0.5));
    // 끌기 문턱만큼 덜 가지만 방향은 화면 오른쪽(돌린 덮개 좌표 그대로면 아래로 간다).
    expect(shape.rect.left, inExclusiveRange(0.26, 0.31));
    expect(shape.rect.top, closeTo(0.2, 0.002));
  });
}
