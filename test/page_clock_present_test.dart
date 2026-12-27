import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/presentation/page_timer_bar.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';

/// 실제 페이지에서: 새 페이지 추가 → 카운트다운 넣기 → 발표 시작 → 관객 화면에 흐르는 타이머가 가고,
/// 발표 보기에서 멈추면 멈춘 값이 다시 간다.
void main() {
  late Directory temp;
  final sent = <(String, Map<Object?, Object?>)>[];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('page_clock_present');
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
        if (call.arguments case final Map<Object?, Object?> args) {
          sent.add((call.method, args));
        }
        return null;
      },
    );
  });

  tearDownAll(() => temp.delete(recursive: true));

  testWidgets('편집 페이지의 타이머가 관객 화면에서 흐르고 발표 보기에서 멈춘다', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PraiseHomePage()));
    await settle(tester);

    await tester.tap(find.byTooltip('새 페이지 추가'));
    await settle(tester);
    await tester.tap(find.text('슬라이드 편집 페이지'));
    await settle(tester);
    await tester.tap(find.text('시계'));
    await settle(tester);
    await tester.tap(find.text('카운트다운').last);
    await settle(tester);
    final design = find.byKey(const ValueKey('clock-design-dots'));
    await tester.ensureVisible(design);
    await tester.tap(design);
    await settle(tester);
    await tester.tap(find.text('확인'));
    await settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('발표 보기'));
    await settle(tester);
    expect(find.byType(PageTimerBar), findsNothing, reason: '발표 전');

    // 맨 앞 빈 페이지가 있으면 넘겨서 시계 페이지로.
    await tester.tap(find.text('발표 시작'));
    await settle(tester);
    if (find.byType(PageTimerBar).evaluate().isEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
    }
    expect(find.byType(PageTimerBar), findsOneWidget);

    Object? lastMedia() => sent
        .lastWhere((c) => c.$1 == 'openWindow' || c.$1 == 'updatePage')
        .$2['media'];
    bool clockSent() => lastMedia() != null;
    Map<Object?, Object?> media() => lastMedia()! as Map<Object?, Object?>;
    // 그림 복사·글자 굽기가 끝날 때까지.
    for (var i = 0; i < 20 && !clockSent(); i++) {
      await settle(tester);
    }
    expect(media()['key'], 'clock');
    final running = media()['overlay_js']! as String;
    expect(running, contains('countdown'));
    expect(running, contains(r'\"design\":\"dots\"'));
    expect(running, isNot(contains(r'\"since\":null')));

    await tester.tap(find.byTooltip('카운트다운 멈춤'));
    await settle(tester);
    expect(media()['overlay_js'], contains(r'\"since\":null'));
    expect(media()['key'], 'clock', reason: '같은 레이어에서 값만 바뀐다');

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
