import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_repository.dart';
import 'package:worship_slides/src/features/praise/data/worship_conti_repository.dart';
import 'package:worship_slides/src/features/praise/domain/group_style.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/domain/staging_item.dart';
import 'package:worship_slides/src/features/praise/presentation/conti_tree_widgets.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';

/// 실제 편집 탭: 그룹 ⋯ '배경·음악 설정…' → 배경 켜기 → 머리줄 아이콘·항목 배경 버튼 안내 → 되돌리기.
void main() {
  late Directory temp;
  final sent = <(String, Map<Object?, Object?>)>[];
  final methods = <String>[];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('group_style_page');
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
      const MethodChannel('worship_slides/presentation'),
      (call) async {
        methods.add(call.method);
        if (call.arguments case final Map<Object?, Object?> args) {
          sent.add((call.method, args));
        }
        return null;
      },
    );
    await PraiseRepository().replaceAllSongs([
      for (final t in ['첫째 곡', '둘째 곡'])
        PraiseSong(
          id: t == '첫째 곡' ? 1 : 2,
          fileName: '$t.pptx',
          title: t,
          lyrics: '가사',
          englishLyrics: '',
        ),
    ]);
  });

  tearDownAll(() => temp.delete(recursive: true));

  testWidgets('그룹 배경 지정 → 머리줄 아이콘·항목 안내 → 되돌리기', (tester) async {
    tester.view.physicalSize = const Size(1920, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    await tester.pumpWidget(const MaterialApp(home: PraiseHomePage()));
    await settle(tester);
    await tester.tap(find.text('찬양 추가'));
    await settle(tester);
    for (final t in ['첫째 곡', '둘째 곡']) {
      await tester.tap(find.text(t));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(t));
      await settle(tester);
    }
    await tester.tap(find.byTooltip('자료 추가 닫기'));
    await settle(tester);
    final list = find.byType(ContiTreeList);
    await tester.tap(find.descendant(of: list, matching: find.text('둘째 곡')));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, '특송');
    await tester.pump();
    await tester.tap(find.text('만들기'));
    await settle(tester);

    final header = find.byType(ContiGroupHeader);
    Finder inHeader(IconData icon) =>
        find.descendant(of: header, matching: find.byIcon(icon));
    expect(inHeader(Icons.wallpaper), findsNothing);

    // ⋯ → '배경·음악 설정…'('이름 바꾸기' 바로 아래)
    await tester.tap(inHeader(Icons.more_horiz_rounded));
    await settle(tester);
    expect(
      tester.getTopLeft(find.text('배경·음악 설정…')).dy,
      greaterThan(tester.getTopLeft(find.text('이름 바꾸기')).dy),
    );
    expect(
      tester.getTopLeft(find.text('배경·음악 설정…')).dy,
      lessThan(tester.getTopLeft(find.text('하위 그룹 만들기')).dy),
    );
    await tester.tap(find.text('배경·음악 설정…'));
    await settle(tester);
    expect(find.text('그룹 배경·음악 — 특송'), findsOneWidget);
    expect(find.text('PPTX 디자인의 전역 배경을 그대로 씁니다.'), findsOneWidget);
    expect(find.text('배경 음악'), findsOneWidget);
    expect(find.text('파일을 고르세요'), findsOneWidget);
    expect(find.text('볼륨'), findsNothing);

    await tester.tap(find.text('이 그룹에 배경 사용'));
    await settle(tester);
    expect(find.text('그룹 안 모든 항목에 아래 배경이 이어서 적용됩니다.'), findsOneWidget);
    await tester.tap(find.text('적용'));
    await settle(tester);
    expect(tester.takeException(), isNull);

    // 직접 지정한 그룹 머리줄에만 아이콘.
    expect(inHeader(Icons.wallpaper), findsOneWidget);

    // 그룹 안 항목의 배경 창: 꺼진 스위치 부제가 그룹 배경을 가리킨다.
    await tester.tap(find.byTooltip('항목 메뉴').last);
    await settle(tester);
    await tester.tap(find.text('배경 바꾸기'));
    await settle(tester);
    expect(find.text("그룹 '특송'의 배경을 씁니다."), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);

    // 되돌리기 → 스타일도 돌아간다.
    await tester.tap(find.byIcon(Icons.undo_rounded));
    await settle(tester);
    expect(inHeader(Icons.wallpaper), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('불러온 콘티 발표: 그룹 안에서 음악·영상이 이어지고 그룹 밖에서 멈춘다', (tester) async {
    tester.view.physicalSize = const Size(1920, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final music = File('${temp.path}/반주.mp3');
    final video = File('${temp.path}/배경.mp4');
    PraiseSong song(int id, String title) => PraiseSong(
      id: id,
      fileName: '$title.pptx',
      title: title,
      lyrics: '가사',
      englishLyrics: '',
    );
    await tester.runAsync(() async {
      await music.writeAsBytes([0]);
      await video.writeAsBytes([0]);
      await WorshipContiRepository().saveConti(
        '그룹 콘티',
        [
          (uid: 1, item: SongStagingItem(song(1, '첫째 곡'))),
          (uid: 2, item: SongStagingItem(song(2, '둘째 곡'))),
          (uid: 3, item: const BlankStagingItem(mainText: '그룹 밖')),
        ],
        itemGroups: {1: '찬양', 2: '찬양'},
        groupStyles: {
          '찬양': GroupStyle(
            background: SlideBackground(
              color: Colors.black,
              videoPath: video.path,
            ),
            music: GroupMusic(path: music.path, volume: 0.5),
          ),
        },
      );
    });
    await tester.pumpWidget(const MaterialApp(home: PraiseHomePage()));
    await settle(tester);
    await tester.tap(find.byTooltip('콘티 관리'));
    await settle(tester);
    await tester.tap(find.text('콘티 불러오기'));
    await settle(tester);
    await tester.tap(find.text('그룹 콘티'));
    await settle(tester);
    sent.clear();
    await tester.tap(find.text('발표 시작'));
    await settle(tester);

    String? key(Map<Object?, Object?> page, String layer) =>
        (page[layer] as Map?)?['key'] as String?;
    Map<Object?, Object?> last() =>
        sent.lastWhere((c) => c.$1 == 'openWindow' || c.$1 == 'updatePage').$2;
    // 가사 PNG 를 굽느라 늦게 나가므로 페이지마다 도착을 기다리며 끝까지 넘긴다.
    final pages = [last()];
    while (pages.length < (last()['total_pages'] as int? ?? 6)) {
      final before = sent.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      for (var i = 0; i < 20 && sent.length == before; i++) {
        await settle(tester);
      }
      if (sent.length == before) break;
      pages.add(last());
      if (pages.length == 2) {
        // 멈춘 채 다음 장으로 넘겨도 같은 음악이면 멈춘 표시가 남는다.
        expect(find.byTooltip('배경 음악 멈춤'), findsOneWidget);
        await tester.tap(find.byTooltip('배경 음악 멈춤'));
        await settle(tester);
        expect(methods, contains('bgmToggle'));
      }
      if (pages.length == 3) {
        expect(find.byTooltip('배경 음악 다시 재생'), findsOneWidget);
      }
    }
    final bgm = [for (final p in pages) key(p, 'bgm')];
    final media = [for (final p in pages) key(p, 'media')];
    final inGroup = [
      for (final k in bgm)
        if (k != null) k,
    ];
    expect(inGroup.length, greaterThanOrEqualTo(3), reason: '$bgm');
    expect(inGroup.toSet(), {
      'bgm|${music.path}|0.50',
    }, reason: '곡이 바뀌어도 같은 음악');
    final first = bgm.indexWhere((k) => k != null);
    expect(bgm.sublist(first, first + inGroup.length), inGroup, reason: '안 끊김');
    expect(bgm.last, isNull, reason: '그룹 밖');
    expect(media.sublist(first, first + inGroup.length).toSet(), {
      'backdrop|${video.path}|0.30',
    }, reason: '영상도 곡이 바뀌어도 이어진다: $media');
    expect(media.last, isNull);

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

class _MemoryDatabaseFactory implements SqfliteDatabaseFactoryLogger {
  @override
  Future<Database> openDatabase(String path, {OpenDatabaseOptions? options}) =>
      databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: options,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
