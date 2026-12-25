// PPT 특수 모양(말풍선·구름·별·자유 경로) 요소: JSON 왕복·옛 판 보존·굽기 픽셀(꼬리 안 잘림·뒤집기)·글 영역·편집 창 글 편집.
// 기획 planning/ppt-element-import/.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/domain/shape_geometry.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/presentation/lyrics_overlay_renderer.dart';
import 'package:worship_slides/src/features/praise/presentation/page_canvas.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_dialog.dart';
import 'package:worship_slides/src/features/praise/presentation/page_rich_text.dart';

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

/// PPT 가져오기(`pptx_layout.py` `_as_geom`)가 내는 모양 그대로(키 순서 포함).
Map<String, dynamic> _calloutJson({bool flip = false}) => {
  'type': 'geom',
  'id': 'c1',
  'rect': [0.25, 0.2, 0.25, 0.25],
  'geom': {
    'preset': 'wedgeEllipseCallout',
    'adj': {'adj1': -40000, 'adj2': 80000},
  },
  'fill': '#FF0000',
  'fill_alpha': 1.0,
  'stroke': null,
  'stroke_width': 0.0,
  'flip_h': flip,
  'flip_v': false,
  'text': '말풍선',
  'font_size': 20.0,
  'color': '#000000',
  'bold': false,
  'align': 'center',
  'font_family': 'Pretendard',
  'valign': 'middle',
};

PageShapeElement _callout({bool flip = false}) =>
    PageElement.fromJson(_calloutJson(flip: flip))! as PageShapeElement;

Future<Color> _pixelAt(ui.Image image, int x, int y) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final b = data!.buffer.asUint8List();
  final o = (y * image.width + x) * 4;
  return Color.fromARGB(b[o + 3], b[o], b[o + 1], b[o + 2]);
}

/// 편집 창 되돌리기 키: macOS 는 ⌘, 그 밖은 Ctrl(`PageEditorDialog._isMac` 과 같다 — 테스트도 실제 OS 를 따른다).
final _cmd = Platform.isMacOS
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

void main() {
  setUpAll(() {
    PresetShapes.loadFromString(
      File(PresetShapes.assetPath).readAsStringSync(),
    );
  });

  group('JSON', () {
    test('가져오기 JSON 을 그대로 읽고 같은 모양·순서로 쓴다', () {
      final e = _callout();
      expect(e.geometry?.preset, 'wedgeEllipseCallout');
      expect(e.geometry?.adj, {'adj1': -40000.0, 'adj2': 80000.0});
      expect(e.shapeLabel, '타원 말풍선');
      expect(e.holdsText, isTrue);
      expect(jsonEncode(e.toJson()), jsonEncode(_calloutJson()));
    });

    test('복사·서식 적용·옮기기 뒤에도 모양이 남는다', () {
      final e = _callout();
      final moved = e.copyWith(rect: const Rect.fromLTWH(0.3, 0.3, 0.2, 0.2));
      expect(moved.geometry, e.geometry);
      expect(applyShapeFormat(e, 'fill', Colors.blue).geometry, e.geometry);
      final back = PageElement.fromJson(moved.toJson())! as PageShapeElement;
      expect(back, moved);
    });

    test('이 판이 모르는 프리셋 이름도 지우지 않는다(모양만 안 그림)', () {
      final json = {
        ..._calloutJson(),
        'geom': {'preset': 'futureShape', 'adj': {'x': 1}},
      };
      final e = PageElement.fromJson(json)! as PageShapeElement;
      expect(e.geometry?.def, isNull);
      expect(e.toJson()['geom'], {'preset': 'futureShape', 'adj': {'x': 1}});
      expect(e.shapeLabel, '특수 도형');
    });

    test('깨진 geom 은 모르는 요소로 JSON 그대로 보존', () {
      final json = {..._calloutJson(), 'geom': 'nope'};
      final e = PageElement.fromJson(json);
      expect(e, isA<PageUnknownElement>());
      expect(e!.toJson(), json);
    });

    test('자유 경로(custom)', () {
      final e =
          PageElement.fromJson({
                ..._calloutJson(),
                'geom': {
                  'custom': {
                    'av': [],
                    'gd': [],
                    'rect': ['l', 't', 'r', 'b'],
                    'paths': [
                      {
                        'w': 10,
                        'h': 10,
                        'fill': 'norm',
                        'stroke': true,
                        'cmds': [
                          ['M', '5', '0'],
                          ['L', '10', '10'],
                          ['L', '0', '10'],
                          ['Z'],
                        ],
                      },
                    ],
                  },
                },
              })!
              as PageShapeElement;
      expect(e.shapeLabel, '자유형 도형');
      expect(e.geometry!.outline(const Size(100, 100)), isNotNull);
    });
  });

  testWidgets('굽기: 말풍선 몸통·상자 밖 꼬리를 칠하고 상자 모서리는 비운다, 뒤집으면 꼬리가 반대편', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const navy = Color(0xFF0B132B);
      const red = Color(0xFFFF0000);
      Future<ui.Image> shot(PageElement e) => renderWidgetToImage(
        PageCanvas(backgroundColor: navy, elements: [e]),
        const Size(PageCanvas.width, PageCanvas.height),
      );
      // 상자 x 480~960, y 216~486 (480×270). 꼬리 끝 = (0.1w, 1.3h) = (528, 567) — 상자 아래 밖.
      // (548, 540) = 꼬리 안, 뒤집으면 상자 가운데(720) 기준 거울상 (892, 540).
      final plain = await shot(_callout().copyWith(text: ''));
      expect(await _pixelAt(plain, 720, 351), red); // 몸통 가운데
      expect(await _pixelAt(plain, 485, 221), navy); // 상자 왼쪽 위 모서리 = 타원 밖
      expect(await _pixelAt(plain, 548, 540), red); // 꼬리(상자 밖)
      expect(await _pixelAt(plain, 892, 540), navy);
      plain.dispose();
      final flipped = await shot(_callout(flip: true).copyWith(text: ''));
      expect(await _pixelAt(flipped, 892, 540), red);
      expect(await _pixelAt(flipped, 548, 540), navy);
      flipped.dispose();
    });
  });

  test('굽기 캐시 키: 쓰는 프리셋 정의가 바뀌면 달라지고, 특수 모양 없는 페이지는 그대로', () async {
    final original = File(PresetShapes.assetPath).readAsStringSync();
    final plain = PageElement.fromJson({
      'type': 'shape',
      'id': 'r1',
      'rect': [0.1, 0.1, 0.2, 0.2],
      'shape': 'rect',
    })!;
    Future<String> key(PageElement e) =>
        PageComposer.cacheKey([e], Colors.black, null, const []);
    final callout1 = await key(_callout());
    final plain1 = await key(plain);
    final defs = (jsonDecode(original) as Map).cast<String, dynamic>();
    (defs['wedgeEllipseCallout'] as Map)['rect'] = ['0', '0', 'w', 'h'];
    PresetShapes.loadFromString(jsonEncode(defs));
    addTearDown(() => PresetShapes.loadFromString(original));
    expect(await key(_callout()), isNot(callout1));
    expect(await key(plain), plain1);
  });

  testWidgets('글은 정의의 글 영역(타원 말풍선 = 약 71%) 안에 놓인다', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final e = _callout();
    await tester.pumpWidget(
      MaterialApp(
        home: PageCanvas(backgroundColor: Colors.black, elements: [e]),
      ),
    );
    final text = tester.getRect(find.byType(PageTextBlock));
    final canvas = tester.getRect(find.byType(PageCanvas));
    final box = Rect.fromLTWH(
      canvas.left + e.rect.left * canvas.width,
      canvas.top + e.rect.top * canvas.height,
      e.rect.width * canvas.width,
      e.rect.height * canvas.height,
    );
    final area = e.geometry!.outline(box.size)!.textRect.shift(box.topLeft);
    expect(area.width / box.width, closeTo(0.707, 0.01));
    expect(text.left, greaterThanOrEqualTo(area.left - 0.5));
    expect(text.right, lessThanOrEqualTo(area.right + 0.5));
    // 안쪽 여백(좌우 7.2pt) 만큼 글 영역보다 좁다.
    expect(
      text.width,
      closeTo(area.width - PageShapeElement.defaultInset.horizontal * canvas.height / 540, 1),
    );
  });

  testWidgets('편집 창: 이름 표시, Enter 로 말풍선 안 글을 고친다', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    PageEditorResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<PageEditorResult>(
                context: context,
                builder: (_) => PageEditorDialog(
                  elements: [_callout()],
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
    expect(find.bySemanticsLabel(RegExp('도형: 타원 말풍선')), findsOneWidget);
    // 말풍선 가운데를 눌러 고른다(캔버스 비율 좌표 → 화면).
    final canvas = tester.getRect(find.byType(PageCanvas));
    final e = _callout();
    await tester.tapAt(
      canvas.topLeft +
          Offset(
            e.rect.center.dx * canvas.width,
            e.rect.center.dy * canvas.height,
          ),
    );
    // 한 번 누르기는 더블클릭과 가르느라 조금 뒤에 확정된다.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('타원 말풍선'), findsWidgets); // 오른쪽 패널 이름
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.byType(QuillEditor), findsOneWidget);
    final c = tester.widget<QuillEditor>(find.byType(QuillEditor)).controller;
    c.replaceText(0, c.document.length - 1, '고친 글', null);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    final shape = result!.elements.single as PageShapeElement;
    expect(shape.text, '고친 글');
    expect(shape.geometry?.preset, 'wedgeEllipseCallout');
    expect(shape.toJson()['type'], 'geom');
  });

  group('노란 조절 손잡이 (2차)', () {
    PageShapeElement rectShape() => PageElement.fromJson({
      'type': 'shape',
      'id': 'r1',
      'rect': [0.0, 0.4, 0.5, 0.5],
      'shape': 'rect',
      'fill': '#0000FF',
    })! as PageShapeElement;

    /// 편집 창을 열고 (창 State 대신) '확인' 으로 결과를 받는 함수를 돌려준다.
    Future<Future<PageEditorResult?> Function()> openEditor(
      WidgetTester tester,
      List<PageElement> elements,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      PageEditorResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<PageEditorResult>(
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
      return () async {
        await tester.tap(find.text('확인'));
        await tester.pumpAndSettle();
        return result;
      };
    }

    Rect canvasRect(WidgetTester tester) =>
        tester.getRect(find.byType(PageCanvas));

    Offset at(WidgetTester tester, Offset ratio) {
      final c = canvasRect(tester);
      return c.topLeft + Offset(ratio.dx * c.width, ratio.dy * c.height);
    }

    Future<void> tapAt(WidgetTester tester, Offset p) async {
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    /// 지금 꼬리 끝(캔버스 화면 좌표).
    Offset tipOf(Rect c, PageShapeElement e) {
      final box = Rect.fromLTWH(
        c.left + e.rect.left * c.width,
        c.top + e.rect.top * c.height,
        e.rect.width * c.width,
        e.rect.height * c.height,
      );
      final o = e.geometry!.outline(box.size, flipH: e.flipH, flipV: e.flipV)!;
      return box.topLeft + o.handlePoints.first;
    }

    testWidgets('하나 고르면 보이고, 여럿 고르거나 글 편집 중이면 숨는다', (tester) async {
      await openEditor(tester, [rectShape(), _callout()]);
      expect(find.byKey(const ValueKey('page-adjust-0')), findsNothing);
      await tapAt(tester, at(tester, _callout().rect.center));
      expect(find.byKey(const ValueKey('page-adjust-0')), findsOneWidget);
      expect(find.bySemanticsLabel('조절 손잡이 1'), findsOneWidget);
      // Shift+클릭으로 사각형을 더하면 숨는다.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tapAt(tester, at(tester, const Offset(0.1, 0.8)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.byKey(const ValueKey('page-adjust-0')), findsNothing);
      // 말풍선 하나만 다시 골라 글 편집에 들어가면 숨는다.
      await tapAt(tester, at(tester, _callout().rect.center));
      expect(find.byKey(const ValueKey('page-adjust-0')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byType(QuillEditor), findsOneWidget);
      expect(find.byKey(const ValueKey('page-adjust-0')), findsNothing);
    });

    testWidgets('꼬리 끝을 끌면 놓은 자리로 가고 adj 에 남는다, ⌘/Ctrl+Z 로 되돌린다', (
      tester,
    ) async {
      final done = await openEditor(tester, [_callout()]);
      await tapAt(tester, at(tester, _callout().rect.center));
      final handle = find.byKey(const ValueKey('page-adjust-0'));
      final from = tester.getCenter(handle);
      final drop = at(tester, const Offset(0.7, 0.6));
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(from, drop, i / 10)!);
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      // 끈 뒤 손잡이(= 꼬리 끝)가 놓은 자리에 있다(마우스 끌기 시작 문턱 몇 px 차이).
      final moved = tester.getCenter(handle);
      expect((moved - drop).distance, lessThan(4));

      // Ctrl+Z → 원래 꼬리.
      await tester.sendKeyDownEvent(_cmd);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(_cmd);
      await tester.pumpAndSettle();
      expect((tester.getCenter(handle) - from).distance, lessThan(1));
      // 다시 하기 대신 한 번 더 끌어서 결과 JSON 을 본다.
      final g2 = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 10; i++) {
        await g2.moveTo(Offset.lerp(from, drop, i / 10)!);
        await tester.pump();
      }
      await g2.up();
      await tester.pumpAndSettle();
      final c = canvasRect(tester);
      final shape = (await done())!.elements.single as PageShapeElement;
      final adj = (shape.toJson()['geom'] as Map)['adj'] as Map;
      expect(adj['adj1'], isA<int>());
      expect(adj['adj1'], greaterThan(0)); // 꼬리가 오른쪽으로
      expect((tipOf(c, shape) - drop).distance, lessThan(4));
    });

    testWidgets('끄는 중 Esc = 끌기 전 모양, 되돌리기 기록도 안 남는다', (tester) async {
      final done = await openEditor(tester, [_callout()]);
      await tapAt(tester, at(tester, _callout().rect.center));
      final handle = find.byKey(const ValueKey('page-adjust-0'));
      final from = tester.getCenter(handle);
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 5; i++) {
        await g.moveTo(from + Offset(30.0 * i, 0));
        await tester.pump();
      }
      expect((tester.getCenter(handle) - from).distance, greaterThan(50));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      final shape = (await done())!.elements.single as PageShapeElement;
      expect(shape.geometry!.adj, _callout().geometry!.adj);
    });

    testWidgets('끄는 중 ⌘/Ctrl+Z = 끌기 전 모양, 남은 움직임은 무시', (tester) async {
      final done = await openEditor(tester, [_callout()]);
      await tapAt(tester, at(tester, _callout().rect.center));
      final handle = find.byKey(const ValueKey('page-adjust-0'));
      final from = tester.getCenter(handle);
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 5; i++) {
        await g.moveTo(from + Offset(30.0 * i, 0));
        await tester.pump();
      }
      await tester.sendKeyDownEvent(_cmd);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(_cmd);
      await tester.pump();
      await g.moveTo(from + const Offset(200, 40));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      final shape = (await done())!.elements.single as PageShapeElement;
      expect(shape.geometry!.adj, _callout().geometry!.adj);
    });

    testWidgets('슬라이드 밖으로 끌면 꼬리 끝은 가장자리에 멈춘다', (tester) async {
      final done = await openEditor(tester, [_callout()]);
      await tapAt(tester, at(tester, _callout().rect.center));
      final handle = find.byKey(const ValueKey('page-adjust-0'));
      final from = tester.getCenter(handle);
      final c = canvasRect(tester);
      final outside = Offset(c.left - 60, from.dy);
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(from, outside, i / 10)!);
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      final shape = (await done())!.elements.single as PageShapeElement;
      expect((tipOf(c, shape).dx - c.left).abs(), lessThan(4));
    });

    testWidgets('상자 밖 꼬리를 누르면 그 말풍선, 꼬리 옆 빈 곳은 아래 도형', (tester) async {
      // 꼬리는 상자 왼쪽 아래로 나가 사각형 위에 걸친다(말풍선이 뒤 = 위).
      final e = _callout();
      Offset rel(double x, double y) => Offset(
        e.rect.left + e.rect.width * x,
        e.rect.top + e.rect.height * y,
      );
      final done = await openEditor(tester, [rectShape(), e]);
      // 꼬리 몸통 위(상자 밖).
      final tail = Offset.lerp(
        at(tester, e.rect.center),
        tipOf(canvasRect(tester), e),
        0.8,
      )!;
      await tapAt(tester, tail);
      expect(find.byKey(const ValueKey('page-adjust-0')), findsOneWidget);
      // 꼬리 옆, 상자 밖 사각형 위 → 사각형.
      await tapAt(tester, at(tester, rel(0.95, 1.3)));
      expect(find.byKey(const ValueKey('page-adjust-0')), findsNothing);
      await done();
    });
  });

  group('코드 리뷰 고침', () {
    test('연결선 뒤에 넣는 사각형은 연결선 서식(채우기 없음·흰 선)을 안 이어받는다', () {
      final connector = newGeomShape(const [], null, 'bentConnector3');
      expect(connector.isOpenLine, isTrue);
      final rect = newShape([connector], connector.id, PageShapeKind.rect);
      expect(rect.fill, isNotNull);
      expect(rect.stroke, isNull);
    });

    test('가로선 → 연결선은 높이가 생겨 보이고, 회전 연결선 → 선은 회전이 0', () {
      final line = newShape(const [], null, PageShapeKind.line);
      expect(line.rect.height, 0);
      final bent = changeShape(line, 'bentConnector3');
      expect(bent.isOpenLine, isTrue);
      expect(bent.rect.height, greaterThan(0));
      final rotated = newGeomShape(
        const [],
        null,
        'bentConnector3',
      ).copyWith(rot: 30);
      final back = changeShape(rotated, PageShapeKind.line);
      expect(back.kind, PageShapeKind.line);
      expect(back.rot, 0);
    });
  });
}
