import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/presentation/lyrics_overlay_renderer.dart';
import 'package:worship_slides/src/features/praise/presentation/page_canvas.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_dialog.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_ribbon.dart';
import 'package:worship_slides/src/features/praise/presentation/page_rich_text.dart';
import 'package:worship_slides/src/features/praise/presentation/page_table_ops.dart';

// 표 요소: 모델(JSON·깨진 표·합친 칸), 굽기 픽셀, 열·행 크기, 편집 창(옮기기·칸 편집·Tab·경계 끌기·리본·나누기).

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

/// 3열 3행(1920x1080 px 로 x 192·576·960·1344, y 216·324·432·540). 첫 행 앞 두 칸이 합쳐졌고 (2,2) 자리는 비었다.
Map<String, dynamic> _json({Object? lines, List? cells}) => {
  'type': 'table',
  'id': 't',
  'rect': [0.1, 0.2, 0.6, 0.3],
  'cols': [100, 100, 100],
  'rows': [50, 50, 50],
  'cells':
      cells ??
      [
        {'r': 0, 'c': 0, 'cs': 2, 'fill': '#FF0000', 'text': '제목', ..._small},
        {'r': 0, 'c': 2, 'fill': '#00FF00', 'text': '나', ..._small},
        {'r': 1, 'c': 0, 'fill': '#0000FF', 'text': '다', ..._small},
        {'r': 1, 'c': 1, 'fill': null, 'text': '라', ..._small},
        {'r': 1, 'c': 2, 'fill': '#0000FF', 'fill_alpha': 0.5, ..._small},
        {'r': 2, 'c': 0, 'fill': '#FFFFFF', 'text': '바', ..._small},
        {'r': 2, 'c': 1, 'fill': '#FFFFFF', 'text': '사', ..._small},
      ],
  'lines': ?lines,
};

const _small = {'font_size': 12.0, 'font_family': '맑은 고딕'};

PageTableElement _table([Map<String, dynamic>? json]) =>
    PageElement.fromJson(jsonDecode(jsonEncode(json ?? _json())))
        as PageTableElement;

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

List<PageElement> _now(WidgetTester t) =>
    t.widget<PageCanvas>(find.byType(PageCanvas)).elements;

PageTableElement _nowTable(WidgetTester t) =>
    _now(t).whereType<PageTableElement>().single;

String _text(PageTableElement t, int r, int c) => t.cellAt(r, c).box.text;

/// 1920x1080 px 좌표의 화면 좌표.
Offset _at(WidgetTester t, double x, double y) {
  final box = t.getRect(find.byType(PageCanvas));
  return box.topLeft + Offset(x, y) * (box.width / 1920);
}

Future<void> _tapAt(WidgetTester t, double x, double y) async {
  await t.tapAt(_at(t, x, y));
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _doubleTapAt(WidgetTester t, double x, double y) async {
  await t.tapAt(_at(t, x, y));
  await t.pump(const Duration(milliseconds: 80));
  await t.tapAt(_at(t, x, y));
  await t.pumpAndSettle();
}

/// [from] 에서 1920x1080 px 로 [by] 만큼 끈다.
Future<void> _drag(WidgetTester t, Offset from, Offset by) async {
  final g = await t.startGesture(
    _at(t, from.dx, from.dy),
    kind: PointerDeviceKind.mouse,
  );
  await g.moveTo(_at(t, from.dx + by.dx / 2, from.dy + by.dy / 2));
  await g.moveTo(_at(t, from.dx + by.dx, from.dy + by.dy));
  await t.pump();
  await g.up();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _undo(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.undo_rounded));
  await t.pump();
}

QuillController _quill(WidgetTester t) =>
    t.widget<QuillEditor>(find.byType(QuillEditor)).controller;

/// 편집 중인 칸의 글을 [text] 로 바꾼다.
Future<void> _type(WidgetTester t, String text) async {
  final c = _quill(t);
  c.replaceText(
    0,
    c.document.length - 1,
    text,
    TextSelection.collapsed(offset: text.length),
  );
  await t.pump();
}

Future<List<int>> _pixels(ui.Image image) async => (await image.toByteData(
  format: ui.ImageByteFormat.rawRgba,
))!.buffer.asUint8List();

Future<List<int>> _bake(List<PageElement> elements) async => _pixels(
  await renderWidgetToImage(
    PageCanvas(elements: elements, backgroundColor: Colors.black),
    const Size(PageCanvas.width, PageCanvas.height),
  ),
);

Color _pixel(List<int> b, int x, int y) {
  final o = (y * 1920 + x) * 4;
  return Color.fromARGB(b[o + 3], b[o], b[o + 1], b[o + 2]);
}

void main() {
  setUpAll(() async {
    for (final family in ['Pretendard', '맑은 고딕']) {
      final loader = FontLoader(family)
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('assets/fonts/Pretendard-Regular.ttf').readAsBytesSync(),
            ),
          ),
        );
      await loader.load();
    }
  });

  group('모델', () {
    const line = {
      'h': 1,
      'from': 0,
      'to': 3,
      'stroke': '#FFFFFF',
      'stroke_width': 2.0,
      'dash': 'dash',
    };

    test('JSON 왕복: 읽은 그대로 다시 쓴다(기본값 생략·합친 칸·빈자리·선·클릭 단계)', () {
      final json = {
        ..._json(
          lines: [
            line,
            {
              'v': 0,
              'from': 1,
              'to': 2,
              'stroke': '#112233',
              'stroke_width': 1.0,
            },
          ],
        ),
        'appear': 1,
        'disappear': 2,
        'anim_in': {
          'start': 0,
          'dur': 500,
          'fx': [
            {'t': 'fade'},
          ],
        },
      };
      final t = _table(json);
      expect(jsonDecode(jsonEncode(t.toJson())), json);
      expect(_table(t.toJson()), t);
      // 빈자리는 투명한 빈 칸.
      expect(t.cells, hasLength(8));
      expect(t.cellAt(2, 2).box.fill, isNull);
      // 합친 칸은 덮는 자리 어디로 물어도 같은 칸.
      expect(t.cellAt(0, 1), t.cellAt(0, 0));
      expect(t.xs, [192, 576, 960, 1344]);
      expect(t.ys, [216, 324, 432, 540]);
    });

    test('서식 있는 글·그라데이션·여백도 그대로', () {
      final cell = {
        'r': 0,
        'c': 0,
        'fill': '#000000',
        'fill_grad': {
          'type': 'linear',
          'angle': 90.0,
          'stops': [
            [0.0, '#000000', 1.0],
            [1.0, '#FFFFFF', 0.5],
          ],
        },
        'text': '가',
        'color': '#F8E3A3',
        'bold': true,
        'align': 'left',
        'rich':
            '[{"insert":"가","attributes":{"italic":true}},{"insert":"\\n"}]',
        'valign': 'top',
        'inset': [5.0, 2.0, 5.0, 2.0],
      };
      final t = _table(_json(cells: [cell]));
      expect(jsonDecode(jsonEncode(t.toJson()))['cells'], [cell]);
    });

    test('깨진 표는 원본 JSON 그대로 모르는 요소로 보존한다', () {
      final cell = {'r': 0, 'c': 0, 'fill': null};
      for (final broken in [
        {..._json(), 'cols': []},
        {
          ..._json(),
          'cols': [100, 0, 100],
        },
        {..._json(), 'rows': 'x'},
        {..._json(), 'rect': 'x'},
        {..._json(), 'cells': null},
        _json(cells: [cell, cell]), // 겹침
        _json(cells: ['x']),
        _json(
          cells: [
            {...cell, 'cs': 4},
          ],
        ), // 표 밖
        _json(
          lines: [
            {...line, 'to': 9},
          ],
        ),
        _json(
          lines: [
            {...line, 'v': 1},
          ],
        ), // 가로·세로 둘 다
      ]) {
        final e = PageElement.fromJson(jsonDecode(jsonEncode(broken)));
        expect(e, isA<PageUnknownElement>(), reason: '$broken');
        expect(e!.toJson(), broken);
      }
    });

    test('표 없는 목록은 flatElements 가 그대로 두고, 표에만 쓰인 글꼴·글도 센다', () {
      const text = PageTextElement(
        id: 'a',
        rect: Rect.fromLTWH(0, 0, 1, 1),
        text: '',
      );
      expect(flatElements([text]), [text]);
      expect(pageFontFamilies([text, _table()]), {'맑은 고딕'});
      expect(pageAutoName([text, _table()]), '제목');
    });

    test('테두리 색: 없으면 합친 칸 안을 뺀 모든 경계에 1pt, 있으면 색만, 없음은 모두 삭제', () {
      final t = applyTableFormat(_table(), 'stroke', Colors.white);
      // 가로 4줄 + 세로 바깥 2 + 세로 안쪽(1번은 첫 행이 합친 칸이라 1행부터) 2.
      expect(t.lines, hasLength(8));
      final v1 = t.lines.singleWhere((l) => !l.row && l.at == 1);
      expect((v1.from, v1.to, v1.width), (1, 3, 1.0));
      final red = applyTableFormat(
        applyTableFormat(t, 'stroke_width', 4.0),
        'stroke',
        const Color(0xFFFF0000),
      );
      expect(red.lines.map((l) => (l.width, l.stroke)).toSet(), {
        (4.0, const Color(0xFFFF0000)),
      });
      expect(applyTableFormat(red, 'stroke', null).lines, isEmpty);
    });

    test('투명도는 채운 칸만', () {
      final t = applyTableFormat(_table(), 'fill_alpha', 0.3);
      expect(t.cellAt(0, 0).box.fillAlpha, 0.3);
      expect(t.cellAt(1, 1).box.fillAlpha, 1);
    });
  });

  group('크기', () {
    test('열 경계: 양옆 두 열만, 표 폭 그대로, 하한 2%, 0 이면 그대로', () {
      final t = _table();
      final moved = dragTableEdge(t, (row: false, at: 1), 100);
      expect(moved.colWidths, [484, 284, 384]);
      expect(moved.rect.width, closeTo(t.rect.width, 1e-9));
      expect(moved.rowHeights, t.rowHeights);
      expect(dragTableEdge(t, (row: false, at: 1), 9999).colWidths[1], 39);
      expect(dragTableEdge(t, (row: false, at: 1), 0), same(t));
    });

    test('열이 좁아져 글이 넘치면 그 행만 늘고, 다른 행은 그대로', () {
      final t = _table().mapCells(
        (b) => b.copyWith(text: '한 낱말씩 여러 줄로 감기는 긴 글'),
        where: (c) => c.r == 1 && c.c == 1,
      );
      final moved = dragTableEdge(t, (row: false, at: 1), 300);
      expect(moved.rowHeights[0], t.rowHeights[0]);
      expect(moved.rowHeights[1], greaterThan(t.rowHeights[1]));
      expect(moved.rowHeights[2], t.rowHeights[2]);
      expect(moved.ys.first, t.ys.first);
    });

    test('행 경계: 그 행과 표 높이만, 글 높이에서 멈춘다', () {
      final t = _table();
      final taller = dragTableEdge(t, (row: true, at: 2), 40);
      expect(taller.rowHeights, [108, 148, 108]);
      expect(taller.ys.last, 580);
      final least = dragTableEdge(t, (row: true, at: 2), -9999);
      expect(least.rowHeights[1], tableCellNeed(t, t.cellAt(1, 0)));
      expect(least.rowHeights[2], 108);
    });

    test('손잡이 크기: 비율 유지, 글자 크기 그대로, 글 높이에서 멈추고 반대쪽 변 고정', () {
      final t = _table();
      final bigger = resizeTable(t, const Rect.fromLTWH(0.1, 0.2, 0.9, 0.6));
      expect(bigger.cols, t.cols);
      expect(bigger.rows, t.rows);
      expect(bigger.cells, t.cells);
      final flat = resizeTable(
        t,
        const Rect.fromLTRB(0.1, 0.48, 0.7, 0.5),
        keepBottom: true,
      );
      expect(flat.rowHeights.toSet(), {tableCellNeed(t, t.cellAt(1, 0))});
      expect(flat.ys.last, 540);
    });

    test('경계 잡기: 양쪽 4px, 좁은 칸은 2~4px, 합친 칸 안쪽·바깥 변(아래 빼고) 제외', () {
      final t = _table();
      const s = 0.5; // 화면 px = 1920 px 의 절반
      expect(tableEdgeAt(t, const Offset(584, 380), s), (row: false, at: 1));
      expect(tableEdgeAt(t, const Offset(585, 380), s), isNull);
      // 첫 행은 앞 두 칸이 합쳐져 1번 세로 경계가 없다.
      expect(tableEdgeAt(t, const Offset(576, 270), s), isNull);
      expect(tableEdgeAt(t, const Offset(400, 324), s), (row: true, at: 1));
      // 둘 다 걸리면 가까운 쪽, 같으면 열.
      expect(tableEdgeAt(t, const Offset(578, 431), s), (row: true, at: 2));
      expect(tableEdgeAt(t, const Offset(576, 432), s), (row: false, at: 1));
      // 맨 아래 변은 안쪽만, 위·왼쪽·오른쪽 변은 경계가 아니다.
      expect(tableEdgeAt(t, const Offset(400, 536), s), (row: true, at: 3));
      expect(tableEdgeAt(t, const Offset(400, 542), s), isNull);
      expect(tableEdgeAt(t, const Offset(400, 216), s), isNull);
      expect(tableEdgeAt(t, const Offset(192, 270), s), isNull);
      expect(tableEdgeAt(t, const Offset(1344, 270), s), isNull);
      // 화면 폭 36px 미만이면 열 경계 없음(1152 × 0.03).
      expect(tableEdgeAt(t, const Offset(576, 380), 0.03), isNull);
    });
  });

  group('행·열·합치기', () {
    // 3열 3행: 첫 행 앞 두 칸이 합쳐졌고 글은 제목·나 / 다·라·'' / 바·사·빈자리.
    List<List<String>> texts(PageTableElement t) => [
      for (var r = 0; r < t.rows.length; r++)
        [for (var c = 0; c < t.cols.length; c++) _text(t, r, c)],
    ];
    PageTableRange at(int r, int c, [int? r2, int? c2]) =>
        tableRange(_table(), (r, c), (r2 ?? r, c2 ?? c));
    // 모양이 바뀐 표가 저장 형식으로도 멀쩡한지(겹침·범위 검사는 읽을 때 한다).
    PageTableElement ok(PageTableElement? t) {
      expect(_table(t!.toJson()), t);
      return t;
    }

    test('범위는 걸친 합친 칸을 통째로 담는다', () {
      expect(at(1, 0), (r: 1, c: 0, rEnd: 2, cEnd: 1));
      expect(at(1, 1, 0, 1), (r: 0, c: 0, rEnd: 2, cEnd: 2));
    });

    test('행 넣기: 서식·높이를 따르고 글은 비고, 나머지 자리는 그대로', () {
      final t = ok(
        insertTableLines(_table(), at(1, 0), row: true, after: true),
      );
      expect(texts(t).map((r) => r.first), ['제목', '다', '', '바']);
      expect(t.cellAt(2, 0).box.fill, const Color(0xFF0000FF));
      expect(t.cellAt(2, 0).box.fontFamily, '맑은 고딕');
      expect(t.rowHeights, [108, 108, 108, 108]);
      expect(t.rect.topLeft, _table().rect.topLeft);
      final top = ok(
        insertTableLines(_table(), at(1, 0, 2, 0), row: true, after: false),
      );
      expect(texts(top).map((r) => r.first), ['제목', '', '', '다', '바']);
    });

    test('열 넣기: 합친 칸을 가로지르면 합친 칸이 넓어진다', () {
      final t = ok(
        insertTableLines(_table(), at(1, 0), row: false, after: true),
      );
      expect(t.cellAt(0, 0).cs, 3);
      expect(texts(t)[1], ['다', '', '라', '']);
      expect(t.colWidths, [384, 384, 384, 384]);
      // 1152 + 384 = 1536 → 왼쪽 192 에서 오른쪽 1728, 슬라이드 안.
      expect(t.xs.last, 1728);
    });

    test('커져서 슬라이드를 넘으면 당기고, 그래도 넘치면 줄인다', () {
      var t = _table();
      for (var i = 0; i < 6; i++) {
        t = ok(
          insertTableLines(
            t,
            tableRange(t, (1, 2), (1, 2)),
            row: false,
            after: true,
          ),
        );
        expect(t.xs.first, greaterThanOrEqualTo(0));
        expect(t.xs.last, lessThanOrEqualTo(1920));
      }
      expect(t.cols, hasLength(9));
    });

    test('칸 300개를 넘기면 넣지 않는다', () {
      final big = newTable(10, 30);
      expect(
        insertTableLines(
          big,
          tableRange(big, (0, 0), (0, 0)),
          row: true,
          after: true,
        ),
        isNull,
      );
    });

    test('행·열 지우기: 합친 칸은 줄고 글은 남는다. 다 지우면 null', () {
      final t = ok(deleteTableLines(_table(), at(1, 0), row: false));
      expect(t.cellAt(0, 0).cs, 1);
      expect(texts(t), [
        ['제목', '나'],
        ['라', ''],
        ['사', ''],
      ]);
      expect(texts(ok(deleteTableLines(_table(), at(0, 0), row: true))).first, [
        '다',
        '라',
        '',
      ]);
      expect(deleteTableLines(_table(), at(0, 0, 2, 0), row: true), isNull);
    });

    test('넣었다 지우면 테두리까지 처음 그대로(맨 위·가운데·맨 아래, 행·열)', () {
      final t = applyTableFormat(
        applyTableFormat(_table(), 'stroke', Colors.white),
        'stroke',
        const Color(0xFFFF0000),
        range: at(1, 1),
      );
      for (final row in [true, false]) {
        for (final after in [true, false]) {
          for (var i = 1; i < 3; i++) {
            final g = tableRange(t, (i, i), (i, i));
            final more = ok(insertTableLines(t, g, row: row, after: after));
            final n = after ? i + 1 : i;
            final back = ok(
              deleteTableLines(
                more,
                tableRange(more, (n, n), (n, n)),
                row: row,
              ),
            );
            // 가운데 넣기는 새 행이 이웃 선을 복사하므로 지우면 원래 선이 돌아온다.
            expect(back.lines, t.lines, reason: '$row $after $i');
            expect(texts(back), texts(t));
          }
        }
      }
    });

    test('고른 칸 테두리: 그 칸 네 변만 바꾸고 없애기, 두께는 있는 변만', () {
      final red = applyTableFormat(
        _table(),
        'stroke',
        const Color(0xFFFF0000),
        range: at(1, 0),
      );
      expect(red.lines, hasLength(4));
      expect(red.lines.every((l) => l.to - l.from == 1), isTrue);
      final grid = applyTableFormat(_table(), 'stroke', Colors.white);
      final none = applyTableFormat(grid, 'stroke', null, range: at(1, 0));
      expect(tableRangeStrokes(none, at(1, 0)), isEmpty);
      expect(tableRangeStrokes(none, at(2, 2)), hasLength(4));
      final wide = ok(
        applyTableFormat(red, 'stroke_width', 3.0, range: at(1, 0, 1, 1)),
      );
      expect(wide.lines, hasLength(4));
      expect(wide.lines.map((l) => l.width).toSet(), {3.0});
    });

    test('합치기: 글은 줄로 잇고 글자 모양을 지키고 안쪽 선이 없다. 나누면 칸·선이 돌아온다', () {
      final grid = applyTableFormat(_table(), 'stroke', Colors.white);
      final colored = grid.mapCells(
        (b) => b.copyWith(color: Colors.red, fontSize: 15.8),
        where: (c) => c.r == 2 && c.c == 0,
      );
      final g = at(1, 0, 2, 1);
      expect(canMergeTableRange(colored, g), isTrue);
      final t = ok(mergeTableRange(colored, g));
      final cell = t.cellAt(2, 1);
      expect((cell.r, cell.c, cell.rs, cell.cs), (1, 0, 2, 2));
      expect(cell.box.text, '다\n라\n바\n사');
      expect(cell.box.fill, const Color(0xFF0000FF));
      final lines = pageRichLines(cell.box);
      expect(lines[0].spans.single.attrs, isEmpty);
      expect(lines[2].spans.single.attrs, {'color': '#F44336', 'size': '15.8'});
      expect(canMergeTableRange(t, g), isFalse);
      expect(canSplitTableRange(t, g), isTrue);
      final back = ok(splitTableRange(t, g));
      expect(back.cells, hasLength(grid.cells.length));
      expect(texts(back)[1], ['다\n라\n바\n사', '', '']);
      expect(back.lines, grid.lines);
    });
  });

  group('편집 창', () {
    testWidgets('칸 채우기·합친 칸·반투명·빈자리·테두리', (t) async {
      await t.runAsync(() async {
        final b = await _bake([
          _table(
            _json(
              lines: [
                {
                  'h': 1,
                  'from': 0,
                  'to': 3,
                  'stroke': '#FFFF00',
                  'stroke_width': 2,
                },
              ],
            ),
          ),
        ]);
        expect(_pixel(b, 200, 230), const Color(0xFFFF0000));
        expect(_pixel(b, 576, 230), const Color(0xFFFF0000)); // 합친 칸 안
        expect(_pixel(b, 959, 230), const Color(0xFFFF0000));
        expect(_pixel(b, 960, 230), const Color(0xFF00FF00)); // 틈 없이 맞닿음
        expect(_pixel(b, 1000, 380).b, closeTo(0.5, 0.01));
        expect(_pixel(b, 600, 340), const Color(0xFF000000)); // 채우기 없는 칸
        expect(_pixel(b, 1200, 500), const Color(0xFF000000)); // 빈자리
        // 두께 2pt = 4px, 가운데가 경계(324).
        expect(_pixel(b, 300, 322), const Color(0xFFFFFF00));
        expect(_pixel(b, 300, 325), const Color(0xFFFFFF00));
        expect(_pixel(b, 300, 326), const Color(0xFF0000FF));
      });
    });

    testWidgets('도형으로 나누기 전후 그림이 같다. 빈 칸은 안 만들고 순서만 옮긴다', (t) async {
      final table = applyTableFormat(
        _table(),
        'stroke',
        Colors.white,
      ).copyWith(appear: 1, disappear: 3, animIn: const PageAnim({'start': 5}));
      final split = splitTable(table);
      expect(split, hasLength(7 + 8));
      expect(split.map((e) => (e.appear, e.disappear, e.animIn)).toSet(), {
        (1, 3, null),
      });
      expect(split.map((e) => e.id).toSet(), hasLength(15));
      await t.runAsync(() async {
        expect(await _bake(split), await _bake([table]));
      });
    });
  });

  group('편집 창', () {
    testWidgets('안 고른 표를 경계에서 끌어도 표째 옮겨지고, 되돌리기 한 번', (t) async {
      final table = _table();
      await _open(t, [table]);
      await _drag(t, const Offset(576, 380), const Offset(96, 54));
      final now = _nowTable(t);
      expect(now.rect.left, closeTo(0.15, 0.002));
      expect(now.rect.top, closeTo(0.25, 0.002));
      expect((now.cols, now.rows), (table.cols, table.rows));
      expect(find.byKey(const ValueKey('page-rotate-handle')), findsNothing);
      await _undo(t);
      expect(_nowTable(t), table);
    });

    testWidgets('고른 표: 칸 가운데 끌기 = 옮기기, 경계 끌기 = 열·행, 끌기 하나 = 되돌리기 하나', (
      t,
    ) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      expect(find.textContaining('표 1개 고름 (3열 × 3행)'), findsOneWidget);
      expect(find.text('표 (3열 × 3행)'), findsOneWidget);
      await _drag(t, const Offset(576, 380), const Offset(60, 0));
      expect(_nowTable(t).colWidths[0], closeTo(444, 2));
      expect(_nowTable(t).rect.left, closeTo(0.1, 1e-9));
      await _undo(t);
      expect(_nowTable(t), table);
      await _drag(t, const Offset(400, 432), const Offset(0, 40));
      expect(_nowTable(t).rowHeights[1], closeTo(148, 2));
      await _undo(t);
      expect(_nowTable(t), table);
      await _drag(t, const Offset(400, 380), const Offset(96, 0));
      expect(_nowTable(t).rect.left, closeTo(0.15, 0.002));
      expect(_nowTable(t).cols, table.cols);
    });

    testWidgets('경계 위에서 커서·선, 끄는 중 숫자와 Esc 취소(기록 없음, 표는 고른 채)', (t) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: _at(t, 400, 380));
      await t.pump();
      expect(find.byKey(const ValueKey('page-table-edge')), findsNothing);
      await g.moveTo(_at(t, 577, 380));
      await t.pump();
      expect(find.byKey(const ValueKey('page-table-edge')), findsOneWidget);
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.resizeColumn,
      );
      await g.down(_at(t, 576, 380));
      await g.moveTo(_at(t, 620, 380));
      await g.moveTo(_at(t, 636, 380));
      await t.pump();
      expect(find.textContaining('열 너비 384 → 44'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(_nowTable(t), table);
      // 취소한 뒤 남은 움직임은 무시한다.
      await g.moveTo(_at(t, 700, 380));
      await g.up();
      await t.pump(const Duration(milliseconds: 400));
      expect(_nowTable(t), table);
      expect(find.text('표 (3열 × 3행)'), findsOneWidget);
      expect(
        t
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.undo_rounded),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await g.removePointer();
    });

    testWidgets('크기 손잡이: 표가 커져도 비율·글자 크기 그대로', (t) async {
      await _open(t, [_table()]);
      await _tapAt(t, 300, 380);
      await t.drag(
        find.byKey(const ValueKey(PageHandle.bottomRight)),
        const Offset(80, 60),
      );
      await t.pump();
      final now = _nowTable(t);
      expect(now.rect.width, greaterThan(0.61));
      expect(now.rect.height, greaterThan(0.31));
      expect(now.cols, [100, 100, 100]);
      expect(now.rows, [50, 50, 50]);
      expect(now.cellAt(0, 0).box.fontSize, 12);
    });

    testWidgets('높이 칸에 글보다 작은 값을 치면 최소값으로 맞춰 보인다', (t) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      final height = find.widgetWithText(TextField, '높이');
      final least = tableCellNeed(table, table.cellAt(1, 0)) * 3;
      for (var i = 0; i < 2; i++) {
        await t.enterText(height, '10');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pump();
        expect(_nowTable(t).ys.last - _nowTable(t).ys.first, least);
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pump();
        expect(
          t.widget<TextField>(height).controller!.text,
          '${least.round()}',
        );
      }
      expect(find.widgetWithText(TextField, '회전 (°)'), findsNothing);
    });

    testWidgets('더블클릭 = 그 칸 편집, Tab 은 합친 칸에 한 번만·처음과 끝에서 머문다, Esc 두 번', (
      t,
    ) async {
      await _open(t, [_table()]);
      await _doubleTapAt(t, 300, 380);
      expect(find.textContaining('2행 1열 편집 중   Tab'), findsOneWidget);
      expect(find.text('편집 중인 칸: 2행 1열'), findsOneWidget);
      expect(_quill(t).document.toPlainText(), '다\n');
      Future<void> tab({bool back = false}) async {
        if (back) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        if (back) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await t.pumpAndSettle();
      }

      await tab(back: true);
      expect(find.textContaining('1행 3열 편집 중   Tab'), findsOneWidget);
      expect(
        _quill(t).selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      await tab(back: true);
      expect(find.textContaining('1행 1~2열 편집 중   Tab'), findsOneWidget);
      await tab(back: true);
      expect(find.textContaining('1행 1~2열 편집 중   Tab'), findsOneWidget);
      for (var i = 0; i < 7; i++) {
        await tab();
      }
      expect(find.textContaining('3행 3열 편집 중   Tab'), findsOneWidget);
      await tab();
      expect(find.textContaining('3행 3열 편집 중   Tab'), findsOneWidget);
      // 빈자리는 아무것도 안 쓰면 저장되지 않는다.
      expect(_nowTable(t).toJson(), _table().toJson());

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(QuillEditor), findsNothing);
      expect(find.text('표 (3열 × 3행)'), findsOneWidget);
      // Enter = 방금 편집한 칸.
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.textContaining('3행 3열 편집 중   Tab'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('표 (3열 × 3행)'), findsNothing);
      expect(find.textContaining('도형 0 · 표 1   '), findsOneWidget);
    });

    testWidgets('칸 글이 넘치면 그 행이 늘고, 옮겨 간 칸마다 되돌리기 한 묶음', (t) async {
      final table = _table();
      final h = await _open(t, [table]);
      await _doubleTapAt(t, 300, 380);
      await _type(t, '하나');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      // Tab 뒤에도 입력기는 새 칸 글을 보고 있다(친 글이 앞 칸으로 가지 않는다).
      expect(t.testTextInput.hasAnyClients, isTrue);
      expect(t.testTextInput.editingState!['text'], '라\n');
      await _type(t, '하나\n둘\n셋\n넷\n다섯');
      var now = _nowTable(t);
      expect(_text(now, 1, 0), '하나');
      expect(_text(now, 1, 1), '하나\n둘\n셋\n넷\n다섯');
      expect(now.rowHeights[1], greaterThan(130));
      expect((now.rowHeights[0], now.rowHeights[2]), (108, 108));
      expect(now.ys.first, 216);
      // 자동으로 줄지는 않는다.
      final grown = now.rowHeights[1];
      await _type(t, '끝');
      expect(_nowTable(t).rowHeights[1], grown);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await _undo(t);
      now = _nowTable(t);
      expect((_text(now, 1, 0), _text(now, 1, 1)), ('하나', '라'));
      expect(now.rowHeights, table.rowHeights);
      await _undo(t);
      expect(_nowTable(t), table);

      await _doubleTapAt(t, 300, 380);
      await _type(t, '고침');
      await t.tap(find.text('확인'));
      await t.pumpAndSettle();
      final saved = PageElement.fromJson(
        jsonDecode(jsonEncode(h.result!.elements.single.toJson())),
      );
      expect(_text(saved as PageTableElement, 1, 0), '고침');
    });

    testWidgets('편집 중 다른 칸을 누르면 옮겨 가고, 그 칸 안에서만 끌면 아무 일 없다. Delete 는 글자만', (
      t,
    ) async {
      final table = _table();
      await _open(t, [table]);
      await _doubleTapAt(t, 300, 380);
      await _drag(t, const Offset(700, 480), const Offset(80, 0));
      expect(_nowTable(t), table);
      expect(find.textContaining('2행 1열 편집 중   Tab'), findsOneWidget);
      await _tapAt(t, 700, 480);
      await t.pumpAndSettle();
      expect(find.textContaining('3행 2열 편집 중   Tab'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect(_now(t), hasLength(1));
      // 표 밖을 누르면 편집도 고르기도 끝.
      await _tapAt(t, 1600, 900);
      await t.pumpAndSettle();
      expect(find.byType(QuillEditor), findsNothing);
      expect(find.text('표 (3열 × 3행)'), findsNothing);
    });

    testWidgets('띠를 끌면 편집하면서 표를 옮긴다', (t) async {
      await _open(t, [_table()]);
      await _doubleTapAt(t, 300, 380);
      final box = t.getRect(find.byKey(const ValueKey('page-editing-frame')));
      await t.dragFrom(box.topLeft + const Offset(100, 3), const Offset(0, 60));
      await t.pump();
      expect(_nowTable(t).rect.top, greaterThan(0.22));
      expect(find.byType(QuillEditor), findsOneWidget);
    });

    testWidgets('리본: 표만 고르면 모든 칸, 편집 중이면 그 칸만', (t) async {
      await _open(t, [_table()]);
      await _tapAt(t, 300, 380);
      PageFormatRow row() => t.widget(find.byType(PageFormatRow));
      expect(find.text('표 서식'), findsOneWidget);
      await t.tap(find.text('표 서식'));
      await t.pumpAndSettle();
      expect(find.byTooltip('채우기 색 (여러 값)'), findsOneWidget);
      expect(find.byTooltip('모양 바꾸기 (자리·서식·글 유지)'), findsNothing);
      expect(find.byTooltip('선 모양'), findsNothing);
      expect(find.byTooltip('그림자'), findsNothing);
      row().onShape!('fill', const Color(0xFF123456));
      await t.pump();
      expect(_nowTable(t).cells.map((c) => c.box.fill).toSet(), {
        const Color(0xFF123456),
      });
      expect(find.byTooltip('채우기 색'), findsOneWidget);
      row().onFormat('size', 14.0);
      await t.pump();
      expect(_nowTable(t).cells.map((c) => c.box.fontSize).toSet(), {14.0});
      row().onShape!('stroke', const Color(0xFFFFFFFF));
      await t.pump();
      expect(_nowTable(t).lines, hasLength(8));
      await _undo(t);
      await _undo(t);
      await _undo(t);
      expect(_nowTable(t), _table());

      await _doubleTapAt(t, 300, 380);
      final canvas = t.getRect(find.byType(PageCanvas));
      final controller = _quill(t);
      final selection = controller.selection;
      await t.tap(find.text('글자 서식'));
      await t.pumpAndSettle();
      expect(find.byTooltip('채우기 색 (여러 값)'), findsNothing);
      expect(find.byTooltip(RegExp('^굵게')), findsOneWidget);
      await t.tap(find.text('칸 서식'));
      await t.pumpAndSettle();
      expect(t.getRect(find.byType(PageCanvas)), canvas);
      expect(_quill(t), same(controller));
      expect(controller.selection, selection);
      row().onShape!('fill', const Color(0xFF123456));
      row().onShape!('valign', PageVAlign.top);
      row().onFormat('align', TextAlign.left);
      row().onFormat('bold', true);
      await t.pump();
      final now = _nowTable(t);
      final cell = now.cellAt(1, 0).box;
      expect(cell.fill, const Color(0xFF123456));
      expect((cell.valign, cell.align), (PageVAlign.top, TextAlign.left));
      expect(
        [
          for (final c in now.cells)
            if (c.box.fill == const Color(0xFF123456)) c.r,
        ],
        [1],
      );
      expect(now.cellAt(0, 0).box.align, TextAlign.center);
    });

    testWidgets('표와 글 상자를 함께 고르면 글자 서식만, 표의 모든 칸에도 적용', (t) async {
      await _open(t, [
        _table(),
        const PageTextElement(
          id: 'x',
          rect: Rect.fromLTWH(0.1, 0.7, 0.4, 0.2),
          text: '글',
        ),
      ]);
      await _drag(t, const Offset(20, 20), const Offset(1500, 1000));
      expect(find.text('글자 서식'), findsOneWidget);
      expect(
        find.textContaining('요소 2개 고름 (글 상자 1 · 도형 0 · 그림 0 · 표 1)'),
        findsOneWidget,
      );
      expect(
        find.text('리본 글자 서식은 고른 것 중 글 상자·도형·표 2개에만 적용됩니다.'),
        findsOneWidget,
      );
      t
          .widget<PageFormatRow>(find.byType(PageFormatRow))
          .onFormat('color', Colors.red);
      await t.pump();
      expect(
        flatElements(
          _now(t),
        ).whereType<PageTextElement>().map((e) => e.color).toSet(),
        {Colors.red},
      );
    });

    testWidgets('도형으로 나누기: 겹침 자리 그대로·모두 골라짐·되돌리기 한 번', (t) async {
      final table = _table();
      const below = PageTextElement(
        id: 'below',
        rect: Rect.fromLTWH(0, 0, 0.1, 0.1),
        text: '아래',
      );
      const above = PageTextElement(
        id: 'above',
        rect: Rect.fromLTWH(0, 0.9, 0.1, 0.1),
        text: '위',
      );
      await _open(t, [below, table, above]);
      await _doubleTapAt(t, 300, 380);
      final button = find.text('도형으로 나누기');
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
      final now = _now(t);
      expect(now, hasLength(2 + 7));
      expect((now.first.id, now.last.id), ('below', 'above'));
      expect(find.text('요소 7개를 골랐습니다'), findsOneWidget);
      expect(find.textContaining('표를 도형 7개로 나눴습니다.'), findsOneWidget);
      await _undo(t);
      expect(_now(t), [below, table, above]);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('표 ▾: 격자에서 고른 크기로 넣고 첫 칸부터 편집, Tab, 확인까지', (t) async {
      final h = await _open(t, []);
      await t.tap(find.text('표'));
      await t.pumpAndSettle();
      final target = find.byKey(const ValueKey('page-table-3-4'));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: t.getCenter(target));
      await mouse.moveTo(t.getCenter(target) + const Offset(1, 1));
      await t.pump();
      expect(find.text('3행 × 4열'), findsOneWidget);
      await t.tap(target);
      await t.pumpAndSettle();
      expect((_nowTable(t).rows.length, _nowTable(t).cols.length), (3, 4));
      await _type(t, '이름');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await _type(t, '조');
      expect(
        (_text(_nowTable(t), 0, 0), _text(_nowTable(t), 0, 1)),
        ('이름', '조'),
      );
      await t.tap(find.text('확인'));
      await t.pumpAndSettle();
      final saved = h.result!.elements.whereType<PageTableElement>().single;
      expect(saved.cells, hasLength(12));
      expect(_table(saved.toJson()), saved);
    });

    testWidgets('새 표를 넣고 되돌리면 사라진다. 가장 큰 표도 슬라이드 안·글이 들어갈 높이', (t) async {
      await _open(t, []);
      await t.tap(find.text('표'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('page-table-10-8')));
      await t.pumpAndSettle();
      final table = _nowTable(t);
      expect(table.rect.top, greaterThanOrEqualTo(0));
      expect(table.rect.bottom, lessThanOrEqualTo(1));
      expect(
        fitTableRows(table.mapCells((b) => b.copyWith(text: '가'))).rect,
        table.rect,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await _undo(t);
      expect(_now(t).whereType<PageTableElement>(), isEmpty);
    });

    testWidgets('고른 표의 칸을 누르면 그 칸, 끌거나 Shift+클릭이면 여러 칸. 서식은 고른 칸만', (t) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      expect(find.byKey(const ValueKey('page-picked-cells')), findsNothing);
      await _tapAt(t, 300, 380);
      expect(find.text('고른 칸: 2행 1열'), findsOneWidget);
      await _drag(t, const Offset(300, 380), const Offset(400, 100));
      expect(find.text('고른 칸: 2~3행 1~2열'), findsOneWidget);
      expect(_nowTable(t), table);
      PageFormatRow row() => t.widget(find.byType(PageFormatRow));
      expect(find.text('칸 서식'), findsOneWidget);
      row().onShape!('fill', const Color(0xFF123456));
      row().onFormat('bold', true);
      row().onFormat('align', TextAlign.left);
      await t.pump();
      final now = _nowTable(t);
      List<(int, int)> where(bool Function(PageShapeElement b) test) => [
        for (final c in now.cells)
          if (test(c.box)) (c.r, c.c),
      ];
      const four = [(1, 0), (1, 1), (2, 0), (2, 1)];
      expect(where((b) => b.fill == const Color(0xFF123456)), four);
      expect(where((b) => b.bold), four);
      expect(where((b) => b.align == TextAlign.left), four);
      row().onShape!('stroke', const Color(0xFFFFFFFF));
      await t.pump();
      expect(_nowTable(t).lines, hasLength(6));

      // Shift+클릭은 처음 칸부터, 다른 칸을 그냥 누르면 그 칸 하나.
      await _tapAt(t, 1100, 380);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await _tapAt(t, 1100, 480);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.text('고른 칸: 2~3행 3열'), findsOneWidget);
      // Esc = 표, 한 번 더 = 해제.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byKey(const ValueKey('page-picked-cells')), findsNothing);
      expect(find.text('표 서식'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.text('글자 서식'), findsOneWidget);
    });

    testWidgets('칸 고름: 방향키·Shift·Tab 은 칸을 옮기고 Delete 는 글만, 띠를 끌면 표를 옮긴다', (
      t,
    ) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      await _tapAt(t, 300, 380);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(find.text('고른 칸: 2행 2열'), findsOneWidget);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      expect(find.text('고른 칸: 2~3행 2열'), findsOneWidget);
      expect(_nowTable(t).rect, table.rect);
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect((_text(_nowTable(t), 1, 1), _text(_nowTable(t), 2, 1)), ('', ''));
      expect(_text(_nowTable(t), 1, 0), '다');
      await _undo(t);
      expect(_nowTable(t), table);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(find.text('고른 칸: 2행 3열'), findsOneWidget);
      final box = t.getRect(find.byKey(const ValueKey('page-editing-frame')));
      await t.dragFrom(box.topLeft + const Offset(100, 3), const Offset(0, 60));
      await t.pump();
      expect(_nowTable(t).rect.top, greaterThan(0.22));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.text('편집 중인 칸: 2행 3열'), findsOneWidget);
    });

    testWidgets('글 편집 중 편집하던 칸·다른 칸에서 끌거나 Shift+클릭하면 칸 고르기로 바뀐다', (t) async {
      final table = _table();
      await _open(t, [table]);
      for (final from in [const Offset(300, 380), const Offset(300, 490)]) {
        await _doubleTapAt(t, 300, 380);
        await _drag(t, from, const Offset(400, 0));
        await t.pumpAndSettle();
        expect(find.byType(QuillEditor), findsNothing);
        final r = from.dy < 432 ? 2 : 3;
        expect(find.text('고른 칸: $r행 1~2열'), findsOneWidget);
      }
      await _doubleTapAt(t, 300, 380);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await _tapAt(t, 700, 490);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(find.text('고른 칸: 2~3행 1~2열'), findsOneWidget);
      // 포커스가 캔버스라 Delete 는 표가 아니라 글을 지운다.
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect(_text(_nowTable(t), 1, 0), '');
      await _undo(t);
      expect(_nowTable(t), table);
    });

    testWidgets('속성 패널 버튼: 행·열 넣기/지우기, 합치기·나누기, 되돌리기 하나씩', (t) async {
      final table = _table();
      await _open(t, [table]);
      await _tapAt(t, 300, 380);
      Future<void> press(String name) async {
        final b = find.widgetWithText(OutlinedButton, name);
        await t.ensureVisible(b);
        await t.pumpAndSettle();
        await t.tap(b);
        await t.pumpAndSettle();
      }

      bool enabled(String name) =>
          t
              .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, name))
              .onPressed !=
          null;
      expect(enabled('아래에 행 삽입'), isFalse); // 칸을 안 고르면 어디에 넣을지 모른다
      await _doubleTapAt(t, 300, 380);
      await press('아래에 행 삽입'); // 편집 중인 칸 기준
      expect(find.byType(QuillEditor), findsNothing);
      expect(_nowTable(t).rows, hasLength(4));
      expect(find.text('고른 칸: 3행 1~3열'), findsOneWidget);
      await press('행 삭제');
      expect(_nowTable(t).rows, hasLength(3));
      await press('오른쪽에 열 삽입');
      expect(_nowTable(t).cols, hasLength(4));
      await _undo(t);
      await _undo(t);
      await _undo(t);
      expect(_nowTable(t), table);

      await _tapAt(t, 300, 380);
      expect((enabled('칸 합치기'), enabled('칸 나누기')), (false, false));
      await _drag(t, const Offset(300, 380), const Offset(400, 100));
      await press('칸 합치기');
      expect(_nowTable(t).cellAt(2, 1).rs, 2);
      expect((enabled('칸 합치기'), enabled('칸 나누기')), (false, true));
      await press('칸 나누기');
      expect(_nowTable(t).cellAt(2, 1).rs, 1);
      // 모든 행을 골라 지우면 표가 없어진다.
      await _tapAt(t, 300, 270);
      await _drag(t, const Offset(300, 270), const Offset(0, 220));
      await press('행 삭제');
      expect(_now(t), isEmpty);
      await _undo(t);
      expect(_now(t), hasLength(1));
    });

    testWidgets('복제·방향키·삭제는 표째, 스크린리더 이름', (t) async {
      final semantics = t.ensureSemantics();
      await _open(t, [_table()]);
      await _tapAt(t, 300, 380);
      expect(find.bySemanticsLabel('표: 3열 3행, 제목'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(_nowTable(t).rect.left, closeTo(0.11, 1e-9));
      await t.tap(find.text('복제'));
      await t.pump();
      expect(_now(t).map((e) => e.id).toSet(), hasLength(2));
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect(_now(t), hasLength(1));
      semantics.dispose();
    });
  });
}
