// PPT 특수 모양(말풍선·구름·별·자유 경로) 요소: JSON 왕복·옛 판 보존·굽기 픽셀(꼬리 안 잘림·뒤집기)·글 영역·편집 창 글 편집.
// 기획 planning/ppt-element-import/.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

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
      closeTo(area.width - 2 * PageShapeElement.textInsetH * canvas.height / 540, 1),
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
}
