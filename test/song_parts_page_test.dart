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
import 'package:worship_slides/src/features/praise/domain/offering_design.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/domain/slide_media.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_insert_target.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_song_row.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_tree_widgets.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';
import 'package:worship_slides/src/features/praise/presentation/preview_size.dart';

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

  Finder menuItems() =>
      find.byWidgetPredicate((w) => w is PopupMenuItem<VoidCallback>);
  List<String> menuLabels(WidgetTester t) => [
    for (final m in t.widgetList<PopupMenuItem<VoidCallback>>(menuItems()))
      (m.child! as Text).data!,
  ];

  /// 줄의 ⋯([menu])를 열고 [label] 을 고른다.
  Future<void> pick(WidgetTester t, Finder menu, String label) async {
    await t.tap(menu);
    await settle(t);
    await t.tap(find.descendant(of: menuItems(), matching: find.text(label)));
    await settle(t);
  }

  /// 콘티 목록의 페이지 줄(쪽 번호는 곡 안에서 센다).
  Finder pageLine(String title, int page) => inList(
    find.byWidgetPredicate(
      (w) => w is ContiSongLine && w.title == '$title $page쪽',
    ),
  );
  List<String> pickedPages(WidgetTester t) => [
    for (final i in (panel(t).selectedPages as Set<int>).toList()..sort())
      slides(t)[i],
  ];
  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await settle(t);
  }

  testWidgets('페이지 줄: 펼치기 → 클릭·Shift+클릭 → Delete 는 그 페이지만, ⌘/Ctrl+Z 로 되살린다', (
    t,
  ) async {
    await open(t, [a, b]);
    expect(pageLine('에이', 1), findsNothing, reason: '처음엔 접힘');
    await t.tap(inList(find.byTooltip('페이지 4장 펼치기')));
    await t.tap(inList(find.byTooltip('페이지 3장 펼치기')));
    await settle(t);
    expect(pageLine('에이', 4), findsOneWidget);

    await tapLine(t, pageLine('에이', 2));
    expect(pickedPages(t), ['a2']);
    expect(panel(t).selectedUids, isEmpty, reason: '항목 고르기와 안 섞인다');
    await tapLine(t, pageLine('에이', 3), LogicalKeyboardKey.shiftLeft);
    expect(pickedPages(t), ['a2', 'a3']);
    await press(t, LogicalKeyboardKey.delete);
    expect(find.text('고른 페이지 2장을 삭제할까요?'), findsOneWidget);
    await t.tap(find.text('취소'));
    await settle(t);
    expect(pickedPages(t), ['a2', 'a3']);
    await press(t, LogicalKeyboardKey.delete);
    await t.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(t);
    expect(slides(t), ['.', 'a1', 'a4', '.', 'b1', 'b2', 'b3']);
    expect(items(t).length, 2);
    // 이웃 페이지가 골라져 Delete 를 또 눌러도 곡째 지우는 창이 아니다.
    expect(pickedPages(t), ['a4']);
    await undo(t);
    expect(slides(t), ['.', 'a1', 'a2', 'a3', 'a4', '.', 'b1', 'b2', 'b3']);

    // 펼친 곡끼리는 범위가 이어지고(여백은 안 든다), ⌘/Ctrl 은 하나씩.
    await tapLine(t, pageLine('에이', 4));
    await tapLine(t, pageLine('비이', 2), LogicalKeyboardKey.shiftLeft);
    expect(pickedPages(t), ['a4', 'b1', 'b2']);
    await tapLine(t, pageLine('비이', 1), LogicalKeyboardKey.controlLeft);
    expect(pickedPages(t), ['a4', 'b2']);

    // 접으면 풀리고, 항목을 누르면 항목 고르기로 돌아온다.
    await tapLine(t, inList(find.text('비이')).first);
    expect(pickedPages(t), isEmpty);
    expect(panel(t).selectedUids, {items(t).last.uid});
    await close(t);
  });

  testWidgets('페이지를 고르고 ←/→ 로 옮겨도 Delete 는 그 페이지만 지운다', (t) async {
    await open(t, [a, b]);
    await t.tap(inList(find.byTooltip('페이지 4장 펼치기')));
    await settle(t);
    await tapLine(t, pageLine('에이', 1));
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(pickedPages(t), ['a2']);
    await press(t, LogicalKeyboardKey.delete);
    await t.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(t);
    expect(slides(t), ['.', 'a1', 'a3', 'a4', '.', 'b1', 'b2', 'b3']);
    // 모두 지운 곡은 줄이 남고 그렇다고 알린다.
    await tapLine(t, pageLine('에이', 1));
    await tapLine(t, pageLine('에이', 3), LogicalKeyboardKey.shiftLeft);
    await press(t, LogicalKeyboardKey.delete);
    await t.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(t);
    expect(inList(find.text('보이는 쪽 없음')), findsOneWidget);
    await close(t);
  });

  testWidgets('나뉜 곡을 펼치면 조각의 페이지도 보이고 쪽 번호가 곡 전체로 이어진다', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    expect(lines(t).first, '{a1,a2 b2 a3,a4}');
    panel(t).onToggleSong(rows(t).whereType<ContiSongRow>().single.song!);
    await settle(t);
    expect(
      [
        for (final l in panel(t).lines as List)
          if ((l as dynamic).slide != null) (l as dynamic).page,
      ],
      [1, 2, 4, 5],
    );
    await close(t);
  });

  testWidgets('그룹 안 PPT: 하단 줄은 그룹 슬라이드 전체, 넘기면 목록 선택이 따라가며 스크롤한다', (t) async {
    await open(t, [a]);
    final live = items(t);
    for (var i = 0; i < 40; i++) {
      live.add((
        uid: 1000 + i,
        item: ImageStagingItem(
          sourceName: '장면 $i',
          imagePaths: const ['/없음.png'],
        ),
      ));
    }
    dynamic canvas() => widgetOf(t, '_PreparationCanvas');
    await tapLine(t, inList(find.text('에이')).first); // 다시 그리기
    await tapLine(t, inList(find.text('장면 0')));
    expect(canvas().pageCount, 1, reason: '그룹 밖이면 그 항목만');

    ContiItemRow rowOf(int uid) =>
        rows(t).whereType<ContiItemRow>().firstWhere((r) => r.uid == uid);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    panel(t).onSelect(rowOf(1039));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(t);
    await t.tap(find.byIcon(Icons.create_new_folder_outlined));
    await settle(t);
    await t.enterText(find.byType(TextField).last, '송구영신');
    await t.pump();
    await t.tap(find.text('만들기'));
    await settle(t);

    panel(t).onSelect(rowOf(1001));
    await settle(t);
    expect(canvas().pageCount, 40);
    expect(canvas().selectedPage, 1);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(panel(t).selectedUids, {1002});
    canvas().onPageSelected(38);
    await settle(t);
    expect(panel(t).selectedUids, {1038});
    expect(inList(find.text('장면 38')).hitTestable(), findsOneWidget);
    canvas().onPageSelected(0);
    await settle(t);
    expect(inList(find.text('장면 0')).hitTestable(), findsOneWidget);
    // 곡은 그 곡 페이지만.
    panel(t).onSelect(rowOf(items(t).first.uid));
    await settle(t);
    expect(canvas().pageCount, 4);
    await close(t);
  });

  testWidgets('긴 목록: 앞쪽을 고쳐도 스크롤 유지, 지우면 그 자리의 다음 항목, 크기를 바꿔도 고른 줄이 제자리', (
    t,
  ) async {
    addTearDown(() => contiThumbSize.value = contiThumbDefault);
    await open(t, [a]);
    final live = items(t);
    for (var i = 0; i < 160; i++) {
      live.add((
        uid: 1000 + i,
        item: ImageStagingItem(
          sourceName: '장면 $i',
          imagePaths: const ['/없음.png'],
        ),
      ));
    }
    await tapLine(t, inList(find.text('에이')).first); // 다시 그리기
    ContiItemRow rowOf(int uid) =>
        rows(t).whereType<ContiItemRow>().firstWhere((r) => r.uid == uid);

    final pos = t
        .state<ScrollableState>(inList(find.byType(Scrollable)).first)
        .position;
    await t.drag(list, const Offset(0, -2000));
    await settle(t);
    final before = pos.pixels;
    expect(before, greaterThan(500));
    panel(t).onRowDrop(b, 0, ContiDropZone.before);
    await settle(t);
    expect(pos.pixels, closeTo(before, 120));

    panel(t).onSelect(rowOf(1030));
    await settle(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    panel(t).onSelect(rowOf(1035));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(t);
    await press(t, LogicalKeyboardKey.delete);
    await t.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(t);
    expect(panel(t).selectedUid, 1036);
    expect(inList(find.text('장면 36')).hitTestable(), findsOneWidget);

    panel(t).onSelect(rowOf(1120));
    await settle(t);
    double top() => t.getTopLeft(inList(find.byKey(const ValueKey(1120)))).dy;
    final top0 = top();
    for (final size in [104.0, 152.0, 56.0]) {
      contiThumbSize.value = size;
      await settle(t);
      expect(top(), closeTo(top0, 2), reason: '$size');
    }
    await close(t);
  });

  testWidgets('미리보기 크기: 콘티 목록·하단 줄을 따로 키우고 줄인다(끌어서도), 자리보다 크게는 안 된다', (
    t,
  ) async {
    addTearDown(() {
      contiThumbSize.value = contiThumbDefault;
      pageStripSize.value = pageStripMin;
    });
    await open(t, [a, b]);
    final strip = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_WorkspacePageStrip',
    );
    Finder button(Finder of, String tip) =>
        find.descendant(of: of, matching: find.byTooltip(tip));
    final card = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_StagingPanel',
    );
    double row() =>
        t.getSize(inList(find.byKey(ValueKey(items(t)[0].uid)))).height;
    final (row0, strip0) = (row(), t.getSize(strip).height);
    await t.tap(button(card, '미리보기 크게'));
    await settle(t);
    expect(row(), greaterThan(row0));
    expect(t.getSize(strip).height, strip0);
    await t.tap(button(strip, '미리보기 크게'));
    await settle(t);
    expect(t.getSize(strip).height, strip0 + 24);
    await t.drag(find.byTooltip('끌어서 미리보기 크기 조절'), const Offset(0, -60));
    await settle(t);
    expect(t.getSize(strip).height, greaterThan(strip0 + 50));
    await t.tap(button(card, '미리보기 작게'));
    await settle(t);
    expect(row(), row0);
    for (var i = 0; i < 20; i++) {
      final more = button(card, '미리보기 크게');
      if (more.evaluate().isEmpty) break;
      await t.tap(more);
      await t.pump();
    }
    expect(button(card, '콘티 칸을 넓히면 더 크게 볼 수 있습니다'), findsOneWidget);
    await close(t);
    // 크게 둔 채 창이 작아져도 넘치지 않는다.
    await open(t, [a, b], size: const Size(800, 600), textScale: 1.6);
    await close(t);
  });

  testWidgets('좁은 창·큰 글자에서 펼친 목록이 넘치지 않는다', (t) async {
    for (final (size, scale) in [
      (const Size(800, 600), 1.6),
      (const Size(640, 600), 1.0),
    ]) {
      await open(t, [a, b], size: size, textScale: scale);
      for (final e in items(t)) {
        panel(t).onTogglePages(e.uid);
        await settle(t);
      }
      expect(t.takeException(), isNull, reason: '$size $scale');
      await close(t);
    }
  });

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

  testWidgets('메뉴 제거·Delete 는 곡 전체, ⌘Z 한 번에 돌아온다. 조각 메뉴는 그 조각만', (t) async {
    await open(t, [a, b]);
    await paste(t, ['b2'], 'a2');
    final full = lines(t);
    final deck = slides(t);
    await pick(t, find.byTooltip('곡 메뉴'), '곡 전체 제거');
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
    await t.tap(find.byTooltip('조각 메뉴').at(1));
    await settle(t);
    expect(menuLabels(t), [
      '이 조각 내용 수정',
      '이 조각만 헌금송으로 표시',
      '이 조각만 배경 바꾸기',
      '이 조각만 제거',
    ]);
    await t.tap(find.text('이 조각만 제거'));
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
    expect(menuLabels(t), [
      '조각 펼치기',
      '헌금송으로 표시',
      '곡 전체 배경 바꾸기',
      '묶음 풀기',
      '곡 전체 제거',
    ]);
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
    Future<void> drag(Finder line, Offset to) async {
      final g = await t.startGesture(
        t.getCenter(line),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(t.getCenter(line) + const Offset(0, 8));
      await g.moveTo(to);
      await t.pump();
      await g.up();
      await settle(t);
    }

    final before = slides(t).length;
    final last = t.getRect(inList(find.byKey(ValueKey(uids.last))));
    await drag(
      inList(find.text('에이')),
      Offset(last.center.dx, last.bottom - 3),
    );
    expect(lines(t), ['b1,b2,b3', '{a1,a2 b2 a3,a4}']);
    expect(slides(t).length, before, reason: '조각 사이에 여백이 안 생긴다');
    await undo(t);

    // 곡 줄을 골라 둔 채 펼친 조각 하나만 끌어도 그 조각만 간다.
    await tapLine(t, inList(find.text('에이')));
    await t.tap(find.byTooltip('조각 3개 펼치기'));
    await settle(t);
    final end = t.getRect(inList(find.byKey(ValueKey(uids[2]))));
    await drag(inList(find.text('3쪽')), Offset(end.center.dx, end.bottom - 3));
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
    await pick(t, find.byTooltip('곡 메뉴'), '곡 전체 배경 바꾸기');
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
    await pick(t, find.byTooltip('곡 메뉴'), '헌금송으로 표시');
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

    expect(inList(find.text('헌금송')), findsOneWidget, reason: '배지');
    await pick(t, find.byTooltip('곡 메뉴'), '헌금송 높낮이·디자인 수정');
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
      // 머리줄·3단 안 곡 줄·조각 줄·그룹 밖 줄의 ⋯ 가 한 세로선에 온다.
      final dots = [
        for (final e in inList(
          find.byIcon(Icons.more_horiz_rounded),
        ).evaluate())
          (e.renderObject! as RenderBox)
              .localToGlobal(
                (e.renderObject! as RenderBox).size.center(Offset.zero),
              )
              .dx,
      ];
      expect(dots.length, greaterThan(3));
      for (final x in dots) {
        expect(x, moreOrLessEquals(dots.first, epsilon: 1));
      }
      panel(t).onToggleSong(song0.song!);
      await settle(t);
      await close(t);
    }
  });

  testWidgets('곡 줄 폭: 240 미만이면 첫 줄을 줄이고 ⋯ 는 늘 보인다', (t) async {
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
                title: '곡',
                menu: const [],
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
    for (final (width, text) in [(240.0, '보통'), (239.0, '좁음'), (174.0, '좁음')]) {
      await show(width);
      expect(find.text(text), findsOneWidget);
      expect(find.byTooltip('곡 메뉴'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    final handle = t.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp(r"'곡' 조각 2개 펼치기")), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('조각 2개로 된 곡, 접힘')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp("'곡' 곡 메뉴")), findsOneWidget);
    handle.dispose();
  });

  testWidgets('줄 종류별 ⋯ 메뉴, 좁은 줄에서도 넘치지 않는다', (t) async {
    await open(t, [
      song(1, '아주 긴 제목의 찬양 곡 이름입니다 정말로', [
        List.filled(30, '가사').join('\n'),
      ]).copyWith(
        chordLyrics: '[G]${List.filled(30, '가사').join('\n')}',
        chordKey: 'G',
      ),
    ]);
    final uid = items(t).single.uid;
    final backgrounds = (panel(t).backgrounds as Map<int, SlideBackground>);
    const color = SlideBackground(color: Colors.black);
    const pdf = ImageStagingItem(sourceName: '그림', imagePaths: ['/없음.png']);
    const tail = ['배경 바꾸기', '제거'];
    final cases =
        <({StagingItem item, SlideBackground? background, List<String> menu})>[
          (
            item: items(t).single.item,
            background: color.copyWith(offering: const OfferingDesign()),
            menu: ['내용 수정', '헌금송 높낮이·디자인 수정', ...tail],
          ),
          (
            item: items(t).single.item,
            background: null,
            menu: ['내용 수정', '헌금송으로 표시', ...tail],
          ),
          (
            item: BibleStagingItem(reference: '새번역 창세기 1:1', text: '1. 태초'),
            background: color,
            menu: ['내용 수정', ...tail],
          ),
          (
            item: const ImageStagingItem(
              sourceName: '광고',
              imagePaths: ['/없음.png'],
              sourcePath: '/광고.pptx',
            ),
            background: null,
            menu: ['원본 열어 수정', '원본에서 다시 불러오기', ...tail],
          ),
          (item: pdf, background: null, menu: tail),
          (
            item: const BlankStagingItem(),
            background: null,
            menu: ['내용 수정', '헌금송으로 표시', ...tail],
          ),
          (
            item: const BlankStagingItem(
              media: SlideMedia(kind: MediaKind.video, source: '/영상.mp4'),
            ),
            background: null,
            menu: ['내용 수정', '헌금송으로 표시', ...tail],
          ),
          (
            item: const BlankStagingItem(mainText: '설교'),
            background: color.copyWith(isSermon: true),
            menu: ['내용 수정', '설교 제목 디자인 수정', '제거'],
          ),
          (
            item: pdf,
            background: color.copyWith(pageElements: const <PageElement>[]),
            menu: ['슬라이드 편집', ...tail],
          ),
        ];
    // 화면이 들고 있는 목록을 바로 채운다(PPT·미디어는 파일을 구워야 담긴다).
    final live = panel(t).stagingItems as List<({int uid, StagingItem item})>;
    live.clear();
    for (final (i, c) in cases.indexed) {
      live.add((uid: uid + i, item: c.item));
      if (c.background case final background?) {
        backgrounds[uid + i] = background;
      }
    }
    panel(t).onSelect(rows(t).first);
    await settle(t);

    final menus = inList(find.byTooltip('항목 메뉴'));
    expect(menus, findsNWidgets(cases.length));
    expect(
      inList(find.byType(IconButton)),
      findsNWidgets(cases.length),
      reason: '줄마다 버튼은 ⋯ 하나',
    );
    final before = panel(t).selectedUids;
    for (final (i, c) in cases.indexed) {
      await t.tap(menus.at(i));
      await settle(t);
      expect(menuLabels(t), c.menu, reason: '$i ${c.item.displayTitle}');
      // 제거는 구분선 아래 맨 끝
      expect(
        t.getTopLeft(find.byType(PopupMenuDivider)).dy,
        greaterThan(t.getTopLeft(find.text(c.menu[c.menu.length - 2])).dy),
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      await settle(t); // 닫히는 애니메이션까지
    }
    expect(panel(t).selectedUids, before);

    // 같은 목록을 좁은 칸에: 배지·조 칩·n/m·넘침이 모두 있는 첫 줄도 넘치지 않는다.
    final narrow = panel(t) as Widget;
    for (final (width, icon) in [
      (300.0, false),
      (240.0, false),
      (239.0, true),
    ]) {
      Future<double> show(double outer) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                // 새 key: 넘침은 렌더 객체마다 한 번만 알려서 폭마다 새로 만든다.
                key: UniqueKey(),
                child: SizedBox(width: outer, child: narrow),
              ),
            ),
          ),
        );
        return t.getSize(inList(find.byKey(ValueKey(uid)))).width;
      }

      final gap = 600 - await show(600);
      expect(await show(width + gap), width);
      expect(t.takeException(), isNull, reason: '$width');
      expect(menus, findsNWidgets(cases.length));
      expect(
        inList(find.byIcon(Icons.warning_amber_rounded)),
        icon ? findsNWidgets(2) : findsNothing,
      );
      expect(inList(find.text('헌금송')), findsOneWidget);
      expect(inList(find.text('G')), findsNWidgets(2));
    }
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('배경 이미지 배지 + 제목 + 코드 확인 칩만 있어도 240px 줄이 안 넘친다', (t) async {
    await open(t, [
      song(1, '아주 긴 제목의 찬양 곡 이름입니다', [
        'a1',
      ]).copyWith(chordLyrics: '[G]다른 가사', chordKey: 'G'),
    ]);
    final uid = items(t).single.uid;
    (panel(t).backgrounds as Map<int, SlideBackground>)[uid] =
        const SlideBackground(color: Colors.black, imagePath: '/없음.png');
    panel(t).onSelect(rows(t).single);
    await settle(t);
    final narrow = panel(t) as Widget;
    Future<double> show(double outer) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              // 새 key: 넘침은 렌더 객체마다 한 번만 알려서 폭마다 새로 만든다.
              key: UniqueKey(),
              child: SizedBox(width: outer, child: narrow),
            ),
          ),
        ),
      );
      return t.getSize(inList(find.byKey(ValueKey(uid)))).width;
    }

    final gap = 600 - await show(600);
    for (final width in [240.0, 339.0, 340.0]) {
      expect(await show(width + gap), width);
      expect(t.takeException(), isNull, reason: '$width');
      expect(inList(find.text('배경 이미지')), findsOneWidget);
      expect(inList(find.textContaining('코드 확인')), findsOneWidget);
    }
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('칩이 다 붙은 줄: 폭·글자 배율이 달라도 안 넘치고 제목이 120px 은 보인다', (t) async {
    final long = List.filled(30, '가사').join('\n');
    PraiseSong chips(int id, String title, List<String> pages) =>
        song(id, title, pages).copyWith(
          chordLyrics: ['[G]다른 가사', ...pages.skip(1)].join('\n\n'),
          chordKey: 'G',
          chordTranspose: 2,
        );
    const longTitle = '아주 긴 제목의 찬양 곡 이름입니다 정말로';
    final full = chips(1, longTitle, [long]);
    await open(t, [
      full,
      full,
      chips(2, '짧은', [long]),
      song(3, '칩이 하나도 없는 아주 긴 제목의 찬양 곡 이름입니다 정말로', ['c1']),
      chips(4, '곡 묶음도 아주 긴 제목의 찬양 이름', [long, 'd2', 'd3']),
      chips(5, '끼운 다른 곡의 아주 긴 제목입니다', [long, 'e2']),
      song(6, '조 칩 하나만 붙은 아주 긴 제목의 찬양 곡 이름입니다 정말로', [
        'f1',
      ]).copyWith(chordLyrics: '[G]f1', chordKey: 'G'),
    ]);
    // 묶음 곡(넷째) 둘째 장 뒤에 다른 곡 첫 장을 끼우고 펼친다.
    final longs = [
      for (final (i, text) in slides(t).indexed)
        if (text == long) i,
    ];
    console(t).onSlidesCopy([longs.last]);
    await settle(t);
    console(t).onPaste(at(t, 'd2'));
    await settle(t);
    final group = rows(t).whereType<ContiSongRow>().single;
    final plainUid = items(t)[3].uid;
    final oneChipUid = items(t).last.uid;
    for (final e in items(t)) {
      if (e.uid != plainUid && e.uid != oneChipUid) {
        (panel(t).backgrounds as Map<int, SlideBackground>)[e.uid] =
            const SlideBackground(color: Colors.black, imagePath: '/없음.png');
      }
    }
    panel(t).onToggleSong(group.song!);
    await settle(t);
    final uid = items(t).first.uid;
    // 줄만 본다(패널 머리줄은 앱에서 이만큼 좁아지지 않는다).
    final narrow = t.widget(list);

    for (final scale in [1.0, 1.3]) {
      Future<double> show(double outer) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  // 새 key: 넘침은 렌더 객체마다 한 번만 알려서 폭마다 새로 만든다.
                  key: UniqueKey(),
                  child: SizedBox(width: outer, child: narrow),
                ),
              ),
            ),
          ),
        );
        return t.getSize(inList(find.byKey(ValueKey(uid)))).width;
      }

      final gap = 600 - await show(600);
      for (final width in [190.0, 240.0, 339.0, 340.0, 345.0, 360.0, 440.0]) {
        final reason = '폭 $width 배율 $scale';
        expect(await show(width + gap), width);
        expect(t.takeException(), isNull, reason: reason);
        final titles = [
          for (final title in [longTitle, '짧은', '곡 묶음도', '끼운 다른 곡'])
            ...inList(
              find.byWidgetPredicate(
                (w) =>
                    w is Text &&
                    w.style?.fontSize == 13 &&
                    (w.data ?? '').startsWith(title),
              ),
            ).evaluate(),
        ];
        expect(titles.length, 6, reason: '$reason: 줄 다섯 + 끼운 조각');
        for (final e in titles) {
          final box = e.renderObject! as RenderBox;
          final whole = box.getMaxIntrinsicWidth(double.infinity);
          expect(
            box.size.width,
            // 묶음·조각 줄은 화살표만큼 글 칸이 좁다(190px 에서 98).
            greaterThanOrEqualTo(whole.clamp(0, width < 240 ? 98 : 120)),
            reason: '$reason: ${(e.widget as Text).data}',
          );
        }
        // 칩이 없는 줄은 제목 한 줄 + 미리보기 한 줄 그대로.
        final plain = inList(find.byKey(ValueKey(plainUid)));
        expect(t.getSize(plain).height, lessThan(60 * scale), reason: reason);
        // 칩 하나인 줄도 제목 120px 이 남는 폭이면 제목만 줄어 한 줄이다(240 은 미리보기가 그 자리를 쓴다).
        if (width > 240) {
          final oneChip = inList(find.byKey(ValueKey(oneChipUid)));
          Finder inRow(Finder f) => find.descendant(of: oneChip, matching: f);
          final title = t.getRect(inRow(find.textContaining('조 칩 하나만')));
          final chip = t.getRect(inRow(find.text('G')));
          expect(chip.left, greaterThan(title.right), reason: reason);
          expect(chip.center.dy, closeTo(title.center.dy, 2), reason: reason);
        }
      }
    }
    await t.pumpWidget(const SizedBox());
    await settle(t);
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
