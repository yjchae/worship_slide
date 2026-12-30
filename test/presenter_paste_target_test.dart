import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_repository.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';

/// 발표 보기 ⌘/Ctrl+V: 클릭해 고른 페이지 뒤에 붙는다. 클릭 직후(더블클릭 대기 0.3초 안)에
/// 눌러도 그 페이지가 기준이고, 고른 페이지가 없으면 현재 페이지 뒤다.
void main() {
  late Directory temp;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('presenter_paste');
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
      (_) async => null,
    );
    await PraiseRepository().replaceAllSongs([
      for (final (i, t) in ['첫째 곡', '둘째 곡', '셋째 곡'].indexed)
        PraiseSong(
          id: i + 1,
          fileName: '$t.pptx',
          title: t,
          lyrics: '$t 가사',
          englishLyrics: '',
        ),
    ]);
  });

  tearDownAll(() => temp.delete(recursive: true));

  final thumbs = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_SlideThumbnail',
  );

  Future<void> pressCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  Future<void> build(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PraiseHomePage()));
    await settle(tester);
    await tester.tap(find.text('찬양 추가'));
    await settle(tester);
    for (final t in ['첫째 곡', '둘째 곡', '셋째 곡']) {
      await tester.tap(find.text(t));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(t));
      await settle(tester);
    }
    await tester.tap(find.text('발표 보기'));
    await settle(tester);
  }

  String pastedLabel() {
    final w = find.textContaining('번에 붙여 넣음');
    expect(w, findsOneWidget);
    return (w.evaluate().single.widget as Text).data!;
  }

  testWidgets('클릭 직후 ⌘/Ctrl+V 도 클릭한 페이지 뒤에 붙는다', (tester) async {
    await build(tester);
    final count = thumbs.evaluate().length;
    expect(count, greaterThanOrEqualTo(4));

    // 복사할 페이지: 두 번째 썸네일을 골라 복사.
    await tester.tap(thumbs.at(1));
    await tester.pump(const Duration(milliseconds: 400));
    await pressCtrl(tester, LogicalKeyboardKey.keyC);
    await settle(tester);

    // 마지막 썸네일을 클릭하고 더블클릭 대기(0.3초)가 끝나기 전에 붙여 넣는다.
    final last = count - 1;
    await tester.tap(thumbs.at(last));
    await tester.pump(const Duration(milliseconds: 30));
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);

    expect(thumbs.evaluate().length, count + 1);
    expect(pastedLabel(), '${last + 2}번에 붙여 넣음');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('고른 페이지가 없으면 현재 페이지 뒤에 붙는다', (tester) async {
    await build(tester);
    final count = thumbs.evaluate().length;

    await tester.tap(thumbs.at(1));
    await tester.pump(const Duration(milliseconds: 400));
    await pressCtrl(tester, LogicalKeyboardKey.keyC); // 복사 후 고르기는 풀린다
    await settle(tester);

    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    await settle(tester);

    expect(thumbs.evaluate().length, count + 1);
    // 현재 페이지는 첫 장(0번) — 그 바로 뒤 = 2번.
    expect(pastedLabel(), '2번에 붙여 넣음');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('우클릭 메뉴: 삭제 확인·그 페이지 뒤에 붙여 넣기·새 페이지', (tester) async {
    await build(tester);
    final count = thumbs.evaluate().length;

    Future<void> menu(int i, String label) async {
      await tester.tap(thumbs.at(i), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text(label));
      await settle(tester);
    }

    // 마우스를 올려도 삭제·편집 버튼은 없다.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(thumbs.at(1)));
    await tester.pump();
    expect(
      find.descendant(
        of: thumbs.at(1),
        matching: find.byIcon(Icons.delete_outline_rounded),
      ),
      findsNothing,
    );
    await mouse.removePointer();

    // 복사한 게 없으면 붙여 넣기는 눌러도 아무 일 없다.
    await menu(1, '이 다음에 붙여 넣기');
    expect(thumbs.evaluate().length, count);
    await tester.tapAt(const Offset(2, 2)); // 메뉴 닫기
    await settle(tester);

    await tester.tap(thumbs.at(1));
    await tester.pump(const Duration(milliseconds: 400));
    await pressCtrl(tester, LogicalKeyboardKey.keyC);
    await settle(tester);
    await menu(3, '이 다음에 붙여 넣기');
    expect(thumbs.evaluate().length, count + 1);
    expect(pastedLabel(), '5번에 붙여 넣음');

    await menu(1, '이 다음에 새 페이지 추가…');
    await tester.tap(find.text('빈 페이지'));
    await settle(tester);
    expect(find.byType(Dialog), findsOneWidget); // 바로 편집 창
    await tester.tap(find.text('취소'));
    await settle(tester);
    expect(thumbs.evaluate().length, count + 2);

    await menu(1, '삭제');
    expect(find.text('이 페이지를 삭제할까요?'), findsOneWidget);
    expect(thumbs.evaluate().length, count + 2); // 묻기 전엔 안 지운다
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(tester);
    expect(thumbs.evaluate().length, count + 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('곡 중간 페이지에서 새 페이지를 넣으면 그 페이지 바로 뒤다', (tester) async {
    await PraiseRepository().replaceAllSongs([
      for (final (i, t) in ['첫째 곡', '둘째 곡', '셋째 곡'].indexed)
        PraiseSong(
          id: i + 1,
          fileName: '$t.pptx',
          title: t,
          lyrics: '$t 하나\n\n$t 둘',
          englishLyrics: '',
        ),
    ]);
    await build(tester);
    final count = thumbs.evaluate().length;
    String textAt(int i) =>
        ((tester.widget(thumbs.at(i)) as dynamic).data as SlidePageData)
            .mainText;
    expect([textAt(1), textAt(2)], ['첫째 곡 하나', '첫째 곡 둘']);

    await tester.tap(thumbs.at(1), buttons: kSecondaryButton);
    await settle(tester);
    await tester.tap(find.text('이 다음에 새 페이지 추가…'));
    await settle(tester);
    await tester.tap(find.text('빈 페이지'));
    await settle(tester);
    await tester.tap(find.text('취소'));
    await settle(tester);

    expect(thumbs.evaluate().length, count + 1);
    expect([textAt(1), textAt(2), textAt(3)], ['첫째 곡 하나', '', '첫째 곡 둘']);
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
