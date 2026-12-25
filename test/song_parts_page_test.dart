import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/domain/chord_lyrics.dart';
import 'package:worship_slides/src/features/praise/domain/conti_tree.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_insert_target.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_song_row.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_tree_widgets.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';

/// 나뉜 곡을 한 곡으로 보기: 실제 페이지에서 붙여 넣기·옮기기·바꾸기·제거·묶기·풀기.
/// 목록은 화면으로, 발표 보기 동작은 콘솔 위젯의 콜백으로 부른다.
void main() {
  late Directory temp;
  final sent = <String>[]; // 관객 창에 보낸 페이지 본문

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('song_parts_page');
    sqfliteFfiInit();
    databaseFactory = _MemoryDatabaseFactory();
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('worship_slides/speech'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('worship_slides/presentation'),
      (call) async {
        if (call.arguments case {'main_text': final String text}) {
          sent.add(text);
        }
        return null;
      },
    );
  });

  tearDownAll(() => temp.delete(recursive: true));

  PraiseSong song(int id, String title, List<String> pages) => PraiseSong(
    id: id,
    fileName: '$title.pptx',
    title: title,
    lyrics: pages.join('\n\n'),
    englishLyrics: '',
  );
  final a = song(1, '에이', ['a1', 'a2', 'a3', 'a4']);
  final b = song(2, '비이', ['b1', 'b2', 'b3']);

  // 비공개 위젯이지만 필드·콜백은 공개라 dynamic 으로 읽고 부른다.
  dynamic widgetOf(WidgetTester tester, String type) => tester.widget(
    find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == type,
      skipOffstage: false,
    ),
  );
  dynamic panel(WidgetTester t) => widgetOf(t, '_StagingPanel');
  dynamic console(WidgetTester t) => widgetOf(t, '_PresenterConsole');

  List<({int uid, StagingItem item})> items(WidgetTester t) =>
      (panel(t).stagingItems as List).cast();
  List<ContiRow> rows(WidgetTester t) => (panel(t).rows as List).cast();

  String pagesOf(StagingItem item) => switch (item) {
    SongStagingItem(:final song) => song.pages.join(','),
    BibleStagingItem(:final text) => text,
    BlankStagingItem() => '_',
    ImageStagingItem(:final sourceName) => '[$sourceName]',
  };

  /// 줄마다 글자 하나: 곡 묶음은 `{a1 b1 a2}`, 나머지는 페이지 그대로.
  List<String> lines(WidgetTester t) {
    final byUid = {for (final e in items(t)) e.uid: e.item};
    return [
      for (final r in rows(t))
        if (r is ContiSongRow)
          '{${r.song!.uids.map((u) => pagesOf(byUid[u]!)).join(' ')}}'
        else if (r is ContiItemRow && r.song == null)
          pagesOf(byUid[r.uid]!),
    ];
  }

  /// 슬라이드 본문 목록(`.` = 빈 장).
  List<String> slides(WidgetTester t) => [
    for (final s in console(t).slides as List)
      (s as dynamic).imagePath != null
          ? '[그림]'
          : ((s as dynamic).mainText as String).isEmpty
          ? '.'
          : (s as dynamic).mainText as String,
  ];
  int at(WidgetTester t, String page) => slides(t).indexOf(page);

  Future<void> add(WidgetTester t, List<PraiseSong> songs) async {
    for (final s in songs) {
      panel(t).onDropSong(s);
      await settle(t);
    }
  }

  Future<void> open(
    WidgetTester t,
    List<PraiseSong> songs, {
    Size size = const Size(1920, 1400),
    double textScale = 1,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const PraiseHomePage(),
      ),
    );
    await settle(t);
    await add(t, songs);
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  }

  Future<void> move(WidgetTester t, List<String> pages, int after) async {
    console(t).onSlidesMove([for (final p in pages) at(t, p)], after);
    await settle(t);
  }

  Future<void> paste(WidgetTester t, List<String> pages, String after) async {
    console(t).onSlidesCopy([for (final p in pages) at(t, p)]);
    await settle(t);
    console(t).onPaste(slides(t).lastIndexOf(after));
    await settle(t);
  }

  Future<void> undo(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
  }

  final list = find.byType(ContiTreeList);
  Finder inList(Finder f) => find.descendant(of: list, matching: f);

  Future<void> tapLine(
    WidgetTester t,
    Finder f, [
    LogicalKeyboardKey? key,
  ]) async {
    if (key != null) await t.sendKeyDownEvent(key);
    await t.tap(f);
    if (key != null) await t.sendKeyUpEvent(key);
    await settle(t);
  }

  testWidgets('붙여 넣기: 곡 중간 = 그 곡, 끝에 다른 곡 = 별개, 후렴 = 그 곡, 곡 전체 = 두 줄', (
    t,
  ) async {
    await open(t, [a, b]);
    final before = slides(t).length;
    await paste(t, ['b2'], 'a2');
    expect(lines(t), ['{a1,a2 b2 a3,a4}', 'b1,b2,b3']);
    expect(slides(t).length, before + 1);
    expect(panel(t).unitCount, 2);
    expect(rows(t).whereType<ContiItemRow>().last.number, 2);
    expect(inList(find.textContaining('/')), findsNothing, reason: 'n/m 없음');
    // 끼운 것이 둘째 줄에 보인다.
    expect(inList(find.text('다른 곡 포함 · a1 a2')), findsNothing);
    expect(inList(find.textContaining('다른 곡 포함 · ')), findsOneWidget);

    // 곡 끝에 다른 곡 페이지: 별개 줄(원래 곡 옆도 아니다).
    await add(t, [
      song(4, '디이', ['d1', 'd2']),
    ]);
    await paste(t, ['b1'], 'd2');
    expect(lines(t), ['{a1,a2 b2 a3,a4}', 'b1,b2,b3', 'd1,d2', 'b1']);
    expect(inList(find.text('1/2')), findsOneWidget, reason: '비이가 두 줄');
    await close(t);
  });

  testWidgets('붙여 넣기: 나뉜 적 없는 곡의 후렴은 그 곡에, 전체 복사는 별개(여러 조각이면 새 묶음)', (t) async {
    await open(t, [a, b]);
    await paste(t, ['a2'], 'a4');
    expect(lines(t), ['{a1,a2,a3,a4 a2}', 'b1,b2,b3']);
    // 두 조각짜리 곡 전체를 복사해 자기 끝에: 복사본끼리 한 묶음.
    console(t).onSlidesCopy([1, 2, 3, 4, 5]);
    await settle(t);
    console(t).onPaste(5);
    await settle(t);
    expect(lines(t), ['{a1,a2,a3,a4 a2}', '{a1,a2,a3,a4 a2}', 'b1,b2,b3']);
    expect(inList(find.text('1/2')), findsOneWidget);
    // 여러 조각의 일부를 곡 밖에: 복사본끼리 한 묶음, 원래 곡과는 다른 번호.
    console(t).onSlidesCopy([4, 5]);
    await settle(t);
    console(t).onPaste(at(t, 'b3'));
    await settle(t);
    expect(lines(t).last, '{a4 a2}');
    final parts = {
      for (final r in rows(t).whereType<ContiSongRow>()) r.song!.part,
    };
    expect(parts.length, 3);
    await close(t);
  });

  testWidgets('옮기기: 같은 곡 안은 한 줄(맨 앞·맨 끝 포함), 다른 곡 중간은 그 곡, 끝은 별개', (t) async {
    await open(t, [a, b]);
    await move(t, ['a2'], at(t, 'a4'));
    expect(lines(t), ['{a1,a3,a4 a2}', 'b1,b2,b3']);
    await undo(t);
    expect(lines(t), ['a1,a2,a3,a4', 'b1,b2,b3']);
    await move(t, ['a2'], 0); // 1쪽 앞
    expect(lines(t), ['{a2 a1,a3,a4}', 'b1,b2,b3']);
    await undo(t);
    // 곡 뒤 자동 여백 위: 여백은 앞에 남고 한 곡.
    await move(t, ['a2'], at(t, 'a4') + 1);
    expect(lines(t), ['{a1,a3,a4 a2}', 'b1,b2,b3']);
    await undo(t);

    await move(t, ['a2'], at(t, 'b1')); // 다른 곡 중간
    expect(lines(t), ['a1,a3,a4', '{b1 a2 b2,b3}']);
    await undo(t);
    await move(t, ['a2'], at(t, 'b3')); // 다른 곡 맨 끝
    expect(lines(t), ['a1,a3,a4', 'b1,b2,b3', 'a2']);
    await undo(t);
    await move(t, ['b2'], at(t, 'a4')); // 앞 곡 끝 = 바로 뒤 원래 곡의 맨 앞
    expect(lines(t), ['a1,a2,a3,a4', '{b2 b1,b3}']);
    await undo(t);
    // 원래 곡과 떨어진 곡의 맨 끝: 별개
    await add(t, [
      song(4, '디이', ['d1', 'd2']),
    ]);
    await move(t, ['a2'], at(t, 'd2'));
    expect(lines(t), ['a1,a3,a4', 'b1,b2,b3', 'd1,d2', 'a2']);
    await close(t);
  });

  testWidgets('옮기기: 묶음째 다른 묶음 중간이면 흡수, 그룹이 다른 앞 곡 뒤로 옮겨도 한 곡', (t) async {
    await open(t, [a, b]);
    await paste(t, ['a1'], 'b1');
    await paste(t, ['b3'], 'a2');
    expect(lines(t), ['{a1,a2 b3 a3,a4}', '{b1 a1 b2,b3}']);
    await move(t, ['b1'], at(t, 'a3'));
    expect(lines(t).first, '{a1,a2 b3 a3 b1 a4}');
    // 묶음 전체(두 조각) → 다른 묶음 안
    final s = slides(t);
    final from = s.lastIndexOf('a1');
    console(t).onSlidesMove([from, from + 1, from + 2], 1);
    await settle(t);
    expect(lines(t), ['{a1 a1 b2,b3 a2 b3 a3 b1 a4}']);
    await close(t);

    // 둘째 곡만 그룹에 넣고 그 곡 2쪽을 1쪽 앞(= 앞 곡 끝)으로 옮긴다.
    await open(t, [a, b]);
    panel(t).onRowDrop(ContiRowDrag(items(t).last.uid), 1, ContiDropZone.after);
    await tapLine(t, inList(find.text('비이')));
    await t.tap(find.byIcon(Icons.create_new_folder_outlined));
    await settle(t);
    await t.enterText(find.byType(TextField).last, '특송');
    await t.pump();
    await t.tap(find.text('만들기'));
    await settle(t);
    await move(t, ['b2'], at(t, 'a4'));
    expect(lines(t), ['a1,a2,a3,a4', '{b2 b1,b3}']);
    expect(rows(t).whereType<ContiSongRow>().single.group, '특송');
    await close(t);
  });

  testWidgets('끝이 빈 페이지인 곡을 나눠도 빈 페이지 줄이 안 생긴다', (t) async {
    // 끝 빈 페이지가 있는 곡: 가운데로 다른 곡 페이지를 넣고, 끝 빈 페이지 앞에서 떼어 낸다.
    final c = PraiseSong(
      id: 3,
      fileName: 'c.pptx',
      title: '씨이',
      lyrics: 'c1\n\n\n\nc3',
      englishLyrics: '',
    );
    await open(t, [c, b]);
    final n = slides(t).length;
    await move(t, ['c3'], 0);
    expect(slides(t).length, n);
    expect(lines(t).length, 2, reason: '${lines(t)}');
    expect(lines(t).first, startsWith('{c3 '));
    expect(lines(t).first, contains('_'));
    await close(t);
  });

  testWidgets('X·Delete 는 곡 전체, ⌘Z 한 번에 돌아온다. 조각 X 는 그 조각만', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    final full = lines(t);
    final deck = slides(t);
    await t.tap(find.byTooltip('곡 전체 제거'));
    await settle(t);
    expect(lines(t), ['b1,b2,b3']);
    await undo(t);
    expect(lines(t), full);
    expect(slides(t), deck);

    await tapLine(t, inList(find.text('에이')));
    expect(panel(t).selectedUids.length, 3);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(t);
    expect(
      find.textContaining("'에이' 곡 전체(조각 3개)를 콘티에서 삭제할까요?"),
      findsOneWidget,
    );
    await t.tap(find.text('삭제'));
    await settle(t);
    expect(lines(t), ['b1,b2,b3']);
    await undo(t);
    expect(lines(t), full);

    await t.tap(find.byTooltip('조각 3개 펼치기'));
    await settle(t);
    await t.tap(find.byTooltip('이 조각만 제거').at(1));
    await settle(t);
    expect(lines(t), ['{a1,a2 a3,a4}', 'b1,b2,b3']);
    await undo(t);
    expect(lines(t), full);
    await close(t);
  });

  testWidgets('조각 하나를 고르면 그 조각만, 곡 줄은 전부, ⌘/Ctrl 은 줄째 더하고 뺀다', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    final uids = [for (final e in items(t)) e.uid];
    Set<int> picked() => panel(t).selectedUids as Set<int>;
    await t.tap(find.byTooltip('조각 3개 펼치기'));
    await settle(t);
    for (final label in ['1~2쪽', '3쪽', '4~5쪽']) {
      expect(inList(find.text(label)), findsOneWidget);
    }
    expect(panel(t).unitCount, 2);
    expect(find.text('2개'), findsOneWidget);
    await tapLine(t, inList(find.text('3쪽')));
    expect(picked(), {uids[1]});
    await tapLine(t, inList(find.text('에이')), LogicalKeyboardKey.controlLeft);
    expect(picked(), {uids[0], uids[1], uids[2]});
    await tapLine(t, inList(find.text('에이')), LogicalKeyboardKey.controlLeft);
    expect(picked().length, 1, reason: '모두 빼면 미리보기 하나');
    await tapLine(t, inList(find.text('3쪽')));
    await tapLine(
      t,
      inList(find.text('비이')).last,
      LogicalKeyboardKey.shiftLeft,
    );
    expect(picked(), {uids[1], uids[2], uids[3]});
    // 조각 하나만 골라 접으면 곡 전체 선택
    await tapLine(t, inList(find.text('3쪽')));
    await t.tap(find.byTooltip('조각 접기'));
    await settle(t);
    expect(picked(), {uids[0], uids[1], uids[2]});
    // 발표 보기에서 안쪽 조각을 봐도 접힌 곡 줄이 선택된다.
    await tapLine(t, inList(find.text('비이')));
    console(t).onSlideSelected(at(t, 'b2'));
    await settle(t);
    expect(picked(), {uids[0], uids[1], uids[2]});
    await close(t);
  });

  testWidgets('새 페이지: 접힌 곡 줄이면 곡 뒤, 펼쳐 고른 조각이면 곡 안', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    Future<void> blank() async {
      await t.tap(find.byTooltip('새 페이지 추가').first);
      await settle(t);
      await t.tap(find.text('빈 페이지').last);
      await settle(t);
    }

    await tapLine(t, inList(find.text('에이')));
    await blank();
    expect(lines(t), ['{a1,a2 b2 a3,a4}', '_', 'b1,b2,b3']);
    await t.tap(find.byTooltip('조각 3개 펼치기'));
    await settle(t);
    await tapLine(t, inList(find.text('3쪽')));
    await blank();
    expect(lines(t), ['{a1,a2 b2 _ a3,a4}', '_', 'b1,b2,b3']);
    await close(t);
  });

  testWidgets('묶기·풀기: 이유 툴팁, 한 줄, 장 수·관객 화면 그대로, ⌘Z', (t) async {
    await open(t, [
      a,
      b,
      song(4, '디이', ['d1']),
    ]);
    final bind = find.widgetWithIcon(IconButton, Icons.link_rounded);
    expect(t.widget<IconButton>(bind).onPressed, isNull);
    expect(
      find.byTooltip('한 곡으로 묶기: 이어진 줄을 2개 이상 골라 주세요 (Shift+클릭)'),
      findsOneWidget,
    );
    await tapLine(t, inList(find.text('에이')));
    await tapLine(t, inList(find.text('디이')), LogicalKeyboardKey.controlLeft);
    expect(find.byTooltip('이어진 항목을 골라 주세요'), findsOneWidget);
    await tapLine(t, inList(find.text('에이')));
    await tapLine(t, inList(find.text('비이')), LogicalKeyboardKey.shiftLeft);

    await t.tap(find.text('발표 시작'));
    await settle(t);
    console(t).onSlideSelected(at(t, 'b2'));
    await settle(t);
    await t.tap(find.text('콘티 준비'));
    await settle(t);
    final deck = slides(t);
    final index = console(t).currentIndex;
    // 묶을 두 줄을 다시 고르면 보던 페이지가 바뀌므로 콜백으로 묶지 않고 고른 뒤 페이지를 기억한다.
    await tapLine(t, inList(find.text('에이')));
    await tapLine(t, inList(find.text('비이')), LogicalKeyboardKey.shiftLeft);
    final now = console(t).currentIndex;
    expect(index, isNot(0));
    await t.tap(bind);
    await settle(t);
    expect(lines(t), ['{a1,a2,a3,a4 b1,b2,b3}', 'd1']);
    expect(slides(t), deck);
    expect(console(t).currentIndex, now);
    expect(panel(t).selectedUids.length, 2);
    expect(find.byTooltip('이미 한 곡으로 묶여 있어요'), findsNothing);
    // 화살표에 포커스: Enter 로 펼치고 접는다.
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(inList(find.text('1~4쪽')), findsOneWidget);
    expect(find.byTooltip('이미 한 곡으로 묶여 있어요'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(inList(find.text('1~4쪽')), findsNothing);

    await t.tap(find.byTooltip('곡 메뉴'));
    await settle(t);
    expect(
      [
        for (final m in t.widgetList<PopupMenuItem<VoidCallback>>(
          find.byWidgetPredicate((w) => w is PopupMenuItem<VoidCallback>),
        ))
          (m.child! as Text).data,
      ],
      ['조각 펼치기', '헌금송으로 표시', '곡 전체 배경 바꾸기', '묶음 풀기', '곡 전체 제거'],
    );
    await t.tap(find.text('묶음 풀기'));
    await settle(t);
    expect(lines(t), ['a1,a2,a3,a4', 'b1,b2,b3', 'd1']);
    expect(slides(t), deck);
    expect(console(t).currentIndex, now);
    await undo(t);
    expect(lines(t), ['{a1,a2,a3,a4 b1,b2,b3}', 'd1']);
    expect(find.text('묶음 풀기를 되돌렸습니다.'), findsOneWidget);
    await close(t);
  });

  testWidgets('끌기: 곡 줄은 통째, 조각은 곡 안에서 순서만, 그룹 만들기는 곡 전체', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    final uids = [for (final e in items(t)) e.uid];
    Future<void> drag(Finder handle, Offset to) async {
      final g = await t.startGesture(
        t.getCenter(handle),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(t.getCenter(handle) + const Offset(0, 8));
      await g.moveTo(to);
      await t.pump();
      await g.up();
      await settle(t);
    }

    final handles = inList(find.byIcon(Icons.drag_handle_rounded));
    final before = slides(t).length;
    final last = t.getRect(inList(find.byKey(ValueKey(uids.last))));
    await drag(handles.first, Offset(last.center.dx, last.bottom - 3));
    expect(lines(t), ['b1,b2,b3', '{a1,a2 b2 a3,a4}']);
    expect(slides(t).length, before, reason: '조각 사이에 여백이 안 생긴다');
    await undo(t);

    // 곡 줄을 골라 둔 채 펼친 조각 하나만 끌어도 그 조각만 간다.
    await tapLine(t, inList(find.text('에이')));
    await t.tap(find.byTooltip('조각 3개 펼치기'));
    await settle(t);
    final end = t.getRect(inList(find.byKey(ValueKey(uids[2]))));
    await drag(handles.at(2), Offset(end.center.dx, end.bottom - 3));
    expect(lines(t), ['{a1,a2 a3,a4 b2}', 'b1,b2,b3']);

    await tapLine(t, inList(find.text('5쪽')));
    await t.tap(find.byIcon(Icons.create_new_folder_outlined));
    await settle(t);
    await t.enterText(find.byType(TextField).last, '특송');
    await t.pump();
    await t.tap(find.text('만들기'));
    await settle(t);
    expect(rows(t).whereType<ContiSongRow>().single.group, '특송');
    expect(rows(t).whereType<ContiHeaderRow>().single.unitCount, 1);
    expect(find.byTooltip('1~1번'), findsOneWidget);
    await close(t);
  });

  Future<void> hear(WidgetTester t, String text) async {
    await t.runAsync(
      () => t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'worship_slides/speech',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('final', {'text': text}),
        ),
        (_) {},
      ),
    );
    await settle(t);
    await settle(t);
  }

  testWidgets('음성: 곡 중간이면 그 곡 안(이어 말하기도), 곡 끝이면 별개 줄', (t) async {
    await open(t, [a, b]);
    console(t).onToggleVoice();
    await settle(t);
    console(t).onSlideSelected(at(t, 'a2'));
    await settle(t);
    await hear(t, '창세기 1장 1절');
    await hear(t, '2절');
    expect(lines(t), ['{a1,a2 1. 태초1 2. 태초2 a3,a4}', 'b1,b2,b3']);
    expect(inList(find.textContaining('성경 포함 · ')), findsOneWidget);
    console(t).onSlideSelected(at(t, 'b3'));
    await settle(t);
    await hear(t, '창세기 1장 3절');
    expect(lines(t), ['{a1,a2 1. 태초1 2. 태초2 a3,a4}', 'b1,b2,b3', '3. 태초3']);
    console(t).onToggleVoice();
    await settle(t);
    await close(t);
  });

  testWidgets('자유 편집 페이지로 바꿔도 한 줄, 곡 배경은 편집 페이지를 빼고 알린다', (t) async {
    await open(t, [a, b]);
    final count = slides(t).length;
    console(t).onSlideEdit(at(t, 'a2'));
    await settle(t);
    await t.tap(find.textContaining('이 페이지를 자유 편집 페이지로 바꾸기'));
    await settle(t);
    await t.tap(find.text('바꾸기'));
    final done = find.widgetWithText(FilledButton, '확인');
    for (var i = 0; i < 50 && done.evaluate().isEmpty; i++) {
      await settle(t); // 처음엔 글꼴을 찾느라 오래 걸린다
    }
    await t.tap(done);
    for (var i = 0; i < 10 && rows(t).whereType<ContiSongRow>().isEmpty; i++) {
      await settle(t);
    }
    expect(lines(t), ['{a1 [에이] a3,a4}', 'b1,b2,b3']);
    expect(slides(t).length, count);
    expect(inList(find.textContaining('편집 포함 · ')), findsOneWidget);

    final uids = [for (final e in items(t)) e.uid];
    Map<int, SlideBackground> backgrounds() =>
        (panel(t).backgrounds as Map).cast();
    final free = backgrounds()[uids[1]];
    await t.tap(find.byTooltip('곡 전체 배경 바꾸기'));
    await settle(t);
    await t.tap(find.byType(Switch).last);
    await settle(t);
    await t.tap(find.text('적용'));
    await settle(t);
    expect(backgrounds()[uids[0]], isNotNull);
    expect(backgrounds()[uids[2]], backgrounds()[uids[0]]);
    expect(backgrounds()[uids[1]], free);
    expect(find.text('편집 페이지 1장은 그대로 두었습니다.'), findsOneWidget);
    await close(t);
  });

  testWidgets('헌금송은 곡·빈 페이지 조각 모두에 같은 배경, 해제도 전부', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    final uids = [for (final e in items(t)) e.uid];
    Map<int, SlideBackground> backgrounds() =>
        (panel(t).backgrounds as Map).cast();
    await t.tap(find.byTooltip('곡 전체를 헌금송으로 표시'));
    await settle(t);
    // 처음이면 공통 디자인 등록부터.
    if (find.text('헌금송으로 적용').evaluate().isEmpty) {
      await t.tap(find.widgetWithText(FilledButton, '저장'));
      await settle(t);
    }
    await t.tap(find.text('헌금송으로 적용'));
    for (var i = 0; i < 10 && backgrounds().isEmpty; i++) {
      await settle(t);
    }
    expect(backgrounds().keys.toSet(), uids.take(3).toSet());
    expect({for (final b in backgrounds().values) b.imagePath}.length, 1);
    expect(backgrounds()[uids[1]]!.isOffering, isTrue);

    await t.tap(find.byTooltip('헌금송 높낮이·디자인 수정'));
    await settle(t);
    await t.tap(find.text('헌금송 해제'));
    await settle(t);
    expect(backgrounds(), isEmpty);
    await close(t);
  });

  testWidgets('저장 → 뒤에 붙이기: 붙은 곡도 한 줄이고 지금 묶음과 섞이지 않는다', (t) async {
    await open(t, [a]);
    await paste(t, ['a1'], 'a2');
    panel(t).onSaveConti();
    await settle(t);
    await t.enterText(find.byType(TextField).last, '묶음 저장');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, '저장'));
    await settle(t);
    panel(t).onLoadConti();
    await settle(t);
    await t.tap(find.text('묶음 저장').last);
    await settle(t);
    await t.tap(find.text('뒤에 붙이기'));
    await settle(t);
    expect(lines(t), ['{a1,a2 a1 a3,a4}', '{a1,a2 a1 a3,a4}']);
    expect(panel(t).unitCount, 2);
    await close(t);
  });

  testWidgets('조·표시 제목은 같은 곡 조각 모두, 끼운 다른 곡은 그대로. 섞이면 칩과 확인 창', (t) async {
    PraiseSong chorded(int id, String title, List<String> pages) =>
        song(id, title, pages).copyWith(
          chordLyrics: [for (final p in pages) '[G]$p'].join('\n\n'),
          chordKey: 'G',
        );
    await open(t, [
      chorded(1, '에이', ['a1', 'a2', 'a3', 'a4']),
      chorded(2, '비이', ['b1', 'b2']),
    ]);
    await paste(t, ['b2'], 'a2');
    final uids = [for (final e in items(t)) e.uid];
    List<PraiseSong> songs() => [
      for (final e in items(t)) (e.item as SongStagingItem).song,
    ];
    panel(t).onTranspose(uids[2], 2, ChordAccidental.sharp);
    await settle(t);
    expect(songs().map((s) => s.chordTranspose), [2, 0, 2, 0]);
    expect(inList(find.text('조 섞임')), findsNothing);

    panel(t).onEditText(uids[2]);
    await settle(t);
    final title = find.byWidgetPredicate(
      (w) =>
          w is TextField && (w.decoration?.labelText ?? '').startsWith('표시 제목'),
    );
    await t.enterText(title, '새 이름');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, '저장'));
    await settle(t);
    expect(songs().map((s) => s.contiTitle), ['새 이름', null, '새 이름', null]);
    expect(inList(find.text('새 이름')), findsOneWidget);

    // 뒷 조각만 떼어 조를 바꾼 뒤 도로 묶으면 조가 섞인다.
    await t.tap(find.byTooltip('곡 메뉴'));
    await settle(t);
    await t.tap(find.text('묶음 풀기'));
    await settle(t);
    panel(t).onTranspose(uids[0], 5, ChordAccidental.sharp);
    await settle(t);
    await tapLine(t, inList(find.text('새 이름')).first);
    await tapLine(
      t,
      inList(find.text('새 이름')).last,
      LogicalKeyboardKey.shiftLeft,
    );
    await t.tap(find.widgetWithIcon(IconButton, Icons.link_rounded));
    await settle(t);
    await t.tap(inList(find.text('조 섞임')));
    await settle(t);
    expect(find.text('곡 전체 조 바꾸기'), findsOneWidget);
    await t.tap(find.text('취소'));
    await settle(t);
    expect(songs().map((s) => s.chordTranspose), [5, 0, 2, 0]);
    await close(t);
  });

  testWidgets('좁은 화면·큰 글자·폴더 3단에서 접고 펼쳐도 넘치지 않는다', (t) async {
    for (final (size, scale) in [
      (const Size(800, 600), 1.6),
      (const Size(1000, 700), 1.0),
    ]) {
      await open(
        t,
        [
          song(1, '아주 긴 제목의 찬양 곡 이름입니다 정말로', ['a1', 'a2', 'a3', 'a4']),
          b,
        ],
        size: size,
        textScale: scale,
      );
      await paste(t, ['b2'], 'a2');
      for (final name in ['하나', '둘', '셋']) {
        panel(t).onSelect(rows(t).whereType<ContiItemRow>().first);
        await settle(t);
        panel(t).onCreateGroup();
        await settle(t);
        await t.enterText(find.byType(TextField).last, name);
        await t.pump();
        await t.tap(find.text('만들기'));
        await settle(t);
        expect(t.takeException(), isNull, reason: '$size $name');
      }
      final song0 = rows(t).whereType<ContiSongRow>().single;
      panel(t).onToggleSong(song0.song!);
      await settle(t);
      expect(t.takeException(), isNull, reason: '$size 펼침');
      expect(
        rows(t).whereType<ContiItemRow>().where((r) => r.song != null).length,
        4,
      );
      panel(t).onToggleSong(song0.song!);
      await settle(t);
      await close(t);
    }
  });

  testWidgets('곡 줄 폭: 399 = 헌금송·배경을, 239 = 연필·X 까지 메뉴로', (t) async {
    Future<void> show(double width) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ContiSongLine(
                number: 1,
                arrow: ContiSongArrow(
                  title: '곡',
                  count: 2,
                  expanded: false,
                  onToggle: () {},
                ),
                head: (narrow) => [Text(narrow ? '좁음' : '보통')],
                preview: '',
                actions: const [
                  (minWidth: songLineNarrow, button: Text('연필')),
                  (minWidth: songLineWide, button: Text('배경')),
                ],
                menu: const [],
                close: const Text('X'),
                handle: const Text('손잡이'),
                selected: false,
                flash: false,
                onTap: () {},
                semanticLabel: '1번, 곡, 조각 2개로 된 곡, 접힘',
              ),
            ),
          ),
        ),
      ),
    );
    void expectShown(List<int> counts) => expect([
      for (final text in ['연필', '배경', 'X', '손잡이', '보통'])
        find.text(text).evaluate().length,
    ], counts);
    await show(400);
    expectShown([1, 1, 1, 1, 1]);
    await show(399);
    expectShown([1, 0, 1, 1, 1]);
    await show(239);
    expectShown([0, 0, 0, 1, 0]);
    await show(174);
    expect(t.takeException(), isNull);
    final handle = t.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp(r"'곡' 조각 2개 펼치기")), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('조각 2개로 된 곡, 접힘')), findsOneWidget);
    handle.dispose();
  });

  test('놓을 자리 표시: 곡 밖은 전체 선 + 칩, 곡 안은 들여쓴 선, 폴더는 가운데 조각에서 칩만', () {
    List<ContiItemRow> rowsOf({required bool expanded}) => contiRows(
      [1, 2, 3, 4],
      const {},
      songParts: const {1: 9, 2: 9, 3: 9},
      expandedSongs: {if (expanded) 9},
    ).whereType<ContiItemRow>().toList();
    final [song, first, middle, last, other] = rowsOf(expanded: true);
    const drag = ContiRowDrag(4);
    const folder = ContiGroupDrag('특송', 4);
    const up = ContiDropZone.before, down = ContiDropZone.after;
    ContiSongMark mark(ContiItemRow r, Object d, ContiDropZone z) =>
        contiSongMark(r, d, z, '곡')!;

    expect(contiSongMark(other, drag, up, '곡'), isNull);
    expect(mark(song, drag, down).top, isTrue, reason: '펼친 곡 줄 = 늘 곡 앞');
    expect(mark(rowsOf(expanded: false).first, drag, down).top, isFalse);
    expect(mark(first, drag, up).chip, '곡 앞에');
    expect(mark(first, drag, up).indent, 0);
    expect(mark(first, drag, down).indent, 52);
    expect(mark(middle, drag, up).chip, isNull);
    expect(mark(last, drag, down).chip, '곡 뒤에');
    // 자기 곡의 조각은 순서만 바뀐다.
    expect(mark(first, const ContiRowDrag(3), up).indent, 52);
    expect(mark(first, const ContiRowDrag(3), up).chip, isNull);
    // 폴더
    expect(mark(middle, folder, up).line, isFalse);
    expect(mark(middle, folder, up).chip, '곡 뒤에');
    expect(mark(first, folder, up).line, isTrue);
    expect(mark(last, folder, down).message, "'곡' 뒤에 놓기");
  });
}

class _MemoryDatabaseFactory implements SqfliteDatabaseFactoryLogger {
  @override
  Future<Database> openDatabase(
    String path, {
    OpenDatabaseOptions? options,
  }) async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: options,
    );
    for (var verse = 1; verse <= 3; verse++) {
      // 메모리 DB 하나를 여러 저장소가 같이 연다.
      await db.rawInsert(
        'INSERT INTO bible_verses (bible_version, book_name, chapter, verse, text) '
        "SELECT '새번역', '창세기', 1, ?1, ?2 WHERE NOT EXISTS "
        '(SELECT 1 FROM bible_verses WHERE verse = ?1)',
        [verse, '태초$verse'],
      );
    }
    return db;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
