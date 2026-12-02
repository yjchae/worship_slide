import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/presentation/lyrics_overlay_renderer.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_render_view.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_text_layout.dart';
import 'package:worship_slides/src/features/praise/presentation/style_fields.dart';

const _versions = ['새번역', 'ESV', '개역개정'];
const _ref = '새번역 이사야 19:1-2';
const _main =
    '1. 이것은 이집트를 두고 하신 엄한 경고의 말씀이다. 주님께서 빠른 구름을 타고 이집트로 가실 것이니\n'
    '2. "내가 이집트 사람들을 서로 싸우게 하겠다. 형제와 형제가, 이웃과 이웃이 서로 싸우게 하겠다."';
const _sub =
    '1. An oracle concerning Egypt. Behold, the LORD is riding on a swift cloud and comes to Egypt.\n'
    '2. And I will stir up Egyptians against Egyptians, and they will fight, each against another.';

ExportStyle _style({
  BibleLayout layout = BibleLayout.panel,
  String sub = 'ESV',
  double size = 30,
}) => ExportStyle.fromJson({
  'font_size': 30,
  'bible_font_size': size,
  'background_color': '#1B1B1B',
  'bible_text_color': '#FFFFFF',
}).copyWith(bibleLayout: layout, bibleSubVersion: sub);

SlidePageData _page({
  ExportStyle? style,
  String main = _main,
  String sub = _sub,
}) {
  final s = style ?? _style();
  return SlidePageData(
    mainText: main,
    englishText: sub,
    title: _ref,
    isBible: true,
    pageIndex: 0,
    totalPages: 1,
    style: s,
    bibleHeader: bibleHeaderFor(
      reference: _ref,
      subText: sub,
      extraText: '',
      style: s,
      versions: _versions,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('제목·이름표 채우기', () {
    final h = bibleHeaderFor(
      reference: _ref,
      subText: _sub,
      extraText: '',
      style: _style(),
      versions: _versions,
    );
    expect(h, (
      title: '이사야 19장 1~2절',
      label: '새번역',
      subLabel: 'ESV',
      extraLabel: '',
    ));
    // 보조 글이 비면 이름표 없음, 참조를 못 풀면 제목 = 참조 전체.
    expect(
      bibleHeaderFor(
        reference: _ref,
        subText: ' ',
        extraText: '',
        style: _style(),
        versions: _versions,
      ).subLabel,
      '',
    );
    expect(
      bibleHeaderFor(
        reference: '모르는 역본 요한복음 3:16',
        subText: _sub,
        extraText: '',
        style: _style(),
        versions: _versions,
      ),
      (title: '모르는 역본 요한복음 3:16', label: '', subLabel: '', extraLabel: ''),
    );
  });

  test("절 번호 '.' 떼기, 번호 꼴이 아니면 번호 없음", () {
    expect(SlideTextLayout.panelVerse('12. 본문 글'), ('12', '본문 글'));
    expect(SlideTextLayout.panelVerse('이어지는 글'), ('', '이어지는 글'));
    final lines = SlideTextLayout.panelBlocks(_page()).first.lines;
    expect(lines.map((l) => l.$1), ['1', '2']);
  });

  test('보조 역본 없음 → 블록 하나', () {
    expect(SlideTextLayout.panelBlocks(_page()).length, 2);
    final noSub = _page(
      style: _style(sub: ''),
      sub: '',
    );
    final blocks = SlideTextLayout.panelBlocks(noSub);
    expect(blocks.length, 1);
    expect(blocks.single.label, '새번역');
  });

  test('넘침은 본문 영역 기준, 넘치면 fitScale < 1', () {
    // 테스트 글꼴은 글자마다 정사각형이라 실제보다 넓다 — 작은 글자로 '안 넘침'을 본다.
    expect(
      SlideTextLayout.overflowRatio(_page(style: _style(size: 16))),
      lessThan(1),
    );
    final long = _page(main: List.filled(12, _main).join('\n'));
    expect(SlideTextLayout.overflows(long), isTrue);
    expect(SlideTextLayout.fitScale(long), lessThan(1));
  });

  test('기본 모양은 그대로(panel 값이 넘침 측정에 안 끼어든다)', () {
    final classic = _page(style: _style(layout: BibleLayout.classic));
    expect(SlideTextLayout.isPanel(classic), isFalse);
    final noHeader = SlidePageData(
      mainText: _main,
      englishText: _sub,
      title: _ref,
      isBible: true,
      pageIndex: 0,
      totalPages: 1,
      style: _style(layout: BibleLayout.classic),
    );
    expect(
      SlideTextLayout.overflowRatio(classic),
      SlideTextLayout.overflowRatio(noHeader),
    );
  });

  test('제목 크기는 제목만 — 크면 구분선·본문 시작이 내려가고 넘침 비율이 커진다', () {
    final base = _page(style: _style(size: 16));
    final big = _page(
      style: _style(size: 16).copyWith(biblePanelTitleFontSize: 72),
    );
    // 기본(42pt)은 예전 자리 그대로.
    expect(
      SlideTextLayout.panelRuleYFor(base.style),
      SlideTextLayout.panelRuleY,
    );
    expect(
      SlideTextLayout.panelBodyTopFor(base.style),
      SlideTextLayout.panelBodyTop,
    );
    // 72pt → 상자 1.25in, 0.45in 내려간다(PPTX 와 같은 계산).
    expect(SlideTextLayout.panelTitleHeight(big.style), closeTo(1.25, 1e-9));
    expect(SlideTextLayout.panelRuleYFor(big.style), closeTo(1.8, 1e-9));
    expect(SlideTextLayout.panelBodyTopFor(big.style), closeTo(2.05, 1e-9));
    // 본문 글자는 그대로.
    expect(
      SlideTextLayout.panelBlocks(big).first.text.fontSize,
      SlideTextLayout.panelBlocks(base).first.text.fontSize,
    );
    expect(
      SlideTextLayout.overflowRatio(big),
      greaterThan(SlideTextLayout.overflowRatio(base)),
    );
    // 캐시도 제목 크기로 갈린다.
    expect(
      SlideTextLayout.cachedOverflowRatio(big),
      greaterThan(SlideTextLayout.cachedOverflowRatio(base)),
    );
  });

  test('절 사이 틈 = 블록 글자 × 0.4, 둘째 절부터·번호 있는 줄만', () {
    final blocks = SlideTextLayout.panelBlocks(_page());
    expect(blocks.first.verseGap, 30 * 0.4);
    // 절 하나를 이어진 줄(번호 없음)로 바꾸면 틈 하나만큼 낮아진다.
    final style = _style(size: 16);
    final two = _page(style: style, sub: '');
    final joined = _page(
      style: style,
      sub: '',
      main: _main.replaceFirst('2. ', ''),
    );
    final area =
        (SlideTextLayout.panelBodyBottom -
            SlideTextLayout.panelBodyTopFor(style)) *
        72;
    expect(
      (SlideTextLayout.overflowRatio(two) -
              SlideTextLayout.overflowRatio(joined)) *
          area,
      closeTo(16 * 0.4, 0.01),
    );
  });

  test('panel 본문·번호는 보통 굵기, 이름표만 w600', () {
    for (final b in SlideTextLayout.panelBlocks(_page())) {
      expect(b.text.fontWeight, ui.FontWeight.w400);
      expect(b.number.fontWeight, ui.FontWeight.w400);
      expect(b.labelStyle.fontWeight, ui.FontWeight.w600);
    }
  });

  test('넘침 캐시는 레이아웃으로 갈린다', () {
    final panel = _page();
    final classic = _page(style: _style(layout: BibleLayout.classic));
    expect(
      SlideTextLayout.cachedOverflowRatio(panel),
      SlideTextLayout.overflowRatio(panel),
    );
    expect(
      SlideTextLayout.cachedOverflowRatio(classic),
      SlideTextLayout.overflowRatio(classic),
    );
  });

  testWidgets('panel 제목·보조 색: 없으면 본문 색(보조 72%), 있으면 그 색', (tester) async {
    Color? titleColor(ExportStyle style) =>
        tester.widget<Text>(find.text('이사야 19장 1~2절')).style?.color;
    Future<void> show(ExportStyle style) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 960,
          height: 540,
          child: SlideRenderView(data: _page(style: style)),
        ),
      ),
    );
    await show(_style());
    expect(titleColor(_style()), const Color(0xFFFFFFFF));
    final red = _style().copyWith(
      biblePanelTitleTextColor: const Color(0xFFFF0000),
    );
    await show(red);
    expect(titleColor(red), const Color(0xFFFF0000));

    // 보조 블록 색: 없으면 본문 색 72%, 있으면 그 색. 주 역본은 본문 색 그대로.
    Color subColor(ExportStyle style) =>
        SlideTextLayout.panelBlocks(_page(style: style))[1].text.color!;
    expect(subColor(_style()), const Color(0xFFFFFFFF).withValues(alpha: 0.72));
    final green = _style().copyWith(
      biblePanelSubTextColor: const Color(0xFF00FF00),
    );
    expect(subColor(green), const Color(0xFF00FF00));
    expect(
      SlideTextLayout.panelBlocks(_page(style: green))[0].text.color,
      const Color(0xFFFFFFFF),
    );
  });

  // PANEL_SHOT=경로 면 미리보기를 1920x1080 PNG 로 찍는다(눈으로 시안과 비교용).
  testWidgets('panel 미리보기 화면 밖 렌더', (tester) async {
    final out = Platform.environment['PANEL_SHOT'];
    if (out == null) return;
    await tester.runAsync(() async {
      final loader = FontLoader('Pretendard');
      for (final w in ['Regular', 'SemiBold', 'Bold']) {
        loader.addFont(
          Future.value(
            ByteData.sublistView(
              File('assets/fonts/Pretendard-$w.ttf').readAsBytesSync(),
            ),
          ),
        );
      }
      await loader.load();
      // 글꼴 바뀜 알림이 한 박자 늦게 온다 — 바로 굽으면 debug assert 에 걸린다.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // PANEL_TITLE=72 처럼 제목 크기를 바꿔 찍을 수 있다.
      final title = double.tryParse(Platform.environment['PANEL_TITLE'] ?? '');
      final image = await renderWidgetToImage(
        SlideRenderView(
          data: _page(
            style: title == null
                ? null
                : _style().copyWith(biblePanelTitleFontSize: title),
          ),
        ),
        const Size(1920, 1080),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(out).writeAsBytes(bytes!.buffer.asUint8List());
    });
  });

  group('리본 제목 크기·색 칸 (역본 나란히)', () {
    late Directory temp;
    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('bible_panel_ribbon');
      sqfliteFfiInit();
      databaseFactory = _MemoryDatabaseFactory();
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
    });
    tearDownAll(() => temp.delete(recursive: true));

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('제목 묶음 크기 칸 하나가 레이아웃 따라 다른 키를 바꾼다', (tester) async {
      tester.view.physicalSize = const Size(1920, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: PraiseHomePage()));
      await settle(tester);
      await tester.tap(find.text('발표 보기'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('design-tab-bible')));
      await settle(tester);
      Future<void> openGroup(int i) async {
        await tester.tap(find.byKey(ValueKey('design-group-bible-$i')));
        await settle(tester);
      }

      final input = find.byKey(const ValueKey('design-font-size-input'));
      String shown() => tester.widget<TextField>(input).controller!.text;

      await openGroup(2);
      final classic = shown();
      await openGroup(0);
      expect(find.text('제목 크기'), findsNothing);
      await tester.tap(find.text('역본 나란히'));
      await settle(tester);
      expect(find.text('제목 크기'), findsNothing);

      await openGroup(2);
      expect(input, findsOneWidget);
      expect(find.byTooltip('역본 나란히에서는 제목 크기·색만 바꿀 수 있습니다.'), findsWidgets);
      await tester.enterText(input, '60');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(shown(), '60', reason: '기본 제목 범위(8~28)로 잘리지 않음');

      final saved = await tester.runAsync(
        () => File('${temp.path}/export_style.json').readAsString(),
      );
      final json = jsonDecode(saved!) as Map<String, dynamic>;
      expect(json['bible_panel_title_font_size'], 60);
      expect('${(json['bible_title_font_size'] as num).round()}', classic);

      // 색 칸도 panel 이면 잠기지 않고 panel 제목 색 키만 바꾼다.
      ColorField colorField() => tester.widget<ColorField>(
        find.byWidgetPredicate(
          (w) => w is ColorField && w.dialogTitle == '제목 색상',
        ),
      );
      expect(
        find.ancestor(
          of: find.byWidget(colorField()),
          matching: find.byWidgetPredicate(
            (w) => w is IgnorePointer && w.ignoring,
          ),
        ),
        findsNothing,
      );
      final classicColor = json['bible_title_text_color'];
      colorField().onSelected(const Color(0xFFFF0000));
      await settle(tester);
      expect(colorField().color, const Color(0xFFFF0000));
      final json2 =
          jsonDecode(
                (await tester.runAsync(
                  () => File('${temp.path}/export_style.json').readAsString(),
                ))!,
              )
              as Map<String, dynamic>;
      expect(json2['bible_panel_title_text_color'], '#FF0000');
      expect(json2['bible_title_text_color'], classicColor);

      // 본문 '색상' 줄의 보조 칸도 panel 이면 panel 보조 색 키만 바꾼다.
      ColorField subField() => tester.widget<ColorField>(
        find.byWidgetPredicate((w) => w is ColorField && w.caption == '보조'),
      );
      await openGroup(1);
      subField().onSelected(const Color(0xFF00FF00));
      await settle(tester);
      expect(subField().color, const Color(0xFF00FF00));
      final json3 =
          jsonDecode(
                (await tester.runAsync(
                  () => File('${temp.path}/export_style.json').readAsString(),
                ))!,
              )
              as Map<String, dynamic>;
      expect(json3['bible_panel_sub_text_color'], '#00FF00');
      expect(json3['english_text_color'], json2['english_text_color']);
      expect(json3.containsKey('bible_panel_extra_text_color'), isFalse);

      await openGroup(0);
      await tester.tap(find.text('기본'));
      await settle(tester);
      await openGroup(2);
      expect(shown(), classic);
      expect(find.byTooltip('역본 나란히에서는 제목 크기·색만 바꿀 수 있습니다.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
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
