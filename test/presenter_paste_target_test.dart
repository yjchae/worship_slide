import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/data/praise_repository.dart';
import 'package:worship_slides/src/features/praise/domain/praise_song.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';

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
